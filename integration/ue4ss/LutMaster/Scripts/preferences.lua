-- Shared with the installer. Read plain data only, never execute a settings file.
local config=require("config")
local keys=config.hotkeys
local M={names={"F8","INS","HOME","END","F3","NUM_ONE","NUM_TWO"}}
local labels={INS="Insert",HOME="Home",END="End",NUM_ONE="Num 1",NUM_TWO="Num 2"}
local ok,source=pcall(function() return debug.getinfo(1,"S").source end)
local dir=ok and source:gsub("\\","/"):match("^@(.+)/[Ss]cripts/[^/]+$")
local path=(dir or "ue4ss/Mods/LutMaster").."/preferences.ini"
local bound,callback={},nil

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
        if k=="language" and (v=="en" or v=="ru") then config.language=v end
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

local function activate(name)
    if not available(name) then return false end
    local code=Key[name]
    if not bound[name] then
        if type(IsKeyBindRegistered)=="function" then
            local known,taken=pcall(IsKeyBindRegistered,code,{})
            if known and taken then return false end
        end
        local registered,result=pcall(RegisterKeyBind,code,function()
            if M.key==name then callback(M.label()) end
        end)
        if not registered or result==false then return false end
        bound[name]=true
    end
    M.key=name
    keys.status=code
    return true
end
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
function M.next_key()
    local i=1
    while M.names[i]~=M.key do i=i+1 end
    for offset=1,#M.names-1 do
        if activate(M.names[(i-1+offset)%#M.names+1]) then return true end
    end
    return false
end

return M
