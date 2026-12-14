#include <windows.h>
#include <intrin.h>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <mutex>
#include <algorithm>

// Direct HUD renderer for LarpBench build 1.0.2.1.
// It deliberately does not hook DXGI: OptiScaler remains the only dxgi.dll proxy.
namespace {
constexpr size_t kOverlayBytes = 1024;
struct Glyph { uint16_t id,x,y,kern; uint8_t w,h,xoff,yoff,xadv,kernCount; };
struct Font { void* texture; Glyph* glyphs; void* kerning; void* pass; float invW,invH,invLine; uint16_t count,pad; uint32_t pad2; uint16_t lineHeight,base; };
struct SpriteVertex { float x,y,z; uint32_t abgr; float u,v; };
using RenderPass = void(__fastcall*)(int);
using DrawQuad = void(*)(float,float,float,float,const uint32_t*);
using GetViewport = void(*)(float*);
using BindPass = void(*)(void*,void*,uint8_t,int);
using GrcBegin = uint8_t*(*)(void*,uint32_t,uint32_t,uint32_t*);
using GrcDraw = void(*)(void*,uint32_t,uint32_t,uint32_t);
using GrcEnd = void(*)(void*);
using DirtyTex = void(*)(void*,uint32_t,int);
using GameTls = uint8_t**(*)();

static RenderPass g_original = nullptr;
static uint8_t* g_base = nullptr;
static uint32_t* g_tlsIndex = nullptr;
static uint32_t g_ctxOffset = 0;
static uint8_t* g_hudBlend = nullptr;
static uint16_t* g_hudRaster = nullptr;
static uint16_t* g_hudDepth = nullptr;
static void* g_tlsInit = nullptr;
static GameTls g_getGameTls = nullptr;
static DrawQuad g_drawQuad = nullptr;
static GetViewport g_viewport = nullptr;
static void** g_spriteShader = nullptr;
static uint8_t* g_spriteTech = nullptr;
static uint16_t* g_spriteTexSlot = nullptr;
static void** g_spriteVDecl = nullptr;
static void** g_font = nullptr;
static BindPass g_bindPass = nullptr;
static GrcBegin g_begin = nullptr;
static GrcDraw g_draw = nullptr;
static GrcEnd g_end = nullptr;
static DirtyTex g_dirtyTex = nullptr;
static void (*g_worldIdentity)(float*) = nullptr;
static HANDLE g_map = nullptr;
static uint8_t* g_text = nullptr;
static uint8_t* g_stats = nullptr;
static bool g_ready = false;
static volatile LONG g_pass10Logged = 0;
static volatile LONG g_textLogged = 0;
static volatile LONG g_contextLogged = 0;
static volatile LONG g_submitLogged = 0;
static std::mutex g_lock;

static void log_line(const char* s) {
    char path[MAX_PATH]{}; GetModuleFileNameA(nullptr,path,MAX_PATH);
    char* slash = strrchr(path,'\\'); if (slash) strcpy_s(slash+1,MAX_PATH-(slash+1-path),"LarpBench-native.log");
    FILE* f=nullptr; fopen_s(&f,path,"a"); if(f){ fputs(s,f); fputc('\n',f); fclose(f); }
}

static uint8_t* rip(uint8_t* p) { return p + 4 + *reinterpret_cast<int32_t*>(p); }
static bool match(const uint8_t* at,const char* pat) {
    for (size_t i=0; pat[i]; ) { while(pat[i]==' ') ++i; if(!pat[i]) break; if(pat[i]=='?'){ i += pat[i+1]=='?'?2:1; ++at; continue; }
        auto hex=[](char c)->int{return c>='0'&&c<='9'?c-'0':(c>='A'&&c<='F'?c-'A'+10:c-'a'+10);};
        if ((uint8_t)((hex(pat[i])<<4)|hex(pat[i+1])) != *at) return false; i+=2; ++at; }
    return true;
}
static uint8_t* scan(const char* pattern) {
    auto* dos=reinterpret_cast<IMAGE_DOS_HEADER*>(g_base); auto* nt=reinterpret_cast<IMAGE_NT_HEADERS64*>(g_base+dos->e_lfanew);
    auto* sec=IMAGE_FIRST_SECTION(nt); uint8_t* found=nullptr;
    for(unsigned n=0;n<nt->FileHeader.NumberOfSections;++n,++sec) {
        if(memcmp(sec->Name,".text",5)) continue; auto* begin=g_base+sec->VirtualAddress; auto* end=begin+sec->Misc.VirtualSize;
        for(auto* p=begin;p<end-512;++p) if(match(p,pattern)) { if(found) return nullptr; found=p; }
    }
    return found;
}
static void** tls_array() {
    if(g_getGameTls) return reinterpret_cast<void**>(g_getGameTls());
    return reinterpret_cast<void**>(__readgsqword(0x58));
}
static void* context() {
    if(!g_tlsIndex||!g_tlsInit||!g_ctxOffset) return nullptr;
    auto** tls=tls_array(); if(!tls) return nullptr; auto* slot=reinterpret_cast<uint8_t*>(tls[*g_tlsIndex]);
    if(!slot || !slot[8]) reinterpret_cast<void(*)()>(g_tlsInit)();
    tls=tls_array(); if(!tls||!tls[0]) return nullptr;
    return *reinterpret_cast<void**>(reinterpret_cast<uint8_t*>(tls[0])+g_ctxOffset);
}
static uint64_t& dirty(void* c){return *reinterpret_cast<uint64_t*>(reinterpret_cast<uint8_t*>(c)+0x12520);}
static void*& boundTex(void* c,size_t i){return reinterpret_cast<void**>(reinterpret_cast<uint8_t*>(c)+0x40)[i];}
static uint16_t& texGroup(void* c,size_t i){return reinterpret_cast<uint16_t*>(reinterpret_cast<uint8_t*>(c)+0x6200)[i];}
// ---- grcContext state helpers (same dirty-flag protocol as the engine's own setters) ----
static uint8_t* raw(void* c){return reinterpret_cast<uint8_t*>(c);}
static void set_blend(void* c,uint8_t s){auto* r=raw(c); if(r[0x1236C]==s)return; r[0x1236C]=s; uint64_t nd=dirty(c)&0xFFFFFFFFFFF7FFFFull; if(r[0x123EC]!=s) nd|=1ull<<19; dirty(c)=nd;}
static void set_raster(void* c,uint16_t s){auto* r=raw(c); if(*reinterpret_cast<uint16_t*>(r+0x1236E)==s)return; *reinterpret_cast<uint16_t*>(r+0x1236E)=s; uint64_t nd=dirty(c)&0xFFFFFFFFFFEFFFFFull; if(*reinterpret_cast<uint16_t*>(r+0x123EE)!=s) nd|=1ull<<20; dirty(c)=nd;}
static void set_depth(void* c,uint16_t s){auto* r=raw(c); auto* cur=reinterpret_cast<uint16_t*>(r+0x12378); if(*cur==s)return; *cur=s; r[0x12522]|=0x20;}
static void set_stencil(void* c,uint32_t v){auto* r=raw(c); auto* cur=reinterpret_cast<uint32_t*>(r+0x12368); if(*cur==v)return; *cur=v; uint64_t nd=dirty(c)&0xFFFFFFFFFDFFFFFFull; if(*reinterpret_cast<uint32_t*>(r+0x123E8)!=v) nd|=1ull<<25; dirty(c)=nd;}
static void bind_vdecl_strip(void* c,void* vd){auto* r=raw(c); auto** cur=reinterpret_cast<void**>(r+0x12320); if(*cur!=vd){*cur=vd; r[0x12522]|=0x80;} if(r[0x1237D]!=5){r[0x1237D]=5; uint64_t nd=dirty(c)&0xFFFFFFFFFFFBFFFFull; if(r[0x123EC+0x11]!=5) nd|=1ull<<18; dirty(c)=nd;} *reinterpret_cast<uint32_t*>(r+0x12530)=1;}
static void clear_pass(void* c){auto* r=raw(c); auto* pi=*reinterpret_cast<uint8_t**>(r+0x12748); if(pi){ if(pi[0x0A]&4) set_depth(c,static_cast<uint16_t>(*reinterpret_cast<uint32_t*>(r+0x12754))); *reinterpret_cast<void**>(r+0x12748)=nullptr; }}
static void ensure_2d(void* c){auto* r=raw(c); if(g_hudBlend)set_blend(c,*g_hudBlend); if(g_hudRaster)set_raster(c,*g_hudRaster); if(g_hudDepth)set_depth(c,*g_hudDepth); set_stencil(c,0xFF); auto* clip=reinterpret_cast<uint64_t*>(r+0x12360); if(*clip!=~0ull){*clip=~0ull; r[0x12522]|=0x20;}}

static const uint8_t* g_embDds=nullptr; static void* g_fmtMem=nullptr; static void* g_dds2img=nullptr; static void* g_img2tex=nullptr; static void* g_destroyImg=nullptr;
static void* g_fontTex=nullptr; static bool g_fontTried=false;
static void ensure_font_tex_impl() {
    if(!g_embDds||!g_fmtMem||!g_dds2img||!g_img2tex) { log_line("native HUD: font upscale pointers missing"); return; }
    {
    const uint8_t* s=g_embDds; if(*reinterpret_cast<const uint32_t*>(s)!=0x20534444u) {log_line("native HUD: font dds magic bad");return;}
    uint32_t srcH=*reinterpret_cast<const uint32_t*>(s+4+8), srcW=*reinterpret_cast<const uint32_t*>(s+4+12), bits=*reinterpret_cast<const uint32_t*>(s+4+72+12);
    if(!srcW||!srcH||bits!=8){log_line("native HUD: font dds format unexpected");return;}
    const uint8_t* px=s+4+124; const uint32_t W=1024,H=512;
    std::vector<uint8_t> buf(4+124+(size_t)W*H*4,0);
    uint32_t* hd=reinterpret_cast<uint32_t*>(buf.data()); hd[0]=0x20534444u; uint32_t* h=hd+1;
    h[0]=124; h[1]=0x1007|0x8; h[2]=H; h[3]=W; h[4]=W*4; h[5]=1; h[6]=1;
    uint32_t* pf=h+7+11; pf[0]=32; pf[1]=0x41; pf[2]=0; pf[3]=32; pf[4]=0xFF; pf[5]=0xFF00; pf[6]=0xFF0000; pf[7]=0xFF000000u; h[7+11+8]=0x1000;
    uint32_t* dst=reinterpret_cast<uint32_t*>(buf.data()+4+124);
    for(uint32_t y=0;y<H;++y){ float sy=((float)y+0.5f)*((float)srcH/H)-0.5f; int y0=std::clamp((int)floorf(sy),0,(int)srcH-1),y1=(std::min)(y0+1,(int)srcH-1); float fy=std::clamp(sy-y0,0.f,1.f);
      for(uint32_t x=0;x<W;++x){ float sx=((float)x+0.5f)*((float)srcW/W)-0.5f; int x0=std::clamp((int)floorf(sx),0,(int)srcW-1),x1=(std::min)(x0+1,(int)srcW-1); float fx=std::clamp(sx-x0,0.f,1.f);
        float a=px[y0*srcW+x0]/255.f,b=px[y0*srcW+x1]/255.f,cc=px[y1*srcW+x0]/255.f,d=px[y1*srcW+x1]/255.f;
        float v=(a*(1-fx)+b*fx)*(1-fy)+(cc*(1-fx)+d*fx)*fy; float t=std::clamp((v-0.455f)/(0.535f-0.455f),0.f,1.f); t=t*t*(3-2*t);
        dst[y*W+x]=((uint32_t)lroundf((1.f-t)*255.f)<<24)|0x00FFFFFFu; } }
    char memName[256]{};
    reinterpret_cast<void(*)(char*,int,const void*,int,bool,const char*)>(g_fmtMem)(memName,256,buf.data(),(int)buf.size(),false,"hud_font.dds");
    int tf=0; auto* img=reinterpret_cast<uint8_t*(*)(const char*,int*)>(g_dds2img)(memName,&tf);
    if(img){ struct PD{void* pixels;uint64_t size;uint8_t pad[0x15];}; PD d{}; d.pixels=*reinterpret_cast<void**>(img+0x18); d.size=*reinterpret_cast<uint32_t*>(img+0x24); alignas(16) uint8_t z[16]{};
      g_fontTex=reinterpret_cast<void*(*)(void*,const void*,uint32_t,uint32_t,const PD*,uint32_t,uint8_t,const void*,void*,void*)>(g_img2tex)(nullptr,img+8,0,2,&d,8,0,z,nullptr,nullptr);
      if(g_destroyImg) reinterpret_cast<void(*)(void*)>(g_destroyImg)(img); }
    log_line(g_fontTex?"native HUD: RGBA font texture created":"native HUD: font texture creation failed");
    }
}
static void ensure_font_tex() {
    if(g_fontTex||g_fontTried) return; g_fontTried=true;
    __try { ensure_font_tex_impl(); } __except(EXCEPTION_EXECUTE_HANDLER) { log_line("native HUD: exception creating font texture"); g_fontTex=nullptr; }
}
static const Glyph* glyph(const Font* f,uint8_t id) {
    if(!f||!f->glyphs) return nullptr; size_t lo=0,hi=f->count;
    while(lo<hi){size_t m=(lo+hi)/2; if(f->glyphs[m].id<id)lo=m+1;else if(f->glyphs[m].id>id)hi=m;else return &f->glyphs[m];} return nullptr;
}
static float text_w(const Font* f,const char* s,float scale){ float sy=0.00025f*scale,sx=sy*0.5625f,w=0; for(;*s;++s){auto* q=glyph(f,(uint8_t)*s); w+= (q?q->xadv:12)*sx;} return w; }
static void draw_text_line(void* c,const Font* f,const char* s,float x,float y,uint32_t color,float scale=1.0f) {
    if(!f||!f->texture||!g_spriteShader||!*g_spriteShader||!g_spriteTech||!g_spriteVDecl||!*g_spriteVDecl||!g_bindPass||!g_begin||!g_draw||!g_end) return;
    ensure_font_tex(); void* ftex=g_fontTex?g_fontTex:f->texture; void* texBinding=*reinterpret_cast<void**>(reinterpret_cast<uint8_t*>(ftex)+0x28); if(!texBinding) return; const float iw=g_fontTex?(1.f/1024.f):f->invW, ih=g_fontTex?(1.f/512.f):f->invH;
    float vp[4]={0,0,1920,1080}; if(g_viewport)g_viewport(vp); float vw=(std::max)(1.f,vp[2]-vp[0]),vh=(std::max)(1.f,vp[3]-vp[1]);
    float sy=0.00025f*scale, sx=sy*0.5625f;
    if(g_spriteTexSlot){uint16_t slot=*g_spriteTexSlot; if(slot){size_t idx=slot>>2; if(boundTex(c,idx)!=texBinding){boundTex(c,idx)=texBinding; *reinterpret_cast<uint64_t*>(raw(c)+0x20)|=1ull<<(slot&3); if(g_dirtyTex)g_dirtyTex(c,slot,0); texGroup(c,idx)=0;}}}
    float ident[4]={0,0,1,1}; if(g_worldIdentity)g_worldIdentity(ident);
    g_bindPass(*g_spriteShader,c,*g_spriteTech,0); bind_vdecl_strip(c,*g_spriteVDecl);
    for(;*s;++s){auto* q=glyph(f,(uint8_t)*s); if(!q){x+=12*sx;continue;} if(q->w&&q->h){uint32_t start=0;auto* v=reinterpret_cast<SpriteVertex*>(g_begin(c,4,sizeof(SpriteVertex),&start));if(v){float x1=x+(int(q->xoff)-16)*sx,y1=y+(int(q->yoff)-16)*sy,x2=x1+q->w*sx,y2=y1+q->h*sy,u0=q->x*iw,v0=q->y*ih,u1=(q->x+q->w)*iw,v1=(q->y+q->h)*ih;v[0]={vp[0]+x1*vw,vp[1]+y2*vh,0,color,u0,v1};v[1]={vp[0]+x1*vw,vp[1]+y1*vh,0,color,u0,v0};v[2]={vp[0]+x2*vw,vp[1]+y2*vh,0,color,u1,v1};v[3]={vp[0]+x2*vw,vp[1]+y1*vh,0,color,u1,v0};g_draw(c,4,1,start);g_end(c);}} x+=q->xadv*sx; }
    clear_pass(c);
}
static void render(const char* forced=nullptr,float ox=0,float oy=0) {
    if(!g_ready) return;
    if(!forced && InterlockedCompareExchange(&g_pass10Logged,1,0)==0) log_line("native HUD: pass 0x10 reached");
    if(!forced && (!g_text || !*g_text)) return;
    if(!forced && !g_text[1]) return; // marker set but text empty: nothing to draw
    if(InterlockedCompareExchange(&g_textLogged,1,0)==0) log_line("native HUD: overlay text received");
    void* c=context();
    if(!c) return;
    if(InterlockedCompareExchange(&g_contextLogged,1,0)==0) log_line("native HUD: graphics context received");
    char copy[kOverlayBytes]{}; if(forced) strcpy_s(copy,forced); else { std::lock_guard<std::mutex> guard(g_lock); memcpy(copy,g_text+1,kOverlayBytes-1); }
    auto* r=raw(c);
    const uint8_t pBlend=r[0x1236C]; const uint16_t pRaster=*reinterpret_cast<uint16_t*>(r+0x1236E); const uint16_t pDepth=*reinterpret_cast<uint16_t*>(r+0x12378);
    const uint32_t pStencil=*reinterpret_cast<uint32_t*>(r+0x12368); const uint64_t pClip=*reinterpret_cast<uint64_t*>(r+0x12360);
    ensure_2d(c);
    const uint32_t ACC=0xffA037F5u, ACC_A=0x70A037F5u, BG=0xe60e0a0eu, HEAD=0xf0160c18u, BOX=0xf0201020u, WHITE=0xffffffffu, GREY=0xffb4aab4u, DIM=0xff8a7f8au;
    // parse lines: [0]=title, '>'/' ' rows, '~' description, '^' key hints
    char* ls[16]; int n=0; { char* ctx=nullptr; char* t=strtok_s(copy,"\n",&ctx); while(t&&n<16){ls[n++]=t; t=strtok_s(nullptr,"\n",&ctx);} }
    int rows=0,selIdx=0; const char* desc=""; const char* keys="";
    for(int i=1;i<n;++i){ if(ls[i][0]=='~') desc=ls[i]+1; else if(ls[i][0]=='^') keys=ls[i]+1; else { if(ls[i][0]=='>') selIdx=rows; ++rows; } }
    const float PX=forced?0.025f:0.665f, PW=forced?0.10f:0.305f, PY=forced?0.065f+oy:0.150f;
    const float HH=0.075f, SB=0.040f, RH=0.040f, DH=0.052f, KH=0.034f;
    const float x1=PX+ox, x2=x1+PW;
    float y=PY;
    auto quad=[&](float a,float b,float c2,float d,uint32_t col){ if(g_drawQuad){ g_drawQuad(a,b,c2,d,&col);} };
    if(forced){ quad(x1,y,x2,y+0.05f,BG); ensure_2d(c); }
    else {
        const float total=HH+SB+rows*RH+DH+KH;
        quad(x1-0.002f,y-0.003f,x2+0.002f,y+total+0.003f,ACC);            // accent border
        quad(x1,y,x2,y+total,BG);
        quad(x1,y,x2,y+HH,HEAD);                                           // header block
        quad(x1,y+HH,x2,y+HH+0.003f,ACC);                                 // accent rule
        ensure_2d(c);
    }
    if(g_font && *g_font) {
        auto* f=reinterpret_cast<Font*>(*g_font);
        static volatile LONG once=0;
        if(InterlockedCompareExchange(&once,1,0)==0){ char b[200]; sprintf_s(b,"native HUD: font=%p count=%u",(void*)f,(unsigned)f->count); log_line(b); }
        const float base=18*0.00025f; // baseline offset
        if(forced){ draw_text_line(c,f,ls[0],x1+0.01f,y+0.015f-base,WHITE); ensure_2d(c); }
        else {
            draw_text_line(c,f,"LarpBench",x1+0.016f,y+0.012f-base*1.7f,WHITE,1.7f); ensure_2d(c);
            draw_text_line(c,f,"neutral performance test",x1+0.016f,y+0.052f-base*0.8f,ACC,0.8f); ensure_2d(c);
            y+=HH+0.003f;
            // section bar: "Options   n/rows"
            quad(x1,y,x2,y+SB,0xf0120a14u); ensure_2d(c);
            draw_text_line(c,f,"Benchmark",x1+0.016f,y+0.010f,WHITE,1.0f); ensure_2d(c);
            char cnt[24]; sprintf_s(cnt,"%d/%d",selIdx+1,rows); draw_text_line(c,f,cnt,x2-0.016f-text_w(f,cnt,1.0f),y+0.010f,GREY); ensure_2d(c);
            y+=SB;
            int r=0;
            for(int i=1;i<n;++i){
                const char* t=ls[i]; if(t[0]=='~'||t[0]=='^') continue;
                bool sel=(t[0]=='>'); const char* txt=t+2;
                if(sel){ quad(x1+0.004f,y,x2-0.004f,y+RH-0.002f,ACC_A); quad(x1+0.004f,y,x1+0.009f,y+RH-0.002f,ACC); ensure_2d(c); }
                // split "label   < value >"
                char label[96]{}; char val[96]{}; const char* lt=strchr(txt,'<');
                if(lt){ size_t ln=lt-txt; while(ln>0&&txt[ln-1]==' ')--ln; memcpy(label,txt,(std::min)(ln,sizeof(label)-1)); strcpy_s(val,lt); }
                else strcpy_s(label,txt);
                float ty=y+0.0105f;
                draw_text_line(c,f,label,x1+0.020f,ty,sel?WHITE:GREY); ensure_2d(c);
                if(val[0]){ draw_text_line(c,f,val,x2-0.016f-text_w(f,val,1.0f),ty,sel?WHITE:DIM); ensure_2d(c); }
                y+=RH; ++r;
            }
            // description box
            quad(x1+0.006f,y+0.004f,x2-0.006f,y+DH,BOX); quad(x1+0.006f,y+0.004f,x1+0.009f,y+DH,ACC); ensure_2d(c);
            draw_text_line(c,f,desc,x1+0.020f,y+0.0165f,GREY,0.85f); ensure_2d(c);
            y+=DH;
            draw_text_line(c,f,keys,x1+0.016f,y+0.007f,DIM,0.75f); ensure_2d(c);
        }
    } else if(InterlockedCompareExchange(&g_submitLogged,1,0)==0) {
        log_line("native HUD: panel submitted, but font unavailable");
    }
    if(InterlockedCompareExchange(&g_submitLogged,1,0)==0) log_line("native HUD: panel submitted");
    set_blend(c,pBlend); set_raster(c,pRaster); set_depth(c,pDepth); set_stencil(c,pStencil);
    if(*reinterpret_cast<uint64_t*>(r+0x12360)!=pClip){*reinterpret_cast<uint64_t*>(r+0x12360)=pClip; r[0x12522]|=0x20;}
}
static void render_stats() {
    if(!g_ready||!g_stats||!g_stats[0]||!g_stats[1]) return;
    void* c=context(); if(!c) return;
    char s[120]{}; memcpy(s,g_stats+1,sizeof(s)-1); s[sizeof(s)-1]=0;
    auto* r=raw(c);
    const uint8_t pBlend=r[0x1236C]; const uint16_t pRaster=*reinterpret_cast<uint16_t*>(r+0x1236E); const uint16_t pDepth=*reinterpret_cast<uint16_t*>(r+0x12378);
    const uint32_t pStencil=*reinterpret_cast<uint32_t*>(r+0x12368); const uint64_t pClip=*reinterpret_cast<uint64_t*>(r+0x12360);
    ensure_2d(c);
    const float x1=0.40f, y=0.012f; const uint32_t BG=0xe60e0a0eu, ACC=0xffA037F5u, WHITE=0xffffffffu;
    if(g_font && *g_font) {
        auto* f=reinterpret_cast<Font*>(*g_font);
        const float w=text_w(f,s,1.0f)+0.032f;
        if(g_drawQuad){ uint32_t a=ACC,b=BG; g_drawQuad(x1,y,x1+w,y+0.040f,&b); g_drawQuad(x1,y,x1+0.004f,y+0.040f,&a); }
        ensure_2d(c);
        draw_text_line(c,f,s,x1+0.016f,y+0.0105f,WHITE); ensure_2d(c);
    }
    set_blend(c,pBlend); set_raster(c,pRaster); set_depth(c,pDepth); set_stencil(c,pStencil);
    if(*reinterpret_cast<uint64_t*>(r+0x12360)!=pClip){*reinterpret_cast<uint64_t*>(r+0x12360)=pClip; r[0x12522]|=0x20;}
}
static void label_pass(int pass) {
    __try {
        if(!g_ready || !g_text || !g_text[0] || !g_text[1]) return; // only while the menu is open
        if(pass<0||pass>=100) return;
        char t[16]; sprintf_s(t,"P%d",pass);
        render(t,0.14f*(pass/16),0.0f+0.034f*(pass%16)-0.065f+0.02f);
    } __except(EXCEPTION_EXECUTE_HANDLER) {}
}
static void __fastcall detour(int pass) {
    g_original(pass);
    static volatile LONG seq=0; LONG n=InterlockedIncrement(&seq); if(n<=120){ char b[48]; sprintf_s(b,"native HUD: pass sequence %ld = 0x%x",(long)n,pass); log_line(b); }
    if(pass==0x10){ render(); __try{ render_stats(); } __except(EXCEPTION_EXECUTE_HANDLER){} }
}
static bool hook(void* target) {
    auto* p=reinterpret_cast<uint8_t*>(target); constexpr size_t n=14; uint8_t saved[n]; memcpy(saved,p,n);
    auto* tramp=reinterpret_cast<uint8_t*>(VirtualAlloc(nullptr,64,MEM_COMMIT|MEM_RESERVE,PAGE_EXECUTE_READWRITE)); if(!tramp)return false; memcpy(tramp,saved,n); size_t o=n; tramp[o++]=0x48;tramp[o++]=0xb8;*reinterpret_cast<void**>(tramp+o)=p+n;o+=8;tramp[o++]=0xff;tramp[o++]=0xe0;
    DWORD old=0;if(!VirtualProtect(p,n,PAGE_EXECUTE_READWRITE,&old)){VirtualFree(tramp,0,MEM_RELEASE);return false;} p[0]=0x48;p[1]=0xb8;*reinterpret_cast<void**>(p+2)=reinterpret_cast<void*>(&detour);p[10]=0xff;p[11]=0xe0;p[12]=0x90;p[13]=0x90;FlushInstructionCache(GetCurrentProcess(),p,n);DWORD tmp;VirtualProtect(p,n,old,&tmp);g_original=reinterpret_cast<RenderPass>(tramp);return true;
}
}
extern "C" __declspec(dllexport) int lb_native_overlay_init(void* image) {
    std::lock_guard<std::mutex> guard(g_lock); if(g_ready)return 1; g_base=reinterpret_cast<uint8_t*>(image); if(!g_base)return 0;
    auto* rp=scan("56 57 55 53 48 83 EC 38 C5 F8 29 74 24 20 89 CE E8 ? ? ? ? 84 C0 74 24");
    auto* dq=scan("56 48 83 EC 70 C5 78 29 4C 24 60 C5 78 29 44 24 50 C5 F8 29 7C 24 40 C5 F8 29 74 24 30 8B 0D");
    auto* wi=scan("56 57 48 81 EC 88 00 00 00 8B 05 ? ? ? ? ? ? ? ? ? ? ? ? ? 48 8B 04 C2 80 B8 08 00 00 00 00");
    auto* sp=scan("48 8B 3D ? ? ? ? 40 8A 2D ? ? ? ? 44 8A 35 ? ? ? ? 48 8B 04 C1");
    auto* st=scan("0F B7 15 ? ? ? ? 48 85 D2 74 52 ? ? ? ? ? ? ? ? ? 41 89 D6 41 C1 EE 02");
    auto* sv=scan("49 8B 0E 48 8B 05 ? ? ? ? C4 41 78 28 D0");
    auto* fa=scan("4C 8D 05 ? ? ? ? 41 B9 80 80 00 00 BA 00 01 00 00");
    if(!rp||!dq||!wi||!sp||!st||!sv||!fa){log_line("native HUD: signature missing or ambiguous; disabled");return 0;}
    g_tlsIndex=reinterpret_cast<uint32_t*>(rip(rp+0x77));g_ctxOffset=*reinterpret_cast<uint32_t*>(rp+0xa0);g_tlsInit=rip(rp+0xc0);g_hudBlend=rip(rp+0x109);g_hudRaster=reinterpret_cast<uint16_t*>(rip(rp+0x164));g_hudDepth=reinterpret_cast<uint16_t*>(rip(rp+0x22b));if(rp[0x91]==0xe8)g_getGameTls=reinterpret_cast<GameTls>(rip(rp+0x92));
    g_drawQuad=reinterpret_cast<DrawQuad>(dq);g_viewport=reinterpret_cast<GetViewport>(rip(dq+0x5c));g_worldIdentity=reinterpret_cast<void(*)(float*)>(wi);g_spriteShader=reinterpret_cast<void**>(rip(sp+3));g_spriteTech=rip(sp+10);g_spriteTexSlot=reinterpret_cast<uint16_t*>(rip(st+3));g_bindPass=reinterpret_cast<BindPass>(rip(sp+0x59));g_dirtyTex=reinterpret_cast<DirtyTex>(rip(st+0x4f));g_spriteVDecl=reinterpret_cast<void**>(rip(sv+6));g_begin=reinterpret_cast<GrcBegin>(rip(sv+0xa2));g_draw=reinterpret_cast<GrcDraw>(rip(sv+0x2e7));g_end=reinterpret_cast<GrcEnd>(rip(sv+0x30e));g_font=reinterpret_cast<void**>(rip(fa+0x75));g_embDds=reinterpret_cast<const uint8_t*>(rip(fa+3));g_fmtMem=rip(fa+0x50);g_dds2img=rip(fa+0x5d);g_destroyImg=rip(fa+0x7a);{uint8_t* cf=rip(fa+0x6b); for(int i=0;i<0x2f0;++i){ if(cf[i]==0xC7&&cf[i+1]==0x44&&cf[i+2]==0x24&&cf[i+3]==0x28&&cf[i+4]==8&&cf[i+8]==0x88&&cf[i+12]==0xE8){g_img2tex=rip(cf+i+13);break;} }}
    g_map=CreateFileMappingW(INVALID_HANDLE_VALUE,nullptr,PAGE_READWRITE,0,kOverlayBytes,L"Local\\LarpBenchOverlay");if(!g_map){log_line("native HUD: shared overlay mapping failed");return 0;}g_text=reinterpret_cast<uint8_t*>(MapViewOfFile(g_map,FILE_MAP_ALL_ACCESS,0,0,kOverlayBytes));if(!g_text){log_line("native HUD: map view failed");return 0;}
    {HANDLE sm=CreateFileMappingW(INVALID_HANDLE_VALUE,nullptr,PAGE_READWRITE,0,128,L"Local\\LarpBenchStats"); if(sm) g_stats=reinterpret_cast<uint8_t*>(MapViewOfFile(sm,FILE_MAP_ALL_ACCESS,0,0,128));}
    if(!hook(rp)){log_line("native HUD: render-pass hook failed");return 0;}g_ready=true;log_line("native HUD: render-pass renderer enabled");return 1;
}
