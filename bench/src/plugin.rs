//! Menyoo DX12 plugin entry points (C-ABI v2+, MIT-licensed SDK by joeplenty). When Menyoo loads
//! this DLL from menyooStuff\plugins it calls these; they only draw the benchmark text.

use std::ffi::{c_char, c_void};
use std::sync::atomic::{AtomicUsize, Ordering};

#[link(name = "user32")]
unsafe extern "system" {
    fn GetForegroundWindow() -> *mut c_void;
    fn GetClientRect(h: *mut c_void, r: *mut [i32; 4]) -> i32;
}

#[repr(C)]
pub struct Info { api_version: u32, name: *const c_char, version: *const c_char, author: *const c_char, description: *const c_char }

static DRAW_TEXT: AtomicUsize = AtomicUsize::new(0);
static DRAW_RECT: AtomicUsize = AtomicUsize::new(0);

#[unsafe(no_mangle)]
pub unsafe extern "C" fn menyoo_plugin_init(api: *const u8, info: *mut Info) -> i32 {
    if api.is_null() { return -1; }
    unsafe {
        let ver = *(api as *const u32);
        let size = *(api.add(4) as *const u32) as usize;
        if ver < 2 || size < 8 + 24 * 8 { return -1; }
        let slot = |i: usize| *(api.add(8 + i * 8) as *const usize);
        DRAW_RECT.store(slot(22), Ordering::Release);
        DRAW_TEXT.store(slot(23), Ordering::Release);
        if !info.is_null() {
            *info = Info {
                api_version: 5,
                name: c"LarpBench".as_ptr(),
                version: c"0.1.0".as_ptr(),
                author: c"LarpBench authors".as_ptr(),
                description: c"Benchmark menu and countdown".as_ptr(),
            };
        }
    }
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn menyoo_plugin_tick() {
    let _ = std::panic::catch_unwind(|| {
        let (t, r) = (DRAW_TEXT.load(Ordering::Acquire), DRAW_RECT.load(Ordering::Acquire));
        if t == 0 || r == 0 { return; }
        let text = crate::overlay::get();
        if text.is_empty() { return; }
        let (mut w, mut h) = (1664, 936);
        let mut rc = [0i32; 4];
        let hw = unsafe { GetForegroundWindow() };
        if !hw.is_null() && unsafe { GetClientRect(hw, &mut rc) } != 0 && rc[2] > 200 { w = rc[2]; h = rc[3]; }
        let scale = h as f32 / 1080.0;
        let glyph = (9.0 * scale.max(0.6)) as i32;
        let line_h = (26.0 * scale.max(0.7)) as i32;
        let lines: Vec<&str> = text.lines().collect();
        let widest = lines.iter().map(|l| l.chars().count()).max().unwrap_or(0) as i32 * glyph;
        let (x, y) = if lines.len() == 1 { (w / 2 - widest / 2, (h as f32 * 0.07) as i32) } else { ((w as f32 * 0.03) as i32, (h as f32 * 0.08) as i32) };
        let draw_rect: extern "C" fn(i32, i32, i32, i32, u32) = unsafe { std::mem::transmute(r) };
        let draw_text: extern "C" fn(i32, i32, *const c_char, u32) = unsafe { std::mem::transmute(t) };
        draw_rect(x - 14, y - 8, widest + 28, line_h * lines.len() as i32 + 12, 0x0000_00C0);
        for (i, l) in lines.iter().enumerate() {
            let colour = if i == 0 { 0xFFD0_40FF } else if l.starts_with('>') { 0xFFFF_FFFF } else { 0xC0C0_C0FF };
            if let Ok(c) = std::ffi::CString::new(*l) { draw_text(x, y + line_h * i as i32, c.as_ptr(), colour); }
        }
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn menyoo_plugin_shutdown() {}
