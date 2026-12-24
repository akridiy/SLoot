-- Shared with the installer. Read plain data only, never execute a settings file.
local config=require("config")
local keys=config.hotkeys
local M={names={"F8","INS","HOME","END","F3","F5","F9","F12","PAGE_UP","PAGE_DOWN","V","B","H","J","K","M","N","O","P","U","Y","NUM_ZERO","NUM_ONE","NUM_TWO","NUM_THREE","NUM_FOUR","NUM_FIVE","NUM_SIX","NUM_SEVEN","NUM_EIGHT","NUM_NINE"}}
local labels={INS="Insert",HOME="Home",END="End",PAGE_UP="PgUp",PAGE_DOWN="PgDn",NUM_ZERO="Num 0",NUM_ONE="Num 1",NUM_TWO="Num 2",NUM_THREE="Num 3",NUM_FOUR="Num 4",NUM_FIVE="Num 5",NUM_SIX="Num 6",NUM_SEVEN="Num 7",NUM_EIGHT="Num 8",NUM_NINE="Num 9"}
local ok,source=pcall(function() return debug.getinfo(1,"S").source end)
local dir=ok and source:gsub("\\","/"):match("^@(.+)/[Ss]cripts/[^/]+$")
local path=(dir or "ue4ss/Mods/LutMaster").."/preferences.ini"
local bound,callback,capture={},nil,nil

local function available(name)
    local code=Key[name]
    return code and code~=keys.interact and code~=keys.route_scan and code~=keys.set_target
        and code~=keys.boost and code~=keys.loot_scan
end
M.key="F8"
for _,name in ipairs(M.names) do
    if Key[name] and keys.status==Key[name] then M.key=name end
end
pcall(function()
    local f=io.open(path,"r")
    if not f then return end
    for line in f:lines() do
        local k,v=line:match("^%s*(%w+)%s*=%s*([%w_]+)%s*$")
        if k=="language" and (v=="en" or v=="ru" or v=="zh") then config.language=v end
        if k=="hotkey" then
            for _,name in ipairs(M.names) do
                if v==name and available(name) then M.key=name end
            end
        end
    end
    f:close()
end)

function M.save()
    local success=pcall(function()
        local f=assert(io.open(path,"w"))
        local written=f:write("language="..config.language.."\nhotkey="..M.key.."\n")
        local closed=f:close()
        assert(written and closed)
    end)
    if not success then print("[SLoot] Could not write preferences.ini\n") end
    return success
end
function M.label() return labels[M.key] or M.key end

local function bind_key(name)
    if not available(name) then return false end
    if bound[name] then return true end
    local code=Key[name]
    if type(IsKeyBindRegistered)=="function" then
        local known,taken=pcall(IsKeyBindRegistered,code,{})
        if known and taken then return false end
    end
    local registered,result=pcall(RegisterKeyBind,code,function()
        if capture then
            local selected=capture
            capture=nil
            M.key=name
            keys.status=code
            ExecuteInGameThread(function() selected(name) end)
        elseif M.key==name then callback(M.label()) end
    end)
    if not registered or result==false then return false end
    bound[name]=true
    return true
end
local function activate(name)
    if not bind_key(name) then return false end
    M.key=name
    keys.status=Key[name]
    return true
end
function M.capture(fn)
    if capture then capture=nil; return false end
    local any=false
    for _,name in ipairs(M.names) do if bind_key(name) then any=true end end
    if any then capture=fn end
    return any
end
function M.cancel_capture() capture=nil end
function M.bind(fn)
    callback=fn
    if activate(M.key) then return end
    for _,name in ipairs(M.names) do
        if activate(name) then
            print("[SLoot] Hotkey unavailable. Using "..M.label().."\n")
            return
        end
    end
    print("[SLoot] No available hotkey\n")
end
return M
