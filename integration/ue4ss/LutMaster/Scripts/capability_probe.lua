-- Bounded read-only reflection. Does not call any discovered game function.
local M={}
local seen={}
local function get(fn)
    local ok,x=pcall(fn)
    if ok then return x end
end
local keys={"loot","inventory","transfer","money","weight","repair","durability",
            "buy","sell","trade","artifact","marker","waypoint","unload","disassembl"}
local function match(s)
    s=s:lower()
    for _,k in ipairs(keys) do
        if s:find(k,1,true) then return true end
    end
    return false
end
function M.inspect(obj)
    local cls=get(function()return obj:GetClass()end)
    local left=60
    for _=1,10 do
        local name=get(function()return cls:GetFullName()end)
        if type(name)~="string" or not name:find("/Script/Stalker2.",1,true) and not name:find("/Game/",1,true) then return end
        if not seen[name] then
            local ok=pcall(function()
                cls:ForEachFunction(function(f)
                    if left<=0 then return end
                    local n=get(function()return f:GetFName():ToString()end)
                    if type(n)~="string" or not match(n) then return end
                    local params={}
                    local ok=get(function()
                        f:ForEachProperty(function(pr)
                            if #params>=16 then return end
                            local pn=get(function()return pr:GetFName():ToString()end) or "?"
                            local pc=get(function()return pr:GetClass():GetFName():ToString()end) or "?"
                            params[#params+1]=pn..":"..pc
                        end)
                        return true
                    end)
                    local num=get(function()return f:GetNumParms()end)
                    if ok then num=tostring(#params).." ("..table.concat(params,",")..")" end
                    left=left-1
                    print("[LutMasterAPI] "..name.." "..n.." params="..tostring(num).."\n")
                end)
            end)
            if ok then seen[name]=true end
        end
        if left<=0 then return end
        cls=get(function()return cls:GetSuperStruct()end)
    end
end
function M.session(controller,pawn)
    M.inspect(pawn)
    M.inspect(controller)
    for _,class in ipairs({"W_Inventory_C","W_Trade_C"}) do
        local list=get(function()return FindAllOf(class)end) or {}
        for _,w in ipairs(list) do
            if get(function()return w:IsVisible()end)==true then M.inspect(w);break end
        end
    end
end
return M
