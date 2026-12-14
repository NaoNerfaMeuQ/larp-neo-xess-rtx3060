//! In-game settings menu (drawn as text through the Menyoo overlay, driven by the keyboard).

use std::sync::atomic::{AtomicBool, AtomicI32, Ordering::Relaxed};

pub static OPEN: AtomicBool = AtomicBool::new(false);
static SEL: AtomicI32 = AtomicI32::new(0);
pub static HOUR: AtomicI32 = AtomicI32::new(-1); // -1 = leave the game's clock alone
pub static WEATHER: AtomicI32 = AtomicI32::new(0); // 0 = leave the game's weather alone
pub static SPEED: AtomicI32 = AtomicI32::new(100); // route playback speed, percent
pub static WARM: AtomicI32 = AtomicI32::new(8); // warm-up seconds before the first segment
pub static REPEATS: AtomicI32 = AtomicI32::new(1); // how many times the whole set of routes is played, 1..10
pub static APPLY_TIME: AtomicBool = AtomicBool::new(false);
pub static APPLY_WEATHER: AtomicBool = AtomicBool::new(false);

const SPEEDS: [i32; 7] = [25, 50, 75, 100, 150, 200, 300];
const LABELS: [&str; 8] = ["Game default", "Clear", "Clouds", "Overcast", "Rain", "Storm", "Fog", "Snow"];
const NAMES: [&str; 8] = ["", "sunny", "clouds", "overcast", "rain", "thunderstorm", "fog", "snow"];
const ITEMS: i32 = 7;

pub enum Action { None, Start, Changed }

pub fn joaat(s: &str) -> u32 {
    let mut h = 0u32;
    for b in s.bytes() {
        h = h.wrapping_add(u32::from(b.to_ascii_lowercase()));
        h = h.wrapping_add(h << 10);
        h ^= h >> 6;
    }
    h = h.wrapping_add(h << 3);
    h ^= h >> 11;
    h.wrapping_add(h << 15)
}

pub fn weather_hash() -> Option<u32> {
    let w = WEATHER.load(Relaxed);
    (w > 0).then(|| joaat(NAMES[w as usize]))
}

pub fn toggle() { let o = OPEN.load(Relaxed); OPEN.store(!o, Relaxed); }

pub fn text() -> String {
    let hour = match HOUR.load(Relaxed) { h if h < 0 => "Game default".to_string(), h => format!("{h:02}:00 (clock paused)") };
    let w = WEATHER.load(Relaxed) as usize;
    let weather = if w == 0 { LABELS[0].to_string() } else { format!("{} (frozen)", LABELS[w]) };
    let rows = [
        "Start benchmark".to_string(),
        format!("Time of day    < {hour} >"),
        format!("Weather        < {weather} >"),
        format!("Route speed    < {}% >", SPEED.load(Relaxed)),
        format!("Warm-up        < {} s >", WARM.load(Relaxed)),
        format!("Repeats        < {}x >", REPEATS.load(Relaxed)),
        "Close menu".to_string(),
    ];
    let sel = SEL.load(Relaxed) as usize;
    let mut out = String::from("LARPBENCH");
    for (i, r) in rows.iter().enumerate() {
        out.push('\n');
        out.push_str(if i == sel { "> " } else { "  " });
        out.push_str(r);
    }
    let desc = [
        "Plays the 6 recorded routes and writes the report. F4 stops it.",
        "Fixes the time of day (clock paused) so runs are comparable.",
        "Fixes the weather so runs are comparable.",
        "Camera route speed: below 100% is slower, above is faster (shorter run, harder on streaming). Compare runs at the same speed.",
        "Seconds of warm-up before the first scene (later scenes start at once).",
        "How many times the whole set of routes is played (1-10); the report lists every run.",
        "Close the menu and save these settings.",
    ];
    out.push_str("\n~");
    out.push_str(desc[sel.min(6)]);
    out.push_str("\n^Up/Down move   Left/Right change   Enter ok   F4 close");
    out
}

pub fn sel() -> i32 { SEL.load(Relaxed) }

pub fn up(d: i32) { SEL.store((SEL.load(Relaxed) + d).rem_euclid(ITEMS), Relaxed); }

pub fn adjust(d: i32) -> Action {
    match SEL.load(Relaxed) {
        1 => {
            HOUR.store((HOUR.load(Relaxed) + 1 + d).rem_euclid(25) - 1, Relaxed);
            APPLY_TIME.store(true, Relaxed);
        }
        2 => {
            WEATHER.store((WEATHER.load(Relaxed) + d).rem_euclid(LABELS.len() as i32), Relaxed);
            APPLY_WEATHER.store(true, Relaxed);
        }
        3 => {
            let i = SPEEDS.iter().position(|&s| s == SPEED.load(Relaxed)).unwrap_or(0) as i32;
            SPEED.store(SPEEDS[(i + d).rem_euclid(SPEEDS.len() as i32) as usize], Relaxed);
        }
        4 => WARM.store((WARM.load(Relaxed) + d).clamp(5, 30), Relaxed),
        5 => REPEATS.store((REPEATS.load(Relaxed) + d).clamp(1, 10), Relaxed),
        _ => return Action::None,
    }
    Action::Changed
}

pub fn enter() -> Action {
    match SEL.load(Relaxed) {
        0 => { OPEN.store(false, Relaxed); Action::Start }
        6 => { OPEN.store(false, Relaxed); Action::None }
        _ => adjust(1),
    }
}

pub fn ini_text() -> String {
    format!("; LarpBench settings (also changed from the in-game menu)\r\nHour = {}\r\nWeather = {}\r\nSpeed = {}\r\nWarmupSeconds = {}\r\nRepeats = {}\r\n",
        HOUR.load(Relaxed), WEATHER.load(Relaxed), SPEED.load(Relaxed), WARM.load(Relaxed), REPEATS.load(Relaxed))
}

pub fn load_ini(txt: &str) {
    for l in txt.lines() {
        let Some((k, v)) = l.split_once('=') else { continue };
        let Ok(n) = v.trim().parse::<i32>() else { continue };
        match k.trim().to_ascii_lowercase().as_str() {
            "hour" => { HOUR.store(n.clamp(-1, 23), Relaxed); APPLY_TIME.store(n >= 0, Relaxed); }
            "weather" => { WEATHER.store(n.clamp(0, LABELS.len() as i32 - 1), Relaxed); APPLY_WEATHER.store(n > 0, Relaxed); }
            "speed" if SPEEDS.contains(&n) => SPEED.store(n, Relaxed),
            "warmupseconds" => WARM.store(n.clamp(5, 30), Relaxed),
        "repeats" => REPEATS.store(n.clamp(1, 10), Relaxed),
            _ => {}
        }
    }
}
