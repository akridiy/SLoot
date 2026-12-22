local picker=require("autoloot_picker")
local M={}
local function try(fn,...)
    local ok,x=pcall(fn,...)
    return ok and x or nil
end
local function key(t)return t.source.."\0"..t.uid end
local function same(a,b)
    return a and b and a.source==b.source and a.uid==b.uid and a.sku==b.sku
    and a.quantity==b.quantity and a.kg==b.kg and a.value==b.value and a.reason==b.reason
end
function M.new(adapter)
    assert(type(adapter)=="table")
    local self={state="closed",adapter=adapter}
    function self:open()
        if self.state=="uncertain" then return nil,"rescan_required" end
        local s=try(adapter.read)
        if not s then return nil,"inventory_unavailable" end
        local p,e=picker.plan(s,"needed")
        if not p then return nil,e end
        self.snapshot=s; self.revision=s.revision; self.selection={}; self.state="preview"; self.mode=nil; self.plan=nil
        return s
    end
    function self:choose(mode)
        if self.state~="preview" then return nil,"no_preview" end
        local p,e=picker.plan(self.snapshot,mode)
        if not p then return nil,e end
        self.mode=mode;self.selection={};self.plan=p
        for _,x in ipairs(p.items) do self.selection[key(x)]=true end
        return p
    end
    function self:toggle(source,uid)
        if self.state~="preview" or not self.mode or type(source)~="string" or type(uid)~="string" then return nil end
        local k=source.."\0"..uid
        local p=self.plan
        for _,x in ipairs(p.items) do
            if key(x)==k then self.selection[k]=not self.selection[k];return self.selection[k] end
        end
    end
    function self:confirm()
        if self.state~="preview" or not self.mode then return nil,"no_selection" end
        if type(adapter.precheck)~="function" or type(adapter.move_verified)~="function" then return nil,"game_transfer_unavailable" end
        local p=self.plan
        local picked={}
        for _,x in ipairs(p.items) do if self.selection[key(x)] then picked[#picked+1]=x end end
        if #picked==0 then return nil,"no_selection" end
        self.state="checking"
        local fresh=try(adapter.read)
        local q=fresh and picker.plan(fresh,self.mode)
        if not q or fresh.revision~=self.revision then self.state="closed";return nil,"preview_expired" end
        local live={}
        for _,y in ipairs(q.items) do live[key(y)]=y end
        for _,x in ipairs(picked) do
            if not same(x,live[key(x)]) or try(adapter.precheck,x,fresh.revision)~=true then
                self.state="closed";return nil,"preview_expired"
            end
        end
        self.state="applying"
        local moved={}
        for _,x in ipairs(picked) do
            local receipt=try(adapter.move_verified,x,fresh.revision)
            if type(receipt)~="table" or not picker.verify_transfer(x,receipt.before,receipt.after) then
                self.state="uncertain"
                return {moved=moved,uncertain=x,reason="unverified_transfer"}
            end
            moved[#moved+1]=x
        end
        self.state="complete"
        return {moved=moved}
    end
    return self
end
return M
