// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! Spec S5 §6: parsing on string fixtures — no real `/proc`, no real machine,
//! except the one smoke test that reads the gate's own root filesystem.

use cattinum_core::sysinfo::{
    disk_usage, hottest, parse_meminfo, parse_millidegrees, parse_netdev, parse_proc_stat,
};

#[test]
fn cpu_pct_is_the_delta_between_two_reads_not_the_counter_itself() {
    // prev: user 100 + sys 100 + idle 700 → total 900, idle 700.
    // now:  user 200 + sys 200 + idle 1400 → total 1800, idle 1400.
    // delta: dt 900, di 700 → busy 200 → 22.2 %.
    let prev = "cpu  100 0 100 700 0 0 0\n";
    let now = "cpu  200 0 200 1400 0 0 0\n";
    let pct = parse_proc_stat(prev, now).expect("delta");
    assert!((pct - 22.2222).abs() < 0.01, "{pct}");
}

#[test]
fn cpu_pct_without_a_previous_read_is_none_not_zero() {
    // "no past, no number" — an unavailable sensor is `null`, never a fake
    // reading (T039 owner requirement 2026-12-02).
    let line = "cpu  100 0 100 700 0 0 0\n";
    assert!(
        parse_proc_stat(line, line).is_none(),
        "nt <= pt is not a delta"
    );
    assert!(parse_proc_stat("garbage", line).is_none());
    assert!(parse_proc_stat("intr 12345", line).is_none());
}

#[test]
fn cpu_parse_skips_per_core_lines_and_takes_the_aggregate() {
    let prev = "cpu0 100 0 100 700 0 0 0\ncpu  100 0 100 700 0 0 0\n";
    let now = "cpu0 300 0 300 1500 0 0 0\ncpu  300 0 300 1500 0 0 0\n";
    // aggregate: dt = 2100-900 = 1200, di = 1500-700 = 800 → busy 400 → 33.3 %.
    let pct = parse_proc_stat(prev, now).expect("aggregate line");
    assert!((pct - 33.3333).abs() < 0.01, "{pct}");
}

#[test]
fn meminfo_used_is_total_minus_available() {
    let t = "MemTotal:       16384 kB\nMemFree: 2048 kB\nMemAvailable:   4096 kB\n";
    assert_eq!(parse_meminfo(t), Some((16, 12)));
    assert!(
        parse_meminfo("MemTotal: 100 kB\n").is_none(),
        "no MemAvailable → null"
    );
    assert!(parse_meminfo("MemTotal: 100 kB\nMemAvailable: 200 kB\n").is_none());
}

#[test]
fn netdev_is_bytes_per_second_over_the_interval_and_skips_loopback() {
    // Real /proc/net/dev shape: header carries no data, each iface line has 8
    // rx columns then 8 tx columns — rx_bytes is column 0, tx_bytes column 8.
    let prev = "Inter-|   Receive                                                |  Transmit\n \
                face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed\n \
                lo: 999999    100    0    0    0     0          0         0   999999    100    0    0    0     0       0          0\n \
                eth0: 1000    10    0    0    0     0          0         0   500    10    0    0    0     0       0          0\n";
    let now = "Inter-|   Receive                                                |  Transmit\n \
                face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed\n \
                lo: 8888888    100    0    0    0     0          0         0   8888888    100    0    0    0     0       0          0\n \
                eth0: 3000    10    0    0    0     0          0         0   2500    10    0    0    0     0       0          0\n";
    // 1000 ms → eth0 down 2000 B/s, up 2000 B/s; lo moves huge numbers but is skipped.
    assert_eq!(parse_netdev(prev, now, 1000), Some((2000, 2000)));
    assert!(
        parse_netdev(prev, now, 0).is_none(),
        "elapsed 0 → null, never a division by zero"
    );
    // counters reset between reads → no trustworthy delta, not a small number.
    let reset = prev
        .replace("eth0: 1000", "eth0: 5000")
        .replace("0         0   500", "0         0   4500");
    assert!(parse_netdev(&reset, now, 1000).is_none());
}

#[test]
fn thermal_values_are_millidegrees_and_the_reading_is_the_hottest_zone() {
    assert_eq!(parse_millidegrees("45000\n"), Some(45.0));
    assert_eq!(parse_millidegrees("not-a-number"), None);
    assert_eq!(
        hottest(&[]),
        None,
        "Intel UHD with no thermal_zone → null, not invented"
    );
    assert_eq!(hottest(&[41.0, 52.5, 43.0]), Some(52.5));
}

#[test]
fn disk_usage_reports_the_root_filesystem_sizes_and_percent() {
    // frsize 1 GiB, 100 blocks: bfree 40 (df's Use% = 60), bavail 30 (user-visible free).
    let (total, free, used_pct) = disk_usage(1 << 30, 100, 40, 30).expect("usage");
    assert_eq!((total, free), (100.0, 30.0));
    assert!((used_pct - 60.0).abs() < 1e-9, "{used_pct}");
    assert!(disk_usage(0, 100, 40, 30).is_none(), "frsize 0 → null");
    assert!(
        disk_usage(4096, 0, 0, 0).is_none(),
        "blocks 0 has no trustworthy percentage"
    );
}

#[test]
fn the_real_root_filesystem_answers_with_sane_numbers() {
    // Smoke for the statvfs FFI + /proc branch on the gate's own machine —
    // assert *validity* only, never values (the values belong to the runner).
    let mut s = cattinum_core::sysinfo::Sampler::new();
    let first = s.sample();
    assert_eq!(first.cpu_pct, None, "the first read has no past → null");
    let (t, f, p) = (
        first.disk_total_gib.expect("root fs is real"),
        first.disk_free_gib.expect("free is measurable"),
        first.disk_used_pct.expect("pct is measurable"),
    );
    assert!(
        t > 0.0 && f <= t && (0.0..=100.0).contains(&p),
        "{t} {f} {p}"
    );
    assert!(
        first.mem_total_mib.unwrap_or(0) > 0,
        "/proc/meminfo is readable"
    );
}
