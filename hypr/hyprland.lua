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
