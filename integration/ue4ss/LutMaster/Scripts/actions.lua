-- Live Stalker 2 native bindings using confirmed BP_Stalker2Character_C methods
local config = require("config")
local utils = require("utils")
local M = {}

function M.read_status(controller, pawn)
    local ok_m, money = pcall(function() return pawn:GetMoney() end)
    local ok_r, rad = pcall(function() return pawn:GetRadiation() end)
    local ok_i, can_inv = pcall(function() return pawn:CanUseInventory() end)
    local msg = string.format("Coupons=%s | Rad=%s | Inv=%s",
        ok_m and tostring(money) or "?",
        ok_r and string.format("%.1f", tonumber(rad) or 0) or "?",
        ok_i and tostring(can_inv) or "?")
    print("[LutMaster] live_status: " .. msg .. "\n")
    utils.notify(controller, msg, "F8 status")
end

function M.status()
    utils.with_player_pawn("F8 status", M.read_status)
end

function M.fast_interact()
    utils.with_player_pawn("F4 interact", function(controller, pawn)
        local ok_can, can_inv = pcall(function() return pawn:CanUseInventory() end)
        if ok_can and can_inv == false then
            utils.notify(controller, "Inventory locked.", "F4 interact")
            return
        end
        local ok_t, raw = pcall(function() return pawn:GetInteractionTarget() end)
        if not ok_t then
            utils.notify(controller, "Game could not read the interaction target.", "F4 interact")
            return
        end
        local target = utils.unwrap_obj(raw)
        if not target then
            utils.notify(controller, "No target. Aim until the game's interaction prompt appears.", "F4 interact")
            return
        end
        local ok_o, actor = pcall(function() return target:GetOwner() end)
        actor = ok_o and utils.unwrap_obj(actor) or nil
        if not actor then
            utils.notify(controller, "Target has no owning actor.", "F4 interact")
            return
        end
        local ok_c, cname = pcall(function() return target:GetClass():GetFName():ToString() end)
        local itype = (ok_c and tostring(cname):find("Hold", 1, true)) and 1 or 4
        local ok_i, result = pcall(function() return controller:OnInteractTriggered(actor, itype, 0) end)
        if not ok_i then
            utils.notify(controller, "Interaction failed: " .. tostring(result), "F4 interact")
        elseif result == false then
            utils.notify(controller, "The game declined the interaction.", "F4 interact")
        else
            utils.notify(controller, "Sent the normal interaction to the game.", "F4 interact")
        end
    end)
end

function M.toggle_anomalous_boost()
    utils.with_player_pawn("F10 boost", function(controller)
        utils.notify(controller, "Weight boost not connected to the game yet.", "F10 boost")
    end)
end

return M
