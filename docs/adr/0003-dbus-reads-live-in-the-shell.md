# 0003. Desktop-bus reads live in the shell; the daemon stays a std-only measurement process

Status: accepted (2027-01-02) · decided by the owner in `docs/SPEC.md` §2 and §5 · recorded in T005.

## Context

Bar battery, network, media state, volume and the notification owner are all facts on the desktop bus. Where the read happens decides three other things at once: whether `core/` needs a D-Bus client crate (ADR 0001 pins it to `std` + `serde` + `serde_json` + `toml`), whether the shell or the daemon is the process that must stay alive for a device to be visible, and what `docs/ipc-protocol.md` has to carry.

The candidate shapes:

- **Daemon as bus hub.** One process owns every fact; the shell asks it over NDJSON. This adds a D-Bus client dependency to a crate that is deliberately `std`-only, and every widget render becomes an IPC round trip for something the UI process could have read in-process.
- **Shell reads everything.** The reverse. Telemetry would then need a periodic wake-up inside a QML process, which is exactly what the zero-polling law forbids outside the daemon, and the numbers would die with the UI.
- **Split by fact.** The daemon measures what it can read from `/proc` and answers for it; the shell reads the desktop bus in-process and never asks.

## Decision

- **D-Bus reads belong to the shell process.** Battery, network, playerctl-visible media state, and the notification service name are consumed where they are displayed. The daemon is not a bus proxy and no D-Bus type name appears in `docs/ipc-protocol.md`.
- **The notification listener yields, it does not take over**: ask `org.freedesktop.DBus.ListNames` first, and if the name already has an owner, log and stand down rather than replacing the owner (`docs/SPEC.md` §5, Autostart parity). The interface/service name is **chưa chốt / chờ owner** and must be grepped, not guessed, before T011 opens.
- **`/proc` telemetry stays in the daemon** on an interval that is stop-responsive (ADR 0005, T016). This is the one kind of periodic work the project allows, and it is allowed only there.
- **OSD is device-driven, not key-driven.** Keys `exec` `wpctl`/`brightnessctl` straight from Hyprland; `quickshell/osd/Osd.qml` watches the Pipewire sink/source node and the kernel backlight attribute, so a card flashes no matter where the change came from. Consequences accepted on purpose: a missing tool means no flash, an unchanged value means no flash, and the first read of a device is a **baseline**, not a change — so brightness primes before it flashes.
- **`core/src/sources.rs` gets a definition now, so it is not created empty later.** It is the daemon-side event-source registry: sources bound to a file descriptor the daemon owns — the socket read loop (T006) and the `/proc` sampler (T016). **No D-Bus source may live in it.** It stays absent from the tree until a row puts its first real source inside; today that row is T016, and T006 may create it first only by putting the socket source in it. Same rule for `core/tests/sources.rs`.

## Consequences

- Two processes can each be right about a different fact and wrong about the same one. The boundary is which process can read the fact without a new dependency: `/proc` → daemon, desktop bus → shell. Anything that straddles it is a spec question, not an implementation choice.
- The shell's device surface is **chưa đo**: which QuickShell 0.3.2 members actually exist for PipeWire, brightness and notifications has not been listed. The gate row `OSD sources` (T008) measures installed type info and whether each named member is still bound; reading that directory is a new external read source, so it needs its own row in `docs/isolation-and-testing.md` in the same PR that first reads it. No member name is written into code or docs before that measurement.
- A dead daemon does not blank the bar's device icons, and a dead shell does not stop the daemon measuring. That is the point of the split, and it is also why `docs/ipc-protocol.md` is small.
- Because the compositor, not the shell, owns the key press, a hardware-key helper that is not installed degrades to silence — the guard lives in the script (`command -v`), never in the binding, so a missing `brightnessctl` is not dead-key log spam.
