-- LutMaster: UE4SS keyboard entry points (standalone, no third-party mod dependencies).
local bug = require("bug_report")
bug.init("SLoot","0.3.3-alpha","https://windeo.pro/stalker-mod-bug-report/index.php")
local config = require("config")
local preferences = require("preferences")
local safe_route = require("safe_route")
local loot_scan = require("loot_scan")
local actions = require("actions")
local corpses = require("corpse_survey")
local utils = require("utils")
local panel = require("panel")
local keys = config.hotkeys or {}

local function bind(key, label, action)
    local ok, err = pcall(RegisterKeyBind, key, function()
        utils.feedback(label, "pressed")
        local called, why = pcall(bug.wrap, "hotkey", action)
        if not called then utils.feedback(label, "handler error: " .. tostring(why)) end
    end)
    if not ok then bug.error("key-registration",err); utils.feedback(label, "registration error: " .. tostring(err)) end
end

if config.modules.safe_route then
    bind(keys.route_scan or Key.F6, "F6 route", safe_route.scan)
    bind(keys.set_target or Key.F7, "F7 target", safe_route.set_target)
end

if config.modules.loot_scan then
    bind(keys.interact or Key.F4, "F4 interact", actions.fast_interact)
    preferences.bind(function(key)
        local label=key.." autoloot"
        utils.feedback(label,"pressed")
        utils.with_player_pawn(label, function(controller, pawn)
            pcall(corpses.report, pawn)
            panel.toggle(controller, pawn)
            actions.read_status(controller, pawn)
        end)
    end)
    bind(keys.boost or Key.F10, "F10 boost", actions.toggle_anomalous_boost)
    bind(keys.loot_scan or Key.F11, "F11 scan", loot_scan.scan_loot)
end

panel.start()
if type(RegisterConsoleCommandHandler)=="function" then
    pcall(RegisterConsoleCommandHandler,"slootreport",function(_,args,ar) ar:Log(bug.info()); return true end)
end
if Key.R and type(RestartCurrentMod)=="function" then
    local pending=false
    RegisterKeyBind(Key.R,{ModifierKey.CONTROL,ModifierKey.SHIFT},function()
        if pending then return end
        pending=true
        -- SCraft also listens to this chord. Avoid restarting on the same tick.
        ExecuteWithDelay(350,function() ExecuteInGameThread(function()
            local ok,err=pcall(function()
                assert(panel.prepare_reload(),"LutMaster busy")
                print("[LutMaster] Ctrl+Shift+R reload\n")
                RestartCurrentMod()
            end)
            if not ok then pending=false;print("[LutMaster] reload cancelled: "..tostring(err).."\n") end
        end) end)
    end)
end
utils.feedback("startup", "LutMaster ready: F4 interact | F6 route | F7 target | "..preferences.label().." autoloot | F10 boost | F11 scan")
