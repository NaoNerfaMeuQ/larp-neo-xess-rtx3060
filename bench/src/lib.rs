//! LarpBench: plays recorded camera routes (route-1.txt, route-2.txt, ...) in the game and writes a
//! hardware report, so benchmarks are comparable between PCs. Game build 1.0.2.1 only.
//!
//! Copyright (C) the LarpBench authors. Licensed under GPL-3.0-or-later. The script-thread
//! technique comes from MKTrainerVI by mikakod (GPL-3.0-or-later); see NOTICE.md.

mod hook;
mod menu;
mod overlay;
mod plugin;
mod report;

use std::ffi::c_void;
use std::io::Write;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicUsize, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateThread(a: *mut c_void, s: usize, f: unsafe extern "system" fn(*mut c_void) -> u32, p: *mut c_void, fl: u32, id: *mut u32) -> *mut c_void;
    fn CloseHandle(h: *mut c_void) -> i32;
    fn DisableThreadLibraryCalls(m: *mut c_void) -> i32;
    fn GetModuleFileNameW(m: *mut c_void, buf: *mut u16, n: u32) -> u32;
    fn K32EnumProcessModules(p: *mut c_void, m: *mut *mut c_void, cb: u32, need: *mut u32) -> i32;
    fn GetCurrentProcess() -> *mut c_void;
    fn GetCurrentProcessId() -> u32;
    fn Sleep(ms: u32);
}
#[link(name = "user32")]
unsafe extern "system" {
    fn GetAsyncKeyState(vk: i32) -> i16;
    fn GetForegroundWindow() -> *mut c_void;
    fn GetWindowThreadProcessId(h: *mut c_void, pid: *mut u32) -> u32;
    fn SetWindowsHookExW(id: i32, f: unsafe extern "system" fn(i32, usize, isize) -> isize, m: *mut c_void, tid: u32) -> *mut c_void;
    fn CallNextHookEx(h: *mut c_void, code: i32, w: usize, l: isize) -> isize;
    fn GetMessageW(msg: *mut [u64; 6], h: *mut c_void, a: u32, b: u32) -> i32;
}

/// Menu keys (Up, Down, Left, Right, Enter) pressed while the menu is open: bit i = key i. Swallowed so the game never sees them.
static KEYQ: AtomicU32 = AtomicU32::new(0);
static KEYHELD: AtomicU32 = AtomicU32::new(0);
const MENU_VKS: [u32; 5] = [0x26, 0x28, 0x25, 0x27, 0x0D];

unsafe extern "system" fn ll_keyboard(code: i32, w: usize, l: isize) -> isize {
    if code >= 0 && menu::OPEN.load(Ordering::Relaxed) && game_foreground() {
        let vk = unsafe { *(l as *const u32) };
        if let Some(i) = MENU_VKS.iter().position(|&k| k == vk) {
            let bit = 1u32 << i;
            match w {
                0x100 | 0x104 => { if KEYHELD.fetch_or(bit, Ordering::AcqRel) & bit == 0 { KEYQ.fetch_or(bit, Ordering::AcqRel); } }
                _ => { KEYHELD.fetch_and(!bit, Ordering::AcqRel); }
            }
            return 1;
        }
    }
    unsafe { CallNextHookEx(std::ptr::null_mut(), code, w, l) }
}

unsafe extern "system" fn hook_thread(_p: *mut c_void) -> u32 {
    let h = unsafe { SetWindowsHookExW(13, ll_keyboard, std::ptr::null_mut(), 0) };
    log(&format!("keyboard filter {}", if h.is_null() { "NOT installed" } else { "installed" }));
    let mut msg = [0u64; 6];
    while unsafe { GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) } > 0 {}
    0
}

unsafe extern "C" {
    fn lb_native_overlay_init(image: *mut c_void) -> i32;
}

/// Neo maps the game image under a cache name, so it is identified by its PE size + timestamp.
fn find_game() -> u64 {
    let mut mods = vec![std::ptr::null_mut::<c_void>(); 1024];
    let mut need = 0u32;
    if unsafe { K32EnumProcessModules(GetCurrentProcess(), mods.as_mut_ptr(), (mods.len() * 8) as u32, &mut need) } == 0 { return 0; }
    for m in mods.iter().take((need as usize / 8).min(1024)) {
        let b = *m as u64;
        if let Some((GAME_SIZE_OF_IMAGE, GAME_TIMESTAMP)) = hook::image_id(b) { return b; }
    }
    0
}
const GAME_SIZE_OF_IMAGE: u32 = 0x0b06_d000; // build 1.0.2.1
const GAME_TIMESTAMP: u32 = 0x6af7_83d4;

static DIR: OnceLock<PathBuf> = OnceLock::new();
static REQ: AtomicBool = AtomicBool::new(false);
static ABORT: AtomicBool = AtomicBool::new(false);
static PLAYING: AtomicBool = AtomicBool::new(false);
/// GPU stats strip next to the F9 panel; follows the F9 key.
pub static STATS_ON: AtomicBool = AtomicBool::new(false);
static TICKS: AtomicUsize = AtomicUsize::new(0);

pub fn dir_file(name: &str) -> PathBuf {
    DIR.get().map(|d| d.join(name)).unwrap_or_else(|| PathBuf::from(name))
}

pub fn log(msg: &str) {
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(dir_file("LarpBench.log")) {
        let _ = writeln!(f, "{msg}");
    }
}

// ---- routes ----
struct Seg { name: String, pts: Vec<[f64; 6]> } // t_ms, x, y, z, heading_deg, pitch_deg

fn load_route(path: &std::path::Path) -> Vec<[f64; 6]> {
    let mut v = Vec::new();
    let Ok(txt) = std::fs::read_to_string(path) else { return v };
    for l in txt.lines() {
        if l.starts_with('#') { continue; }
        let f: Vec<f64> = l.split_whitespace().filter_map(|x| x.parse().ok()).collect();
        if f.len() == 6 && f.iter().all(|x| x.is_finite()) {
            // file: yaw in the recorder's math convention (0 = +X); the game's heading is 270 - yaw (90 - yaw was reversed in test)
            v.push([f[0], f[1], f[2], f[3], f[4] - 90.0, f[5].clamp(-89.0, 89.0)]);
        }
    }
    v
}

fn load_all() -> Vec<Seg> {
    let mut segs = Vec::new();
    for n in 1.. {
        let name = format!("route-{n}.txt");
        // routes\route-N.txt first; route-N.txt next to the DLL still works
        let mut p = dir_file(&format!("routes/{name}"));
        if !p.exists() { p = dir_file(&name); }
        if !p.exists() { break; }
        let pts = load_route(&p);
        if pts.len() >= 2 { segs.push(Seg { name, pts }); }
    }
    segs
}

fn lerp_deg(a: f64, b: f64, t: f64) -> f64 {
    let mut d = (b - a) % 360.0;
    if d > 180.0 { d -= 360.0; }
    if d < -180.0 { d += 360.0; }
    a + d * t
}

// ---- playback (runs on the game's script thread) ----
struct Play {
    active: bool, segs: Vec<Seg>, seg: usize, phase: u8, t0: Option<Instant>, last: Option<Instant>,
    cam: u64, held: bool, idx: usize, last_fp: Option<Instant>,
}
static PLAY: Mutex<Play> = Mutex::new(Play { active: false, segs: Vec::new(), seg: 0, phase: 0, t0: None, last: None, cam: 0, held: false, idx: 0, last_fp: None });

fn player() -> Option<[u64; 2]> {
    let p = hook::native(hook::PLAYER_PED_ID, &[])?;
    (p[0] != 0).then_some([p[0], p[1]])
}

fn start(p: &mut Play) {
    let base = load_all();
    // the whole set of routes, played REPEATS times; later runs are labelled in the report
    let runs = menu::REPEATS.load(Ordering::Relaxed).clamp(1, 10) as usize;
    let mut segs = Vec::with_capacity(base.len() * runs);
    for r in 1..=runs {
        for s in &base {
            let name = if runs > 1 { format!("{} run {r}/{runs}", s.name) } else { s.name.clone() };
            segs.push(Seg { name, pts: s.pts.clone() });
        }
    }
    if segs.is_empty() {
        log("no route-N.txt in routes\\ next to the DLL; nothing to play");
        report::beep(0x10);
        return;
    }
    let Some(h) = player() else { log("player not available yet; try again in the world"); report::beep(0x10); return };
    let cam = hook::native(hook::CREATE_CAMERA, &[hook::DEFAULT_SCRIPTED_CAMERA, 0]).map_or(0, |r| r[0] & 0xffff_ffff);
    if cam == 0 || cam == 0xffff_ffff {
        log("could not create the camera; aborting");
        report::beep(0x10);
        return;
    }
    hook::ent(hook::FREEZE_ENTITY_POSITION, h, &[1]);
    hook::ent(hook::SET_ENTITY_COLLISION, h, &[0, 0, 0]);
    hook::ent(hook::SET_ENTITY_INVINCIBLE, h, &[1]); // stays on until the game closes
    let p0 = segs[0].pts[0];
    let at = hook::v3([p0[1] as f32, p0[2] as f32, p0[3] as f32]);
    hook::first_person();
    hook::native(hook::SET_CAM_COORD, &[cam, at[0], at[1], 0]);
    hook::native(hook::SET_CAM_ACTIVE, &[cam, 1]);
    hook::native(hook::RENDER_SCRIPT_CAMS, &[1, 0, 3000, 1, 0, 0]);
    let total: f64 = segs.iter().map(|s| s.pts.last().map_or(0.0, |x| x[0]) / 1000.0).sum::<f64>() + f64::from(menu::WARM.load(Ordering::Relaxed));
    log(&format!("benchmark: {} segments, about {total:.0} s", segs.len()));
    *p = Play { active: true, segs, seg: 0, phase: 0, t0: Some(Instant::now()), last: None, cam, held: true, idx: 0, last_fp: None };
    PLAYING.store(true, Ordering::Release);
}

fn stop(p: &mut Play, ok: bool, why: &str) {
    if let Some(h) = player() {
        hook::ent(hook::FREEZE_ENTITY_POSITION, h, &[0]);
        hook::ent(hook::SET_ENTITY_COLLISION, h, &[1, 0, 0]);
    }
    hook::native(hook::RENDER_SCRIPT_CAMS, &[0, 0, 3000, 1, 0, 0]);
    hook::native(hook::SET_CAM_ACTIVE, &[p.cam, 0]);
    hook::native(hook::DESTROY_CAM, &[p.cam, 0]);
    hook::native(hook::CLEAR_FOCUS, &[]);
    p.active = false;
    p.cam = 0;
    PLAYING.store(false, Ordering::Release);
    overlay::set("");
    report::finish(ok);
    report::beep(if ok { 0x30 } else { 0x10 });
    log(&format!("benchmark ended: {why}"));
}

fn job() {
    let mut p = PLAY.lock().unwrap_or_else(|e| e.into_inner());
    TICKS.fetch_add(1, Ordering::Relaxed);
    hook::play_pending();
    // menu open or benchmark running: the game must ignore the keyboard/pad (arrows, Enter, WASD...)
    if menu::OPEN.load(Ordering::Relaxed) || p.active { for g in 0..3u64 { hook::native(hook::DISABLE_ALL_CONTROL_ACTIONS, &[g]); } }
    if menu::APPLY_TIME.swap(false, Ordering::AcqRel) {
        let h = menu::HOUR.load(Ordering::Relaxed);
        if h >= 0 {
            hook::native(hook::SET_CLOCK_TIME, &[h as u64, 0, 0, 0]);
            hook::native(hook::PAUSE_CLOCK, &[1, 0]);
        } else {
            hook::native(hook::PAUSE_CLOCK, &[0, 0]);
        }
    }
    if menu::APPLY_WEATHER.swap(false, Ordering::AcqRel) {
        if let Some(w) = menu::weather_hash() {
            hook::native(hook::SET_WEATHER_TYPE, &[u64::from(w), 1, 1, 1, hook::fl(0.0), 0, 0]);
            hook::native(hook::WEATHER_FROZEN, &[1]);
        } else {
            hook::native(hook::WEATHER_FROZEN, &[0]);
        }
    }
    if !p.active {
        if REQ.swap(false, Ordering::AcqRel) { start(&mut p); }
        return;
    }
    if ABORT.swap(false, Ordering::AcqRel) { stop(&mut p, false, "interrupted by the key"); return; }
    if p.last.is_some_and(|t| t.elapsed() < Duration::from_millis(8)) { return; }
    p.last = Some(Instant::now());
    let Some(h) = player() else { return };
    let el = p.t0.map_or(0.0, |t| t.elapsed().as_secs_f64());
    let n = p.segs.len();
    let seg = p.seg;
    // warm-up only before the first scene; later scenes start right away
    let warm = if seg == 0 { f64::from(menu::WARM.load(Ordering::Relaxed)) } else { 0.0 };
    let pose: [f64; 5];
    if el < warm {
        let q = p.segs[seg].pts[0];
        pose = [q[1], q[2], q[3], q[4], q[5]];
        if p.phase == 0 { p.phase = 1; log(&format!("segment {}/{n} ({}): warm-up {warm:.0} s", seg + 1, p.segs[seg].name)); }
        report::countdown(warm - el, seg, n);
        let left = (warm - el).ceil().max(1.0) as i32;
        overlay::set("");
    } else {
        if p.phase < 2 {
            p.phase = 2;
            p.idx = 0;
            report::seg_start(seg, n);
            log(&format!("segment {}/{n} START", seg + 1));
        }
        let speed = f64::from(menu::SPEED.load(Ordering::Relaxed)) / 100.0;
        let t = (el - warm) * 1000.0 * speed;
        let left_s = ((p.segs[seg].pts[p.segs[seg].pts.len() - 1][0] - t) / 1000.0 / speed).ceil().max(0.0) as i32;
        let _ = left_s; overlay::set("");
        let last = p.segs[seg].pts.len() - 1;
        if t >= p.segs[seg].pts[last][0] {
            log(&format!("segment {}/{n} END", seg + 1));
            report::seg_end(&p.segs[seg].name.clone());
            if seg + 1 < n {
                p.seg += 1;
                p.phase = 0;
                p.t0 = Some(Instant::now());
            } else {
                stop(&mut p, true, "complete");
            }
            return;
        }
        let mut i = p.idx;
        while i + 1 < last && p.segs[seg].pts[i + 1][0] <= t { i += 1; }
        p.idx = i;
        let (a, b) = (p.segs[seg].pts[i], p.segs[seg].pts[i + 1]);
        let f = ((t - a[0]) / (b[0] - a[0]).max(1e-6)).clamp(0.0, 1.0);
        pose = [a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f, lerp_deg(a[4], b[4], f), a[5] + (b[5] - a[5]) * f];
    }
    let cam = p.cam;
    let at = hook::v3([pose[0] as f32, pose[1] as f32, pose[2] as f32]);
    let rot = hook::v3([(pose[4] as f32).to_radians(), 0.0, (pose[3] as f32).to_radians()]); // this game's camera rotation is in radians (diag showed pi-valued angles)
    hook::native(hook::SET_CAM_COORD, &[cam, at[0], at[1], 0]);
    hook::native(hook::SET_CAM_ROT, &[cam, rot[0], rot[1], 2, 0]);
    hook::native(hook::SET_FOCUS_POS_AND_VEL, &[at[0], at[1], 0, 0]);
    let low = hook::v3([pose[0] as f32, pose[1] as f32, pose[2] as f32 - 2.0]);
    hook::ent(hook::SET_ENTITY_COORDS_NO_OFFSET, h, &[low[0], low[1], 0, 1, 1, hook::fl(-1.0)]);
    if p.last_fp.is_none_or(|t| t.elapsed() > Duration::from_secs(2)) {
        p.last_fp = Some(Instant::now());
        let f3 = |r: Option<[u64; 4]>| r.map_or("none".to_string(), |r| format!("{:016x} {:016x} {:016x} | {:.2} {:.2} {:.2}", r[0], r[1], r[2], f32::from_bits(r[0] as u32), f32::from_bits((r[0] >> 32) as u32), f32::from_bits(r[1] as u32)));
        let rend = hook::native(0x3AC9_2C60_BBEA_0759, &[cam]).map(|r| r[0] & 0xff);
        log(&format!("diag: cmd pos=({:.1},{:.1},{:.1}) rot=(pitch {:.1}, yaw {:.1}); IS_CAM_RENDERING={rend:?}; final coord: {}; final rot: {}",
            pose[0], pose[1], pose[2], pose[4], pose[3],
            f3(hook::native(0x13D4_BE90_ACAD_1FDA, &[])), f3(hook::native(0x7A22_D935_9FD9_7A42, &[2]))));
    }
}

// ---- setup ----
fn read_ini() {
    let p = dir_file("LarpBench.ini");
    match std::fs::read_to_string(&p) {
        Ok(t) => menu::load_ini(&t),
        Err(_) => { let _ = std::fs::write(&p, menu::ini_text()); }
    }
}

fn save_ini() { let _ = std::fs::write(dir_file("LarpBench.ini"), menu::ini_text()); }

fn game_foreground() -> bool {
    let h = unsafe { GetForegroundWindow() };
    if h.is_null() { return false; }
    let mut pid = 0u32;
    unsafe { GetWindowThreadProcessId(h, &mut pid) };
    if pid == unsafe { GetCurrentProcessId() } {
        true
    } else {
        false
    }
}

fn key_loop() {
    // F4, Up, Down, Left, Right, Enter
    const VKS: [i32; 7] = [0x73, 0x26, 0x28, 0x25, 0x27, 0x0D, 0x78]; // + F9
    let mut prev = [false; 7];
    loop {
        unsafe { Sleep(30) };
        if !game_foreground() { prev = [false; 7]; continue; }
        let now: [bool; 7] = std::array::from_fn(|i| unsafe { GetAsyncKeyState(VKS[i]) } < 0);
        let edge = |i: usize| now[i] && !prev[i];
        let playing = PLAYING.load(Ordering::Acquire);
        if edge(6) { STATS_ON.fetch_xor(true, Ordering::AcqRel); }
        let mut act = menu::Action::None;
        if edge(0) {
            if playing { ABORT.store(true, Ordering::Release); } else { menu::toggle(); hook::SND.store(if menu::OPEN.load(Ordering::Relaxed) { 2 } else { 3 }, Ordering::Release); }
            log(&format!("F4 pressed: playing={playing} menu_open={}", menu::OPEN.load(Ordering::Relaxed)));
        } else if !playing && menu::OPEN.load(Ordering::Relaxed) {
            let q = KEYQ.swap(0, Ordering::AcqRel);
            let k = |i: u32| q & (1 << i) != 0;
            if k(0) { menu::up(-1); hook::SND.store(4, Ordering::Release); }
            if k(1) { menu::up(1); hook::SND.store(4, Ordering::Release); }
            if k(2) { act = menu::adjust(-1); hook::SND.store(1, Ordering::Release); }
            if k(3) { act = menu::adjust(1); hook::SND.store(1, Ordering::Release); }
            if k(4) {
                let sel = menu::sel();
                act = menu::enter();
                hook::SND.store(match sel { 0 => 2, 6 => 3, _ => 1 }, Ordering::Release);
            }
        } else {
            KEYQ.store(0, Ordering::Release);
        }
        prev = now;
        match act {
            menu::Action::Start => { save_ini(); REQ.store(true, Ordering::Release); }
            menu::Action::Changed => save_ini(),
            menu::Action::None => {}
        }
        if !playing && !REQ.load(Ordering::Acquire) {
            overlay::set(&if menu::OPEN.load(Ordering::Relaxed) { menu::text() } else { String::new() });
        } else {
            overlay::set("");
        }
    }
}

unsafe extern "system" fn worker(m: *mut c_void) -> u32 {
    let _ = std::panic::catch_unwind(|| {
        let mut buf = vec![0u16; 4096];
        let n = unsafe { GetModuleFileNameW(m, buf.as_mut_ptr(), buf.len() as u32) } as usize;
        let dll = PathBuf::from(String::from_utf16_lossy(&buf[..n]));
        let _ = DIR.set(dll.parent().map(PathBuf::from).unwrap_or_default());
        let _ = std::fs::remove_file(dir_file("LarpBench.log"));
        read_ini();
        log("LarpBench 0.1.0 loaded");
        let mut base = 0u64;
        for _ in 0..6000 {
            base = find_game();
            if base != 0 { break; }
            unsafe { Sleep(20) };
        }
        if base == 0 { return log("game image (build 1.0.2.1) not found; disabled"); }
        match hook::image_id(base) {
            Some((GAME_SIZE_OF_IMAGE, GAME_TIMESTAMP)) => {}
            other => return log(&format!("unsupported game build {other:x?} (needs 1.0.2.1); disabled")),
        }
        if let Err(e) = hook::install(base, job) { return log(&format!("hook not installed: {e}; disabled")); }
        let native_hud = unsafe { lb_native_overlay_init(base as *mut c_void) };
        if native_hud != 0 {
            log("native HUD renderer enabled (no Menyoo/OptiScaler dependency)");
        } else {
            log("native HUD renderer unavailable; menu text will not be visible");
        }
        std::thread::spawn(|| { let _ = std::panic::catch_unwind(report::run_sampler); });
        std::thread::spawn(|| { let _ = std::panic::catch_unwind(|| unsafe { hook_thread(std::ptr::null_mut()); }); });
        log("ready: press F4 in the world to open the menu");
        key_loop();
    });
    0
}

#[unsafe(no_mangle)]
pub unsafe extern "system" fn DllMain(m: *mut c_void, reason: u32, _r: *mut c_void) -> i32 {
    if reason == 1 {
        unsafe { DisableThreadLibraryCalls(m) };
        let t = unsafe { CreateThread(std::ptr::null_mut(), 0, worker, m, 0, std::ptr::null_mut()) };
        if !t.is_null() { unsafe { CloseHandle(t) }; }
    }
    1
}
