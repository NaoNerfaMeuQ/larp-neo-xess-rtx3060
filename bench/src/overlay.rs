//! Text shared between the instance that drives the benchmark and the instance that Menyoo
//! loads as a plugin (they are separate copies of this DLL), through a named file mapping.

use std::ffi::c_void;
use std::sync::atomic::{AtomicUsize, Ordering};

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateFileMappingW(h: *mut c_void, sa: *mut c_void, prot: u32, hi: u32, lo: u32, name: *const u16) -> *mut c_void;
    fn MapViewOfFile(h: *mut c_void, access: u32, hi: u32, lo: u32, n: usize) -> *mut u8;
}

static VIEW: AtomicUsize = AtomicUsize::new(0);
const SIZE: usize = 1024;

fn view() -> Option<*mut u8> {
    let v = VIEW.load(Ordering::Acquire);
    if v != 0 { return Some(v as *mut u8); }
    let name: Vec<u16> = "Local\\LarpBenchOverlay\0".encode_utf16().collect();
    unsafe {
        let h = CreateFileMappingW(-1isize as *mut c_void, std::ptr::null_mut(), 0x04, 0, SIZE as u32, name.as_ptr());
        if h.is_null() { return None; }
        let p = MapViewOfFile(h, 0xF001F, 0, 0, SIZE);
        if p.is_null() { return None; }
        VIEW.store(p as usize, Ordering::Release);
        Some(p)
    }
}

/// Sets the text shown on screen ("" clears it).
pub fn set(text: &str) {
    let Some(p) = view() else { return };
    let b = text.as_bytes();
    let n = b.len().min(SIZE - 2);
    unsafe {
        std::ptr::copy_nonoverlapping(b.as_ptr(), p.add(1), n);
        *p.add(1 + n) = 0;
        *p = 1; // marker: initialised
    }
}

pub fn get() -> String {
    let Some(p) = view() else { return String::new() };
    unsafe {
        if *p == 0 { return String::new(); }
        let mut v = Vec::new();
        for i in 1..SIZE {
            let c = *p.add(i);
            if c == 0 { break; }
            v.push(c);
        }
        String::from_utf8_lossy(&v).into_owned()
    }
}

static SVIEW: AtomicUsize = AtomicUsize::new(0);
const SSIZE: usize = 128;

/// Sets the one-line GPU stats strip drawn while the F9 panel is open ("" clears it).
pub fn set_stats(text: &str) {
    let mut v = SVIEW.load(Ordering::Acquire);
    if v == 0 {
        let name: Vec<u16> = "Local\\LarpBenchStats\0".encode_utf16().collect();
        unsafe {
            let h = CreateFileMappingW(-1isize as *mut c_void, std::ptr::null_mut(), 0x04, 0, SSIZE as u32, name.as_ptr());
            if h.is_null() { return; }
            let p = MapViewOfFile(h, 0xF001F, 0, 0, SSIZE);
            if p.is_null() { return; }
            v = p as usize;
        }
        SVIEW.store(v, Ordering::Release);
    }
    let p = v as *mut u8;
    let b = text.as_bytes();
    let n = b.len().min(SSIZE - 3);
    unsafe {
        std::ptr::copy_nonoverlapping(b.as_ptr(), p.add(1), n);
        *p.add(1 + n) = 0;
        *p = 1;
    }
}
