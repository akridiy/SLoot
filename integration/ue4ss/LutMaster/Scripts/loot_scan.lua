-- Loot & Native Property Scanner (read-only reconnaissance on native Stalker 2 classes)
local UEHelpers = require("UEHelpers")
local config = require("config")
local utils = require("utils")

local M = {}

local INTERESTING_ACTORS = { "Human", "Corpse", "Container", "Stash", "Box", "Loot", "Item", "Weapon", "Artifact", "Bag", "Drop" }
local PROP_KEYWORDS = { "Weight", "Money", "Coupon", "Health", "Stamina", "Rad", "Inventory", "Loot", "Encumbrance", "Carry", "Repair", "Durability" }

local function matches_any(text, list)
    local low = string.lower(text)
    for _, kw in ipairs(list) do
        if string.find(low, string.lower(kw), 1, true) then return true end
    end
    return false
end

local function dump_matching_properties(label, obj, limit)
    if not obj or not obj:IsValid() then return end
    local count = 0
    local fcount = 0
    local ok, err = pcall(function()
        local cls = obj:GetClass()
        local depth = 0
        while cls and cls:IsValid() and depth < 12 do
            depth = depth + 1
            cls:ForEachProperty(function(prop)
                if count >= limit then return end
                local pname = tostring(prop:GetFName():ToString())
                if matches_any(pname, PROP_KEYWORDS) then
                    count = count + 1
                    local val_str = "?"
                    pcall(function() val_str = tostring(obj:GetPropertyValue(pname)) end)
                    print(string.format("[LutMasterLoot] schema %s.%s=%s\n", label, pname, val_str))
                end
            end)
            cls:ForEachFunction(function(fn)
                if fcount >= limit then return end
                local fname = tostring(fn:GetFName():ToString())
                if matches_any(fname, PROP_KEYWORDS) then
                    fcount = fcount + 1
                    print(string.format("[LutMasterLoot] func %s.%s\n", label, fname))
                end
            end)
            local ok_s, sup = pcall(function() return cls:GetSuperStruct() end)
            cls = ok_s and sup or nil
        end
    end)
    if not ok then
        print(string.format("[LutMasterLoot] schema_error %s: %s\n", label, tostring(err)))
    elseif count == 0 and fcount == 0 then
        print(string.format("[LutMasterLoot] schema_empty %s\n", label))
    end
end

function M.scan_loot()
    utils.with_player_pawn("LutMasterLoot", function(controller, pawn)
        local pos = pawn:K2_GetActorLocation()
        if not pos or not utils.finite(pos.X) then return end

        dump_matching_properties("Controller", controller, 30)
        dump_matching_properties("Pawn", pawn, 30)
        pcall(function()
            if controller.PlayerState and controller.PlayerState:IsValid() then
                dump_matching_properties("PlayerState", controller.PlayerState, 30)
            end
        end)
        pcall(function()
            local inv = FindFirstOf("InventoryNew")
            if inv and inv:IsValid() then
                dump_matching_properties("InventoryNew", inv, 30)
            end
        end)
        for _, compName in ipairs({
            "/Script/Stalker2.PlayerInteractionComponent",
            "/Script/Stalker2.GAPlayerComponent",
        }) do
            local ok_c, comp = pcall(function()
                return pawn:GetComponentByClass(StaticFindObject(compName))
            end)
            if ok_c and comp and comp:IsValid() then
                dump_matching_properties(compName, comp, 25)
            end
        end

        local ksl = UEHelpers.GetKismetSystemLibrary()
        local actorClass = StaticFindObject("/Script/Engine.Actor")
        local outActors = {}
        local found = 0
        local ok_ov, hit = pcall(function()
            return ksl:SphereOverlapActors(pawn, pos, config.loot_radius_uu, {}, actorClass, {pawn}, outActors)
        end)
        if not ok_ov or type(hit) ~= "boolean" or type(outActors) ~= "table" then
            utils.notify(controller, "Loot scan unavailable. No items changed.", "F11 scan")
            return
        end
        if hit then
            local checked = 0
            for _, raw in ipairs(outActors) do
                if checked >= config.max_actors then break end
                local actor = utils.unwrap_obj(raw)
                if actor then
                    checked = checked + 1
                    local cls = tostring(actor:GetClass():GetFullName())
                    if matches_any(cls, INTERESTING_ACTORS) then
                        local apos = actor:K2_GetActorLocation()
                        local dist = math.sqrt((apos.X - pos.X)^2 + (apos.Y - pos.Y)^2 + (apos.Z - pos.Z)^2)
                        found = found + 1
                        print(string.format("[LutMasterLoot] candidate %d dist=%.1f class=%s\n", found, dist, cls))
                    end
                end
            end
        end
        print(string.format("[LutMasterLoot] scan_done candidates=%d\n", found))
        utils.notify(controller, string.format("%d nearby loot candidates. Scan only; no items changed.", found), "F11 scan")
    end)
end

return M
