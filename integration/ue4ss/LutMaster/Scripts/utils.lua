-- Shared safe UE4SS helpers for LutMaster
local UEHelpers = require("UEHelpers")
local M = {}
local bug=require("bug_report")
local pending = false

function M.finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

-- A null UObject still has IsValid. Calling Get/get on it enters UE4SS's
-- native error handler. Only parameter wrappers need to be unwrapped.
local function resolve_object(item)
    if item.IsValid then
        if item:IsValid() then return item end
        return nil
    end
    local get=item.get or item.Get
    if not get then return nil end
    local obj=get(item)
    if obj and obj.IsValid and obj:IsValid() then return obj end
end

function M.unwrap_obj(item)
    if item==nil then return nil end
    local ok,obj=pcall(resolve_object,item)
    if ok then return obj end
    return nil
end

function M.feedback(tag, text)
    local single = tostring(text):gsub("[%c]", " "):sub(1, 420)
    print(string.format("[LutMasterFeedback] %s | %s\n", tag, single))
end

function M.notify(controller, text, tag)
    tag = tag or "result"
    M.feedback(tag, text)
    local ok, err=pcall(function() require("panel").result(tag,text) end)
    if not ok then print("[LutMasterPanel] feedback error: " .. tostring(err) .. "\n") end
end

function M.with_player_pawn(tag, fn)
    if pending then M.feedback(tag, "busy; retry after the current command"); return end
    pending = true
    local scheduled, scheduleError = pcall(function()
        ExecuteInGameThread(function()
            local token=bug.begin("player-action")
            local ok, err = pcall(function()
                local controller = UEHelpers.GetPlayerController()
                if not controller or not controller:IsValid() then
                    M.feedback(tag, "no active player controller; load a save first")
                    return
                end
                local pawn = controller.Pawn
                if not pawn or not pawn:IsValid() then
                    M.feedback(tag, "no active player; load a save first")
                    return
                end
                fn(controller, pawn)
            end)
            bug.finish(token,ok,err)
            pending = false
            if not ok then M.feedback(tag, "game action error: " .. tostring(err)) end
        end)
    end)
    if not scheduled then
        pending = false
        bug.error("schedule",scheduleError)
        M.feedback(tag, "scheduling error: " .. tostring(scheduleError))
    end
end

return M
