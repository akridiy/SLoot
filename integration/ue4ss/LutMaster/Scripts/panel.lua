-- LutMaster native inventory page. No viewport overlay, cursor or input-mode changes.
local bug=require("bug_report")
local config = require("config")
local prefs=require("preferences")
local native_inventory = require("native_inventory")
local autoloot = require("autoloot")
local rules=require("loot_rules")
local opt=config.loot_options
local trial=require("cash_trial")
local dropping=require("ground_drop")
local M = {}
local opened, root, inventory, layer, status_label, status_panel
local hidden_overlay, overlay_opacity, overlay_mode
local opening
local weapon_mode = "weapons_intact"
local busy, sale_busy = false, false
local slider_poll_gen = 0
local toast_root, toast_gen = nil, 0
local current_controller, current_pawn
local click_targets, refs = {}, {}
local current_status = {"",""}
local game_font
local recent_inventory
local ru = config.language == "ru"
local zh_cn = require("locale_zh")
local function tr(en, localized)
    if config.language == "zh" then return zh_cn[en] or en end
    return ru and localized or en
end
function M.category(row)
    return tr(row.category_en,row.category_ru) or tr("Item","Предмет")
end

-- SCraft's shared visual language: warm neutral metal, pale text, gold actions.
-- UMG expects linear RGB; use the same sRGB conversion as SCraft/ac_view.lua.
local function ink(hex,alpha)
    local function channel(i)
        local c=tonumber(hex:sub(i,i+1),16)/255
        return c<=.04045 and c/12.92 or ((c+.055)/1.055)^2.4
    end
    return {R=channel(1),G=channel(3),B=channel(5),A=alpha or 1}
end
local theme = {
    bg=ink("151613"), edge=ink("48463e"), edge_soft=ink("36352e"), cap=ink("31312c"),
    rail=ink("2b2a25"), raised=ink("393731"), slot_bg=ink("11120f"), slot_edge=ink("46443a"),
    text=ink("efe8d6"), dim=ink("bcb6a6"), amber=ink("ffbc49"), gauge=ink("bf8833"),
    empty=ink("20201b"), muted=ink("918e83"), sel_bg=ink("513a1a",.78), dump=ink("44251c"),
    selected=ink("513a1a"), active_line=ink("ffbc49"), take_hi=ink("513a1a"), danger=ink("f38a60"),
    clear=ink("000000",0)
}

local function get(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end
local function valid(obj)
    return obj~=nil and get(function() return obj:IsValid() end)==true
end
local function cls(obj)
    return valid(obj) and get(function() return obj:GetClass():GetFName():ToString() end)
end
local function full(obj)
    return valid(obj) and get(function() return tostring(obj:GetFullName()) end)
end
local function active_screen(inv, controller)
    if cls(inv)~="W_Inventory_C" or not valid(controller) then return false end
    local actual=get(function() return inv:GetOwningPlayer() end)
    if valid(actual) and full(actual)~=full(controller) then return false end
    if get(function() return inv:IsVisible() end)~=true then return false end
    local grid=get(function() return inv.InventoryWidget end)
    return valid(grid) and get(function() return grid:IsVisible() end)==true
end
local function find_inventory(controller)
    if active_screen(recent_inventory,controller) then return recent_inventory end
    local list=get(function() return FindAllOf("W_Inventory_C") end) or {}
    for _,v in ipairs(list) do
        if active_screen(v,controller) then recent_inventory=v;return v end
    end
end
local function create(class, outer)
    local type_=StaticFindObject("/Script/UMG."..class)
    assert(valid(type_), class.." missing")
    local obj=StaticConstructObject(type_,outer,0,0,0,nil,false,false,nil)
    assert(valid(obj), class.." construction failed")
    return obj
end
local function position(parent, child, x, y, w, h, z)
    local slot=parent:AddChildToCanvas(child)
    assert(valid(slot),"Canvas placement failed")
    slot:SetAnchors({Minimum={X=0,Y=0},Maximum={X=0,Y=0}})
    slot:SetAlignment({X=0,Y=0})
    slot:SetPosition({X=x,Y=y})
    slot:SetSize({X=w,Y=h})
    slot:SetZOrder(z or 0)
    return slot
end
local function rectangle(outer, canvas, x,y,w,h,color,z)
    local b=create("Border",outer)
    b:SetBrushColor(color)
    b:SetVisibility(3)
    local slot=position(canvas,b,x,y,w,h,z)
    return b,slot
end
-- Only use textures present in the original game. Failure leaves the existing
-- rectangular backdrop visible, never prevents opening or intercepts clicks.
local function skin_texture(outer,canvas,key,x,y,w,h,opacity,z)
    local cache=refs.skin_textures
    if not cache then cache={}; refs.skin_textures=cache end
    local asset=cache[key]
    if asset==false then return end
    if not valid(asset) then
        local path="/Game/GameLite/FPS_Game/UIRemaster/UITextures/Inventory/"..key.."."..key:match("[^/]+$")
        asset=get(function()
            local t=StaticFindObject(path)
            if cls(t)=="Texture2D" then return t end
            if type(LoadAsset)=="function" then
                local loaded=LoadAsset(path)
                if cls(loaded)=="Texture2D" then return loaded end
            end
        end)
        cache[key]=asset or false
        if not asset then return end
    end
    local image
    local ok,slot=pcall(function()
        image=create("Image",outer)
        image:SetVisibility(3) -- HitTestInvisible
        image:SetBrushFromTexture(asset,false)
        image:SetRenderOpacity(opacity)
        return position(canvas,image,x,y,w,h,z)
    end)
    if ok then return slot end
    if valid(image) then pcall(function() image:RemoveFromParent() end) end
end
function M.skin_frame(outer,canvas,x,y,w,h,header)
    local dir="Inventory/T_inventory_background_"
    local body=skin_texture(outer,canvas,dir.."center_for_tile",x+8,y+header,w-16,h-header-12,.52,2)
    local l=skin_texture(outer,canvas,dir.."left",x,y+header,8,h-header-12,.88,2)
    local r=skin_texture(outer,canvas,dir.."right",x+w-8,y+header,8,h-header-12,.88,2)
    local bottom=skin_texture(outer,canvas,dir.."bottom",x,y+h-12,w,12,.90,2)
    skin_texture(outer,canvas,dir.."title",x,y,w,header,.72,3)
    return function(height)
        -- Only our own decoration resizes. No native inventory widgets change.
        local body_h=math.max(1,height-header-12)
        for _,entry in ipairs({{body,w-16},{l,8},{r,8}}) do
            if valid(entry[1]) then pcall(function() entry[1]:SetSize({X=entry[2],Y=body_h}) end) end
        end
        if valid(bottom) then pcall(function() bottom:SetPosition({X=x,Y=y+height-12}) end) end
    end
end

local function style_label(t,value,size,color, wrap)
    t:SetText(FText(value))
    t:SetColorAndOpacity({SpecifiedColor=color,ColorUseRule=0})
    local font=t.Font
    if font and config.language~="zh" then pcall(function()
        local face=size>=13 and refs.heading or refs.body_face
        if face and valid(face.FontObject) then
            t.Font.FontObject=face.FontObject
            t.Font.TypefaceFontName=face.TypefaceFontName
        elseif valid(game_font) then t.Font.FontObject=game_font end
    end) end
    if font then pcall(function() t.Font.Size=size; t:SetFont(t.Font) end) end
    if wrap then t:SetAutoWrapText(true) end
    t:SetVisibility(3)
end
local function label(outer, canvas, x,y,w,h,value,size,color,wrap)
    local t=create("TextBlock",outer)
    style_label(t,value,size,color,wrap)
    position(canvas,t,x,y,w,h,4)
    return t
end
local function tone(b,color)
    local trim=refs.trims and refs.trims[b]
    if trim then
        local ink=color==theme.take_hi and theme.amber or color==theme.selected and theme.active_line
            or color==theme.dump and theme.danger or color==theme.slot_bg and theme.empty or theme.edge
        trim:SetBrushColor(ink)
    end
    b:SetBackgroundColor(color)
end

local function dress_button(outer,canvas,b,x,y,w,h,color)
    if color==theme.clear or not refs.trims then return end
    if w>=100 and h>=30 then
        local trim=rectangle(outer,canvas,x+2,y+h-3,w-4,2,theme.edge,10)
        refs.trims[b]=trim
        if (w==244 and h>=40) or (y==372 and h==40) then
            local style=get(function() return inventory.ButtonTakeAllItems.WidgetStyle end)
            if style and valid(get(function() return style.Normal.ResourceObject end)) then
                pcall(function() b:SetStyle(style) end)
            end
        end
    end
end

local function button(outer, canvas, x,y,w,h,caption, callback, color, font_size)
    local b=create("Button",outer)
    pcall(function() b.IsFocusable=false end)
    dress_button(outer,canvas,b,x,y,w,h,color)
    tone(b,color or theme.raised)
    local l=create("TextBlock",outer)
    style_label(l,caption,font_size or 12,theme.text,false)
    pcall(function() l:SetJustification(1) end)
    b:SetContent(l)
    -- Optical centre of the condensed game's multiplication glyph.
    if caption=="×" then l:SetRenderTranslation({X=0,Y=-7}) end
    pcall(function() l.Slot:SetPadding({Left=1,Top=0,Right=1,Bottom=0}) end)
    b:SetVisibility(0)
    local placed=position(canvas,b,x,y,w,h,8)
    click_targets[#click_targets+1]={button=b,canvas=canvas,go=callback}
    return b,l,placed
end
local function play_game_sound(state)
    local pawn=current_pawn
    if not valid(pawn) then return end
    local unwrap=require("utils").unwrap_obj
    local sounds=unwrap(get(function() return pawn.PlayerItemSounds end))
    if not sounds then
        for _,asset in ipairs(FindAllOf("PlayerItemsSounds") or {}) do
            if valid(get(function() return asset.SFXPickUp end)) then sounds=asset; break end
        end
    end
    if not sounds then return end
    local event
    if state=="opened" then event=sounds.SFXPickUpCloth
    elseif state=="closed" then event=sounds.SFXDrop
    else event=sounds.SFXPickUp end
    if not valid(event) then event=sounds.SFXPickUp end
    if not valid(event) then return end
    local ak=StaticFindObject("/Script/AkAudio.Default__AkGameplayStatics")
    if not valid(ak) then return end
    local id=ak:PostEventAtLocation(event,pawn:K2_GetActorLocation(),pawn:K2_GetActorRotation(),pawn)
    if id~=0 and id~=false then return full(event) end
end
local function signal(state)
    local event=state~="blocked" and get(function() return play_game_sound(state) end)
    print("[LutMasterUI] event="..state.." native="..tostring(event or "silent").."\n")
end
local function close(audible,keep_source)
    prefs.cancel_capture()
    local was_open=opened
    opened=false
    if not keep_source then autoloot.clear_source() end
    if refs.collect_report then bug.finish(refs.collect_report,true); refs.collect_report=nil end
    busy=false
    slider_poll_gen = slider_poll_gen + 1
    game_font=nil
    if valid(hidden_overlay) then
        pcall(function() hidden_overlay:SetRenderOpacity(overlay_opacity or 1.0) end)
    end
    if overlay_mode and valid(hidden_overlay) then
        pcall(function()
            if hidden_overlay:GetVisibility()==3 then hidden_overlay:SetVisibility(overlay_mode) end
        end)
    end
    hidden_overlay, overlay_opacity, overlay_mode = nil, nil, nil
    if valid(root) then pcall(function() root:RemoveFromParent() end) end
    if valid(_G.LutMasterPanelRoot) and _G.LutMasterPanelRoot ~= root then
        pcall(function() _G.LutMasterPanelRoot:RemoveFromParent() end)
    end
    _G.LutMasterPanelRoot = nil
    root, inventory, layer, status_label, status_panel=nil,nil,nil,nil,nil
    click_targets, refs={},{}
    if audible and was_open then signal("closed") end
    current_controller, current_pawn=nil,nil
end
local function trim(x)
    local out={}
    for char in tostring(x):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
       out[#out+1]=char
       if #out>=240 then break end
    end
    return table.concat(out):gsub("[%z\1-\9\11-\31]"," ")
end
local function update_status()
    if not valid(status_panel) or not valid(status_label) then return end
    status_panel:SetText(FText(current_status[1]))
    status_label:SetText(FText(trim(current_status[2])))
end
local function safe_parent(inv)
    local tree=get(function() return inv.WidgetTree end)
    local p=valid(tree) and get(function() return tree.RootWidget end)
    local kind=cls(p)
    if kind=="Overlay" or kind=="CanvasPanel" then return p,kind,tree end
    local player=get(function() return inv.InventoryWidget end)
    p=valid(player) and get(function() return player:GetParent() end)
    kind=cls(p)
    if kind=="Overlay" or kind=="CanvasPanel" then return p,kind,valid(tree) and tree or inv end
end


local gallery, cursor= {},1
local chosen_slots = {}
local last_bodies = {}
local radar_bodies = {}
local PAGE=6
local RADAR_X, RADAR_Y, RADAR_SIZE, RADAR_MAX_BLIPS = 410, 58, 160, 24
local RADAR_CX, RADAR_CY = RADAR_X + RADAR_SIZE/2, RADAR_Y + RADAR_SIZE/2
local RADAR_HALF = RADAR_SIZE/2 - 14
local RADAR_RING_SEGMENTS = 48
local radar_scan_r = 0
local radar_colors = {
    bg={R=.008,G=.009,B=.007,A=1},
    grid={R=.062,G=.061,B=.048,A=.6},
    zone=theme.gauge,
    zone_fill={R=0.95,G=0.68,B=0.28,A=0.07},
    player={R=0.98,G=0.95,B=0.86,A=1.0},
    loot=theme.amber,
    empty={R=0.62,G=0.64,B=0.58,A=1.0},
    unknown=theme.dim,
    outside={R=0.34,G=0.36,B=0.32,A=0.65},
}
local RADIUS_STEPS = {5, 10, 15, 20, 30, 50, 75, 100}
local loot_radius = 100
do
    local cfg_r = tonumber(config.loot_options and config.loot_options.radius)
    if cfg_r and cfg_r >= 5 and cfg_r <= 100 then loot_radius = math.floor(cfg_r) end
end
local function get_player_yaw()
    local rot = current_controller and get(function() return current_controller:GetControlRotation() end)
    if rot and type(rot.Yaw) == "number" then return rot.Yaw end
    rot = current_pawn and get(function() return current_pawn:K2_GetActorRotation() end)
    if rot and type(rot.Yaw) == "number" then return rot.Yaw end
    return 0
end

local function enable(b,l,on,color)
    on=not not on
    if not valid(b) then return end
    refs.disabled[b]=not on
    tone(b,on and (color or theme.raised) or theme.slot_bg)
    l:SetColorAndOpacity({SpecifiedColor=on and theme.text or theme.muted,ColorUseRule=0})
    pcall(function() b:SetIsEnabled(on) end)
end

local function set_button_visible(b,show)
    b:SetVisibility(show and 0 or 1)
    local line=refs.trims[b]
    if line then line:SetVisibility(show and 3 or 1) end
end

local function items_for(body)
    if refs.source and refs.source.id==body.id then return refs.local_rows end
    return refs.known and refs.known[body.id]
end

local function preview(mode)
    local count,kg,known,done=0,0,true,true
    local budget=rules.budget(native_inventory.weight(inventory))
    for _,body in ipairs(last_bodies) do
        local here=refs.source and refs.source.id==body.id
        if not refs.single or here then
            local list=items_for(body)
            if not list then done=false
            else
                for _,item in ipairs(list) do
                    if autoloot.wanted(item,mode,refs.need) and rules.reserve(budget,item.kg,item) then
                        count=count+(tonumber(item.count) or 1)
                        if item.kg then kg=kg+item.kg else known=false end
                    end
                end
            end
        end
    end
    local suffix=""
    if count>0 then
        suffix=string.format(tr("%d pcs.","%d шт."),count)
        if known then
            local weight=string.format("%.2f",kg):gsub("0$","")
            suffix=suffix.." · "..(ru and weight:gsub("%.",",") or weight)..tr(" kg"," кг")
        end
        if not done then suffix=suffix.." +" end
    elseif not done then suffix=""
    elseif budget.reason then suffix=budget.reason=="limit" and tr("Limit","Лимит веса") or tr("No weight","Вес неизвестен")
    else suffix=tr("0 pcs.","0 шт.") end
    return (count>0 or not done) and not (refs.source and refs.source.stash),suffix
end

local function selection_preview()
    local budget=rules.budget(native_inventory.weight(inventory))
    local amount,total,known=0,0,true
    local focused=0
    for i,row in ipairs(gallery) do
        if chosen_slots[i] and not rules.excludes(row) then
            local remaining=tonumber(chosen_slots[i]) or tonumber(row.count) or 1
            for _,part in ipairs(row.parts or {row}) do
                local count=tonumber(part.count) or 1
                local n=math.min(remaining,count)
                local weight=part.kg and part.kg*n/count
                if rules.reserve(budget,weight,part) then
                    amount=amount+n
                    if refs.focus==i then focused=focused+n end
                    if weight then total=total+weight else known=false end
                end
                remaining=remaining-n
                if remaining<=0 then break end
            end
        end
    end
    local text=string.format(tr("TAKE  %d pcs.","ВЗЯТЬ  %d шт."),amount)
    if known and amount>0 then
        local kg=string.format("%.2f",total):gsub("0$","")
        text=text.."\n"..(ru and kg:gsub("%.",",") or kg)..tr(" kg"," кг")
    end
    return amount,text,focused,budget.reason
end

local function refresh_actions()
    if not refs.categories then return end
    for _,c in ipairs(refs.categories) do
        local on,detail=preview(c.mode or weapon_mode)
        enable(c.b,c.l,on)
        c.l:SetText(FText(detail~="" and c.title.."\n"..detail or c.title))
    end
    local stash=refs.source and refs.source.stash
    local eligible=preview("raid")
    if stash then
        eligible=false
        for _,item in ipairs(refs.local_rows) do
            if autoloot.wanted(item,"raid",refs.need) then eligible=true; break end
        end
    end
    enable(refs.run_button,refs.run,eligible)
    local unloadable=preview("unload")
    enable(refs.unload,refs.unload_label,unloadable and not opt.smart_weight and not opt.limit_weight,theme.rail)
    local here=refs.source and not refs.source.stash and autoloot.reachable(current_pawn,refs.source.actor,loot_radius)
    enable(refs.dump_btn,refs.dump_lbl,here,theme.dump)
    enable(refs.basic_dump,refs.basic_dump_text,here,theme.dump)
    local active=here and autoloot.current_body(current_pawn,inventory)
    local dump_here=active and refs.source.id==active.id
    refs.dump_available=dump_here and true or false
    refs.layout_drop(refs.dump_available)
    set_button_visible(refs.dump_btn,dump_here and not refs.editing and not refs.ground_menu)
    set_button_visible(refs.basic_dump,dump_here and not refs.ground_menu)
    refs.dump_note:SetVisibility(dump_here and not refs.ground_menu and not refs.drop_menu and 3 or 1)
    refs.dump_note:SetText(FText(here and tr("Protected items stay with you","Защищённые вещи останутся у вас")
        or tr("Open a body to transfer items","Для переноса откройте тело")))
    refs.scope_names[1]:SetText(FText(stash and tr("Personal stash","Личный ящик") or tr("This body","Это тело")))
    for i,b in ipairs(refs.scopes) do
        local available=(i==1 and here) or (i==2 and #last_bodies>0 and not stash)
        enable(b,refs.scope_names[i],available,(i==1)==refs.single and theme.selected or theme.rail)
    end
    local count=0
    for _,b in ipairs(last_bodies) do
        local list=items_for(b)
        if not list or #list>0 then count=count+1 end
    end
    refs.context:SetText(FText(string.format(tr("Bodies  %d","Тел  %d"),count)))
    local selected=next(chosen_slots) or rules.query~=""
    local enabled=preview("all")
    if selected then enabled=#gallery>0 and (refs.records or here or refs.source and refs.source.stash) end
    if stash and not selected then enabled=eligible end
    if next(chosen_slots) then
        local n,caption,accepted,reason=selection_preview()
        local k=refs.focus
        local row=k and chosen_slots[k] and gallery[k]
        local count=row and tonumber(row.count)
        if count and count>1 then
            local requested=tonumber(chosen_slots[k]) or count
            local hint=string.format(tr("Quantity (of %d)","Количество из %d"),count)
            if accepted<requested and reason then
                hint=reason=="unknown" and tr("Unknown weight","Вес неизвестен")
                    or string.format(tr("Weight fits %d of %d","По весу %d из %d"),accepted,requested)
            end
            refs.amount_title:SetText(FText(hint))
        end
        refs.take_label:SetText(FText(caption))
        enabled=enabled and n>0
    end
    enable(refs.take_btn,refs.take_label,enabled,theme.take_hi)
end

-- Keep distinct hit areas for bodies clustered near the player.
local function place_marker(used,x,y)
    local dx,dy=x-RADAR_CX,y-RADAR_CY
    local d=math.max(1,math.sqrt(dx*dx+dy*dy))
    for n=0,64 do
        local r=8*math.sqrt(n)
        local px=math.floor(x+math.cos(n*2.4)*r)
        local py=math.floor(y+math.sin(n*2.4)*r)
        if n<4 and d<20 then
            px=math.floor(RADAR_CX+(22+21*n)*dx/d)
            py=math.floor(RADAR_CY+(22+21*n)*dy/d)
        end
        local clear=math.abs(px-RADAR_CX)<RADAR_HALF+4 and math.abs(py-RADAR_CY)<RADAR_HALF+4
        for _,p in ipairs(used) do
            if math.abs(p.x-px)<36 and math.abs(p.y-py)<20 then clear=false; break end
        end
        if clear then
            used[#used+1]={x=px,y=py}
            return px,py
        end
    end
    return x,y
end

local function update_radar()
    if not opened or not refs.radar_blips then return end
    -- Scale view slightly beyond active radius so corpses outside the zone stay visible for comparison.
    local view_r = math.min(100, math.max(20, loot_radius * 1.45))
    local scale = RADAR_HALF / math.max(1, view_r)
    local zone_half = math.max(10, math.min(RADAR_HALF, math.floor(loot_radius * scale)))
    if refs.zone_ring then
        for si = 1, RADAR_RING_SEGMENTS do
            local seg = refs.zone_ring[si]
            local ang = (si - 1) * (2 * math.pi / RADAR_RING_SEGMENTS)
            local px = math.floor(RADAR_CX + math.cos(ang) * zone_half)
            local py = math.floor(RADAR_CY + math.sin(ang) * zone_half)
            seg.slot:SetPosition({X=px - 1, Y=py - 1})
        end
    end
    local yaw_rad = math.rad(get_player_yaw())
    local cos_y, sin_y = math.cos(yaw_rad), math.sin(yaw_rad)
    local list = #radar_bodies > 0 and radar_bodies or last_bodies
    local radar_visible=#list>0
    for _,widget in ipairs(refs.radar_decoration or {}) do widget:SetVisibility(radar_visible and 3 or 1) end
    for _,segment in ipairs(refs.zone_ring or {}) do segment.border:SetVisibility(radar_visible and 3 or 1) end
    if valid(refs.radar_empty) then refs.radar_empty:SetVisibility(radar_visible and 1 or 3) end
    local used={{x=RADAR_CX,y=RADAR_CY}}
    for i = 1, RADAR_MAX_BLIPS do
        local bl = refs.radar_blips[i]
        local b = list[i]
        if bl and b and b.dx ~= nil and b.dy ~= nil then
            local fwd = b.dx * cos_y + b.dy * sin_y
            local right = -b.dx * sin_y + b.dy * cos_y
            local sx = right * scale
            local sy = -fwd * scale
            local mag = math.sqrt(sx*sx + sy*sy)
            if mag > RADAR_HALF then
                local k = RADAR_HALF / mag
                sx, sy = sx * k, sy * k
            end
            local px = math.floor(RADAR_CX + sx)
            local py = math.floor(RADAR_CY + sy)
            local in_zone = (b.distance or 999) <= loot_radius
            local records=items_for(b)
            local cnt=records and #records
            local wanted=0
            for _,item in ipairs(records or {}) do
                if autoloot.wanted(item,rules.query~="" and "search" or rules.profile,refs.need) then wanted=wanted+1 end
            end
            local col = radar_colors.outside
            local txt = ""
            if in_zone then
                if cnt ~= nil then
                    txt = tostring(cnt)
                    if wanted>0 then
                        col=radar_colors.loot
                        txt="+"..wanted
                    elseif cnt==0 then col=radar_colors.empty
                    else col=radar_colors.outside end
                else
                    txt = "?"
                    col = radar_colors.unknown
                end
            else
                txt = #list <= 8 and string.format(tr("%.0fm","%.0fм"), b.distance or 0) or ""
            end
            if cnt==0 then txt=""; col=radar_colors.outside
            elseif in_zone then
                if (b.dz or 0)>0.8 then txt=txt.."↑" elseif (b.dz or 0)<-0.8 then txt=txt.."↓" end
            end
            if in_zone and cnt~=0 then px,py=place_marker(used,px,py) end
            bl.body=b
            bl.hit_slot:SetPosition({X=px-9,Y=py-9})
            bl.hit:SetVisibility(in_zone and cnt~=0 and 0 or 1)
            local dsz = in_zone and cnt~=0 and 10 or 5
            bl.dot:SetBrushColor(col)
            bl.dot_slot:SetPosition({X=px - math.floor(dsz/2), Y=py - math.floor(dsz/2)})
            bl.dot_slot:SetSize({X=dsz, Y=dsz})
            bl.dot:SetVisibility(3)
            bl.lbl:SetText(FText(txt))
            bl.lbl:SetColorAndOpacity({SpecifiedColor=col,ColorUseRule=0})
            local lbl_ox = px>RADAR_CX+64 and -36 or math.floor(dsz/2) + 4
            local lbl_oy = -9
            if math.abs(sx) < 12 and math.abs(sy) < 12 then
                lbl_ox = 10
                lbl_oy = -16
            end
            bl.lbl_slot:SetPosition({X=px + lbl_ox, Y=py + lbl_oy})
            bl.lbl:SetVisibility(3)
        elseif bl then
            bl.hit:SetVisibility(1)
            bl.dot:SetVisibility(1)
            bl.lbl:SetVisibility(1)
        end
    end
end
local read_gallery, show_details, apply_radius_value
local function step_radius(dir)
    local best_i = 1
    local best_d = 9999
    for i, v in ipairs(RADIUS_STEPS) do
        local d = math.abs(v - loot_radius)
        if d < best_d then best_d = d; best_i = i end
    end
    local next_i = math.max(1, math.min(#RADIUS_STEPS, best_i + dir))
    apply_radius_value(RADIUS_STEPS[next_i], false)
    if valid(refs.radius_slider) then
        pcall(function() refs.radius_slider:SetValue(loot_radius) end)
    end
end
local function refilter_bodies()
    local bodies = {}
    for _, b in ipairs(radar_bodies) do
        if (b.distance or 999) <= loot_radius then bodies[#bodies+1] = b end
    end
    last_bodies = bodies
    return bodies
end
apply_radius_value = function(val, silent)
    local r = math.max(5, math.min(100, math.floor((tonumber(val) or loot_radius) + 0.5)))
    if r == loot_radius then return end
    loot_radius = r
    config.loot_options.radius=r
    if valid(refs.radius_label) then
        refs.radius_label:SetText(FText(string.format(tr("%d m","%d м"), loot_radius)))
    end
    if opened and not busy then
        if loot_radius > radar_scan_r then
            radar_scan_r = math.min(100, loot_radius * 2)
            radar_bodies = autoloot.find_nearby_bodies(current_pawn, radar_scan_r, current_controller)
        end
        local bodies = refilter_bodies()
        refs.context:SetText(FText(string.format(tr("Bodies  %d","Тел  %d"),#bodies)))
        if refs.records then refs.filter() else show_details() end
        refs.pending_radius = loot_radius
        refs.ground_hdr:SetText(FText(tr("On ground  …","На земле  …")))
        if not silent then
            M.result(tr("RADIUS","РАДИУС"),string.format(tr("In %d m: %d of %d bodies","В %d м: %d из %d трупов"),loot_radius,#last_bodies,#radar_bodies))
        end
    end
end
local create_panel, gallery_display
local function poll_slider(gen, missed)
    if gen ~= slider_poll_gen or not opened then return end
    if not valid(current_controller) or not valid(current_pawn) then close(); return end
    if not active_screen(inventory, current_controller) then
        missed = (missed or 0) + 1
        if missed >= 3 and (not busy or missed>=(refs.ground_grace or 10)) then
            local fresh = find_inventory(current_controller)
            local ctrl, pwn, status = current_controller, current_pawn, current_status
            local advanced=refs.advanced
            close()
            if fresh then
                local ok, err = pcall(create_panel, fresh, ctrl, pwn)
                if ok then
                    if advanced then refs.view(true) end
                    current_status = status; update_status()
                else close(); print("[LutMasterPanel] reattach failed: "..tostring(err).."\n") end
            end
            return
        end
    else
        missed = 0
        if not busy and not refs.source and (autoloot.current_body(current_pawn,inventory) or autoloot.stash(current_pawn))
            and native_inventory.loot(inventory) then refs.pending_refresh=true end
        if refs.pending_refresh and not busy then
            refs.pending_refresh = nil
            chosen_slots = {}
            gallery_display(true)
        end
    end
    if missed==0 and not busy then
        if refs.advanced then
            if refs.read_query then refs.read_query() end
            if refs.read_amount then refs.read_amount(true) end
        else
            refs.commit_limit(true)
        end
    end
    local pending = refs.pending_radius
    if refs.advanced and missed == 0 and not busy and valid(refs.radius_slider) then
        local v = get(function() return refs.radius_slider:GetValue() end)
        if type(v) == "number" then apply_radius_value(v, true) end
    end
    if pending and pending == refs.pending_radius and missed == 0 and not busy then
        refs.update_ground_counter()
    end
    ExecuteWithDelay(120, function()
        ExecuteInGameThread(function() poll_slider(gen, missed) end)
    end)
end
read_gallery = function()
    local scan_r = math.min(100, math.max(40, loot_radius * 2))
    radar_scan_r = scan_r
    local found=autoloot.find_nearby_bodies(current_pawn,scan_r,current_controller)
    radar_bodies=found
    local bodies = refilter_bodies()
    refs.context:SetText(FText(string.format(tr("Bodies  %d","Тел  %d"),#bodies)))
    local snapshot=native_inventory.loot(inventory)
    refs.source=snapshot and (autoloot.stash(current_pawn) or autoloot.current_body(current_pawn,inventory) or refs.source) or nil
    refs.local_rows=snapshot and snapshot.cards or {}
    for _,row in ipairs(refs.local_rows) do if not row.kg then native_inventory.describe(inventory,row) end end
    if refs.source and refs.records then
        local body=refs.source
        for _,b in ipairs(last_bodies) do if b.id==body.id then body=b;break end end
        refs.records[body.id]=rules.record(refs.local_rows,body,1)
    end
    refs.filter()
end
local function fit_image_in_box(img, tex, box_x, box_y, box_w, box_h, fallback_size)
    if not valid(img) then return end
    local slot = get(function() return img.Slot end)
    if not valid(slot) then return end
    local tw = valid(tex) and tonumber(get(function() return tex:Blueprint_GetSizeX() end)) or nil
    local th = valid(tex) and tonumber(get(function() return tex:Blueprint_GetSizeY() end)) or nil
    if (not tw or not th or tw <= 0 or th <= 0) and fallback_size then
        tw = tonumber(fallback_size.X)
        th = tonumber(fallback_size.Y)
    end
    local fw, fh = box_w, box_h
    if tw and th and tw > 0 and th > 0 then
        local scale = math.min(box_w / tw, box_h / th)
        fw = math.max(8, math.floor(tw * scale + 0.5))
        fh = math.max(8, math.floor(th * scale + 0.5))
    end
    local ox = math.floor(box_x + (box_w - fw) / 2)
    local oy = math.floor(box_y + (box_h - fh) / 2)
    pcall(function()
        slot:SetPosition({X=ox, Y=oy})
        slot:SetSize({X=fw, Y=fh})
    end)
end
local function apply_icon(img, row, box_x, box_y, box_w, box_h)
    if not valid(img) or not row then return false end
    local used_tex = nil
    local ok = false
    -- Resolve Texture2D fresh by path (never dereference dangling cross-corpse UObjects).
    if type(row.icon_path) == "string" and row.icon_path ~= "" then
        local resolved = get(function() return StaticFindObject(row.icon_path) end)
        if valid(resolved) and cls(resolved) == "Texture2D" then
            ok = pcall(function() img:SetBrushFromTexture(resolved, false) end)
            if ok then used_tex = resolved end
        end
    end
    if not ok and valid(row.real_tex) and cls(row.real_tex) == "Texture2D" then
        ok = pcall(function() img:SetBrushFromTexture(row.real_tex, false) end)
        if ok then used_tex = row.real_tex end
    elseif not ok and valid(row.texture) then
        if row.icon_class == "Texture2D" then
            ok = pcall(function() img:SetBrushFromTexture(row.texture, false) end)
            if ok then used_tex = row.texture end
        elseif row.icon_class == "MaterialInstanceDynamic" or row.icon_class == "MaterialInstanceConstant" or row.icon_class == "Material" then
            ok = pcall(function() img:SetBrushFromMaterial(row.texture) end)
        end
    end
    if not ok and row.brush then
        ok = pcall(function() img:SetBrush(row.brush) end)
    end
    if ok and box_x and box_y and box_w and box_h then
        fit_image_in_box(img, used_tex, box_x, box_y, box_w, box_h, row.size)
    end
    return ok
end
local cond_colors = {
    broken  = {R=0.88, G=0.18, B=0.16, A=1.0},
    damaged = {R=0.95, G=0.68, B=0.22, A=1.0},
    good    = {R=0.32, G=0.78, B=0.40, A=1.0},
}
local function cond_text_and_color(row)
    if not row or (row.category ~= "weapon" and row.category ~= "armor") then return nil, nil end
    local k = row.condition_kind or (row.broken and "broken" or "good")
    if k == "broken" then
        return tr("BROKEN","СЛОМАНО"), cond_colors.broken
    elseif k == "damaged" then
        return tr("DAMAGED","ПОВРЕЖДЕНО"), cond_colors.damaged
    else
        return tr("INTACT","ЦЕЛОЕ"), cond_colors.good
    end
end
show_details = function()
    if valid(refs.take_label) then
        refs.take_label:SetText(FText(rules.query~="" and tr("TAKE SHOWN","ВЗЯТЬ ИЗ СПИСКА")
            or refs.source and refs.source.stash and tr("RESTOCK","ДОБРАТЬ ДО НОРМЫ")
            or tr("COLLECT ALL","СОБРАТЬ ВСЁ")))
    end
    if valid(refs.selection) then
        local count=0
        for _,row in ipairs(gallery) do count=count+(tonumber(row.count) or 1) end
        refs.selection:SetText(FText(#gallery==0 and tr("No items","Нет предметов")
            or string.format(tr("%d types · %d pcs.","%d видов · %d шт."),#gallery,count)))
    end
    refresh_actions()
    update_radar()
end
local function item_name(row)
    local name=row.title
    if not name or name=="" then
        name=M.category(row)
        if row.category=="ammo" then
            local variant=(row.icon_full or ""):match("_([%a]+)$")
            name=(rules.caliber(row.icon_full) or name):gsub("^(%d)(%d%d)x",ru and "%1,%2x" or "%1.%2x")
                ..(variant and " "..variant:upper() or "")
        end
    end
    return name
end
local function short_name(name)
    local chars={}
    for ch in name:gmatch("[^\128-\191][\128-\191]*") do
        chars[#chars+1]=ch
        if #chars>20 then return table.concat(chars,"",1,19).."…" end
    end
    return name
end
local function money_text(price)
    if not price then return "—" end
    local s=tostring(math.floor(price+0.5))
    return (s:reverse():gsub("(%d%d%d)","%1 "):reverse():gsub("^ ",""))
end
gallery_display = function(rescan)
    if not opened or busy or not refs.context or not refs.tiles then return end
    if rescan then read_gallery(); return end
    local pages=math.max(1,math.ceil(#gallery/PAGE))
    for i,c in ipairs(refs.tiles) do
        local k=(cursor-1)*PAGE+i
        local row=gallery[k]
        if row then
            c.button:SetVisibility(0)
            c.edge:SetVisibility(3); c.surface:SetVisibility(3)
            if apply_icon(c.icon, row, c.ix, c.iy, c.iw, c.ih) then
                c.icon:SetVisibility(3)
            else
                c.icon:SetVisibility(1)
            end
            local name=item_name(row)
            c.fallback:SetText(FText((rules.excludes(row) and "× " or "")..short_name(name)))
            c.fallback:SetVisibility(3)
            c.quantity:SetText(FText("×"..tostring(row.count or 1)))
            c.quantity:SetVisibility(3)
            c.price:SetText(FText(money_text(row.price)))
            c.price:SetVisibility(3)
            pcall(function() c.button:SetToolTipText(FText(name)) end)
            local sel_v = chosen_slots[k] and 3 or 1
            c.mark:SetVisibility(sel_v)
            if valid(c.mark_bot) then c.mark_bot:SetVisibility(sel_v) end
            if valid(c.sel_fill) then c.sel_fill:SetVisibility(sel_v) end
            if valid(c.cond_dot) then
                local _, ccol
                if not row.parts or #row.parts==1 then _,ccol=cond_text_and_color(row) end
                if ccol then
                    c.cond_dot:SetBrushColor(ccol)
                    c.cond_dot:SetVisibility(3)
                else
                    c.cond_dot:SetVisibility(1)
                end
            end
        else
            c.button:SetVisibility(1)
            c.edge:SetVisibility(1); c.surface:SetVisibility(1)
            c.icon:SetVisibility(1)
            c.fallback:SetVisibility(1)
            c.quantity:SetVisibility(1)
            c.price:SetVisibility(1)
            c.mark:SetVisibility(1)
            if valid(c.mark_bot) then c.mark_bot:SetVisibility(1) end
            if valid(c.sel_fill) then c.sel_fill:SetVisibility(1) end
            if valid(c.cond_dot) then c.cond_dot:SetVisibility(1) end
        end
    end
    refs.prev:SetVisibility(cursor>1 and 0 or 1)
    refs.next:SetVisibility(#gallery>cursor*PAGE and 0 or 1)
    if valid(refs.page_info) then
        local k=refs.focus
        local count=k and chosen_slots[k] and gallery[k] and tonumber(gallery[k].count)
        local stack=count and count>1
        refs.less:SetVisibility(stack and 0 or 1)
        refs.more:SetVisibility(stack and 0 or 1)
        local amount=stack and tostring(tonumber(chosen_slots[k]) or count)
        if valid(refs.amount) then
            refs.amount:SetVisibility(stack and 0 or 1)
            if stack then refs.amount:SetText(FText(amount)) end
        end
        refs.selection:SetVisibility(pages>1 and 1 or 3)
        refs.page_info:SetText(FText(pages>1 and string.format("%d / %d",cursor,pages) or ""))
        local n=0
        for _ in pairs(chosen_slots) do n=n+1 end
        local clear=n>0 and not stack
        refs.clear_choice:SetVisibility(clear and 0 or 1)
        refs.trims[refs.clear_choice]:SetVisibility(clear and 3 or 1)
        local hint=n>0 and string.format(tr("Selected  %d","Выбрано  %d"),n)
            or #gallery>0 and tr("Select items","Выберите вещи")
            or rules.query~="" and tr("Nothing found","Ничего не найдено") or ""
        if not stack then refs.amount_title:SetText(FText(hint)) end
    end
    show_details()
end
local W,H,COMPACT_H=626,784,610
local function keep_panel_open(tag, message, keep_scan)
    if not keep_scan then refs.single=true; refs.records=nil; refs.known=nil end
    if active_screen(inventory, current_controller) then
        chosen_slots = {}
        gallery_display(true)
    else
        refs.pending_refresh = true
    end
    M.result(tag,message)
end
local function warning(why)
    if why=="limit" then return tr("Weight limit reached.","Не хватает свободного веса.") end
    if why=="unknown" then return tr("Weight unavailable.","Вес не указан. Сбор ограничен.") end
    if why=="split" then return tr("Cannot split this stack.","Пачка не делится в этом меню.") end
    if why=="excluded" then return tr("Unknown contents.","Состав неизвестен. Есть исключения.") end
end

local function collect(mode,caption,plan,is_current)
    local original=refs.source or autoloot.stash(current_pawn) or autoloot.current_body(current_pawn,inventory)
    if original and original.stash and mode~="raid" and mode~="scan" and mode~="selected" then
        M.result(caption,tr("Choose Raid at your stash.","У ящика выберите «Рейд».")); return
    end
    if mode=="search" and rules.normalize(rules.query)=="" then
        M.result(caption,tr("Enter a name.","Введите название предмета.")); return
    end
    busy=true
    M.result(caption,mode=="scan" and tr("Reading…","Осмотр…") or tr("Collecting…","Сбор…"))
    local session=refs
    local token=bug.begin("collect-"..mode)
    session.collect_report=token
    local ok,err=pcall(autoloot.collect_bodies,current_controller,current_pawn,loot_radius,mode,original,is_current,function(bodies,moved,total,batch,records)
        bug.finish(token,true)
        if session.collect_report==token then session.collect_report=nil end
        if not is_current() then return end
        busy=false
        if moved>0 then signal("pickup") end
        local result=string.format(tr("Bodies  %d / %d   Taken  %d","Тел  %d из %d   Взято  %d"),bodies,total,moved)
        if total==0 then result=tr("Taken  0","Взято  0") end
        if mode=="scan" then
            refs.records=records
            result=string.format(tr("Read  %d / %d","Осмотрено  %d из %d"),bodies,total)
        elseif mode=="unload" then
            result=string.format(tr("Commands  %d","Команд выполнено  %d"),batch.actions or 0)
        elseif original and original.stash then
            result=string.format(tr("Taken  %d","Из ящика  %d"),moved)
        end
        if warning(batch.reason) then result=result.."\n"..warning(batch.reason)
        elseif bodies<total then result=result..tr("\nSome bodies unavailable.","\nЧасть тел недоступна.") end
        refs.known=records
        local partial=mode=="selected" or mode=="best"
        if not refs.single and not partial then refs.records=records
        elseif partial and refs.records then
            for id,rows in pairs(records) do refs.records[id]=rows end
        else refs.records=nil end
        keep_panel_open(caption,result,true)
    end,plan,refs.single and mode~="scan" and mode~="selected")
    if not ok then
        bug.finish(token,false,err)
        if session.collect_report==token then session.collect_report=nil end
        busy=false
        error(err,0)
    end
end

local function weight_meter(outer)
    refs.weight_widgets={}
    refs.free=label(outer,layer,368,434,215,26,"",15,theme.text)
    refs.weight_widgets[#refs.weight_widgets+1]=refs.free
    local brush=get(function() return inventory.InventoryWidget.WeightIcon.Brush end)
        or get(function() return inventory.LootGridWidget.WeightIcon.Brush end)
    if brush and valid(get(function() return brush.ResourceObject end)) then
        pcall(function()
            local icon=create("Image",outer)
            icon:SetBrush(brush)
            icon:SetColorAndOpacity(theme.amber)
            icon:SetVisibility(3)
            position(layer,icon,589,433,21,24,5)
            refs.weight_widgets[#refs.weight_widgets+1]=icon
        end)
    end
    -- Fill and clip each of the five cells, including fractional segments.
    local bars={}
    for i=1,5 do
        local x=368+(i-1)*49
        refs.weight_widgets[#refs.weight_widgets+1]=rectangle(outer,layer,x,463,47,8,theme.empty,4)
        local fill=create("Border",outer)
        fill:SetVisibility(3)
        fill:SetBrushColor(theme.gauge)
        bars[i]=position(layer,fill,x,464,47,6,5)
        refs.weight_widgets[#refs.weight_widgets+1]=fill
    end
    refs.refresh_weight=function(w)
        local txt=w and string.format(tr("BACKPACK  %.1f / %.1f kg","РЮКЗАК  %.1f / %.1f кг"),w.kg,w.limit)
            or tr("UNKNOWN WEIGHT","ВЕС НЕИЗВЕСТЕН")
        refs.free:SetText(FText(ru and txt:gsub("%.",",") or txt))
        local ratio=w and w.limit>0 and math.min(1,w.kg/w.limit) or 0
        for i,slot in ipairs(bars) do
            local amount=math.max(0,math.min(1,ratio*5-(i-1)))
            slot:SetSize({X=math.floor(47*amount+.5),Y=6})
        end
    end
end

local function style_input(box,size)
    -- Only touch this new input's own style. Never recolor the game's inventory.
    pcall(function() box:SetForegroundColor(theme.text) end)
    pcall(function()
        local style=box.WidgetStyle
        style.BackgroundColor={SpecifiedColor=theme.rail,ColorUseRule=0}
        style.ForegroundColor={SpecifiedColor=theme.text,ColorUseRule=0}
        style.FocusedForegroundColor={SpecifiedColor=theme.text,ColorUseRule=0}
    end)
    pcall(function()
        local f=box.WidgetStyle.TextStyle.Font
        if valid(game_font) then f.FontObject=game_font end
        f.Size=size or 12
    end)
end

local BASIC_PAD=40
local BW,BH=478+2*BASIC_PAD,560
local function ground_menu_buttons(outer,canvas,x,y,w)
    local controls={}
    local basic=canvas==refs.basic
    local height,gap=basic and 52 or 34,basic and 10 or 4
    for i,entry in ipairs({{"all",tr("All","Всё")},{"weapon",tr("Weapons","Оружие")},{"supplies",tr("Supplies","Припасы")},{"ammo",tr("Ammo","Патроны")}}) do
        local mode=entry[1]
        local b,l=button(outer,canvas,x+((i-1)%2)*(w+6),y+math.floor((i-1)/2)*(height+gap),w,height,entry[2],function() refs.take_ground(mode) end,theme.rail,basic and 14 or 12)
        controls[#controls+1]={b=b,l=l,mode=mode,title=entry[2]};set_button_visible(b,false)
    end
    return controls
end
local function kg_text(kg)
    local s=string.format("%.1f",kg):gsub("%.0$","")
    return (ru and s:gsub("%.",",") or s)
end

local function drop_menu_buttons(outer,canvas,x,y,w)
    local controls={}
    local basic=canvas==refs.basic
    local height,gap=basic and 52 or 34,basic and 10 or 4
    for i,entry in ipairs({{"junk",tr("Junk","Хлам")},{"ammo",tr("Unneeded ammo","Ненужные патроны")},{"broken",tr("Broken guns","Сломанное оружие")},{"surplus",tr("Extra supplies","Излишки припасов")},{"body_all",tr("Whole backpack","Весь рюкзак")}}) do
        local mode=entry[1]
        local b,l=button(outer,canvas,x+((i-1)%2)*(w+6),y+math.floor((i-1)/2)*(height+gap),w,height,entry[2],function() refs.drop_select(mode) end,theme.rail,basic and 14 or 10)
        controls[#controls+1]={b=b,l=l,mode=mode,title=entry[2]};set_button_visible(b,false)
    end
    return controls
end
local function build_basic(outer,host)
    local page=create("CanvasPanel",outer)
    refs.basic=page
    position(host,page,0,0,BW,BH,1)
    rectangle(outer,page,0,0,BW,BH,theme.edge,0)
    rectangle(outer,page,2,2,BW-4,BH-4,theme.bg,1)
    rectangle(outer,page,2,2,BW-4,62,theme.cap,2)
    skin_texture(outer,page,"Inventory/T_inventory_background_bottom",2,BH-14,BW-4,12,.90,2)
    rectangle(outer,page,BASIC_PAD,63,128,3,theme.amber,4)
    label(outer,page,BASIC_PAD,7,188,47,tr("AUTOLOOT","АВТОЛУТ"),23,theme.text)
    button(outer,page,BASIC_PAD+202,10,208,44,tr("Advanced","Дополнительно"),function() refs.view(true) end,theme.rail,15)
    refs.basic_close=button(outer,page,BASIC_PAD+422,10,56,44,"×",function() close(true) end,theme.rail,22)
    label(outer,page,BASIC_PAD,80,224,33,tr("Backpack","Вес рюкзака"),16,theme.dim)
    local weight=label(outer,page,BASIC_PAD+230,76,248,38,"",19,theme.text)
    pcall(function() weight:SetJustification(2) end)
    local bars={}
    for i=1,5 do
        local x=BASIC_PAD+(i-1)*96
        rectangle(outer,page,x,122,94,9,theme.empty,4)
        local fill=create("Border",outer)
        fill:SetVisibility(3); fill:SetBrushColor(theme.gauge)
        bars[i]=position(page,fill,x,123,94,7,5)
    end
    label(outer,page,BASIC_PAD,155,210,35,tr("Weight limit, kg","Брать до, кг"),17,theme.text)
    local input=create("EditableTextBox",outer)
    style_input(input,16)
    input:SetVisibility(0)
    pcall(function() input:SetJustification(1); input.SelectAllTextWhenFocused=true end)
    position(page,input,BASIC_PAD+286,146,128,50,9)
    pcall(function() input:SetHintText(FText(tr("kg","кг"))) end)
    local last
    local function step(delta)
        local w=native_inventory.weight(inventory)
        if not w then return end
        local v=math.min(w.limit,math.max(0,rules.limit(w)+delta))
        opt.target_kg=v
        opt.limit_weight=true
        refs.refresh()
    end
    local less=button(outer,page,BASIC_PAD+222,146,54,50,"−",function() step(-1) end,theme.rail,19)
    local more=button(outer,page,BASIC_PAD+424,146,54,50,"+",function() step(1) end,theme.rail,19)
    refs.basic_best,refs.basic_best_text=button(outer,page,BASIC_PAD,218,478,64,tr("TAKE BEST LOOT","ВЗЯТЬ ЛУЧШЕЕ"),function()
        if refs.nearby then refs.pick_body(refs.nearby,true) else refs.take_best() end
    end,theme.take_hi,18)
    local detail=label(outer,page,BASIC_PAD,292,478,58,"",15,theme.dim,true)
    refs.basic_detail=detail
    refs.basic_ground,refs.basic_ground_text=button(outer,page,BASIC_PAD,357,478,54,tr("TAKE FROM GROUND","ВЗЯТЬ С ЗЕМЛИ"),function()
        refs.toggle_ground_menu()
    end,theme.raised,16)
    refs.basic_ground_choices=ground_menu_buttons(outer,page,BASIC_PAD,224,236)
    rectangle(outer,page,BASIC_PAD,429,478,1,theme.edge_soft,3)
    local drop,_,drop_slot=button(outer,page,BASIC_PAD,449,236,54,tr("DROP","БРОСИТЬ"),function()refs.toggle_drop_menu()end,theme.rail,16)
    refs.layout_drop=function(with_body)
        local width=with_body and 236 or 478
        drop_slot:SetSize({X=width,Y=54})
        local trim=refs.trims[drop]
        if valid(trim) and valid(trim.Slot) then trim.Slot:SetSize({X=width-4,Y=2}) end
    end
    refs.basic_drop_choices=drop_menu_buttons(outer,page,BASIC_PAD,218,236)
    refs.basic_dump,refs.basic_dump_text=button(outer,page,BASIC_PAD+242,449,236,54,tr("TO BODY","В ТЕЛО"),function()
        refs.toggle_drop_menu("body")
    end,theme.dump,16)
    local note=label(outer,page,BASIC_PAD,511,478,32,"",13,theme.dim)
    refs.dump_note=note
    pcall(function() detail:SetJustification(1); note:SetJustification(1) end)
    refs.basic_result=function(text)
        detail:SetText(FText(text))
    end
    refs.refresh_basic=function(best,summary)
        local w=native_inventory.weight(inventory)
        weight:SetText(FText(w and kg_text(w.kg).." / "..kg_text(w.limit)..tr(" kg"," кг") or "—"))
        local ratio=w and w.kg/w.limit or 0
        for i,slot in ipairs(bars) do
            slot:SetSize({X=math.floor(94*math.max(0,math.min(1,ratio*5-i+1))+.5),Y=7})
        end
        last=w and kg_text(rules.limit(w)) or ""
        input:SetText(FText(last))
        pcall(function() input:SetIsEnabled(w~=nil); less:SetIsEnabled(w~=nil); more:SetIsEnabled(w~=nil) end)
        -- F8 can attach to a plain backpack. Do not send a take command
        -- until a real loot grid has opened for the chosen body.
        refs.nearby=nil
        if refs.single and (not refs.source or (not refs.source.stash and #refs.local_rows==0)) then
            for _,body in ipairs(last_bodies) do
                if not refs.source or refs.source.id~=body.id then refs.nearby=body;break end
            end
        end
        local title=tr("TAKE BEST LOOT","ВЗЯТЬ ЛУЧШЕЕ")
        if refs.nearby then
            title=tr("TAKE BEST FROM BODY","ВЗЯТЬ ЛУЧШЕЕ ИЗ ТЕЛА")
            summary=tr("Distance  ","Расстояние  ")..kg_text(refs.nearby.distance)..tr(" m"," м")
        end
        refs.basic_best_text:SetText(FText(title))
        enable(refs.basic_best,refs.basic_best_text,refs.nearby or best.count>0,theme.take_hi)
        if summary=="" and refs.source and not refs.source.stash and #refs.local_rows>0 then
            summary=tr("Choose items in Advanced","Выберите вещи в «Дополнительно»")
        elseif summary=="" and w then
            summary=tr("Available  ","Можно взять  ")..kg_text(math.max(0,rules.limit(w)-w.kg))..tr(" kg"," кг")
        end
        refs.basic_result(summary)
    end
    refs.commit_limit=function(auto)
        if auto and get(function() return input:HasKeyboardFocus() or input:HasFocusedDescendants() end) then return true end
        local raw=get(function() return input:GetText():ToString() end)
        if not raw or raw==last then return true end
        local w=native_inventory.weight(inventory)
        local n=raw:match("^%s*(%d+[.,]?%d?)%s*$")
        n=n and tonumber((n:gsub(",",".")))
        if not n or not w or n>w.limit then
            input:SetText(FText(last))
            refs.basic_result(w and tr("Enter 0 to ","Введите от 0 до ")..kg_text(w.limit)..tr(" kg"," кг") or tr("Weight unavailable","Вес неизвестен"))
            return false
        end
        opt.target_kg=n
        opt.limit_weight=true
        refs.refresh()
        return true
    end
    refs.resize_view=function()
        local advanced=refs.advanced
        local width,height=advanced and W or BW,advanced and (refs.editing and H or COMPACT_H) or BH
        root:SetWidthOverride(width); root:SetHeightOverride(height)
        if advanced and refs.resize_backdrop then refs.resize_backdrop(height) end
        if refs.host_slot then
            refs.host_slot:SetSize({X=width,Y=height})
            refs.host_slot:SetPosition({X=-230-(W-width)/2,Y=-23})
        end
    end
    refs.view=function(advanced)
        if refs.set_ground_menu then refs.set_ground_menu(false) end
        if refs.set_drop_menu then refs.set_drop_menu(false) end
        refs.advanced=advanced
        page:SetVisibility(advanced and 1 or 4)
        layer:SetVisibility(advanced and 4 or 1)
        refs.resize_view()
        if opened and refs.local_rows then
            if advanced then
                pcall(refs.update_ground_counter)
            elseif rules.query~="" then
                rules.query=""
                if valid(refs.search) then refs.search:SetText(FText("")) end
                return refs.filter()
            end
            refs.refresh()
        end
    end
end



local function build_options(outer,is_current)
    local controls,labels={},{}
    local function option(x,y,w,title,fn)
        local b,l=button(outer,layer,x,y,w,32,title,fn,theme.rail,12)
        controls[#controls+1]=b
        return b,l
    end
    local function name(y,text)
        labels[#labels+1]=label(outer,layer,14,y+6,203,24,text,12,theme.text)
    end
    local heading=label(outer,layer,14,491,203,26,"",14,theme.text)
    local switch_text
    local function show_options(show)
        if not show and refs.cancel_hotkey then refs.cancel_hotkey() end
        refs.editing=show
        refs.lock_hint:SetVisibility(1)
        if valid(refs.x_hint) then refs.x_hint:SetVisibility(show and 3 or 1) end
        for _,b in ipairs({refs.weight_btn,refs.reserve_btn}) do set_button_visible(b,show) end
        if refs.set_ground_menu then refs.set_ground_menu(false) end
        if refs.set_drop_menu then refs.set_drop_menu(false) end
        set_button_visible(refs.drop_btn,not show)
        set_button_visible(refs.dump_btn,refs.dump_available and not show)
        heading:SetText(FText(tr("RESTOCK TO","ПОПОЛНЯТЬ ДО")))
        heading:SetVisibility(show and 3 or 1)
        switch_text:SetText(FText(show and tr("Done","Готово") or tr("Settings","Настройки")))
        for _,c in ipairs(refs.categories) do set_button_visible(c.b,show) end
        set_button_visible(refs.best_button,not show and #gallery>0)
        set_button_visible(refs.run_button,show)
        set_button_visible(refs.unload,show)
        if refs.advanced then refs.resize_view() end
        for _,b in ipairs(controls) do set_button_visible(b,show) end
        for _,l in ipairs(labels) do l:SetVisibility(show and 3 or 1) end
    end
    local switch
    refs.options=function(show)
        show_options(show)
        tone(switch,show and theme.selected or theme.rail)
    end
    switch,switch_text=button(outer,layer,453,7,112,34,"",function()
        refs.options(not refs.editing)
    end,theme.rail,11)
    local function save()
        if not prefs.save() then
            M.result(tr("SETTINGS","НАСТРОЙКИ"),tr("Session only. Cannot save preferences.","Не удалось записать настройки. Изменения до перезапуска."))
        end
    end
    local language_caption={ru="Язык  RU",en="Language  EN",zh="语言  中文"}
    option(14,747,159,language_caption[config.language] or language_caption.en,function()
        local inv,ctrl,pawn,old=inventory,current_controller,current_pawn,refs
        local selected,page=chosen_slots,cursor
        local next_language={ru="en",en="zh",zh="ru"}
        config.language=next_language[config.language] or "en"
        ru=config.language=="ru"
        -- Recreate captions on the same live inventory. Keep the source
        -- binding and selection, without opening another loot menu.
        close(false,true)
        local ok,err=pcall(function()
            create_panel(inv,ctrl,pawn,old.source,old)
            refs.options(true)
            chosen_slots,cursor,refs.focus=selected,page,old.focus
            gallery_display(false)
        end)
        if not ok then
            close()
            print("[SLoot] Language change failed: "..tostring(err).."\n")
            return
        end
        save()
    end)
    local key_label
    local function caption() return tr("Hotkey  ","Клавиша  ")..prefs.label() end
    local key_button
    key_button,key_label=option(181,747,159,caption(),function()
        local session=refs
        if prefs.capture(function()
            if session~=refs or not opened then return end
            key_label:SetText(FText(caption()))
            save()
        end) then
            key_label:SetText(FText(tr("Press a key…","Нажми клавишу…")))
            pcall(function() key_button:SetToolTipText(FText("F3 / F5 / F8 / F9 / F12 / V / B / H / J / K / M / N / O / P / U / Y / Insert / Home / End / PgUp / PgDn / Num")) end)
        else key_label:SetText(FText(caption())) end
    end)
    refs.cancel_hotkey=function()
        prefs.cancel_capture()
        key_label:SetText(FText(caption()))
    end

    local best_title=tr("TAKE BEST LOOT","ВЗЯТЬ ЛУЧШЕЕ")
    local function refresh_best()
        local source=refs.source
        local items=source and source.stash and {} or gallery
        local best=rules.best(items,source and source.id,native_inventory.weight(inventory),weapon_mode=="weapons_all")
        local detail=""
        if best.count>0 then
            local kg=string.format("%.3f",best.grams/1000):gsub("0+$",""):gsub("%.$","")
            if ru then kg=kg:gsub("%.",",") end
            detail=string.format(tr("%d pcs. · %s kg · %d coupons","%d шт. · %s кг · %d куп."),best.count,kg,best.price)
        elseif #items>0 then
            if best.reason=="limit" then detail=tr("No room","Не хватает места")
            elseif best.reason=="unknown" then detail=tr("Price or weight unavailable","Нет цены или веса") end
        end
        refs.best_label:SetText(FText(detail=="" and best_title or best_title.."\n"..detail))
        enable(refs.best_button,refs.best_label,best.count>0,theme.take_hi)
        set_button_visible(refs.best_button,not refs.editing and best.count>0)
        refs.refresh_basic(best,detail)
        return best
    end
    refs.take_best=function()
        if not active_screen(inventory,current_controller) then return end
        local best=refresh_best()
        if best.count>0 then collect("best",best_title,best.plan,is_current) end
    end
    refs.best_button,refs.best_label=button(outer,layer,14,491,326,47,best_title,refs.take_best,theme.take_hi,11)
    refs.run_button,refs.run=button(outer,layer,368,712,118,48,"",function()
        collect("raid",tr("RESTOCK","ПОПОЛНЕНИЕ ЗАПАСОВ"),nil,is_current)
    end,theme.raised,10)
    refs.unload,refs.unload_label=button(outer,layer,494,712,118,48,"",function()
        collect("unload",tr("UNLOAD","РАЗРЯДИТЬ ОРУЖИЕ"),nil,is_current)
    end,theme.rail,10)

    local targets={{"ammo",tr("Rounds per caliber","Патронов на калибр"),30,300},
        {"medkit",tr("Medkits","Аптечек"),1,15},{"bandage",tr("Bandages","Бинтов"),1,20}}
    for i,entry in ipairs(targets) do
        local key,title,step,max=entry[1],entry[2],entry[3],entry[4]
        local y=525+(i-1)*36
        name(y,title)
        local v=label(outer,layer,234,y+4,62,24,tostring(opt.targets[key]),14,theme.amber)
        pcall(function() v:SetJustification(1) end)
        labels[#labels+1]=v
        local function change(delta)
            opt.targets[key]=math.max(0,math.min(max,opt.targets[key]+delta))
            v:SetText(FText(tostring(opt.targets[key])))
            refs.need=autoloot.prepare(inventory,"raid",current_pawn)
            refresh_actions()
            update_radar()
        end
        option(191,y,38,"−",function() change(-step) end)
        option(302,y,38,"+",function() change(step) end)
    end
    name(637,tr("Take broken guns","Брать сломанное оружие"))
    name(674,tr("Detach attachments","Снимать обвесы"))
    name(711,tr("Radar","На радаре"))
    local radar={}
    local broken,broken_text,strip,strip_text
    local function switches()
        local function state(b,l,on)
            tone(b,on and theme.selected or theme.rail)
            l:SetText(FText(on and tr("Yes","Да") or tr("No","Нет")))
        end
        state(broken,broken_text,weapon_mode=="weapons_all")
        state(strip,strip_text,rules.strip)
        for mode,b in pairs(radar) do tone(b,mode==rules.profile and theme.selected or theme.rail) end
        refs.unload_label:SetText(FText(rules.strip and tr("UNLOAD AND\nDETACH","РАЗРЯДИТЬ И\nСНЯТЬ ОБВЕСЫ") or tr("UNLOAD\nWEAPONS","РАЗРЯДИТЬ\nОРУЖИЕ")))
        refresh_best()
        refresh_actions()
    end
    broken,broken_text=option(240,637,100,"",function()
        weapon_mode=weapon_mode=="weapons_all" and "weapons_intact" or "weapons_all"
        switches()
    end)
    strip,strip_text=option(240,674,100,"",function() rules.strip=not rules.strip; switches() end)
    for i,mode in ipairs({"raid","valuable"}) do
        radar[mode]=option(114+(i-1)*115,711,111,i==1 and tr("Restock","Для рейда") or tr("Valuables","Ценное"),function()
            rules.profile=mode
            switches()
            update_radar()
        end)
    end
    refs.switches=switches
    show_options(false)
end

local function build_tools(outer,is_current)
    local function tool(x,y,w,title,fn,color)
        return button(outer,layer,x,y,w,34,title,fn,color or theme.rail,11)
    end
    local function refresh()
        local stash=refs.source and refs.source.stash
        refs.run:SetText(FText(stash and tr("PACK FOR\nRAID","СОБРАТЬСЯ\nВ РЕЙД") or tr("RESTOCK\nSUPPLIES","ПОПОЛНИТЬ\nЗАПАСЫ")))
        refs.weight:SetText(FText(tr("Limit  ","До веса  ")..(opt.limit_weight and tr("ON","ВКЛ") or tr("OFF","ВЫКЛ"))))
        tone(refs.weight_btn,opt.limit_weight and theme.selected or theme.rail)
        refs.reserve:SetText(FText(opt.target_kg and (tr("Up to ","До ")..kg_text(opt.target_kg)..tr(" kg"," кг"))
            or string.format(tr("Keep %d kg","Оставить %d кг"),opt.reserve_kg)))
        refs.refresh_weight(native_inventory.weight(inventory))
        if refs.ground_state then refs.ground_state() end
        refs.switches()
    end
    refs.refresh=refresh
    local function filter()
        chosen_slots={}; cursor=1; refs.focus=nil
        refs.need=autoloot.prepare(inventory,"raid",current_pawn)
        if refs.clear_query then
            local searching=rules.query~=""
            set_button_visible(refs.clear_query,searching)
            refs.search_slot:SetSize({X=searching and 234 or 326,Y=34})
        end
        if refs.records then
            gallery=rules.gallery(refs.source and (refs.single or refs.source.stash) and {refs.source} or last_bodies,refs.records,rules.query)
        else
            gallery=rules.group(refs.local_rows,rules.query)
        end
        refresh()
        gallery_display(false)
    end
    refs.filter=filter
    local ok,box=pcall(create,"EditableTextBox",outer)
    if ok and valid(box) then
        refs.search=box
        style_input(box)
        box:SetVisibility(0)
        pcall(function() box:SetHintText(FText(tr("Find an item","Найти предмет"))) end)
        pcall(function() box:SetText(FText(rules.query)) end)
        refs.search_slot=position(layer,box,14,99,326,34,10)
        refs.clear_query=tool(255,99,85,tr("Clear","Очистить"),function()
            box:SetText(FText(""))
            refs.read_query()
        end)
        pcall(function() refs.clear_query.Slot:SetZOrder(14) end)
        refs.read_query=function()
            local q=get(function() return box:GetText():ToString() end)
            if not q or q==rules.query then return end
            rules.query=q
            filter()
        end
    end
    refs.amount_title=label(outer,layer,14,444,167,25,"",12,theme.text)
    refs.clear_choice=tool(213,437,127,tr("Clear selection","Снять выбор"),function()
        chosen_slots={}; refs.focus=nil
        gallery_display(false)
    end)
    local function adjust(delta)
        local k=refs.focus
        if not k or not chosen_slots[k] then return end
        local total=tonumber(gallery[k].count) or 1
        chosen_slots[k]=math.max(1,math.min(total,(tonumber(chosen_slots[k]) or total)+delta))
        gallery_display(false)
    end
    local made,input=pcall(create,"EditableTextBox",outer)
    if made and valid(input) then
        refs.amount=input
        style_input(input)
        pcall(function() input:SetJustification(1) end)
        position(layer,input,220,437,75,34,10)
        refs.read_amount=function(silent)
            local k=refs.focus
            local row=k and gallery[k]
            if not row or not chosen_slots[k] or input:GetVisibility()~=0 then return true end
            local text=get(function() return input:GetText():ToString() end)
            local n=tonumber(text)
            if not n or n<1 or n%1~=0 or n>(tonumber(row.count) or 1) then
                if silent then return false end
                M.result(tr("AMOUNT","КОЛИЧЕСТВО"),tr("Enter 1 to ","Введите от 1 до ")..tostring(row.count))
                return false
            end
            if chosen_slots[k]~=n then chosen_slots[k]=n; refresh_actions() end
            return true
        end
    end
    refs.less=tool(176,437,38,"−",function() adjust(-1) end)
    refs.more=tool(301,437,39,"+",function() adjust(1) end)
    refs.weight_btn,refs.weight=tool(368,584,122,"",function()
        opt.limit_weight=not opt.limit_weight
        refresh()
        M.result(tr("WEIGHT","ВЕС"),opt.limit_weight and tr("Only items of known weight.","Только вещи с известным весом.") or tr("Limit disabled.","Ограничение снято."))
    end)
    local reserve_btn,reserve=tool(496,584,116,"",function()
        opt.target_kg=nil
        opt.reserve_kg=({[0]=1,[1]=2,[2]=3,[3]=5,[5]=10})[opt.reserve_kg] or 0
        refresh()
    end)
    refs.reserve,refs.reserve_btn=reserve,reserve_btn
    weight_meter(outer)
    refs.lock_hint=label(outer,layer,14,754,326,19,tr("L   Lock backpack item","L   Замок на вещь в рюкзаке"),10,theme.dim)
    refs.x_hint=label(outer,layer,368,762,244,19,tr("L Lock  ·  X Exclude","L Защита  ·  X Исключить"),10,theme.dim)
end

local function build_radar(outer,layer)
    -- Large live top-down corpse radar with dynamic capture-radius box.
    refs.radar_decoration={}
    local function rbox(x,y,w,h,col,z)
        local b=rectangle(outer,layer,x,y,w,h,col,z)
        refs.radar_decoration[#refs.radar_decoration+1]=b
        return b
    end
    local function rtxt(x,y,w,h,txt,sz,col,z)
        local t=create("TextBlock",outer)
        style_label(t,txt,sz,col,false)
        position(layer,t,x,y,w,h,z)
        return t
    end
    rbox(RADAR_X-1,RADAR_Y-1,RADAR_SIZE+2,RADAR_SIZE+2,theme.edge,4)
    rbox(RADAR_X,RADAR_Y,RADAR_SIZE,RADAR_SIZE,radar_colors.bg,5)
    -- Crosshair.
    rbox(RADAR_CX-RADAR_HALF,RADAR_CY,RADAR_HALF*2,1,radar_colors.grid,6)
    rbox(RADAR_CX,RADAR_CY-RADAR_HALF,1,RADAR_HALF*2,radar_colors.grid,6)
    -- Outer circular radar perimeter.
    for si=1,RADAR_RING_SEGMENTS do
        local ang=(si-1)*(2*math.pi/RADAR_RING_SEGMENTS)
        local ox=math.floor(RADAR_CX+math.cos(ang)*RADAR_HALF)
        local oy=math.floor(RADAR_CY+math.sin(ang)*RADAR_HALF)
        rbox(ox-1,oy-1,2,2,radar_colors.grid,7)
    end
    -- Dynamic circular amber capture-radius ring.
    refs.zone_ring={}
    for si=1,RADAR_RING_SEGMENTS do
        local seg=create("Border",outer)
        seg:SetBrushColor(radar_colors.zone)
        seg:SetVisibility(3)
        local sslot=position(layer,seg,RADAR_CX,RADAR_CY,3,3,8)
        refs.zone_ring[si]={border=seg,slot=sslot}
    end
    -- Player center marker & direction indicator.
    rbox(RADAR_CX-4,RADAR_CY-4,8,8,radar_colors.player,12)
    rbox(RADAR_CX-1,RADAR_CY-14,2,10,radar_colors.player,12)
    refs.radar_decoration[#refs.radar_decoration+1]=rtxt(RADAR_CX-4,RADAR_Y+2,12,16,"^",12,theme.amber,9)
    refs.radar_empty=label(outer,layer,378,123,224,28,tr("No bodies nearby","Тел рядом нет"),13,theme.dim)
    pcall(function() refs.radar_empty:SetJustification(1) end)
    refs.radar_blips={}
    for bi=1,RADAR_MAX_BLIPS do
        local dot=create("Border",outer)
        dot:SetBrushColor(radar_colors.unknown)
        dot:SetVisibility(1)
        local dslot=position(layer,dot,RADAR_CX,RADAR_CY,10,10,11)
        local lbl=create("TextBlock",outer)
        style_label(lbl,"?",11,radar_colors.unknown,false)
        lbl:SetVisibility(1)
        local lslot=position(layer,lbl,RADAR_CX,RADAR_CY,36,18,12)
        local bl={dot=dot,dot_slot=dslot,lbl=lbl,lbl_slot=lslot}
        local hit,_,placed=button(outer,layer,0,0,18,18,"",function() refs.pick_body(bl.body) end,theme.clear)
        bl.hit=hit
        bl.hit_slot=placed
        -- Use the actual canvas slot when moving the hit area.
        hit:SetVisibility(1)
        refs.radar_blips[bi]=bl
    end

end

local function build_drop_actions(outer,is_current)
    refs.advanced_drop_choices=drop_menu_buttons(outer,layer,368,422,119)
    refs.set_drop_menu=function(show,target)
        local reset=refs.drop_ticket
        refs.drop_menu=show;refs.drop_target=show and (target or "ground") or nil;refs.drop_ticket=nil
        -- view() closes the old menu before switching pages.
        for _,c in ipairs(refs.advanced and refs.advanced_drop_choices or refs.basic_drop_choices) do
            set_button_visible(c.b,show and (c.mode~="body_all" or refs.drop_target=="body"))
            if reset then c.l:SetText(FText(c.title));tone(c.b,theme.rail) end
        end
        if refs.advanced then
            local visibility=(show or refs.ground_menu) and 1 or 3
            for _,widget in ipairs(refs.weight_widgets) do widget:SetVisibility(visibility) end
            status_panel:SetVisibility(visibility);status_label:SetVisibility(visibility)
            set_button_visible(refs.dump_btn,refs.dump_available and not refs.editing and not refs.ground_menu)
        else
            set_button_visible(refs.basic_best,not show);set_button_visible(refs.basic_ground,not show);refs.basic_detail:SetVisibility(show and 1 or 3)
            set_button_visible(refs.basic_dump,refs.dump_available and not refs.ground_menu)
            refs.dump_note:SetVisibility(refs.dump_available and not show and not refs.ground_menu and 3 or 1)
        end
    end
    refs.toggle_drop_menu=function(target)
        if busy then return end
        target=target or "ground"
        if refs.drop_menu and refs.drop_target==target then refs.set_drop_menu(false);return end
        if target=="body" and not refs.dump_available then return end
        if refs.editing then refs.options(false) end
        if refs.ground_menu then refs.set_ground_menu(false) end
        print("[LutMasterDrop] opening "..target.." menu\n")
        refs.set_drop_menu(true,target)
    end
    refs.drop_select=function(mode)
        if busy then return end
        local transfer=refs.drop_target=="body"
        local source=transfer and refs.source
        local function current()
            if not is_current() then return false end
            if not transfer then return true end
            local body=autoloot.current_body(current_pawn,inventory)
            return source and body and source.id==body.id and autoloot.reachable(current_pawn,body.actor,loot_radius)
        end
        if not current() then refs.set_drop_menu(false);M.result(tr("MOVE","ПЕРЕНОС"),tr("Source changed","Источник изменился"));return end
        if mode=="body_all" then
            refs.set_drop_menu(false)
            if transfer then refs.dump() end
            return
        end
        local plan=dropping.plan(inventory,mode)
        local previous=refs.drop_ticket
        if not plan or plan.n==0 then
            refs.set_drop_menu(false)
            M.result(tr("DROP","БРОСИТЬ"),tr("No verified items to drop","Нет подходящих предметов для сброса"));return
        end
        if dropping.matches(previous,plan) then
            refs.set_drop_menu(false);busy=true
            M.result(tr("DROP","БРОСИТЬ"),tr("Dropping selected items…","Выбрасываю выбранные вещи…"))
            dropping.run(plan,inventory,current,function(n,reason)
                if not is_current() then return end
                busy=false
                if reason=="updated" then keep_panel_open(transfer and tr("MOVED TO BODY","ПЕРЕЛОЖЕНО В ТЕЛО") or tr("DROPPED","ВЫБРОШЕНО"),string.format(tr("%d items","%d шт."),n))
                else keep_panel_open(tr("STOPPED","ОСТАНОВЛЕНО"),string.format(tr("%d dropped; check inventory","%d сброшено; проверь рюкзак"),n)) end
            end,transfer)
            return
        end
        refs.drop_ticket=plan
        for _,c in ipairs(refs.advanced and refs.advanced_drop_choices or refs.basic_drop_choices) do
            c.l:SetText(FText(c.mode==mode and string.format(transfer and tr("MOVE %d?","В ТЕЛО %d шт.?") or tr("DROP %d?","БРОСИТЬ %d шт.?"),plan.n) or c.title))
            tone(c.b,c.mode==mode and theme.dump or theme.rail)
        end
    end
end

create_panel = function(inv,controller,pawn,source,previous)
    busy=false
    if valid(_G.LutMasterPanelRoot) then
        pcall(function() _G.LutMasterPanelRoot:RemoveFromParent() end)
        _G.LutMasterPanelRoot = nil
    end
    local parent,kind,outer=safe_parent(inv)
    assert(valid(parent),"inventory has no supported panel")
    inventory=inv
    local session = refs
    local prefs=require("preferences")
    if not previous then rules.query="" end
    refs.single=not previous or previous.single
    refs.records=previous and previous.records
    refs.known=previous and previous.known
    refs.disabled={}; refs.trims={}
    refs.heading=get(function() return inv.InventoryWidget.HeaderText.CommonTextObj.Font end)
    refs.body_face=get(function() return inv.InventoryWidget.WeightBar.CurrentWeightText.CommonTextObj.Font end)
    session.source=source
    local function is_current() return opened and session == refs and valid(controller) and valid(pawn) end
    current_controller=controller
    current_pawn=pawn
    game_font=get(function()
        local label=inv.InventoryWidget.WeightBar.CurrentWeightText
        if valid(label.CommonTextObj) then return label.CommonTextObj.Font.FontObject end
        if valid(label.CommonTextBlockObj) then return label.CommonTextBlockObj.Font.FontObject end
    end)
    root=create("SizeBox",outer)
    _G.LutMasterPanelRoot=root
    root:SetWidthOverride(W);root:SetHeightOverride(H)
    root:SetVisibility(4) -- children take clicks, empty canvas does not
    local host=create("CanvasPanel",outer)
    host:SetVisibility(4);root:SetContent(host)
    layer=create("CanvasPanel",outer)
    position(host,layer,0,0,W,H,1)
    build_basic(outer,host)

    local _,frame=rectangle(outer,layer,0,0,W,H,theme.edge,0)
    -- Only resize our own background; native widgets stay untouched.
    local _,left=rectangle(outer,layer,2,2,350,H-4,theme.bg,2)
    local _,divider=rectangle(outer,layer,352,2,2,H-4,theme.edge,3)
    local _,right=rectangle(outer,layer,354,2,W-356,H-4,theme.bg,2)
    rectangle(outer,layer,2,2,W-4,43,theme.cap,3)
    local resize_left=M.skin_frame(outer,layer,2,2,350,H-4,43)
    local resize_right=M.skin_frame(outer,layer,354,2,W-356,H-4,43)
    refs.resize_backdrop=function(height)
        frame:SetSize({X=W,Y=height}); left:SetSize({X=350,Y=height-4})
        divider:SetSize({X=2,Y=height-4}); right:SetSize({X=W-356,Y=height-4})
        resize_left(height-4); resize_right(height-4)
    end
    rectangle(outer,layer,14,46,326,1,theme.edge_soft,3)
    rectangle(outer,layer,14,45,94,2,theme.amber,4)
    rectangle(outer,layer,368,46,244,1,theme.edge_soft,3)
    button(outer,layer,14,7,157,34,tr("< Basic","< Основное"),function() refs.view(false) end,theme.rail,13)
    label(outer,layer,368,13,87,26,tr("RADAR","РАДАР"),15,theme.text)
    build_radar(outer,layer)
    build_tools(outer,is_current)
    
    refs.hide=button(outer,layer,573,5,42,38,"×",function() close(true) end,theme.rail,22)
    pcall(function() refs.hide:SetToolTipText(FText(tr("Show regular loot","Вернуться к обычной добыче"))) end)
    refs.pick_body=function(body,take_best)
        if busy or not body or autoloot.stash(pawn) or not autoloot.reachable(pawn,body.actor,loot_radius) then return end
        busy=true
        autoloot.select_body(controller,pawn,body,is_current,function(live)
            if not is_current() then return end
            busy=false
            if live then
                refs.source=body; refs.single=true
                if refs.advanced then
                    keep_panel_open(tr("THIS BODY","ЭТО ТЕЛО"),string.format(tr("%.1f m","%.1f м"),body.distance))
                else
                    refs.records=nil; refs.known=nil; chosen_slots={}
                    gallery_display(true)
                    if take_best and refs.source and refs.source.id==body.id then
                        refs.take_best()
                    end
                end
            else M.result(tr("RADAR","РАДАР"),tr("Unavailable.","Источник недоступен.")) end
        end)
    end
    refs.dump=function()
        if busy then return end
        local body=autoloot.current_body(pawn,inventory)
        if autoloot.stash(pawn) or not body or not refs.source or refs.source.id~=body.id or not autoloot.reachable(pawn,body.actor,loot_radius) then
            print(string.format("[LutMasterDump] blocked source=%s active=%s matches=%s stash=%s\n",
                tostring(refs.source~=nil),tostring(body~=nil),tostring(body and refs.source and refs.source.id==body.id),tostring(autoloot.stash(pawn)~=nil)))
            M.result(tr("MOVE","ПЕРЕНОС"),tr("Open a nearby body.","Откройте тело рядом.")); return
        end
        busy=true
        M.result(tr("DUMPING","ПЕРЕНОС"),tr("Moving items…","Перенос предметов…"))
        autoloot.dump_inventory_to_body(inventory,function(moved,why)
            if not is_current() then return end
            busy=false
            if moved>0 then
                keep_panel_open(tr("MOVED TO BODY","ПЕРЕЛОЖЕНО В ТЕЛО"),string.format(tr("%d items","%d шт."),moved))
            elseif why=="loot_closed" or why=="closed" then
                keep_panel_open(tr("CLOSED","ЗАКРЫТО"),tr("Open a body first.","Сначала откройте тело."))
            elseif why=="unreadable" or why=="rejected" then
                keep_panel_open(tr("MOVE","ПЕРЕНОС"),tr("Transfer stopped. Check the backpack.","Перенос остановлен. Проверьте рюкзак."))
            elseif why=="reversed" then
                keep_panel_open(tr("BLOCKED","ОТМЕНА"),tr("Game moved items back to player.","Игра перенесла предметы обратно игроку."))
            else
                keep_panel_open(tr("DONE","ГОТОВО"),why=="no_change"
                    and tr("Backpack unchanged.","Содержимое рюкзака не изменилось.")
                    or tr("No items to move.","Нет предметов для переноса."))
            end
        end,function()
            if not is_current() then return false end
            local current=autoloot.current_body(pawn,inventory)
            if current and current.id==body.id and autoloot.reachable(pawn,current.actor,loot_radius) then return true end
            busy=false; keep_panel_open(tr("MOVE","ПЕРЕНОС"),tr("Source changed.","Источник изменился."))
            return false
        end)
    end
    refs.drop_btn=button(outer,layer,14,552,326,45,tr("DROP","БРОСИТЬ"),function()refs.toggle_drop_menu()end,theme.rail,12)
    refs.dump_btn,refs.dump_lbl=button(outer,layer,368,552,244,45,tr("TO BODY","В ТЕЛО"),function()refs.toggle_drop_menu("body")end,theme.dump,12)
    label(outer,layer,368,250,154,22,tr("Radius","Радиус сбора"),12,theme.text)
    refs.context=label(outer,layer,368,227,92,20,"",11,theme.dim,false)
    refs.radius_label=label(outer,layer,556,250,56,22,string.format(tr("%d m","%d м"),loot_radius),11,theme.amber)
    button(outer,layer,368,278,34,32,"-",function() step_radius(-1) end,theme.rail,13)
    local ok_sl, sl = pcall(create,"Slider",outer)
    if ok_sl and valid(sl) then
        pcall(function()
            sl:SetMinValue(5.0)
            sl:SetMaxValue(100.0)
            sl:SetStepSize(1.0)
            sl:SetValue(loot_radius)
            sl:SetSliderBarColor(theme.edge)
            sl:SetSliderHandleColor(theme.amber)
            sl:SetLocked(false)
            sl.IsFocusable=false
            sl:SetVisibility(0)
        end)
        position(layer,sl,410,282,160,24,15)
        refs.radius_slider=sl
    end
    button(outer,layer,578,278,34,32,"+",function() step_radius(1) end,theme.rail,13)
    refs.selection=label(outer,layer,203,17,137,22,"",11,theme.dim)
    refs.tiles={}
    chosen_slots={};cursor=1
    label(outer,layer,16,134,151,15,tr("ITEM TYPE","ТИП ПРЕДМЕТА"),9,theme.dim)
    local sort_hdr=label(outer,layer,247,134,93,15,tr("VALUE, C.","ЦЕНА, КУП."),10,theme.amber)
    pcall(function() sort_hdr:SetJustification(2) end)
    for i=1,PAGE do
        local t=i
        local x,y=14,151+(i-1)*46
        local edge=rectangle(outer,layer,x,y,326,44,theme.slot_edge,3)
        local surface=rectangle(outer,layer,x+1,y+1,324,42,theme.slot_bg,4)
        edge:SetVisibility(1); surface:SetVisibility(1)
        local b=button(outer,layer,x,y,326,44,"",function()
            local at=(cursor-1)*PAGE+t
            if gallery[at] then
                refs.focus=at
                if chosen_slots[at] then chosen_slots[at]=nil else chosen_slots[at]=true end
                gallery_display(false)
                local row=gallery[at]
                local name=row.title or M.category(row)
                local condition
                if not row.parts or #row.parts==1 then condition=cond_text_and_color(row) end
                local text=chosen_slots[at] and tr("Selected","Выбрано") or tr("Deselected","Выбор снят")
                if row.count then text=text.."  ×"..tostring(row.count) end
                if condition then text=text.."\n"..condition end
                if condition and row.durability then text=text..string.format("  %d%%",row.durability) end
                if row.parts and row.category=="ammo" then
                    local totals,order={},{}
                    for _,p in ipairs(row.parts) do
                        if not totals[p.source] then order[#order+1]=p; totals[p.source]=0 end
                        totals[p.source]=totals[p.source]+(tonumber(p.count) or 1)
                    end
                    local list={}
                    for _,p in ipairs(order) do
                        list[#list+1]=string.format(tr("%.1f m ×%d","%.1f м ×%d"),p.distance or 0,totals[p.source])
                    end
                    text=table.concat(list,"   ")
                end
                if row.kg and not row.parts then text=text..string.format(tr("   %.2f kg","   %.2f кг"),row.kg) end
                M.result(name,text)
            end
        end,theme.clear)
        local sel_fill=rectangle(outer,layer,x+1,y+1,324,42,theme.sel_bg,9)
        sel_fill:SetVisibility(1)
        local icon=create("Image",outer)
        icon:SetVisibility(1)
        position(layer,icon,x+4,y+3,45,38,11)
        local fallback=label(outer,layer,x+53,y+12,149,25,"",12,theme.text,false)
        pcall(function() fallback.Slot:SetZOrder(11) end)
        local q=label(outer,layer,x+202,y+11,48,25,"",13,theme.text)
        pcall(function() q:SetJustification(2); q.Slot:SetZOrder(12) end)
        local price=label(outer,layer,x+253,y+11,69,25,"",13,theme.amber)
        pcall(function() price:SetJustification(2); price.Slot:SetZOrder(12) end)
        local mark=rectangle(outer,layer,x,y,3,44,theme.amber,12)
        mark:SetVisibility(1)
        local cond_dot=rectangle(outer,layer,x+6,y+4,6,6,cond_colors.good,13)
        cond_dot:SetVisibility(1)
        refs.tiles[i]={button=b,edge=edge,surface=surface,fallback=fallback,icon=icon,quantity=q,price=price,mark=mark,sel_fill=sel_fill,cond_dot=cond_dot,ix=x+4,iy=y+3,iw=45,ih=38}
    end
    refs.prev=button(outer,layer,193,7,36,32,"<",function()
        cursor=math.max(1,cursor-1);gallery_display(false)
    end,theme.raised,11)
    refs.page_info=label(outer,layer,233,14,67,22,"",12,theme.dim)
    pcall(function() refs.page_info:SetJustification(1) end)
    refs.next=button(outer,layer,304,7,36,32,">",function()
        cursor=math.min(math.ceil(#gallery/PAGE),cursor+1);gallery_display(false)
    end,theme.raised,11)
    rectangle(outer,layer,368,425,244,1,theme.edge_soft,3)
    status_panel=label(outer,layer,368,481,244,22,"",13,theme.amber)
    status_label=label(outer,layer,368,505,244,36,"",11,theme.text,true)
    rectangle(outer,layer,14,477,326,1,theme.edge_soft,3)
    refs.scopes,refs.scope_names={},{}
    for i,title in ipairs({tr("This body","Это тело"),tr("All bodies","Все тела")}) do
        local single=i==1
        refs.scopes[i],refs.scope_names[i]=button(outer,layer,14+(i-1)*167,56,159,35,title,function()
            if refs.source and refs.source.stash then return end
            refs.single=single
            if single then
                refs.records=nil
                read_gallery()
            else
                collect("scan",tr("ALL BODIES","ВСЕ ТЕЛА"),nil,is_current)
            end
        end,theme.rail,12)
    end
    local ground_hdr=label(outer,layer,474,227,138,20,"",11,theme.dim)
    refs.ground_hdr=ground_hdr
    local ground_btn,ground_label
    local function take_text() return tr("TAKE FROM GROUND","ВЗЯТЬ С ЗЕМЛИ") end
    local function update_ground_counter()
        if not valid(ground_hdr) or not valid(current_pawn) then return end
        refs.pending_radius=nil
        local list=autoloot.find_ground_weapons(current_pawn,loot_radius,false,current_controller,true)
        refs.ground_items=list
        local ammo=0
        for _,item in ipairs(list) do if item.ammo then ammo=ammo+1 end end
        ground_hdr:SetText(FText(string.format(tr("On ground  %d","На земле  %d"),#list)
            ..(ammo>0 and string.format(tr(" | Ammo %d"," | Патроны %d"),ammo) or "")))
        refs.ground_state()
    end
    refs.ground_state=function()
        local blocked=next(rules.excluded) or next(opt.excluded)
        local count=blocked and 0 or #(refs.ground_items or {})
        local title=take_text()
        if count>0 then title=title.."  ("..count..")"
        elseif blocked and refs.ground_items and #refs.ground_items>0 then title=tr("FILTERED","ДЕЙСТВУЕТ ФИЛЬТР") end
        ground_label:SetText(FText(title))
        enable(ground_btn,ground_label,not blocked,theme.take_hi)
        refs.basic_ground_text:SetText(FText(title))
        enable(refs.basic_ground,refs.basic_ground_text,not blocked,theme.raised)
        local counts={all=count,weapon=0,supplies=0,ammo=0}
        if not blocked then for _,item in ipairs(refs.ground_items or {}) do
            if item.category and counts[item.category] then counts[item.category]=counts[item.category]+1 end
        end end
        for _,group in ipairs({refs.advanced_ground_choices,refs.basic_ground_choices}) do
            for _,c in ipairs(group) do
                local n=counts[c.mode] or 0
                c.l:SetText(FText(c.title..(n>0 and "  ("..n..")" or "")))
                enable(c.b,c.l,n>0,theme.rail)
            end
        end
    end
    refs.update_ground_counter=update_ground_counter
    refs.advanced_ground_choices=ground_menu_buttons(outer,layer,368,422,119)
    build_drop_actions(outer,is_current)
    refs.set_ground_menu=function(show)
        refs.ground_menu=show
        for _,c in ipairs(refs.advanced and refs.advanced_ground_choices or refs.basic_ground_choices) do
            set_button_visible(c.b,show)
        end
        if refs.advanced then
            local visibility=(show or refs.drop_menu) and 1 or 3
            for _,widget in ipairs(refs.weight_widgets) do widget:SetVisibility(visibility) end
            status_panel:SetVisibility(visibility);status_label:SetVisibility(visibility)
            set_button_visible(refs.dump_btn,refs.dump_available and not refs.editing and not show)
        else
            set_button_visible(refs.basic_best,not show and not refs.drop_menu)
            refs.basic_detail:SetVisibility((show or refs.drop_menu) and 1 or 3)
            refs.layout_drop(refs.dump_available and not show)
            set_button_visible(refs.basic_dump,refs.dump_available and not show)
            refs.dump_note:SetVisibility(refs.dump_available and not show and not refs.drop_menu and 3 or 1)
        end
    end
    refs.toggle_ground_menu=function()
        if busy then return end
        if refs.ground_menu then refs.set_ground_menu(false); return end
        if refs.drop_menu then refs.set_drop_menu(false) end
        if refs.editing then refs.options(false) end
        update_ground_counter()
        refs.set_ground_menu(true)
    end
    refs.take_ground=function(mode)
        if busy then return end
        refs.set_ground_menu(false)
        if mode=="all" then
            local count=0
            for _,item in ipairs(refs.ground_items or {}) do
                if item.category=="artifact" then count=count+1 end
            end
            -- Allow up to 5.5 seconds per artifact animation if the game
            -- hides the backpack. Explicit close keys still cancel immediately.
            if count>0 then refs.ground_grace=10+46*count end
        end
        busy=true
        ground_label:SetText(FText(tr("PICKING UP…","СБОР…")))
        refs.basic_ground_text:SetText(FText(tr("PICKING UP…","СБОР…")))
        tone(ground_btn,theme.rail)
        M.result(tr("FROM GROUND","С ЗЕМЛИ"),tr("Updating backpack…","Обновление рюкзака…"))
        autoloot.collect_ground_weapons(current_controller,current_pawn,loot_radius,mode,function(_,sent,delta,state)
            if not is_current() then return end
            refs.ground_grace=nil
            busy=false
            if state=="closed" then close();return end
            ground_label:SetText(FText(take_text()))
            tone(ground_btn,theme.take_hi)
            local msg
            if warning(state) then msg=warning(state)
            elseif state=="empty" then
                msg=string.format(tr("Nothing in %d m.","В радиусе %d м ничего нет."),loot_radius)
            elseif state=="updated" then
                signal("pickup")
                msg=string.format(tr("Backpack  +%d pcs.","В рюкзаке  +%d шт."),delta)
            elseif sent==0 then
                msg=tr("No available items.","Нет доступных предметов.")
            else
                msg=tr("No change in backpack.","В рюкзаке без изменений.")
            end
            update_ground_counter()
            refs.refresh()
            M.result(tr("FROM GROUND","С ЗЕМЛИ"),msg)
        end, is_current, session.source,true)
    end
    ground_btn,ground_label=button(outer,layer,368,379,244,40,take_text(),refs.toggle_ground_menu,theme.take_hi,13)
    refs.categories={}
    local function collect_button(x,y,w,h,caption,mode)
        local b,l=button(outer,layer,x,y,w,h,caption,function()
            collect(mode or weapon_mode,caption,nil,is_current)
        end,theme.raised,10)
        refs.categories[#refs.categories+1]={b=b,l=l,title=caption,mode=mode}
    end
    collect_button(368,620,118,40,tr("SUPPLIES","ПРИПАСЫ"),"needed")
    collect_button(494,620,118,40,tr("WEAPONS","ОРУЖИЕ"))
    collect_button(368,664,118,40,tr("ARTIFACTS","АРТЕФАКТЫ"),"artifacts")
    collect_button(494,664,118,40,tr("VALUABLE","ВЗЯТЬ ЦЕННОЕ"),"valuable")
    build_options(outer,is_current)
    refs.take_btn,refs.take_label=button(outer,layer,368,328,244,44,tr("COLLECT ALL","СОБРАТЬ ВСЁ"),function()
        if busy then return end
        local original=session.source
        if (not refs.single or refs.records) and not next(chosen_slots) and rules.query=="" and not (original and original.stash) then
            collect("all",tr("COLLECT ALL","СОБРАТЬ ВСЁ"),nil,is_current); return
        end
        if refs.records and (next(chosen_slots) or rules.query~="") then
            if not next(chosen_slots) then for i in ipairs(gallery) do chosen_slots[i]=true end end
            collect("selected",tr("TAKE","ВЗЯТЬ"),rules.plan(gallery,chosen_slots),is_current)
            return
        end
        if original and original.stash and not next(chosen_slots) and rules.query=="" then
            collect("raid",tr("RAID","РЕЙД"),nil,is_current); return
        end
        local body=autoloot.stash(pawn) or autoloot.current_body(pawn,inventory)
        if not body or not original or original.id~=body.id or not autoloot.reachable(pawn,body.actor,loot_radius) then
            M.result(tr("TAKE","ВЗЯТЬ"),tr("Source unavailable.","Источник недоступен.")); return
        end
        if rules.query~="" and not next(chosen_slots) then
            if #gallery==0 then return end
            for i in ipairs(gallery) do chosen_slots[i]=true end
        end
        busy=true
        local idx=next(chosen_slots)
        local selected=idx and gallery[idx]
        local physical=selected and (selected.parts or {selected})
        if idx and not next(chosen_slots,idx) and physical and #physical==1 and not original.stash and refs.single
            and autoloot.swap_selected(inventory,physical[1],function()
                if not is_current() then return false end
                local now=autoloot.current_body(pawn,inventory)
                return now and now.id==original.id and autoloot.reachable(pawn,now.actor,loot_radius)
            end,function(status)
                if not is_current() then return end
                busy=false
                chosen_slots={}
                keep_panel_open(tr("SWAP","ЗАМЕНА"),status=="ok" and tr("Items exchanged.","Вещи обменены.")
                    or tr("Check both inventories.","Проверьте рюкзак и источник."))
            end) then return end
        local rows,choices
        if not next(chosen_slots) and rules.query=="" then rows,choices=refs.local_rows,{}
        else rows,choices=rules.expand_local(gallery,chosen_slots) end
        local moved,why=autoloot.take_selected(inventory,rows,choices)
        chosen_slots={}
        ExecuteWithDelay(100,function()
            ExecuteInGameThread(function()
                autoloot.restore_if_closed(controller,pawn,original,is_current,function()
                    if not is_current() then return end
                    busy=false
                    if moved>0 then
                        signal("pickup")
                        keep_panel_open(tr("TAKEN","ЗАБРАНО"),string.format(tr("Moved slots  %d","Перенесено ячеек  %d"),moved))
                    else
                        keep_panel_open(tr("NO CHANGE","БЕЗ ИЗМЕНЕНИЙ"),warning(why) or why=="empty" and tr("The source is empty.","В открытом теле ничего нет.") or tr("Check the source and free space.","Проверьте предметы и свободное место в рюкзаке."))
                    end
                end)
            end)
        end)
    end,theme.rail,11)
    opened=true

    local overlay=get(function() return inv.LootOverlay end)
    if valid(overlay) then
        hidden_overlay=overlay
        overlay_opacity=get(function() return overlay:GetRenderOpacity() end)
        -- Opacity alone leaves the original grid clickable through F8.
        -- HitTestInvisible keeps the engine's loot slots alive and readable.
        local mode=get(function() return overlay:GetVisibility() end)
        if mode==0 or mode==4 then
            if pcall(function() overlay:SetVisibility(3) end) then overlay_mode=mode end
        end
        pcall(function() overlay:SetRenderOpacity(0.0) end)
    end
    local slot
    if kind=="Overlay" then
        slot=parent:AddChildToOverlay(root)
        assert(valid(slot),"inventory Overlay slot unavailable")
        slot:SetHorizontalAlignment(1);slot:SetVerticalAlignment(2)
    else
        slot=parent:AddChildToCanvas(root)
        assert(valid(slot),"inventory Canvas slot unavailable")
        slot:SetAnchors({Minimum={X=0.5,Y=.48},Maximum={X=0.5,Y=.48}})
        slot:SetAlignment({X=1.0,Y=.5})
        refs.host_slot=slot;slot:SetZOrder(90)
    end
    -- Load currently open body immediately (zero target switching = zero flicker).
    refs.view(previous~=nil)
    read_gallery()
    refs.update_ground_counter()
    current_status={"",""}
    update_status()
    slider_poll_gen = slider_poll_gen + 1
    poll_slider(slider_poll_gen)
    print("[LutMasterPanel] attached to "..tostring(full(inv)).." as "..kind.."\n")
end
local function show_toast(controller, msg)
    toast_gen = toast_gen + 1
    local my_gen = toast_gen
    if valid(toast_root) then
        pcall(function() toast_root:RemoveFromParent() end)
        toast_root = nil
    end
    local huds = get(function() return FindAllOf("W_GameHUD_C") end) or {}
    local target_panel, target_kind, outer
    for _, hud in ipairs(huds) do
        if valid(hud) and get(function() return hud:IsVisible() end) == true then
            local actual = get(function() return hud:GetOwningPlayer() end)
            if not valid(actual) or not valid(controller) or full(actual) == full(controller) then
                local tree = get(function() return hud.WidgetTree end)
                local rw = valid(tree) and get(function() return tree.RootWidget end)
                local k = cls(rw)
                if k == "CanvasPanel" or k == "Overlay" then
                    target_panel, target_kind, outer = rw, k, valid(tree) and tree or hud
                    break
                end
            end
        end
    end
    if not valid(target_panel) then
        print("[LutMasterToast] no HUD panel: " .. tostring(msg) .. "\n")
        return
    end
    local ok = pcall(function()
        local b = create("Border", outer)
        b:SetBrushColor({R=0.05,G=0.05,B=0.045,A=0.96})
        b:SetPadding({Left=18,Top=10,Right=18,Bottom=10})
        b:SetVisibility(3)
        local t = create("TextBlock", outer)
        style_label(t, msg, 15, theme.amber, false)
        b:SetContent(t)
        local sl
        if target_kind == "CanvasPanel" then
            sl = target_panel:AddChildToCanvas(b)
            sl:SetAnchors({Minimum={X=0.5,Y=0.12},Maximum={X=0.5,Y=0.12}})
            sl:SetAlignment({X=0.5,Y=0.5})
            sl:SetAutoSize(true)
            sl:SetZOrder(200)
        else
            sl = target_panel:AddChildToOverlay(b)
            sl:SetHorizontalAlignment(2)
            sl:SetVerticalAlignment(1)
            sl:SetPadding({Left=0,Top=96,Right=0,Bottom=0})
        end
        toast_root = b
    end)
    if ok then
        print("[LutMasterToast] " .. tostring(msg) .. "\n")
        ExecuteWithDelay(3000, function()
            ExecuteInGameThread(function()
                if my_gen == toast_gen and valid(toast_root) then
                    pcall(function() toast_root:RemoveFromParent() end)
                    toast_root = nil
                end
            end)
        end)
    end
end
function M.toggle(controller,pawn)
    if opening or sale_busy then return false end
    if opened then
        local visible=active_screen(inventory,controller)
        close(visible)
        if visible then return true end
    end
    local inv=find_inventory(controller)
    if inv then
        local ok,err=pcall(create_panel,inv,controller,pawn)
        if not ok then
            close()
            print("[LutMasterPanel] unavailable: "..tostring(err).."\n")
            show_toast(controller, tr("AUTOLOOT: UI error", "АВТОЛУТ: Ошибка интерфейса"))
            signal("blocked"); return false
        end
        signal("opened")
        return true
    end
    if not valid(pawn) then
        print("[LutMasterPanel] F8: no player pawn\n")
        show_toast(controller, tr("AUTOLOOT: Player not loaded", "АВТОЛУТ: Игрок не загружен"))
        signal("blocked"); return false
    end
    opening=true
    return autoloot.open_nearby_loot(controller,pawn,loot_radius,function(opened_inv,bodies)
        opening=false
        local ok,err=pcall(create_panel,opened_inv,controller,pawn,bodies and bodies[1])
        if not ok then
            close()
            print("[LutMasterPanel] unavailable: "..tostring(err).."\n")
            show_toast(controller, tr("AUTOLOOT: UI error", "АВТОЛУТ: Ошибка интерфейса"))
            signal("blocked"); return
        end
        signal("opened")
    end,function(reason)
        opening=false
        print("[LutMasterPanel] F8 auto-open failed: "..tostring(reason).."\n")
        show_toast(controller, reason=="locked"
            and tr("Inventory locked","Инвентарь недоступен")
            or tr("Open inventory and press ","Откройте инвентарь и нажмите ")..prefs.label())
        signal("blocked")
    end)
end
function M.result(tag,value)
    if tostring(tag)=="F8 status" then return end
    current_status={tostring(tag or "STATUS"),tostring(value)}
    if opened then
        if not refs.advanced and refs.basic_result then
            local message=trim(value):match("^[^\n]*")
            if tag==tr("MOVED TO BODY","ПЕРЕЛОЖЕНО В ТЕЛО") then message=tr("Moved  ","Переложено  ")..message end
            refs.basic_result(message)
        end
        print("[LutMasterPanel] result "..tostring(tag).." | "..trim(value).."\n")
        pcall(update_status)
    end
end
local function toggle_protection(lock)
    if not refs.advanced or not opened or busy or not active_screen(inventory,current_controller) then return end
    if get(function() return refs.search:HasKeyboardFocus() end) or get(function() return refs.amount:HasKeyboardFocus() end) then return end
    local row
    if not lock then
        for i,tile in ipairs(refs.tiles) do
            if get(function() return tile.button:IsHovered() end) then row=gallery[(cursor-1)*PAGE+i]; break end
        end
    end
    if not row then
        local hover=get(function() return inventory.HoveredItem:GetFullName() end)
        local bag=native_inventory.backpack(inventory)
        for _,item in ipairs(bag and bag.cards or {}) do
            if item.id==hover and get(function() return item.widget:IsHovered() end) then row=item; break end
        end
    end
    if not row then return end
    local id=rules.key(row)
    if lock then id=row.uid end
    if not id then M.result(tr("ITEM","ВЕЩЬ"),tr("ID unavailable.","Нет идентификатора вещи.")); return end
    local list=lock and rules.locked or rules.excluded
    list[id]=not list[id] or nil
    local msg
    if lock then msg=list[id] and tr("Locked","Замок установлен") or tr("Unlocked","Замок снят")
    else msg=list[id] and tr("Type excluded","Тип исключён") or tr("Type allowed","Тип разрешён") end
    M.result(row.title or M.category(row),msg)
    refs.refresh()
    gallery_display(false)
end
local sale_root,sale_label,sale_owner
local sale_message=""
local function sale_inventory(pc,allow_menu)
    if opening or not valid(pc) then return end
    local inv=find_inventory(pc)
    if inv and native_inventory.normal_backpack(inv,allow_menu) then return inv end
end
local function sale_hint(pc)
    local inv=not opened and sale_inventory(pc)
    if not inv or sale_owner~=full(inv) then
        if valid(sale_root) then pcall(function() sale_root:RemoveFromParent() end) end
        sale_root,sale_label,sale_owner=nil,nil,nil
    end
    if not inv then sale_message=""; return end
    if not valid(sale_label) then
        local ok=pcall(function()
            local tree=inv.WidgetTree
            local host=tree.RootWidget
            local kind=cls(host)
            if kind~="CanvasPanel" and kind~="Overlay" then return end
            local b=create("Border",tree)
            b:SetBrushColor({R=.018,G=.015,B=.012,A=.95})
            b:SetVisibility(3)
            pcall(function() b:SetPadding({Left=10,Top=7,Right=10,Bottom=7}) end)
            local t=create("TextBlock",tree)
            b:SetContent(t)
            sale_root,sale_label,sale_owner=b,t,full(inv)
            if kind=="CanvasPanel" then
                local slot=host:AddChildToCanvas(b)
                slot:SetAnchors({Minimum={X=.97,Y=.86},Maximum={X=.97,Y=.86}})
                slot:SetAlignment({X=1,Y=0})
                slot:SetAutoSize(true);slot:SetZOrder(82)
            else
                local slot=host:AddChildToOverlay(b)
                slot:SetHorizontalAlignment(3);slot:SetVerticalAlignment(3)
            end
        end)
        if not ok then
            if valid(sale_root) then pcall(function() sale_root:RemoveFromParent() end) end
            sale_root,sale_label,sale_owner=nil,nil,nil
            return
        end
    end
    if valid(sale_label) then
        local text=sale_message~="" and sale_message or tr("SELL: right-click an item → Sell","ПРОДАЖА: ПКМ по предмету → Продать")
        pcall(style_label,sale_label,text,14,theme.amber,false)
    end
end
local function sale_status(pc,msg)
    sale_message=msg
    sale_hint(pc)
    print("[LutMasterCash] "..msg.."\n")
end
local function quote_backpack(inv,pawn,selected)
    if not native_inventory.normal_backpack(inv,selected~=nil) then return end
    local hover=full(selected or get(function() return inv.HoveredItem end))
    local bag=native_inventory.backpack(inv)
    if not hover or not bag or bag.truncated then return end
    for _,r in ipairs(bag.cards) do
        if r.id==hover and (selected or get(function() return r.widget:IsHovered() end)==true) and native_inventory.live(r)
            and not r.quest and not rules.excludes(r) and not native_inventory.protected(r.widget) then
            native_inventory.describe(inv,r,selected~=nil)
            local gear=r.category=="weapon" or r.category=="armor"
            if not r.price or (gear and not r.durability) then return end
            local n=tonumber(r.count) or 1
            local amount=math.floor(r.price*opt.buyback*(100-opt.commission)*(gear and r.durability or 100)/1000000)
            local item={uid=r.uid,key=rules.key(r),count=n,category=r.category,price=r.price,condition=r.durability,amount=amount}
            return trial.prepare(inv,pawn,"backpack",{item},selected~=nil),r.title or M.category(r),math.floor(100*(r.price-amount)/r.price+.5),amount
        end
    end
end
-- Native right-click injection is disabled after a live access violation.
local context_sale_enabled=false
local sale_menu_button,sale_menu_ticket,sale_menu_inv,sale_menu_id
local last_menu_diag
local function clear_sale_menu()
    if valid(sale_menu_button) then pcall(function() sale_menu_button:RemoveFromParent() end) end
    sale_menu_button,sale_menu_ticket,sale_menu_inv,sale_menu_id=nil,nil,nil,nil
end
local function refresh_sale_menu(pc)
    local raw=valid(pc) and find_inventory(pc)
    local menu=raw and get(function() return raw.RightClickMenuWidget end)
    if not valid(menu) or get(function() return menu:IsVisible() end)~=true then last_menu_diag=nil;clear_sale_menu();return end
    local inv=sale_inventory(pc,true)
    local clicked=raw and get(function() return raw.CurrClickedItem end)
    local diag=tostring(inv~=nil).." clicked="..tostring(full(clicked)).." menu="..tostring(full(menu))
    if diag~=last_menu_diag then print("[LutMasterCashMenu] "..diag.."\n");last_menu_diag=diag end
    if not inv then clear_sale_menu();return end
    local id=full(clicked)
    local container=get(function()return menu.Menu end)
    if not id or not valid(container) then clear_sale_menu();return end
    local actual= native_inventory.backpack(inv)
    local is_bag=false
    for _,r in ipairs(actual and actual.cards or {}) do
        if r.id==id and native_inventory.live(r) then is_bag=true;break end
    end
    if not is_bag then clear_sale_menu();return end
    if sale_menu_id==id and valid(sale_menu_button)
        and full(get(function()return sale_menu_button:GetParent() end))==full(container) then return end
    clear_sale_menu()
    local pawn=get(function()return pc.Pawn end)
    local t,name,loss,amount=quote_backpack(inv,pawn,clicked)
    local ok,err=pcall(function()
        local b=create("Button",menu)
        local font, style
        if container:GetChildrenCount()>0 then
            local sample=container:GetChildAt(0)
            style=get(function()return sample.ButtonClick.WidgetStyle end)
            font=get(function()return sample.Label.Font end)
            if not font then font=get(function()return sample.Label.CommonTextObj.Font end) end
        end
        if style then pcall(function() b:SetStyle(style) end) end
        b:SetBackgroundColor(theme.raised)
        pcall(function() b.IsFocusable=false end)
        local l=create("TextBlock",menu)
        local caption=amount and string.format(tr("Sell: +%d C. (−%d%%)","Продать: +%d к. (−%d%%)"),amount,loss)
            or tr("Sell unavailable","Продажа недоступна")
        if not t and trial.state()=="ready" then caption=caption.."\n"..tr("First: 1 food / med","Сначала 1 еда / аптечка") end
        style_label(l,caption,13,t and theme.text or theme.dim,false)
        if font then pcall(function() l:SetFont(font) end) end
        b:SetContent(l)
        b:SetIsEnabled(t~=nil and not busy and not sale_busy)
        pcall(function()b:SetToolTipText(FText(string.format(tr("Trader commission %d%%; quote includes buyback and condition.","Комиссия торговца %d%%; цена учитывает выкуп и состояние."),opt.commission))) end)
        local slot=container:AddChildToVerticalBox(b)
        assert(valid(slot),"menu slot unavailable")
        sale_menu_button,sale_menu_ticket,sale_menu_inv,sale_menu_id=b,t,inv,id
        print("[LutMasterCashMenu] attached price="..tostring(t and t.amount).."\n")
    end)
    if not ok then print("[LutMasterCashMenu] attach failed: "..tostring(err).."\n");clear_sale_menu() end
end
local function click_sale_menu(pc)
    if busy or sale_busy or not valid(sale_menu_button) or not sale_menu_ticket
       or get(function()return sale_menu_button:IsHovered() end)~=true then return false end
    local inv=sale_inventory(pc,true)
    local pawn=get(function()return pc.Pawn end)
    if full(inv)~=full(sale_menu_inv) or not valid(pawn) then clear_sale_menu();return true end
    local menu=get(function()return inv.RightClickMenuWidget end)
    local clicked=get(function()return inv.CurrClickedItem end)
    if not valid(menu) or get(function()return menu:IsVisible()end)~=true or full(clicked)~=sale_menu_id then clear_sale_menu();return true end
    local ticket=sale_menu_ticket
    local fresh=quote_backpack(inv,pawn,clicked)
    clear_sale_menu()
    if not trial.matches(ticket,fresh) then sale_status(pc,tr("Selection changed","Предмет или цена изменились"));return true end
    pcall(function() inv:HideRightClickMenu() end)
    local function current()
        return not busy and full(sale_inventory(pc))==full(inv) and valid(pawn) and full(pc.Pawn)==full(pawn)
    end
    if not current() then sale_status(pc,tr("Close the context menu and retry","Закрой меню и повтори"));return true end
    sale_busy=true
    sale_status(pc,tr("Checking sale…","Проверка продажи…"))
    local function finish(status,sold,paid)
        sale_busy=false
        print("[LutMasterCash] result="..status.." sold="..tostring(sold).." coupons="..tostring(paid).."\n")
        if status=="paid" then sale_status(pc,string.format(tr("SOLD: +%d coupons","ПРОДАНО: +%d купонов"),paid))
        elseif status=="blocked" then sale_status(pc,tr("Sale blocked","Продажа заблокирована"))
        else sale_status(pc,tr("Check inventory. Do not save.","Проверь инвентарь. Не сохраняй игру.")) end
    end
    if not pcall(trial.run,ticket,inv,pc,pawn,current,finish) then finish("uncertain") end
    return true
end

local function bind_cash_hold()
    if not Key.F then return end
    local pending=false
    RegisterKeyBind(Key.F,function()
        if pending or busy or sale_busy or opened or opening then return end
        pending=true
        ExecuteInGameThread(function()
            pending=false
            if opened or opening or busy or sale_busy then return end
            local pc=get(function() return require("UEHelpers").GetPlayerController() end)
            local f=get(function() return {KeyName=FName("F")} end)
            if not valid(pc) or not f then return end
            local view
            for _,v in ipairs(get(function() return FindAllOf("W_Trade_C") end) or {}) do
                if valid(v) and get(function() return v:IsVisible() end)==true then
                    if view then return end
                    view=v
                end
            end
            if view then
                pending=true
                native_inventory.hold_trade(pc,view,function()
                    if opened or busy or sale_busy then return end
                    return get(function() return pc:GetInputKeyTimeDown(f)*1000 end)
                end,opt.use_hold_ms,function(status,amount)
                    pending=false
                    print("[LutMasterTrade] "..status.." coupons="..tostring(amount or 0).."\n")
                end)
                return
            end
        end)
    end)
    print("[LutMasterCash] Backpack context sale, state="..tostring(trial.state()).."\n")
end

-- Companion is a sibling of the native popup, not a child of its dynamic
-- menu. Only the player's bag is eligible. No inventory traversal or tooltip
-- mutation is done while the popup is open.
local companion_enabled=false
local companion,serial=nil,0
local function clear_companion()
    serial=serial+1
    local old=companion
    companion=nil
    if old and valid(old.button) then pcall(function() old.button:RemoveFromParent() end) end
end
local function current_popup(pc)
    local inv=valid(pc) and find_inventory(pc)
    if not inv then return end
    local menu=get(function()return inv.RightClickMenuWidget end)
    if not valid(menu) or get(function()return menu:IsVisible()end)~=true then return end
    local clicked=get(function()return inv.CurrClickedItem end)
    local id=full(clicked)
    -- Native paths in the live log distinguish player, loot and equipment.
    if not id or not id:find(".InventoryWidget.",1,true) then return end
    return inv,menu,clicked,id
end
local function popup_row(pc)
    clear_companion()
    if busy or sale_busy or opening then return end
    local inv,menu,clicked,id=current_popup(pc)
    if not inv then return end
    local parent=get(function()return menu:GetParent()end)
    local slot=get(function()return menu.Slot end)
    local pos,align,anchors,size,zorder
    if cls(parent)=="CanvasPanel" and cls(slot)=="CanvasPanelSlot" then
        pos=get(function()return slot:GetPosition()end)
        align=get(function()return slot:GetAlignment()end)
        anchors=get(function()return slot:GetAnchors()end)
        size=get(function()return menu:GetDesiredSize()end)
        if not size or not size.X or not size.Y or size.X<90 or size.Y<20 then
            size=get(function()return slot:GetSize()end)
        end
        zorder=get(function()return slot:GetZOrder()end) or 100
    else
        -- Retail game shows the right-click popup as a top-level viewport
        -- widget. Its surrounding inventory canvas remains a stable host.
        local host,kind=safe_parent(inv)
        local layout=get(function()return StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")end)
        if kind~="CanvasPanel" or not valid(layout) then
            print("[LutMasterCashCompanion] no stable viewport canvas/layout\n");return
        end
        parent=host
        pos=get(function()return layout:GetMousePositionOnViewport(inv)end)
        if not pos or type(pos.X)~="number" or type(pos.Y)~="number" then
            print("[LutMasterCashCompanion] mouse position unavailable\n");return
        end
        align={X=0,Y=0}
        anchors={Minimum={X=0,Y=0},Maximum={X=0,Y=0}}
        size=get(function()return menu:GetDesiredSize()end)
        if not size or not size.X or not size.Y or size.X<90 or size.Y<20 then size={X=240,Y=105} end
        -- The popup can flip above the cursor near the viewport bottom.
        local vp=get(function()return layout:GetViewportSize(inv)end)
        local scale=get(function()return layout:GetViewportScale(inv)end)
        if vp and type(vp.X)=="number" and type(vp.Y)=="number" and type(scale)=="number" and scale>0 then
            pos={X=math.max(0,math.min(pos.X,vp.X/scale-size.X)),Y=math.max(0,math.min(pos.Y,vp.Y/scale-size.Y-36))}
        end
        zorder=250
    end
    if not pos or not align or not anchors or not size or type(size.X)~="number" or type(size.Y)~="number"
        or size.X<90 or size.X>800 or size.Y<20 or size.Y>900
        or anchors.Minimum.X~=anchors.Maximum.X or anchors.Minimum.Y~=anchors.Maximum.Y then
        print("[LutMasterCashCompanion] unsupported popup geometry\n");return
    end
    local height=32
    local outer=get(function()return inv.WidgetTree end)
    if not valid(outer) then return end
    local b,l
    local ok,err=pcall(function()
        b=create("Button",outer)
        l=create("TextBlock",outer)
        b:SetBackgroundColor(theme.raised)
        b:SetContent(l)
        pcall(function() b.IsFocusable=false end)
        local baseLoss=math.floor(100-opt.buyback*(100-opt.commission)/100+.5)
        style_label(l,string.format(tr("Sell  (−%d%% base)","Продать  (−%d%% базово)"),baseLoss),13,theme.text)
        local target=parent:AddChildToCanvas(b)
        assert(valid(target),"sibling canvas slot unavailable")
        target:SetAnchors({Minimum={X=anchors.Minimum.X,Y=anchors.Minimum.Y},Maximum={X=anchors.Maximum.X,Y=anchors.Maximum.Y}})
        target:SetAlignment({X=align.X,Y=align.Y})
        target:SetPosition({X=pos.X,Y=pos.Y+(1-align.Y)*size.Y+align.Y*height+2})
        target:SetSize({X=size.X,Y=height})
        target:SetZOrder(zorder+1)
    end)
    if not ok then
        if valid(b) then pcall(function()b:RemoveFromParent()end) end
        print("[LutMasterCashCompanion] attach failed: "..tostring(err).."\n");return
    end
    local c={button=b,label=l,owner=full(inv),menu=full(menu),item=id,serial=serial}
    companion=c
    print("[LutMasterCashCompanion] attached\n")
    -- Short bounded watcher ensures the sibling never outlives its native popup.
    local function expire(n)
        if companion~=c then return end
        if c.confirm then
            local live=find_inventory(pc)
            if full(live)~=c.owner or n>=45 then clear_companion();return end
        else
            local live,shown,_,selected=current_popup(pc)
            if full(live)~=c.owner or full(shown)~=c.menu or selected~=c.item or n>=45 then clear_companion();return end
        end
        ExecuteWithDelay(200,function()ExecuteInGameThread(function()expire(n+1)end)end)
    end
    ExecuteWithDelay(200,function()ExecuteInGameThread(function()expire(1)end)end)
end
local function companion_quote(pc,c)
    local inv=find_inventory(pc)
    local pawn=get(function()return pc.Pawn end)
    if full(inv)~=c.owner or not valid(pawn) or busy or sale_busy then return end
    local bag=native_inventory.backpack(inv)
    for _,r in ipairs(bag and bag.cards or {}) do
        if r.id==c.item and native_inventory.live(r) then return quote_backpack(inv,pawn,r.widget),inv,pawn end
    end
end
local function companion_click(pc)
    local c=companion
    if not c or busy or sale_busy or not valid(c.button) then return false end
    if get(function()return c.button:IsHovered()end)~=true then clear_companion();return false end
    if not c.confirm then
        local inv,menu,_,id=current_popup(pc)
        if full(inv)~=c.owner or full(menu)~=c.menu or id~=c.item then clear_companion();return true end
        c.confirm=true
        pcall(function()inv:HideRightClickMenu()end)
        -- Only after the native popup is closed do we read the stable bag and
        -- call the proven price routine. Click the displayed exact quote to sell.
        ExecuteWithDelay(150,function()ExecuteInGameThread(function()
            if companion~=c then return end
            local ticket=companion_quote(pc,c)
            if not ticket then
                pcall(style_label,c.label,trial.state()=="ready" and tr("First sale: one food / med","Сначала продай 1 еду / аптечку") or tr("Cannot verify sale","Цена / защита не подтверждены"),12,theme.dim)
                return
            end
            c.ticket=ticket
            local price=ticket.items[1].price
            local loss=math.floor((1-ticket.amount/price)*100+.5)
            pcall(style_label,c.label,string.format(tr("Sell +%d C. (−%d%%)","Продать +%d к. (−%d%%)"),ticket.amount,loss),13,theme.amber)
        end)end)
        return true
    end
    if not c.ticket then clear_companion();return true end
    local fresh,inv,pawn=companion_quote(pc,c)
    if not trial.matches(c.ticket,fresh) then clear_companion();return true end
    local ticket=c.ticket
    clear_companion()
    local function current()
        return not busy and full(find_inventory(pc))==c.owner and valid(pawn) and full(pc.Pawn)==full(pawn)
    end
    sale_busy=true
    local function finish(status,sold,paid)
        sale_busy=false
        print("[LutMasterCash] companion result="..status.." sold="..tostring(sold).." coupons="..tostring(paid).."\n")
        if status=="paid" then show_toast(pc,string.format(tr("SOLD: +%d coupons","ПРОДАНО: +%d купонов"),paid))
        else show_toast(pc,tr("Sale not confirmed. Check inventory.","Продажа не подтверждена. Проверь инвентарь.")) end
    end
    if not pcall(trial.run,ticket,inv,pc,pawn,current,finish) then finish("uncertain") end
    return true
end

M.refresh_sale_menu=refresh_sale_menu
M.popup_row=popup_row
function M.prepare_reload()
    if opening or busy or sale_busy then return false end
    close()
    clear_companion()
    clear_sale_menu()
    for _,widget in pairs({toast_root,sale_root}) do
        if valid(widget) then widget:RemoveFromParent() end
    end
    return true
end

function M.start()
    bind_cash_hold()
    -- The ordinary inventory has no SLoot window. Refresh its non-interactive
    -- hint only on the real UE4SS game thread, and hide it in every loot/trade view.
    if context_sale_enabled and type(RegisterHook)=="function" then
        local function monitor_sale()
            local pc=get(function() return require("UEHelpers").GetPlayerController() end)
            pcall(sale_hint,pc)
            pcall(refresh_sale_menu,pc)
            ExecuteWithDelay(valid(sale_menu_button) and 100 or 250,function() ExecuteInGameThread(monitor_sale) end)
        end
        ExecuteWithDelay(500,function() ExecuteInGameThread(monitor_sale) end)
    end
    -- Ground collection is manual, so no drop hooks are required.
    if Key.L then pcall(RegisterKeyBind,Key.L,function() ExecuteInGameThread(function() toggle_protection(true) end) end) end
    if Key.X then pcall(RegisterKeyBind,Key.X,function() ExecuteInGameThread(function() toggle_protection(false) end) end) end
    if type(NotifyOnNewObject)=="function" then
        pcall(NotifyOnNewObject,"/Script/UMG.UserWidget",function(widget)
            if not opened then return end
            if cls(widget)=="W_Inventory_C" then
                recent_inventory=widget
            end
        end)
    end
    local function cancel_collection()
        if companion then ExecuteInGameThread(clear_companion) end
        if not opened or not busy then return end
        local session=refs
        ExecuteInGameThread(function()
            if session==refs and busy then close() end
        end)
    end
    if Key.ESCAPE then pcall(RegisterKeyBind,Key.ESCAPE,cancel_collection) end
    if Key.I then pcall(RegisterKeyBind,Key.I,cancel_collection) end
    if Key.TAB then pcall(RegisterKeyBind,Key.TAB,cancel_collection) end
    if companion_enabled and Key.RIGHT_MOUSE_BUTTON and type(RegisterHook)=="function" then
        pcall(RegisterKeyBind,Key.RIGHT_MOUSE_BUTTON,function()
            ExecuteWithDelay(100,function() ExecuteInGameThread(function()
                pcall(popup_row,get(function()return require("UEHelpers").GetPlayerController()end))
            end) end)
        end)
    end
    if Key.LEFT_MOUSE_BUTTON then
        local UEHelpers=require("UEHelpers")
        RegisterKeyBind(Key.LEFT_MOUSE_BUTTON,function()
            if not opened and not companion and (not context_sale_enabled or not sale_menu_button) then return end
            local clicked_session=refs
            ExecuteInGameThread(function()
                if clicked_session~=refs then return end
                if companion and companion_click(get(function()return UEHelpers.GetPlayerController()end)) then return end
                if context_sale_enabled and click_sale_menu(get(function()return UEHelpers.GetPlayerController()end)) then return end
                if not opened then return end
                local controller=get(function() return UEHelpers.GetPlayerController() end)
                if not active_screen(inventory,controller) then return end
                for _,item in ipairs(click_targets) do
                    if item.canvas==(refs.advanced and layer or refs.basic) and valid(item.button) and get(function()return item.button:GetVisibility()end)==0
                       and get(function()return item.button:IsHovered()end)==true then
                        local closing=item.button==refs.hide or item.button==refs.basic_close
                        if not refs.advanced and not closing and not busy then
                            if item.button~=refs.basic_dump and not refs.commit_limit() then return end
                        end
                        if not refs.disabled[item.button] and (not busy or closing) then
                            if refs.advanced and not busy and refs.read_query then refs.read_query() end
                            if not busy and refs.read_amount and (item.button==refs.take_btn or item.button==refs.less or item.button==refs.more) and not refs.read_amount() then return end
                            bug.wrap("inventory-button",item.go)
                        end
                        return
                    end
                end
            end)
        end)
    end
end
return M
