-- Direct sales start with a single cheap item. Only a verified engine payout
-- unlocks subsequent batches. An interrupted attempt stays locked on disk.
local native=require("native_inventory")
local rules=require("loot_rules")
local helpers=require("UEHelpers")
local M={}
local ok,path=pcall(function() return debug.getinfo(1,"S").source end)
local dir=ok and path:gsub("\\","/"):match("^@(.+)/[Ss]cripts/[^/]+$")
local permit=(dir or "ue4ss/Mods/LutMaster").."/cash-trial.txt"
local consumable={food=true,water=true,drink=true,energy=true,vodka=true,medkit=true,bandage=true,antirad=true}
local function read(fn)
    local success,v=pcall(fn)
    if success then return v end
    return nil
end

function M.state()
    return read(function()
        local f=assert(io.open(permit,"rb"))
        local line=f:read("*l")
        f:close()
        return line
    end)
end

local function transition(expected,record)
    return read(function()
        local f=assert(io.open(permit,"r+b"))
        if f:read("*l")~=expected then f:close();return false end
        assert(f:seek("set",0))
        assert(f:write(record,"\n"))
        assert(f:close())
        return M.state()==record
    end)==true
end

local function snapshot(inv,body,allow_menu)
    local seen={}
    local function collect(grid)
        if not grid or grid.truncated or grid.shown~=#grid.cards then return end
        local keys,rows={},{}
        for _,r in ipairs(grid.cards) do
            local key=rules.key(r)
            if not key or not r.uid or seen[r.uid] or not native.live(r) then return end
            seen[r.uid]=true
            rows[r.uid]=r
            keys[r.uid]=string.format("%d/%d/%s",r.uid,tonumber(r.count) or 1,key)
        end
        return keys,rows
    end
    if body=="backpack" then
        if not native.normal_backpack(inv,allow_menu) then return end
        local source,rows=collect(native.backpack(inv))
        if not source then return end
        local loot=native.loot(inv)
        local other={}
        if loot then
            other=collect(loot)
            if not other then return end
        end
        return source,other,rows
    end
    local source,rows=collect(native.loot(inv))
    local bag=collect(native.backpack(inv))
    if source and bag then return source,bag,rows end
end

local function same(a,b)
    if not a or not b then return false end
    for uid,key in pairs(a) do if b[uid]~=key then return false end end
    for uid in pairs(b) do if not a[uid] then return false end end
    return true
end

local function safe(r,item)
    if not r or r.quest or r.category~=item.category or rules.key(r)~=item.key
        or rules.excludes(r) or native.protected(r.widget) or (tonumber(r.count) or 1)~=item.count
        or r.category=="unknown" or r.category=="pda" then return false end
    return read(function()
        if r.widget.SlotState.Quest:IsVisible()~=false then return false end
        local count=r.widget.StackAmount
        if count:IsVisible()==false then return item.count==1 end
        return tonumber(count:GetText():ToString())==item.count
    end)==true
end

function M.prepare(inv,pawn,body,items,allow_menu)
    local state=M.state()
    if state~="verified" and state~="ready" or #items==0 then return end
    local first=state=="ready"
    if first and (#items~=1 or items[1].count~=1 or not consumable[items[1].category]) then return end
    local source,bag,rows=snapshot(inv,body,allow_menu)
    if not source or (first and not next(source,(next(source)))) then return end
    local money=read(function() return pawn:GetMoney() end)
    if type(money)~="number" or money%1~=0 or money<0 then return end
    local sum,n,seen=0,0,{}
    for _,item in ipairs(items) do
        local uid=item.uid
        if not uid or seen[uid] or uid%1~=0 or uid==0 or uid>2147483647 or uid< -2147483648
            or item.amount<1 or item.amount%1~=0 or not safe(rows[uid],item) then return end
        seen[uid]=true
        sum=sum+item.amount
        n=n+item.count
    end
    if money+sum>2147483647 then return end
    table.sort(items,function(a,b)return a.uid<b.uid end)
    return {state=state,items=items,body=body,source=source,bag=bag,money=money,amount=sum,count=n}
end

function M.matches(a,b)
    if not a or not b or a.state~=b.state or a.body~=b.body or a.money~=b.money
        or #a.items~=#b.items or not same(a.source,b.source) or not same(a.bag,b.bag) then return false end
    for i,item in ipairs(a.items) do
        local other=b.items[i]
        if item.uid~=other.uid or item.amount~=other.amount or item.category~=other.category then return false end
    end
    return true
end

function M.run(ticket,inv,pc,pawn,current,done)
    local world=read(function() return helpers.GetWorld() end)
    local lib=read(function() return helpers.GetKismetSystemLibrary() end)
    local index,paid,sold=1,0,0
    local finished=false
    local function finish(status)
        if finished then return end
        finished=true
        done(status,sold,paid)
    end
    if not world or not lib then finish("blocked");return end
    local function valid()
        return world:IsValid() and lib:IsValid() and pc:IsValid() and pawn:IsValid()
            and pc.Pawn:GetFullName()==pawn:GetFullName() and current()
            and pawn:GetMoney()==ticket.money+paid
    end
    local function later(fn)
        ExecuteWithDelay(100,function() ExecuteInGameThread(function()
            if not finished and not pcall(fn) then finish("uncertain") end
        end) end)
    end
    local function step()
        if not valid() then finish("blocked");return end
        local item=ticket.items[index]
        local source,bag,rows=snapshot(inv,ticket.body)
        if not same(source,ticket.source) or not same(bag,ticket.bag) or not safe(rows[item.uid],item) then
            finish("blocked");return
        end
        local r=rows[item.uid]
        native.describe(inv,r)
        if r.price~=item.price or r.durability~=item.condition then finish("blocked");return end
        local record=string.format("attempted uid=%d before=%d amount=%d",item.uid,ticket.money+paid,item.amount)
        if not transition(ticket.state,record) then finish("blocked");return end
        print("[LutMasterCash] "..record.."\n")
        lib:ExecuteConsoleCommand(world,string.format("XDestroyModel %d",item.uid),pc)
        local stable,checks=0,0
        local function verify()
            checks=checks+1
            if not valid() then finish("uncertain");return end
            local now,pack=snapshot(inv,ticket.body)
            if not now or not same(pack,ticket.bag) then finish("uncertain");return end
            local slot=now[item.uid]
            now[item.uid]=nil
            source[item.uid]=nil
            if not same(source,now) then finish("uncertain");return end
            stable=not slot and stable+1 or 0
            if stable>=3 then
                if M.state()~=record then finish("uncertain");return end
                pcall(function() pawn:ModifyMoney(item.amount) end)
                local after=pawn:GetMoney()
                print("[LutMasterCash] after="..tostring(after).."\n")
                if after~=ticket.money+paid+item.amount then finish("uncertain");return end
                paid,sold=paid+item.amount,sold+item.count
                if not transition(record,"verified") then finish("uncertain");return end
                ticket.source=source
                index=index+1
                if index>#ticket.items then finish("paid") else later(step) end
            elseif checks>=20 then finish("unconfirmed")
            else later(verify) end
        end
        later(verify)
    end
    if not pcall(step) then finish("uncertain") end
end
return M
