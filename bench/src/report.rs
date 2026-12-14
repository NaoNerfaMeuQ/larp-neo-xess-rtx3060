//! On-screen countdown (beeps), VRAM (DXGI) and GPU (NVML) sampling, report files.

use std::ffi::c_void;
use std::fmt::Write as _;
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU32, Ordering};
use std::time::Instant;

#[link(name = "kernel32")]
unsafe extern "system" {
    fn LoadLibraryW(name: *const u16) -> *mut c_void;
    fn GetProcAddress(m: *mut c_void, name: *const u8) -> *const c_void;
    fn GetLocalTime(st: *mut [u16; 8]);
    fn Sleep(ms: u32);
}
#[link(name = "user32")]
unsafe extern "system" {
    fn MessageBeep(t: u32) -> i32;
}

static MODE: AtomicI32 = AtomicI32::new(0); // 0 idle, 1 countdown, 2 running, 3 done, 4 aborted
static COUNT: AtomicI32 = AtomicI32::new(0);
static SEG: AtomicU32 = AtomicU32::new(0);
static NSEG: AtomicU32 = AtomicU32::new(0);
static COLLECT: AtomicBool = AtomicBool::new(false);

#[derive(Default, Clone, Copy)]
struct Sample { t: f64, vram: f64, budget: f64, temp: u32, clock: u32, power: f64, util: u32 }

#[derive(Default)]
struct State { samples: Vec<Sample>, t0: Option<Instant>, begin: String, stamp: String, report: String, csv: String, vmax: f64 }
static ST: Mutex<Option<State>> = Mutex::new(None);

fn with<R>(f: impl FnOnce(&mut State) -> R) -> R {
    let mut g = ST.lock().unwrap_or_else(|e| e.into_inner());
    f(g.get_or_insert_with(State::default))
}

fn clock() -> (String, String) {
    let mut st = [0u16; 8];
    unsafe { GetLocalTime(&mut st) };
    (format!("{:04}{:02}{:02}-{:02}{:02}{:02}", st[0], st[1], st[3], st[4], st[5], st[6]), format!("{:02}:{:02}:{:02}", st[4], st[5], st[6]))
}

pub fn countdown(remaining: f64, seg: usize, n: usize) {
    SEG.store(seg as u32, Ordering::Relaxed);
    NSEG.store(n as u32, Ordering::Relaxed);
    if remaining <= 5.0 {
        COUNT.store(remaining.ceil().max(1.0) as i32, Ordering::Relaxed);
        MODE.store(1, Ordering::Relaxed);
    } else {
        MODE.store(0, Ordering::Relaxed);
    }
}

pub fn seg_start(seg: usize, n: usize) {
    SEG.store(seg as u32, Ordering::Relaxed);
    NSEG.store(n as u32, Ordering::Relaxed);
    with(|s| {
        if seg == 0 { *s = State::default(); s.stamp = clock().0; }
        s.samples.clear();
        s.t0 = Some(Instant::now());
        s.begin = clock().1;
    });
    MODE.store(2, Ordering::Relaxed);
    COLLECT.store(true, Ordering::Release);
}

pub fn seg_end(route: &str) {
    COLLECT.store(false, Ordering::Release);
    let (seg, n) = (SEG.load(Ordering::Relaxed) as usize, NSEG.load(Ordering::Relaxed));
    with(|s| {
        let end = clock().1;
        let sm = s.samples.clone();
        let avg = |g: &dyn Fn(&Sample) -> f64| if sm.is_empty() { 0.0 } else { sm.iter().map(g).sum::<f64>() / sm.len() as f64 };
        let max = |g: &dyn Fn(&Sample) -> f64| sm.iter().map(g).fold(0.0, f64::max);
        let min = |g: &dyn Fn(&Sample) -> f64| sm.iter().map(g).fold(f64::MAX, f64::min);
        let _ = writeln!(s.report, "=== Segment {}/{} ({route}) ===  {} -> {} (local time; use it to slice the Neo log)", seg + 1, n, s.begin, end);
        if sm.is_empty() {
            let _ = writeln!(s.report, "no hardware samples (segment shorter than 1 s?)");
        } else {
            let _ = writeln!(s.report, "game VRAM (MB): avg {:.0} | max {:.0} | budget {:.0}", avg(&|x| x.vram), max(&|x| x.vram), max(&|x| x.budget));
            let _ = writeln!(s.report, "GPU: temp max {:.0} C | clock avg {:.0} MHz (min {:.0}) | power avg {:.0} W | load avg {:.0} %", max(&|x| f64::from(x.temp)), avg(&|x| f64::from(x.clock)), min(&|x| f64::from(x.clock)), avg(&|x| x.power), avg(&|x| f64::from(x.util)));
        }
        let _ = writeln!(s.report);
        s.vmax = s.vmax.max(max(&|x| x.vram));
        for x in &sm {
            let _ = writeln!(s.csv, "{},{:.1},{:.0},{:.0},{},{},{:.1},{}", seg + 1, x.t, x.vram, x.budget, x.temp, x.clock, x.power, x.util);
        }
        save(s, false);
    });
}

pub fn finish(ok: bool) {
    MODE.store(if ok { 3 } else { 4 }, Ordering::Relaxed);
    COLLECT.store(false, Ordering::Release);
    with(|s| save(s, ok));
}

fn save(s: &mut State, done: bool) {
    let dir = crate::dir_file("bench");
    let _ = std::fs::create_dir_all(&dir);
    let mut out = format!("LarpBench {} ({})\nFPS is not measured here: take it from the Neo log (logs\\play.log) inside each segment's time window.\nSettings: route speed {}%, repeats {}, time of day {}, weather {}.\n\n", s.stamp, if done { "complete" } else { "partial" },
        crate::menu::SPEED.load(Ordering::Relaxed), crate::menu::REPEATS.load(Ordering::Relaxed), crate::menu::HOUR.load(Ordering::Relaxed), crate::menu::WEATHER.load(Ordering::Relaxed));
    out.push_str(&s.report);
    if done { let _ = writeln!(out, "Highest game VRAM in the run: {:.0} MB", s.vmax); }
    let _ = std::fs::write(dir.join(format!("bench-{}.txt", s.stamp)), out);
    let _ = std::fs::write(dir.join(format!("bench-{}.csv", s.stamp)), format!("segment,t_s,vram_mb,budget_mb,temp_c,clock_mhz,power_w,load_pct\n{}", s.csv));
}

// Windows system beeps replaced by the game's own UI sounds (played on the script thread).
pub fn beep(kind: u32) {
    use std::sync::atomic::Ordering::Release;
    crate::hook::SND.store(match kind { 0x30 => 2, 0x10 => 3, _ => 1 }, Release);
}

// ---- sampler thread ----
struct Hw { dxg: Option<(usize, usize)>, nvml: Option<(usize, [usize; 4])> }

unsafe fn vt(obj: usize, idx: usize) -> usize { unsafe { *(*(obj as *const *const usize)).add(idx) } }

fn init_dxgi() -> Option<(usize, usize)> {
    unsafe {
        let name: Vec<u16> = "dxgi.dll\0".encode_utf16().collect();
        let m = LoadLibraryW(name.as_ptr());
        if m.is_null() { return None; }
        let f = GetProcAddress(m, b"CreateDXGIFactory1\0".as_ptr());
        if f.is_null() { return None; }
        let create: unsafe extern "system" fn(*const [u8; 16], *mut usize) -> i32 = std::mem::transmute(f);
        let iid_f: [u8; 16] = [0x78, 0xae, 0x0a, 0x77, 0x6f, 0xf2, 0xba, 0x4d, 0xa8, 0x29, 0x25, 0x3c, 0x83, 0xd1, 0xb3, 0x87]; // IDXGIFactory1
        let mut fac = 0usize;
        if create(&iid_f, &mut fac) < 0 || fac == 0 { return None; }
        let enum1: unsafe extern "system" fn(usize, u32, *mut usize) -> i32 = std::mem::transmute(vt(fac, 12));
        let iid3: [u8; 16] = [0xa4, 0x67, 0x59, 0x64, 0x92, 0x13, 0x10, 0x43, 0xa7, 0x98, 0x80, 0x53, 0xce, 0x3e, 0x93, 0xfd]; // IDXGIAdapter3
        let mut i = 0;
        loop {
            let mut ad = 0usize;
            if enum1(fac, i, &mut ad) < 0 || ad == 0 { return None; }
            i += 1;
            let get_desc1: unsafe extern "system" fn(usize, *mut [u8; 400]) -> i32 = std::mem::transmute(vt(ad, 10));
            let mut d = [0u8; 400];
            if get_desc1(ad, &mut d) < 0 { continue; }
            if u32::from_le_bytes([d[256], d[257], d[258], d[259]]) != 0x10DE { continue; } // NVIDIA
            let qi: unsafe extern "system" fn(usize, *const [u8; 16], *mut usize) -> i32 = std::mem::transmute(vt(ad, 0));
            let mut a3 = 0usize;
            if qi(ad, &iid3, &mut a3) < 0 || a3 == 0 { return None; }
            return Some((a3, vt(a3, 14))); // QueryVideoMemoryInfo
        }
    }
}

fn init_nvml() -> Option<(usize, [usize; 4])> {
    unsafe {
        let name: Vec<u16> = "nvml.dll\0".encode_utf16().collect();
        let m = LoadLibraryW(name.as_ptr());
        if m.is_null() { return None; }
        let g = |n: &[u8]| { let p = GetProcAddress(m, n.as_ptr()); (!p.is_null()).then_some(p as usize) };
        let init: unsafe extern "system" fn() -> i32 = std::mem::transmute(g(b"nvmlInit_v2\0")?);
        let geth: unsafe extern "system" fn(u32, *mut usize) -> i32 = std::mem::transmute(g(b"nvmlDeviceGetHandleByIndex_v2\0")?);
        if init() != 0 { return None; }
        let mut dev = 0usize;
        if geth(0, &mut dev) != 0 { return None; }
        Some((dev, [g(b"nvmlDeviceGetTemperature\0")?, g(b"nvmlDeviceGetClockInfo\0")?, g(b"nvmlDeviceGetPowerUsage\0")?, g(b"nvmlDeviceGetUtilizationRates\0")?]))
    }
}

fn sample(hw: &Hw, t: f64) -> Sample {
    let mut s = Sample { t, ..Default::default() };
    unsafe {
        if let Some((a3, f)) = hw.dxg {
            let q: unsafe extern "system" fn(usize, u32, u32, *mut [u64; 4]) -> i32 = std::mem::transmute(f);
            let mut info = [0u64; 4];
            if q(a3, 0, 0, &mut info) >= 0 { s.vram = info[1] as f64 / 1048576.0; s.budget = info[0] as f64 / 1048576.0; }
        }
        if let Some((dev, f)) = hw.nvml {
            let temp: unsafe extern "system" fn(usize, u32, *mut u32) -> i32 = std::mem::transmute(f[0]);
            let clk: unsafe extern "system" fn(usize, u32, *mut u32) -> i32 = std::mem::transmute(f[1]);
            let pw: unsafe extern "system" fn(usize, *mut u32) -> i32 = std::mem::transmute(f[2]);
            let ut: unsafe extern "system" fn(usize, *mut [u32; 2]) -> i32 = std::mem::transmute(f[3]);
            let (mut a, mut b, mut c, mut d) = (0u32, 0u32, 0u32, [0u32; 2]);
            if temp(dev, 0, &mut a) == 0 { s.temp = a; }
            if clk(dev, 0, &mut b) == 0 { s.clock = b; }
            if pw(dev, &mut c) == 0 { s.power = f64::from(c) / 1000.0; }
            if ut(dev, &mut d) == 0 { s.util = d[0]; }
        }
    }
    s
}

pub fn run_sampler() {
    let hw = Hw { dxg: init_dxgi(), nvml: init_nvml() };
    crate::log(&format!("sampler ready (VRAM via DXGI: {}, GPU via NVML: {})", hw.dxg.is_some(), hw.nvml.is_some()));
    let mut tick = 0u32;
    let mut shown = (-1i32, -1i32);
    loop {
        unsafe { Sleep(100) };
        tick += 1;
        let (mode, cnt) = (MODE.load(Ordering::Relaxed), COUNT.load(Ordering::Relaxed));
        let key = (mode, if mode == 1 { cnt } else { 0 });
        if shown != key {
            shown = key;
            match mode {
                1 => beep(0),
                2 => beep(0x40),
                _ => {}
            }
        }
        if tick % 5 == 0 {
            // GPU strip for the F9 panel; never while a benchmark runs (the bench stays neutral)
            if crate::STATS_ON.load(Ordering::Relaxed) && !COLLECT.load(Ordering::Acquire) && MODE.load(Ordering::Relaxed) == 0 {
                let s = sample(&hw, 0.0);
                crate::overlay::set_stats(&format!("GPU {} C   {:.0} W   {} MHz", s.temp, s.power, s.clock));
            } else {
                crate::overlay::set_stats("");
            }
        }
        if tick % 10 == 0 && COLLECT.load(Ordering::Acquire) {
            let t = with(|s| s.t0.map_or(0.0, |t| t.elapsed().as_secs_f64()));
            let smp = sample(&hw, t);
            with(|s| s.samples.push(smp));
        }
    }
}
