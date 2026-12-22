-- Native, non-interactive LutMaster indicator attached to the local gameplay HUD only.
local UEHelpers = require("UEHelpers")
local config = require("config")
local M = {}
local card, parent, owner, bound_view, last_error
local hidden = false
local ACTIVE = 3 -- HitTestInvisible, including children
local HIDDEN = 1 -- Collapsed

local function member(fn)
    local ok, value = pcall(fn)
    if ok then return value end
end

local function valid(obj)
    return obj ~= nil and member(function() return obj:IsValid() end) == true
end

local function full(obj)
    return valid(obj) and member(function() return tostring(obj:GetFullName()) end) or nil
end

local function classname(obj)
    return valid(obj) and member(function() return obj:GetClass():GetFName():ToString() end) or nil
end

local function note(message)
    if last_error == message then return end
    last_error = message
    print("[LutMasterHUD] " .. message .. "\n")
end

local function visible_game_hud(widget, controller)
    if classname(widget) ~= "W_GameHUD_C" then return false end
    local actual = member(function() return widget:GetOwningPlayer() end)
    if valid(actual) and full(actual) ~= full(controller) then return false end
    local is_visible = member(function() return widget:IsVisible() end)
    if is_visible == false then return false end
    return true
end

local function find_panel(widget)
    local tree = member(function() return widget.WidgetTree end)
    local root = valid(tree) and member(function() return tree.RootWidget end)
    if not valid(root) then root = member(function() return widget:GetRootWidget() end) end
    if not valid(root) then return nil end
    local queue = { root }
    for i=1,16 do
        local panel = queue[i]
        if not valid(panel) then break end
        local kind = classname(panel)
        if kind == "CanvasPanel" or kind == "Overlay" then return panel, kind end
        local count = member(function() return panel:GetChildrenCount() end)
        if type(count) == "number" then
            for index=0,math.min(count, 5)-1 do
                local child = member(function() return panel:GetChildAt(index) end)
                if valid(child) and #queue < 16 then queue[#queue+1] = child end
            end
        end
    end
    return nil, classname(root)
end

local function remove_card()
    if valid(card) then pcall(function() card:RemoveFromParent() end) end
    card, parent, owner, bound_view = nil, nil, nil, nil
end

local function setup(widget, controller)
    local panel, kind = find_panel(widget)
    if not valid(panel) then return false, "no supported gameplay HUD panel; root=" .. tostring(kind) end
    local label_class = member(function() return StaticFindObject("/Script/UMG.TextBlock") end)
    if not valid(label_class) then return false, "TextBlock class unavailable" end
    local tree = member(function() return widget.WidgetTree end)
    local outer = valid(tree) and tree or widget
    local new = member(function() return StaticConstructObject(label_class, outer, 0, 0, 0, nil, false, false, nil) end)
    if not valid(new) then return false, "TextBlock construction failed" end
    local attached, why = pcall(function()
        new:SetVisibility(HIDDEN)
        new:SetText(FText("LUTMASTER"))
        local slot
        if kind == "CanvasPanel" then
            slot = panel:AddChildToCanvas(new)
            if not valid(slot) then error("canvas slot unavailable") end
            slot:SetAnchors({Minimum={X=0,Y=0},Maximum={X=0,Y=0}})
            slot:SetAlignment({X=0,Y=0})
            slot:SetPosition({X=28,Y=100})
            slot:SetAutoSize(true)
            slot:SetZOrder(50)
        else
            slot = panel:AddChildToOverlay(new)
            if not valid(slot) then error("overlay slot unavailable") end
            slot:SetHorizontalAlignment(1)
            slot:SetVerticalAlignment(1)
            slot:SetPadding({Left=28,Top=100,Right=0,Bottom=0})
        end
        new:SetVisibility(hidden and HIDDEN or ACTIVE)
    end)
    if not attached then
        pcall(function() new:RemoveFromParent() end)
        return false, "attachment failed: " .. tostring(why)
    end
    pcall(function() new.Font.Size = 17 end)
    pcall(function() new:SetShadowOffset({X=1.5,Y=1.5}) end)
    pcall(function() new:SetShadowColorAndOpacity({R=0,G=0,B=0,A=1}) end)
    pcall(function() new:SetColorAndOpacity({SpecifiedColor={R=0.82,G=0.96,B=0.88,A=1},ColorUseRule=0}) end)
    card, parent, owner, bound_view = new, panel, full(controller), widget
    note("attached " .. tostring(full(widget)) .. " panel=" .. tostring(kind))
    return true
end

local function ensure(controller, preferred)
    if not valid(controller) or not valid(member(function() return controller.Pawn end)) then
        return false, "no active pawn"
    end
    if valid(card) and valid(parent) and owner == full(controller) and visible_game_hud(bound_view, controller) then return true end
    if card then remove_card() end
    if visible_game_hud(preferred, controller) then return setup(preferred, controller) end
    local candidates = member(function() return FindAllOf("W_GameHUD_C") end)
    if type(candidates) ~= "table" then return false, "W_GameHUD_C not found" end
    local last = "no visible local W_GameHUD_C"
    for _, widget in ipairs(candidates) do
        if visible_game_hud(widget, controller) then
            local ok, why = setup(widget, controller)
            if ok then return true end
            last = why
        end
    end
    return false, last
end

local lang_ru = {
    ["Mod loaded. Press F8 for game status."] = "\208\156\208\190\208\180\032\208\183\208\176\208\179\209\128\209\131\208\182\208\181\208\189.\032F8\032\226\128\148\032\209\129\208\190\209\129\209\130\208\190\209\143\208\189\208\184\208\181\032\208\184\208\179\209\128\209\139.",
    ["HUD visible."] = "\208\152\208\189\208\180\208\184\208\186\208\176\209\130\208\190\209\128\032\208\178\208\186\208\187\209\142\209\135\209\145\208\189.",
    ["No target. Aim until the game's interaction prompt appears."] = "\208\157\208\181\209\130\032\209\134\208\181\208\187\208\184.\032\208\157\208\176\208\178\208\181\208\180\208\184\209\129\209\140\032\208\180\208\190\032\208\191\208\190\209\143\208\178\208\187\208\181\208\189\208\184\209\143\032\208\191\208\190\208\180\209\129\208\186\208\176\208\183\208\186\208\184\032\208\184\208\179\209\128\209\139.",
    ["Inventory locked."] = "\208\152\208\189\208\178\208\181\208\189\209\130\208\176\209\128\209\140\032\209\129\208\181\208\185\209\135\208\176\209\129\032\208\189\208\181\208\180\208\190\209\129\209\130\209\131\208\191\208\181\208\189.",
    ["Game could not read the interaction target."] = "\208\152\208\179\209\128\208\176\032\208\189\208\181\032\208\178\208\181\209\128\208\189\209\131\208\187\208\176\032\208\190\208\177\209\138\208\181\208\186\209\130\032\208\178\208\183\208\176\208\184\208\188\208\190\208\180\208\181\208\185\209\129\209\130\208\178\208\184\209\143.",
    ["The game declined the interaction."] = "\208\152\208\179\209\128\208\176\032\208\190\209\130\208\186\208\187\208\190\208\189\208\184\208\187\208\176\032\208\178\208\183\208\176\208\184\208\188\208\190\208\180\208\181\208\185\209\129\209\130\208\178\208\184\208\181.",
    ["Sent the normal interaction to the game."] = "\208\158\209\130\208\191\209\128\208\176\208\178\208\187\208\181\208\189\208\190\032\208\190\208\177\209\139\209\135\208\189\208\190\208\181\032\208\180\208\181\208\185\209\129\209\130\208\178\208\184\208\181\032\208\178\208\183\208\176\208\184\208\188\208\190\208\180\208\181\208\185\209\129\209\130\208\178\208\184\209\143.",
    ["No valid player coordinates."] = "\208\154\208\190\208\190\209\128\208\180\208\184\208\189\208\176\209\130\209\139\032\208\184\208\179\209\128\208\190\208\186\208\176\032\208\189\208\181\208\180\208\190\209\129\209\130\209\131\208\191\208\189\209\139.",
    ["Anomaly scan unavailable. Route safety is unknown."] = "\208\161\208\186\208\176\208\189\208\184\209\128\208\190\208\178\208\176\208\189\208\184\208\181\032\208\189\208\181\208\180\208\190\209\129\209\130\209\131\208\191\208\189\208\190.\032\208\145\208\181\208\183\208\190\208\191\208\176\209\129\208\189\208\190\209\129\209\130\209\140\032\208\188\208\176\209\128\209\136\209\128\209\131\209\130\208\176\032\208\189\208\181\208\184\208\183\208\178\208\181\209\129\209\130\208\189\208\176.",
    ["Loot scan unavailable. No items changed."] = "\208\161\208\186\208\176\208\189\208\184\209\128\208\190\208\178\208\176\208\189\208\184\208\181\032\208\187\209\131\209\130\208\176\032\208\189\208\181\208\180\208\190\209\129\209\130\209\131\208\191\208\189\208\190.\032\208\159\209\128\208\181\208\180\208\188\208\181\209\130\209\139\032\208\189\208\181\032\208\184\208\183\208\188\208\181\208\189\208\181\208\189\209\139.",
    ["Weight boost not connected to the game yet."] = "\208\163\208\178\208\181\208\187\208\184\209\135\208\181\208\189\208\184\208\181\032\208\191\208\181\209\128\208\181\208\189\208\190\209\129\208\184\208\188\208\190\208\179\208\190\032\208\178\208\181\209\129\208\176\032\208\191\208\190\208\186\208\176\032\208\189\208\181\032\208\191\208\190\208\180\208\186\208\187\209\142\209\135\208\181\208\189\208\190.",
}

local function format_status(tag, msg)
    local clean = tostring(msg):gsub("[%c]", " ")
    local key = tostring(tag or "status"):match("^F%d+") or "STATUS"
    local title = "[LUTMASTER]  " .. key
    if config.language == "ru" then
        return title .. "\n" .. (lang_ru[clean] or clean) .. "\nF4\032\208\148\208\181\208\185\209\129\209\130\208\178\208\184\208\181\032\194\183\032F6\032\208\161\208\186\208\176\208\189\032\194\183\032F7\032\208\162\208\190\209\135\208\186\208\176\032\194\183\032F8\032\208\161\209\130\208\176\209\130\209\131\209\129\032\194\183\032F11\032\208\155\209\131\209\130"
    end
    return title .. "\n" .. clean
        .. "\nF4  Interact   F6  Scan   F7  Save point   F8  Status   F11  Loot scan"
end

function M.show(controller, tag, msg, preferred)
    local ok, why = ensure(controller, preferred)
    if not ok then note(why); return false end
    local drawn, err = pcall(function()
        card:SetText(FText(format_status(tag,msg)))
        card:SetVisibility(hidden and HIDDEN or ACTIVE)
    end)
    if not drawn then note("display failed: " .. tostring(err)); return false end
    print("[LutMasterHUD] updated " .. tostring(tag) .. (hidden and " (hidden)" or "") .. "\n")
    return not hidden
end

function M.toggle(controller)
    hidden = not hidden
    M.show(controller, "visibility", hidden and "HUD hidden; Ctrl+Alt+H to show." or "HUD visible.")
end

local function show_when_ready(widget, attempt)
    ExecuteInGameThread(function()
        if not valid(widget) then return end
        local controller = member(function() return UEHelpers.GetPlayerController() end)
        if valid(controller) and valid(member(function() return controller.Pawn end)) then
            if M.show(controller, "startup", "Mod loaded. Press F8 for game status.", widget) then return end
        end
        if attempt < 2 and type(ExecuteWithDelay) == "function" then
            ExecuteWithDelay(900, function() show_when_ready(widget, attempt+1) end)
        end
    end)
end

function M.start()
    if type(NotifyOnNewObject) ~= "function" or type(ExecuteWithDelay) ~= "function" then return end
    local ok, why = pcall(NotifyOnNewObject, "/Script/UMG.UserWidget", function(widget)
        if classname(widget) == "W_GameHUD_C" then
            ExecuteWithDelay(700, function() show_when_ready(widget, 1) end)
        end
    end)
    if not ok then note("startup hook unavailable: " .. tostring(why)) end
end

return M
