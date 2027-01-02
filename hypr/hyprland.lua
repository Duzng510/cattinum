-- cattinum · Hyprland 0.57 entry config (hand-written).
-- Everything under config/ comes from theme/catppuccin-mocha.toml: change that file,
-- run `cargo run --manifest-path core/Cargo.toml -- theme render`, never edit the output.

local state_home = os.getenv("XDG_STATE_HOME")
if state_home == nil or state_home == "" then
    state_home = (os.getenv("HOME") or ".") .. "/.local/state"
end

-- toggle-profile.sh owns this value; anything unreadable keeps the shipping default
-- so a half-written state file can never leave the session with no profile at all.
local profile = "beauty"
local handle = io.open(state_home .. "/cattinum/profile", "r")
if handle then
    local stored = handle:read("l")
    handle:close()
    if stored == "beauty" or stored == "eco" then
        profile = stored
    end
end

require("config.appearance")
require("config.animations")
require("config.profiles." .. profile)

-- The runtime signature is stamped from inside the session: the compositor is the one place
-- $HYPRLAND_INSTANCE_SIGNATURE is known for certain, and scripts/start-session.sh owns that file.
-- The guard is load-bearing, not defensive — `hl.exec_cmd` takes /bin/sh -c an empty string and
-- reports it as a config error, and `hyprland --verify-config` parses this file and runs its exec
-- commands with whatever signature the environment holds, which on CI is none (measured on 0.57.2).
-- A reload re-stamps the same value, which is inert.
local signature = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
if signature ~= nil and signature ~= "" then
    local entry = debug.getinfo(1, "S").source
    local config_dir = entry:match("^@(.*)/[^/]*$")
    local repo = config_dir and config_dir:match("^(.*)/[^/]*$")
    local launcher = repo and repo .. "/scripts/start-session.sh"
    -- POSIX single quotes cannot hold a ', so an unquotable path is skipped rather than split.
    if launcher and not launcher:find("'", 1, true) then
        hl.exec_cmd("bash '" .. launcher .. "' --stamp")
    end
end
