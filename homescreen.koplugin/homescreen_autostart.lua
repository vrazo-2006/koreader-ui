--[[--
Start KOReader when the Kindle turns on.

Uses KMC's boot hook: its upstart job (/etc/upstart/kmc.conf) runs
/mnt/us/emergency.sh, if present, every time the Kindle UI finishes starting.
We install a small script there that launches KOReader in the background,
once per boot. It lives on the user storage, so it can always be removed
(from this menu, over SSH, or over USB), and the read-only system partition
is never touched. Exiting KOReader returns to the Kindle UI as usual.

@module homescreen_autostart
--]]

local Device = require("device")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local HOOK = "/mnt/us/emergency.sh"
local MARKER = "# homescreen.koplugin autostart"
local KMC_JOB = "/etc/upstart/kmc.conf"
local KPM = "/var/local/kmc/bin/kpm"

local SCRIPT = [[
#!/bin/sh
]] .. MARKER .. [[

# Run by KMC's upstart job (/etc/upstart/kmc.conf) each time the Kindle UI is ready.
# Starts KOReader once per boot. To stop this, turn off "Start KOReader when the
# Kindle turns on" in KOReader (Home screen menu), or delete this file.
(
    # /var is a tmpfs, so this marker only lasts until the next reboot.
    [ -e /var/tmp/homescreen_autostarted ] && exit 0
    touch /var/tmp/homescreen_autostarted
    # Let the Kindle home screen finish loading first.
    sleep 20
    # Already started by hand?
    pgrep -f reader.lua >/dev/null 2>&1 && exit 0
    ]] .. KPM .. [[ launch koreader --asap
) >/dev/null 2>&1 </dev/null &
]]

local Autostart = {
    HOOK = HOOK,
    SCRIPT = SCRIPT,
}

local function readFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return content
end

--- True on a Kindle with KMC's boot hook and package launcher.
function Autostart.isAvailable()
    return Device:isKindle()
        and lfs.attributes(KMC_JOB, "mode") == "file"
        and lfs.attributes(KPM, "mode") == "file"
end

--- True when our script is installed (not some other emergency.sh).
function Autostart.isEnabled()
    local content = readFile(HOOK)
    return content ~= nil and content:find(MARKER, 1, true) ~= nil
end

--- Installs the boot script. Returns false, reason if another emergency.sh is in the way.
function Autostart.enable()
    if lfs.attributes(HOOK, "mode") and not Autostart.isEnabled() then
        return false, "another " .. HOOK .. " already exists"
    end
    local f, err = io.open(HOOK, "w")
    if not f then
        return false, err
    end
    f:write(SCRIPT)
    f:close()
    os.execute("chmod +x " .. HOOK .. " && sync")
    logger.info("HomeScreen: installed autostart hook", HOOK)
    return true
end

--- Removes the boot script (only ours).
function Autostart.disable()
    if Autostart.isEnabled() then
        os.remove(HOOK)
        os.execute("sync")
        logger.info("HomeScreen: removed autostart hook", HOOK)
    end
    return true
end

return Autostart
