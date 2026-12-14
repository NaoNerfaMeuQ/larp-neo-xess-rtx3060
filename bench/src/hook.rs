//! Script-thread hook and native calls.
//!
//! The technique (scan the game's script command handlers, hook the entry of PLAYER_PED_ID,
//! call natives from the elected script thread) is taken from MKTrainerVI by mikakod
//! (https://github.com/mikakod/MKTrainerVI-Public, GPL-3.0-or-later), rewritten here in a
//! reduced form. Written for game build 1.0.2.1; every byte is verified before patching.

use std::collections::HashMap;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

#[link(name = "kernel32")]
unsafe extern "system" {
    fn ReadProcessMemory(h: *mut c_void, a: *const c_void, b: *mut c_void, n: usize, got: *mut usize) -> i32;
    fn GetCurrentProcess() -> *mut c_void;
    fn VirtualAlloc(a: *const c_void, n: usize, t: u32, p: u32) -> *mut c_void;
    fn VirtualProtect(a: *const c_void, n: usize, p: u32, old: *mut u32) -> i32;
    fn FlushInstructionCache(h: *mut c_void, a: *const c_void, n: usize) -> i32;
}

pub const PLAYER_PED_ID: u64 = 0x6471_F11F_F69D_8A77;
pub const GET_ID_OF_THIS_THREAD: u64 = 0x9410_969F_AAAD_A3CB;
pub const SET_ENTITY_COORDS_NO_OFFSET: u64 = 0x53E2_5C7A_DC65_CCAE;
pub const FREEZE_ENTITY_POSITION: u64 = 0x294E_68AB_8261_0485;
pub const SET_ENTITY_COLLISION: u64 = 0xF6BA_C473_0990_7DF6;
pub const SET_ENTITY_INVINCIBLE: u64 = 0x3BD9_0347_5A3C_78C9;
pub const CREATE_CAMERA: u64 = 0x15B9_93B9_A832_0786;
pub const DEFAULT_SCRIPTED_CAMERA: u64 = 0x0192_86A9;
pub const SET_CAM_ACTIVE: u64 = 0x9EC7_FF37_78D6_A435;
pub const RENDER_SCRIPT_CAMS: u64 = 0x1B6B_D1B0_CCD7_EE98;
pub const SET_CAM_COORD: u64 = 0x611B_6219_0611_82BE;
pub const SET_CAM_ROT: u64 = 0xF528_78E6_9C20_597E;
pub const DESTROY_CAM: u64 = 0x2802_AEBA_B198_1F49;
pub const SET_FOCUS_POS_AND_VEL: u64 = 0x99BA_BF1D_DA09_1077;
pub const CLEAR_FOCUS: u64 = 0x1B6C_1041_7933_5083;
pub const SET_SCRIPT_GFX_DRAW_ORDER: u64 = 0xE374_C7EB_3033_87C6;
pub const DRAW_RECT_RT: u64 = 0xC55C_0C33_D58C_EC75;
pub const DISABLE_ALL_CONTROL_ACTIONS: u64 = 0xEF83_5089_D654_67A5;
pub const SET_CLOCK_TIME: u64 = 0x04D2_1127_C5AD_3A60;
pub const PAUSE_CLOCK: u64 = 0x6D40_C881_B2E5_A6F3;
pub const SET_WEATHER_TYPE: u64 = 0x01F6_A4A5_A6E8_B0E5;
pub const WEATHER_FROZEN: u64 = 0x247E_EB50_28B5_3208;

const NEEDED: [u64; 14] = [
    PLAYER_PED_ID, GET_ID_OF_THIS_THREAD, SET_ENTITY_COORDS_NO_OFFSET, FREEZE_ENTITY_POSITION,
    SET_ENTITY_COLLISION, SET_ENTITY_INVINCIBLE, CREATE_CAMERA, SET_CAM_ACTIVE, RENDER_SCRIPT_CAMS,
    SET_CAM_COORD, SET_CAM_ROT, DESTROY_CAM, SET_FOCUS_POS_AND_VEL, CLEAR_FOCUS,
];

const EXPECT: u64 = u64::from_le_bytes([0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x30, 0x83]);
const PROLOGUE: [u8; 7] = [0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x30];

static HANDLERS: OnceLock<HashMap<u64, u64>> = OnceLock::new();
static JOB: AtomicUsize = AtomicUsize::new(0);
static OPEN: AtomicBool = AtomicBool::new(false);
static BUSY: AtomicBool = AtomicBool::new(false);
static ELECTED: AtomicU64 = AtomicU64::new(u64::MAX);
static ELECTED_SEEN: Mutex<Option<Instant>> = Mutex::new(None);

fn rd(at: u64, len: usize) -> Option<Vec<u8>> {
    let mut b = vec![0u8; len];
    let mut got = 0usize;
    let ok = unsafe { ReadProcessMemory(GetCurrentProcess(), at as *const c_void, b.as_mut_ptr().cast(), len, &mut got) };
    (ok != 0 && got == len).then_some(b)
}
fn rd32(at: u64) -> Option<u32> { rd(at, 4).map(|b| u32::from_le_bytes(b[..4].try_into().unwrap())) }
fn rd16(at: u64) -> Option<u16> { rd(at, 2).map(|b| u16::from_le_bytes(b[..2].try_into().unwrap())) }

/// (SizeOfImage, TimeDateStamp) of the PE image at `base`.
pub fn image_id(base: u64) -> Option<(u32, u32)> {
    let pe = u64::from(rd32(base + 0x3c)?);
    if rd(base + pe, 4)? != b"PE\0\0" { return None; }
    Some((rd32(base + pe + 24 + 56)?, rd32(base + pe + 8)?))
}

fn text_range(base: u64) -> Option<(u64, u64)> {
    let pe = u64::from(rd32(base + 0x3c)?);
    let nsec = rd16(base + pe + 6)?;
    let optsz = u64::from(rd16(base + pe + 20)?);
    for i in 0..u64::from(nsec) {
        let o = base + pe + 24 + optsz + i * 40;
        if &rd(o, 8)?[..5] == b".text" {
            let (vsize, rva) = (rd32(o + 8)?, rd32(o + 12)?);
            return Some((base + u64::from(rva), base + u64::from(rva) + u64::from(vsize)));
        }
    }
    None
}

fn scan(base: u64) -> HashMap<u64, u64> {
    let mut ids: HashMap<u64, u64> = HashMap::new();
    let mut dup = std::collections::HashSet::new();
    let Some((t0, t1)) = text_range(base) else { return ids };
    let Some(pe) = rd32(base + 0x3c).map(u64::from) else { return ids };
    if rd32(base + pe + 24 + 108).is_none_or(|n| n <= 3) { return ids; }
    let (Some(pd), Some(size)) = (rd32(base + pe + 24 + 112 + 24), rd32(base + pe + 24 + 112 + 28)) else { return ids };
    if pd == 0 || size == 0 || size > 64 * 1024 * 1024 { return ids; }
    let Some(table) = rd(base + u64::from(pd), size as usize) else { return ids };
    for e in table.chunks_exact(12) {
        let (b, end) = (base + u64::from(u32::from_le_bytes(e[0..4].try_into().unwrap())), base + u64::from(u32::from_le_bytes(e[4..8].try_into().unwrap())));
        if b < t0 || end > t1 || end - b < 0x10 { continue; }
        let Some(f) = rd(b, (end - b).min(0x50) as usize) else { continue };
        let Some(q) = f.windows(4).position(|w| w == [0x83, 0x79, 0x10, 0x00]) else { continue };
        let mut tgt = None;
        for k in q + 4..(q + 16).min(f.len().saturating_sub(6)) {
            if f[k] == 0x78 {
                tgt = Some((b + k as u64 + 2).wrapping_add(f[k + 1] as i8 as i64 as u64));
                break;
            }
            if f[k] == 0x0f && f[k + 1] == 0x88 {
                tgt = Some((b + k as u64 + 6).wrapping_add(i32::from_le_bytes(f[k + 2..k + 6].try_into().unwrap()) as i64 as u64));
                break;
            }
        }
        let Some(t) = tgt.filter(|&t| t >= t0 && t + 24 <= t1) else { continue };
        let Some(c) = rd(t, 24) else { continue };
        if let Some(k) = (0..14).find(|&k| (c[k] == 0x48 || c[k] == 0x49) && (0xb8..=0xbf).contains(&c[k + 1])) {
            let id = u64::from_le_bytes(c[k + 2..k + 10].try_into().unwrap());
            if ids.insert(id, b).is_some() { dup.insert(id); }
        }
    }
    for d in dup { ids.remove(&d); }
    ids
}

#[repr(C)]
struct Ctx { args: *mut u64, ret: *mut u64, argc: i32, retc: i32 }

/// Calls a game script command. Only valid on the script thread (inside the job).
pub fn native(id: u64, args: &[u64]) -> Option<[u64; 4]> {
    if args.len() > 32 { return None; }
    let &h = HANDLERS.get()?.get(&id)?;
    let mut a = [0u64; 32];
    a[..args.len()].copy_from_slice(args);
    let mut ret = [0u64; 16];
    let mut ctx = Ctx { args: a.as_mut_ptr(), ret: ret.as_mut_ptr(), argc: args.len() as i32, retc: 4 };
    let f: unsafe extern "system" fn(*mut Ctx) = unsafe { std::mem::transmute(h) };
    unsafe { f(&mut ctx) };
    Some([ret[0], ret[1], ret[2], ret[3]])
}

pub fn v3(p: [f32; 3]) -> [u64; 2] {
    [u64::from(p[0].to_bits()) | (u64::from(p[1].to_bits()) << 32), u64::from(p[2].to_bits())]
}
pub fn fl(x: f32) -> u64 { u64::from(x.to_bits()) }
pub fn ent(id: u64, h: [u64; 2], rest: &[u64]) { native(id, &[&h[..], rest].concat()); }

fn elected() -> bool {
    let Some(id) = native(GET_ID_OF_THIS_THREAD, &[]).map(|r| r[0] as u32 as u64) else { return false };
    let Ok(mut seen) = ELECTED_SEEN.try_lock() else { return false };
    let now = Instant::now();
    let cur = ELECTED.load(Ordering::SeqCst);
    if cur == id || cur == u64::MAX || seen.is_none_or(|t| now - t > Duration::from_secs(1)) {
        if cur != id { crate::log(&format!("running in game script thread {id}")); }
        ELECTED.store(id, Ordering::SeqCst);
        *seen = Some(now);
        return true;
    }
    false
}

extern "system" fn on_tick() {
    if OPEN.load(Ordering::SeqCst) && BUSY.compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst).is_ok() {
        let _ = std::panic::catch_unwind(|| {
            if elected() {
                let j = JOB.load(Ordering::SeqCst);
                if j != 0 {
                    let f: fn() = unsafe { std::mem::transmute(j) };
                    f();
                }
            }
        });
        BUSY.store(false, Ordering::SeqCst);
    }
}

fn trampoline(back: u64) -> Vec<u8> {
    let mut c = vec![0x50, 0x51, 0x52, 0x41, 0x50, 0x41, 0x51, 0x41, 0x52, 0x41, 0x53];
    c.extend([0x48, 0x83, 0xec, 0x60]);
    for n in 0..6u8 { c.extend([0xf3, 0x0f, 0x7f, 0x44 | (n << 3), 0x24, n * 0x10]); }
    c.extend([0x48, 0x83, 0xec, 0x20]);
    c.extend([0x48, 0xb8]);
    c.extend((on_tick as extern "system" fn() as usize as u64).to_le_bytes());
    c.extend([0xff, 0xd0]);
    c.extend([0x48, 0x83, 0xc4, 0x20]);
    for n in 0..6u8 { c.extend([0xf3, 0x0f, 0x6f, 0x44 | (n << 3), 0x24, n * 0x10]); }
    c.extend([0x48, 0x83, 0xc4, 0x60]);
    c.extend([0x41, 0x5b, 0x41, 0x5a, 0x41, 0x59, 0x41, 0x58, 0x5a, 0x59, 0x58]);
    c.extend(PROLOGUE);
    c.extend([0xff, 0x25, 0, 0, 0, 0]);
    c.extend(back.to_le_bytes());
    c
}

fn alloc_near(target: u64) -> Option<u64> {
    let start = target & !0xffff;
    let try_at = |at: u64| -> Option<u64> {
        if !(0x1_0000..0x7fff_ffff_0000).contains(&at) { return None; }
        if i32::try_from(at as i64 - (target as i64 + 5)).is_err() { return None; }
        let p = unsafe { VirtualAlloc(at as *const c_void, 0x1000, 0x3000, 0x40) };
        (!p.is_null() && i32::try_from(p as i64 - (target as i64 + 5)).is_ok()).then_some(p as u64)
    };
    for k in 1..30_000u64 {
        let off = k * 0x1_0000;
        if let Some(at) = start.checked_sub(off) && let Some(p) = try_at(at) { return Some(p); }
        if let Some(at) = start.checked_add(off) && let Some(p) = try_at(at) { return Some(p); }
    }
    None
}

/// Installs the hook; `job` then runs on the game's script thread, many times a second.
static BASE: AtomicU64 = AtomicU64::new(0);
const CAM_SETTINGS: u64 = 0x0507_3C20; // returns the camera settings object (build 1.0.2.1; same as MKTrainerVI)
const CAM_REQUEST_VIEW: u64 = 0x041F_8D60; // (settings, state): 2 = first person

/// Asks the game for the first-person view. Must run on the script thread.
pub fn first_person() {
    let b = BASE.load(Ordering::Relaxed);
    if b == 0 { return; }
    let get: unsafe extern "system" fn() -> u64 = unsafe { std::mem::transmute((b + CAM_SETTINGS) as usize) };
    let c = unsafe { get() };
    if c < 0x10000 || rd(c, 8).is_none() { return; }
    let req: unsafe extern "system" fn(u64, u32) = unsafe { std::mem::transmute((b + CAM_REQUEST_VIEW) as usize) };
    unsafe { req(c, 2) };
}

/// UI sound requests (1 = accept, 2 = open, 3 = close); played on the script thread by `play_pending`.
pub static SND: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
const PLAY_FRONTEND_SOUND: u64 = 0x043D_D870; // (hash, soundset name, flag), the call the game itself makes for the phone sounds
static SOUNDSET: &[u8] = b"Phone_SoundSet_Default\0";

pub fn play_pending() {
    let code = SND.swap(0, Ordering::AcqRel);
    if code == 0 { return; }
    let b = BASE.load(Ordering::Relaxed);
    if b == 0 { return; }
    let hash: u32 = match code { 1 => 0x7C57_02C1, 2 => 0x99BF_E529, 4 => 0x8869_C087, _ => 0x500E_1985 };
    let addr = b + PLAY_FRONTEND_SOUND;
    if rd(addr, 1).map(|v| v[0]) != Some(0x56) { return; } // not the expected prologue: another build, stay silent
    let f: unsafe extern "system" fn(u32, *const u8, u8) = unsafe { std::mem::transmute(addr as usize) };
    unsafe { f(hash, SOUNDSET.as_ptr(), 1) };
}

pub fn install(base: u64, job: fn()) -> Result<(), String> {
    BASE.store(base, Ordering::Relaxed);
    let h = HANDLERS.get_or_init(|| scan(base));
    for need in NEEDED {
        if !h.contains_key(&need) {
            return Err(format!("script command {need:#x} not found ({} commands bound)", h.len()));
        }
    }
    let site = h[&PLAYER_PED_ID];
    if rd(site, 8).map(|b| u64::from_le_bytes(b.try_into().unwrap())) != Some(EXPECT) {
        return Err(format!("unexpected bytes at {site:#x}; not hooking"));
    }
    let t = alloc_near(site).ok_or("no memory near the hook site")?;
    let c = trampoline(site + 7);
    let rel = (t as i64 - (site as i64 + 5)) as i32;
    JOB.store(job as usize, Ordering::SeqCst);
    unsafe {
        std::ptr::copy_nonoverlapping(c.as_ptr(), t as *mut u8, c.len());
        FlushInstructionCache(GetCurrentProcess(), t as *const c_void, c.len());
    }
    let mut b = EXPECT.to_le_bytes();
    b[0] = 0xe9;
    b[1..5].copy_from_slice(&rel.to_le_bytes());
    b[5] = 0x90;
    b[6] = 0x90;
    let mut old = 0u32;
    unsafe {
        if VirtualProtect(site as *const c_void, 8, 0x40, &mut old) == 0 { return Err("VirtualProtect failed".into()); }
        (site as *mut u64).write_unaligned(u64::from_le_bytes(b));
        let mut tmp = 0u32;
        VirtualProtect(site as *const c_void, 8, old, &mut tmp);
        FlushInstructionCache(GetCurrentProcess(), site as *const c_void, 8);
    }
    OPEN.store(true, Ordering::SeqCst);
    crate::log(&format!("{} script commands bound, hook installed at {site:#x}", h.len()));
    Ok(())
}
