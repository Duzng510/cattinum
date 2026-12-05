// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! S5 `sysinfo` feed (D-064, spec §3): reads `/proc` + `/sys` with plain
//! `std` — no spawn, no `/etc`, no root (spec §0). Every parser is a pure
//! function of string fixtures; the live path only pumps real file contents
//! through the same functions (spec §6: tests never touch a real `/proc`).
//!
//! Honest absence (spec §4): a sensor that does not exist leaves its field
//! `null` and the HTML prints "n/a". CPU% and net B/s are **deltas between
//! two reads** — the first read has no past, so it is `null` too, never a
//! fake `0`.

use serde_json::{json, Value};
use std::sync::{Mutex, OnceLock};
use std::time::Instant;

/// The 9-field MVP snapshot, owner-locked 2026-12-02: no per-core, no GPU,
/// no battery (those wait for an expansion task once the MVP runs and a real
/// need shows up).
#[derive(Debug, Default)]
pub struct Sysinfo {
    pub cpu_pct: Option<f64>,
    pub mem_used_mib: Option<u64>,
    pub mem_total_mib: Option<u64>,
    pub temp_c: Option<f64>,
    pub disk_total_gib: Option<f64>,
    pub disk_free_gib: Option<f64>,
    pub disk_used_pct: Option<f64>,
    pub net_down_bps: Option<u64>,
    pub net_up_bps: Option<u64>,
}

impl Sysinfo {
    /// The shape of `GET /stats` and of the go-live `sample` frame: exactly
    /// nine keys, each a number or `null`. No paths, no iface names, no IPs
    /// (L6: nothing here identifies the machine beyond its load).
    pub fn to_value(&self) -> Value {
        json!({
            "cpu_pct": self.cpu_pct,
            "mem_used_mib": self.mem_used_mib,
            "mem_total_mib": self.mem_total_mib,
            "temp_c": self.temp_c,
            "disk_total_gib": self.disk_total_gib,
            "disk_free_gib": self.disk_free_gib,
            "disk_used_pct": self.disk_used_pct,
            "net_down_bps": self.net_down_bps,
            "net_up_bps": self.net_up_bps,
        })
    }
}

/// One decimal — a stable read for the eye, not a signature.
pub fn round1(v: f64) -> f64 {
    (v * 10.0).round() / 10.0
}

/// `(total, idle)` from the aggregate `cpu` line of `/proc/stat`. Per-core
/// lines (`cpu0`, `cpu1`, …) carry a different token and are skipped — the
/// MVP is whole-machine (spec §2).
fn cpu_ticks(line: &str) -> Option<(u64, u64)> {
    let mut cols = line.split_whitespace();
    if cols.next()? != "cpu" {
        return None;
    }
    let n: Vec<u64> = cols.take(7).filter_map(|c| c.parse().ok()).collect();
    if n.len() < 4 {
        return None;
    }
    Some((n.iter().sum(), n[3] + n.get(4).copied().unwrap_or(0)))
}

fn cpu_line(text: &str) -> Option<(u64, u64)> {
    text.lines().find_map(cpu_ticks)
}

/// CPU % = 100 · busy_delta / total_delta between **two reads**. No past, or
/// a total that did not advance, yields `None` — a fake `0` is what the
/// spec forbids.
pub fn parse_proc_stat(prev: &str, now: &str) -> Option<f64> {
    let (pt, pi) = cpu_line(prev)?;
    let (nt, ni) = cpu_line(now)?;
    if nt <= pt || ni < pi {
        return None;
    }
    let dt = nt - pt;
    Some(100.0 * (dt - (ni - pi)) as f64 / dt as f64)
}

/// `(total_mib, used_mib)`; used = MemTotal − MemAvailable (the kernel
/// already discounted cache — this is the `free` reading, not
/// MemTotal−MemFree).
pub fn parse_meminfo(text: &str) -> Option<(u64, u64)> {
    let mut total: Option<u64> = None;
    let mut avail: Option<u64> = None;
    for line in text.lines() {
        let mut cols = line.split_whitespace();
        let (Some(k), Some(v)) = (cols.next(), cols.next()) else {
            continue;
        };
        match k {
            "MemTotal:" => total = v.parse::<u64>().ok(),
            "MemAvailable:" => avail = v.parse::<u64>().ok(),
            _ => {}
        }
    }
    let (t, a) = (total?, avail?);
    if a > t {
        return None;
    }
    Some((t / 1024, (t - a) / 1024))
}

/// Network bytes/second as a **delta between two `/proc/net/dev` reads**,
/// summed over interfaces minus `lo` (loopback is not the machine talking
/// to the world). `bps` here means **bytes/s** — the UI labels it "KB/s";
/// bit/s would be a fake unit.
pub fn parse_netdev(prev: &str, now: &str, elapsed_ms: u64) -> Option<(u64, u64)> {
    fn sums(text: &str) -> (u64, u64) {
        let mut rx = 0;
        let mut tx = 0;
        for line in text.lines() {
            let Some((name, cols)) = line.split_once(':') else {
                continue;
            };
            if name.trim() == "lo" {
                continue;
            }
            let nums: Vec<u64> = cols
                .split_whitespace()
                .take(9)
                .filter_map(|c| c.parse().ok())
                .collect();
            if nums.len() == 9 {
                rx += nums[0];
                tx += nums[8];
            }
        }
        (rx, tx)
    }
    if elapsed_ms == 0 {
        return None;
    }
    let (prx, ptx) = sums(prev);
    let (nrx, ntx) = sums(now);
    if nrx < prx || ntx < ptx {
        return None; // counters reset: there is no trustworthy delta
    }
    Some((
        (nrx - prx) * 1000 / elapsed_ms,
        (ntx - ptx) * 1000 / elapsed_ms,
    ))
}

/// `thermal_zone*/temp` contents are milli-degrees; junk is `None`.
pub fn parse_millidegrees(text: &str) -> Option<f64> {
    text.trim().parse::<i64>().ok().map(|m| m as f64 / 1000.0)
}

/// One number representing "the machine temperature" = the **hottest**
/// readable zone.
pub fn hottest(zones: &[f64]) -> Option<f64> {
    zones.iter().copied().fold(None, |acc: Option<f64>, v| {
        Some(acc.map_or(v, |a| a.max(v)))
    })
}

/// The glibc x86_64 `struct statvfs` head, declared by hand so **zero-crate
/// stays true** (D-015/D-014: `statvfs` is a libc symbol the binary already
/// links — adding the `libc` crate just to name it is not what DEPENDENCIES
/// approved). Only the leading fields are read, in glibc order.
#[repr(C)]
struct RawStatvfs {
    f_bsize: u64,
    f_frsize: u64,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_favail: u64,
    f_fsid: u64,
    f_flag: u64,
    f_namemax: u64,
    __f_spare: [i64; 6],
}

extern "C" {
    fn statvfs(path: *const i8, buf: *mut RawStatvfs) -> i32;
}

/// The measured filesystem is the **named root `/`** (owner ruling
/// 2026-12-02); mount and device names never reach the JSON (L6).
fn statvfs_root() -> Option<(u64, u64, u64, u64)> {
    let path = std::ffi::CString::new("/").ok()?;
    let mut buf: RawStatvfs = unsafe { std::mem::zeroed() };
    if unsafe { statvfs(path.as_ptr(), &mut buf) } != 0 {
        return None;
    }
    Some((buf.f_frsize, buf.f_blocks, buf.f_bfree, buf.f_bavail))
}

/// `(total_gib, free_gib, used_pct)` in `df`'s convention: free is what the
/// user sees (`f_bavail`), used counts against `f_bfree` (df's Use%, not
/// discounted for root-reserved blocks). Odd block counts → `None`, never a
/// fake percentage.
pub fn disk_usage(frsize: u64, blocks: u64, bfree: u64, bavail: u64) -> Option<(f64, f64, f64)> {
    if frsize == 0 || blocks == 0 {
        return None;
    }
    const GIB: u64 = 1024 * 1024 * 1024;
    let total = blocks * frsize;
    let free = bavail.min(blocks) * frsize;
    let used = (blocks - bfree.min(blocks)) * frsize;
    Some((
        total as f64 / GIB as f64,
        free as f64 / GIB as f64,
        100.0 * used as f64 / total as f64,
    ))
}

/// Delta state between reads (spec §3): CPU ticks and net bytes are counters.
#[derive(Default)]
pub struct Sampler {
    prev_stat: Option<String>,
    prev_net: Option<(String, Instant)>,
}

impl Sampler {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn sample(&mut self) -> Sysinfo {
        let cpu_pct = self.step_cpu();
        let net = self.step_net();
        let mem = std::fs::read_to_string("/proc/meminfo")
            .ok()
            .and_then(|t| parse_meminfo(&t));
        let temp = read_temp();
        let disk = statvfs_root().and_then(|(f, b, bf, ba)| disk_usage(f, b, bf, ba));
        Sysinfo {
            cpu_pct: cpu_pct.map(round1),
            mem_used_mib: mem.map(|(_, u)| u),
            mem_total_mib: mem.map(|(t, _)| t),
            temp_c: temp.map(round1),
            disk_total_gib: disk.map(|(t, _, _)| round1(t)),
            disk_free_gib: disk.map(|(_, f, _)| round1(f)),
            disk_used_pct: disk.map(|(_, _, p)| round1(p)),
            net_down_bps: net.map(|(d, _)| d),
            net_up_bps: net.map(|(_, u)| u),
        }
    }

    fn step_cpu(&mut self) -> Option<f64> {
        let now = std::fs::read_to_string("/proc/stat").ok()?;
        let pct = self
            .prev_stat
            .as_deref()
            .and_then(|p| parse_proc_stat(p, &now));
        self.prev_stat = Some(now);
        pct
    }

    fn step_net(&mut self) -> Option<(u64, u64)> {
        let now = std::fs::read_to_string("/proc/net/dev").ok()?;
        let rate = self
            .prev_net
            .as_ref()
            .and_then(|(p, t)| parse_netdev(p, &now, t.elapsed().as_millis() as u64));
        self.prev_net = Some((now, Instant::now()));
        rate
    }
}

/// The hottest readable zone; `None` when the machine has no thermal_zone —
/// on this Intel UHD that is a valid result, not a bug (spec §11).
fn read_temp() -> Option<f64> {
    let entries = std::fs::read_dir("/sys/class/thermal").ok()?;
    let mut zones = Vec::new();
    for e in entries.flatten() {
        if !e.file_name().to_string_lossy().starts_with("thermal_zone") {
            continue;
        }
        if let Ok(t) = std::fs::read_to_string(e.path().join("temp")) {
            zones.extend(parse_millidegrees(&t));
        }
    }
    hottest(&zones)
}

/// State of the **feed** (a dashboard server keeps its own Sampler; one per
/// process): the daemon and every consumer reach it through `feeds::sample`
/// (D-064). A poisoned mutex answers with an honest all-`null` snapshot — no
/// panic, no fake numbers.
static LIVE: OnceLock<Mutex<Sampler>> = OnceLock::new();

pub fn sample_live() -> Value {
    let m = LIVE.get_or_init(|| Mutex::new(Sampler::new()));
    match m.lock() {
        Ok(mut s) => s.sample().to_value(),
        Err(_) => Sysinfo::default().to_value(),
    }
}
