-- LutMaster native inventory page. No viewport overlay, cursor or input-mode changes.
local config = require("config")
local prefs=require("preferences")
local native_inventory = require("native_inventory")
local autoloot = require("autoloot")
local rules=require("loot_rules")
local opt=config.loot_options
local M = {}
local opened, root, inventory, layer, status_label, status_panel
local hidden_overlay, overlay_opacity, overlay_mode
local opening
local weapon_mode, ground_ammo_only = "weapons_intact", false
local busy = false
local slider_poll_gen = 0
local toast_root, toast_gen = nil, 0
local current_controller, current_pawn
local click_targets, refs = {}, {}
local current_status = {"",""}
local game_font
local recent_inventory
local ru = config.language == "ru"
local function tr(en, localized) return ru and localized or en end
function M.category(row)
    return tr(row.category_en,row.category_ru) or tr("Item","Предмет")
end

-- UMG expects linear RGB. Match the near-black inventory, warm type and amber gauges.
local theme = {
    bg={R=.005,G=.0045,B=.004,A=1}, edge={R=.099,G=.086,B=.063,A=1},
    edge_soft={R=.049,G=.042,B=.031,A=1}, cap={R=.018,G=.015,B=.012,A=1},
    rail={R=.023,G=.020,B=.017,A=1}, raised={R=.039,G=.034,B=.027,A=1},
    slot_bg={R=.011,G=.010,B=.009,A=1}, slot_edge={R=.056,G=.050,B=.035,A=1},
    text={R=.73,G=.70,B=.57,A=1}, dim={R=.425,G=.406,B=.32,A=1},
    amber={R=.94,G=.365,B=.012,A=1}, gauge={R=.59,G=.19,B=.003,A=1},
    empty={R=.017,G=.017,B=.017,A=1}, muted={R=.24,G=.228,B=.18,A=1},
    sel_bg={R=.275,G=.096,B=.004,A=.47}, dump={R=.18,G=.023,B=.014,A=1},
    selected={R=.026,G=.079,B=.069,A=1}, active_line={R=.23,G=.49,B=.37,A=1},
    take_hi={R=.11,G=.055,B=.014,A=1}, danger={R=.7,G=.092,B=.048,A=1},
    clear={R=0,G=0,B=0,A=0}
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
    position(canvas,b,x,y,w,h,z)
    return b
end
local function style_label(t,value,size,color, wrap)
    t:SetText(FText(value))
    t:SetColorAndOpacity({SpecifiedColor=color,ColorUseRule=0})
    local font=t.Font
    if font then pcall(function()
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
        local trim=rectangle(outer,canvas,x+8,y+h-3,w-16,2,theme.edge,10)
        refs.trims[b]=trim
        if w==244 and h>=40 then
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
    local was_open=opened
    opened=false
    if not keep_source then autoloot.clear_source() end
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
local PAGE=12
local RADAR_X, RADAR_Y, RADAR_SIZE, RADAR_MAX_BLIPS = 391, 58, 198, 24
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
                    if autoloot.wanted(item,mode,refs.need) and rules.reserve(budget,item.kg) then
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
                if rules.reserve(budget,weight) then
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
        text=text.." · "..(ru and kg:gsub("%.",",") or kg)..tr(" kg"," кг")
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
    enable(refs.unload,refs.unload_label,unloadable and not opt.limit_weight,theme.rail)
    local here=refs.source and not refs.source.stash and autoloot.reachable(current_pawn,refs.source.actor,loot_radius,current_controller)
    enable(refs.dump_btn,refs.dump_lbl,here,theme.dump)
    enable(refs.basic_dump,refs.basic_dump_text,here,theme.dump)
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
        local clear=math.abs(px-RADAR_CX)<86 and math.abs(py-RADAR_CY)<86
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
        if missed >= 3 and (not busy or missed>=10) then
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
    local found,_,_,blocked=autoloot.find_nearby_bodies(current_pawn,scan_r,current_controller)
    radar_bodies=found
    refs.blocked=blocked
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
        refs.selection:SetText(FText(#gallery==0 and tr("No items","Нет предметов") or string.format(tr("Slots  %d","Ячеек  %d"),#gallery)))
    end
    refresh_actions()
    update_radar()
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
            if apply_icon(c.icon, row, c.ix, c.iy, c.iw, c.ih) then
                c.icon:SetVisibility(3)
                c.fallback:SetVisibility(1)
            else
                c.icon:SetVisibility(1)
                local label=M.category(row)
                if row.category=="ammo" then
                    local variant=(row.icon_full or ""):match("_([%a]+)$")
                    label=(rules.caliber(row.icon_full) or label):gsub("^(%d)(%d%d)x",ru and "%1,%2x" or "%1.%2x")..(variant and "\n"..variant:upper() or "")
                end
                c.fallback:SetText(FText(label))
                c.fallback:SetVisibility(3)
            end
            if row.count or rules.excludes(row) then
                c.quantity:SetText(FText(rules.excludes(row) and "×" or row.count))
                c.quantity:SetVisibility(3)
            else
                c.quantity:SetVisibility(1)
            end
            local sel_v = chosen_slots[k] and 3 or 1
            c.mark:SetVisibility(sel_v)
            if valid(c.mark_bot) then c.mark_bot:SetVisibility(sel_v) end
            if valid(c.sel_fill) then c.sel_fill:SetVisibility(sel_v) end
            if valid(c.cond_dot) then
                local _, ccol = cond_text_and_color(row)
                if ccol then
                    c.cond_dot:SetBrushColor(ccol)
                    c.cond_dot:SetVisibility(3)
                else
                    c.cond_dot:SetVisibility(1)
                end
            end
        else
            c.button:SetVisibility(1)
            c.icon:SetVisibility(1)
            c.fallback:SetVisibility(1)
            c.quantity:SetVisibility(1)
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
local W,H=626,784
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
    autoloot.collect_bodies(current_controller,current_pawn,loot_radius,mode,original,is_current,function(bodies,moved,total,batch,records)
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
end

local function weight_meter(outer)
    refs.free=label(outer,layer,368,634,215,26,"",15,theme.text)
    local brush=get(function() return inventory.InventoryWidget.WeightIcon.Brush end)
        or get(function() return inventory.LootGridWidget.WeightIcon.Brush end)
    if brush and valid(get(function() return brush.ResourceObject end)) then
        pcall(function()
            local icon=create("Image",outer)
            icon:SetBrush(brush)
            icon:SetColorAndOpacity(theme.amber)
            icon:SetVisibility(3)
            position(layer,icon,589,633,21,24,5)
        end)
    end
    -- Fill and clip each of the five cells, including fractional segments.
    local bars={}
    for i=1,5 do
        local x=368+(i-1)*49
        rectangle(outer,layer,x,662,47,8,theme.empty,4)
        local fill=create("Border",outer)
        fill:SetVisibility(3)
        fill:SetBrushColor(theme.gauge)
        bars[i]=position(layer,fill,x,663,47,6,5)
    end
    refs.refresh_weight=function(w)
        local reserved=w and w.limit-rules.limit(w) or 0
        local remaining=w and math.max(0,w.limit-w.kg-reserved)
        local txt=remaining and string.format(tr("AVAILABLE  %.1f kg","СВОБОДНО  %.1f кг"),remaining)
            or tr("UNKNOWN WEIGHT","ВЕС НЕИЗВЕСТЕН")
        refs.free:SetText(FText(ru and txt:gsub("%.",",") or txt))
        local ratio=w and math.min(1,(w.kg+reserved)/w.limit) or 0
        for i,slot in ipairs(bars) do
            local amount=math.max(0,math.min(1,ratio*5-(i-1)))
            slot:SetSize({X=math.floor(47*amount+.5),Y=6})
        end
    end
end

local function style_input(box)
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
        f.Size=12
    end)
end

local BW,BH=406,424
local function kg_text(kg)
    local s=string.format("%.1f",kg):gsub("%.0$","")
    return (ru and s:gsub("%.",",") or s)
end

local function build_basic(outer,host)
    local page=create("CanvasPanel",outer)
    refs.basic=page
    position(host,page,0,0,BW,BH,1)
    rectangle(outer,page,0,0,BW,BH,theme.edge,0)
    rectangle(outer,page,2,2,BW-4,BH-4,theme.bg,1)
    rectangle(outer,page,2,2,BW-4,49,theme.cap,2)
    rectangle(outer,page,18,50,103,3,theme.gauge,4)
    label(outer,page,18,12,164,32,tr("AUTOLOOT","АВТОЛУТ"),19,theme.text)
    button(outer,page,184,8,157,35,tr("Advanced","Дополнительно"),function() refs.view(true) end,theme.rail,12)
    refs.basic_close=button(outer,page,351,7,44,37,"×",function() close(true) end,theme.rail,22)
    label(outer,page,19,69,166,26,tr("Backpack","Вес рюкзака"),13,theme.dim)
    local weight=label(outer,page,182,65,205,30,"",16,theme.text)
    pcall(function() weight:SetJustification(2) end)
    local bars={}
    for i=1,5 do
        local x=19+(i-1)*74
        rectangle(outer,page,x,100,72,7,theme.empty,4)
        local fill=create("Border",outer)
        fill:SetVisibility(3); fill:SetBrushColor(theme.gauge)
        bars[i]=position(page,fill,x,101,72,5,5)
    end
    label(outer,page,19,128,172,26,tr("Weight limit, kg","Брать до, кг"),14,theme.text)
    local input=create("EditableTextBox",outer)
    style_input(input)
    input:SetVisibility(0)
    pcall(function() input:SetJustification(1); input.SelectAllTextWhenFocused=true end)
    position(page,input,242,119,96,39,9)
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
    local less=button(outer,page,194,119,40,39,"−",function() step(-1) end,theme.rail,15)
    local more=button(outer,page,346,119,40,39,"+",function() step(1) end,theme.rail,15)
    refs.basic_best,refs.basic_best_text=button(outer,page,19,179,368,52,tr("TAKE BEST LOOT","ВЗЯТЬ ЛУЧШЕЕ"),function()
        if refs.nearby then refs.pick_body(refs.nearby) else refs.take_best() end
    end,theme.take_hi,16)
    local detail=label(outer,page,19,237,368,25,"",12,theme.dim)
    refs.basic_ground,refs.basic_ground_text=button(outer,page,19,270,368,42,tr("TAKE FROM GROUND","ВЗЯТЬ С ЗЕМЛИ"),function()
        refs.take_ground()
    end,theme.raised,13)
    rectangle(outer,page,19,328,368,1,theme.edge_soft,3)
    refs.basic_dump,refs.basic_dump_text=button(outer,page,19,346,368,43,tr("MOVE BACKPACK TO BODY","ВЕСЬ РЮКЗАК В ТЕЛО"),function()
        refs.dump()
    end,theme.dump,13)
    local note=label(outer,page,19,394,368,22,"",11,theme.dim)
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
            slot:SetSize({X=math.floor(72*math.max(0,math.min(1,ratio*5-i+1))+.5),Y=5})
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
            title=refs.source and tr("NEXT BODY","СЛЕДУЮЩЕЕ ТЕЛО") or tr("OPEN BODY","ОТКРЫТЬ ТЕЛО")
            summary=tr("Distance  ","Расстояние  ")..kg_text(refs.nearby.distance)..tr(" m"," м")
        elseif not refs.source and refs.blocked and refs.blocked.distance<=loot_radius then
            if refs.blocked.reason=="height" then
                summary=tr("Move to the same floor","Тело на другой высоте")
            elseif refs.blocked.reason=="sight" then
                summary=tr("Move into view of the body","Тело вне прямой видимости")
            else summary=tr("Open a body in the game","Откройте тело вручную") end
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
    refs.view=function(advanced)
        refs.advanced=advanced
        page:SetVisibility(advanced and 1 or 4)
        layer:SetVisibility(advanced and 4 or 1)
        local width,height=advanced and W or BW,advanced and H or BH
        root:SetWidthOverride(width); root:SetHeightOverride(height)
        if refs.host_slot then
            refs.host_slot:SetSize({X=width,Y=height})
            refs.host_slot:SetPosition({X=-230-(W-width)/2,Y=-23})
        end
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


local function set_button_visible(b,show)
    b:SetVisibility(show and 0 or 1)
    local line=refs.trims[b]
    if line then line:SetVisibility(show and 3 or 1) end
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
        refs.editing=show
        refs.lock_hint:SetVisibility(show and 1 or 3)
        heading:SetText(FText(show and tr("RESTOCK TO","ПОПОЛНЯТЬ ДО") or tr("QUICK LOOT","БЫСТРЫЙ СБОР")))
        switch_text:SetText(FText(show and tr("Done","Готово") or tr("Settings","Настройки")))
        for _,c in ipairs(refs.categories) do set_button_visible(c.b,not show) end
        set_button_visible(refs.best_button,not show)
        set_button_visible(refs.run_button,not show)
        set_button_visible(refs.unload,not show)
        for _,b in ipairs(controls) do set_button_visible(b,show) end
        for _,l in ipairs(labels) do l:SetVisibility(show and 3 or 1) end
    end
    local switch
    refs.options=function(show)
        show_options(show)
        tone(switch,show and theme.selected or theme.rail)
    end
    switch,switch_text=button(outer,layer,217,483,123,36,"",function()
        refs.options(not refs.editing)
    end,theme.rail,11)
    local function save()
        if not prefs.save() then
            M.result(tr("SETTINGS","НАСТРОЙКИ"),tr("Session only. Cannot save preferences.","Не удалось записать настройки. Изменения до перезапуска."))
        end
    end
    option(14,747,159,tr("Language  EN","Язык  RU"),function()
        local inv,ctrl,pawn,old=inventory,current_controller,current_pawn,refs
        local selected,page=chosen_slots,cursor
        ru=not ru
        config.language=ru and "ru" or "en"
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
        if not prefs.next_key() then
            M.result(tr("HOTKEY","КЛАВИША"),tr("No free key available.","Нет свободной клавиши."))
            return
        end
        key_label:SetText(FText(caption()))
        refs.hide_hint:SetText(FText(prefs.label()..tr("  HIDE","  СКРЫТЬ")))
        save()
    end)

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
        refs.refresh_basic(best,detail)
        return best
    end
    refs.take_best=function()
        local best=refresh_best()
        if best.count>0 then collect("best",best_title,best.plan,is_current) end
    end
    refs.best_button,refs.best_label=button(outer,layer,14,529,326,47,best_title,refs.take_best,theme.take_hi,11)
    refs.run_button,refs.run=button(outer,layer,14,690,159,48,"",function()
        collect("raid",tr("RESTOCK","ПОПОЛНЕНИЕ ЗАПАСОВ"),nil,is_current)
    end,theme.raised,10)
    refs.unload,refs.unload_label=button(outer,layer,181,690,159,48,"",function()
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
            gallery={}
            for _,row in ipairs(refs.local_rows or {}) do
                if rules.query=="" or rules.matches(row,rules.query) then gallery[#gallery+1]=row end
            end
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
    refs.weight_btn,refs.weight=tool(368,511,122,"",function()
        opt.limit_weight=not opt.limit_weight
        refresh()
        M.result(tr("WEIGHT","ВЕС"),opt.limit_weight and tr("Only items of known weight.","Только вещи с известным весом.") or tr("Limit disabled.","Ограничение снято."))
    end)
    local _,reserve=tool(496,511,116,"",function()
        opt.target_kg=nil
        opt.reserve_kg=({[0]=1,[1]=2,[2]=3,[3]=5,[5]=10})[opt.reserve_kg] or 0
        refresh()
    end)
    refs.reserve=reserve
    weight_meter(outer)
    refs.lock_hint=label(outer,layer,14,754,326,19,tr("L   Lock backpack item","L   Замок на вещь в рюкзаке"),10,theme.dim)
    label(outer,layer,368,678,244,19,tr("X   Exclude item type","X   Исключить тип вещи"),10,theme.dim)
end

local function build_radar(outer,layer)
    -- Large live top-down corpse radar with dynamic capture-radius box.
    local function rbox(x,y,w,h,col,z)
        return rectangle(outer,layer,x,y,w,h,col,z)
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
    rtxt(RADAR_CX-4,RADAR_Y+2,12,16,"^",12,theme.amber,9)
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

    rectangle(outer,layer,0,0,W,H,theme.edge,0)
    -- Skip stretched JPG/SetRenderOpacity backdrop to avoid Slate offscreen tearing/VHS artifacts.
    rectangle(outer,layer,2,2,350,H-4,theme.bg,2)
    rectangle(outer,layer,352,2,2,H-4,theme.edge,3)
    rectangle(outer,layer,354,2,W-356,H-4,theme.bg,2)
    rectangle(outer,layer,2,2,W-4,43,theme.cap,3)
    rectangle(outer,layer,14,46,326,1,theme.edge_soft,3)
    rectangle(outer,layer,14,45,94,3,theme.gauge,4)
    rectangle(outer,layer,368,46,244,1,theme.edge_soft,3)
    button(outer,layer,14,7,157,34,tr("< Basic","< Основное"),function() refs.view(false) end,theme.rail,13)
    label(outer,layer,368,13,87,26,tr("RADAR","РАДАР"),15,theme.text)
    build_radar(outer,layer)
    build_tools(outer,is_current)
    refs.hide_hint=label(outer,layer,451,16,119,22,prefs.label()..tr("  HIDE","  СКРЫТЬ"),10,theme.dim)
    refs.hide=button(outer,layer,573,5,42,38,"×",function() close(true) end,theme.rail,22)
    pcall(function() refs.hide:SetToolTipText(FText(tr("Show regular loot","Вернуться к обычной добыче"))) end)
    refs.pick_body=function(body)
        if busy or not body or autoloot.stash(pawn) or not autoloot.reachable(pawn,body.actor,loot_radius,controller) then return end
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
                end
            else M.result(tr("RADAR","РАДАР"),tr("Unavailable.","Источник недоступен.")) end
        end)
    end
    rectangle(outer,layer,368,705,244,1,theme.edge_soft,3)
    refs.dump=function()
        if busy then return end
        local body=autoloot.current_body(pawn,inventory)
        if autoloot.stash(pawn) or not body or not refs.source or refs.source.id~=body.id or not autoloot.reachable(pawn,body.actor,loot_radius,controller) then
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
            if current and current.id==body.id and autoloot.reachable(pawn,current.actor,loot_radius,controller) then return true end
            busy=false; keep_panel_open(tr("MOVE","ПЕРЕНОС"),tr("Source changed.","Источник изменился."))
            return false
        end)
    end
    refs.dump_btn,refs.dump_lbl=button(outer,layer,368,720,244,49,tr("MOVE BACKPACK TO BODY","ВЕСЬ РЮКЗАК В ТЕЛО"),refs.dump,theme.dump,12)
    label(outer,layer,368,296,154,22,tr("Radius","Радиус сбора"),12,theme.text)
    refs.context=label(outer,layer,368,263,92,20,"",11,theme.dim,false)
    refs.radius_label=label(outer,layer,556,296,56,22,string.format(tr("%d m","%d м"),loot_radius),11,theme.amber)
    button(outer,layer,368,325,34,32,"-",function() step_radius(-1) end,theme.rail,13)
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
        position(layer,sl,410,329,160,24,15)
        refs.radius_slider=sl
    end
    button(outer,layer,578,325,34,32,"+",function() step_radius(1) end,theme.rail,13)
    refs.selection=label(outer,layer,203,17,137,22,"",11,theme.dim)
    refs.tiles={}
    chosen_slots={};cursor=1
    for i=1,PAGE do
        local t=i
        local x=14+((i-1)%4)*83
        local y=142+math.floor((i-1)/4)*97
        rectangle(outer,layer,x,y,78,92,theme.slot_edge,3)
        rectangle(outer,layer,x+1,y+1,76,90,theme.slot_bg,4)
        local b=button(outer,layer,x,y,78,92,"",function()
            local at=(cursor-1)*PAGE+t
            if gallery[at] then
                refs.focus=at
                if chosen_slots[at] then chosen_slots[at]=nil else chosen_slots[at]=true end
                gallery_display(false)
                local row=gallery[at]
                local name=row.title or M.category(row)
                local condition=cond_text_and_color(row)
                local text=chosen_slots[at] and tr("Selected","Выбрано") or tr("Deselected","Выбор снят")
                if row.count then text=text.."  ×"..tostring(row.count) end
                if condition then text=text.."\n"..condition end
                if row.durability then text=text..string.format("  %d%%",row.durability) end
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
        local sel_fill=rectangle(outer,layer,x+1,y+1,76,90,theme.sel_bg,9)
        sel_fill:SetVisibility(1)
        local icon=create("Image",outer)
        icon:SetVisibility(1)
        position(layer,icon,x+3,y+4,72,68,11)
        local fallback=label(outer,layer,x+6,y+26,70,42,"",9,theme.dim,true)
        pcall(function() fallback.Slot:SetZOrder(11) end)
        local q=label(outer,layer,x+30,y+69,44,18,"",11,theme.text)
        local mark=rectangle(outer,layer,x,y,78,3,theme.amber,12)
        mark:SetVisibility(1)
        local mark_bot=rectangle(outer,layer,x,y+89,78,3,theme.amber,12)
        mark_bot:SetVisibility(1)
        local cond_dot=rectangle(outer,layer,x+65,y+6,9,9,cond_colors.good,13)
        cond_dot:SetVisibility(1)
        pcall(function() q.Slot:SetZOrder(12) end)
        refs.tiles[i]={button=b,fallback=fallback,icon=icon,quantity=q,mark=mark,mark_bot=mark_bot,sel_fill=sel_fill,cond_dot=cond_dot,ix=x+3,iy=y+4,iw=72,ih=68}
    end
    refs.prev=button(outer,layer,193,7,36,32,"<",function()
        cursor=math.max(1,cursor-1);gallery_display(false)
    end,theme.raised,11)
    refs.page_info=label(outer,layer,233,14,67,22,"",12,theme.dim)
    pcall(function() refs.page_info:SetJustification(1) end)
    refs.next=button(outer,layer,304,7,36,32,">",function()
        cursor=math.min(math.ceil(#gallery/PAGE),cursor+1);gallery_display(false)
    end,theme.raised,11)
    rectangle(outer,layer,368,552,244,1,theme.edge_soft,3)
    status_panel=label(outer,layer,368,560,244,22,"",13,theme.amber)
    status_label=label(outer,layer,368,582,244,50,"",11,theme.text,true)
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
    local ground_hdr=label(outer,layer,474,263,138,20,"",11,theme.dim)
    refs.ground_hdr=ground_hdr
    local ground_btn,ground_label
    local function take_text() return tr("TAKE FROM GROUND","ВЗЯТЬ С ЗЕМЛИ") end
    local function update_ground_counter()
        if not valid(ground_hdr) or not valid(current_pawn) then return end
        refs.pending_radius=nil
        local list=autoloot.find_ground_weapons(current_pawn,loot_radius,ground_ammo_only,current_controller)
        refs.ground_items=list
        ground_hdr:SetText(FText(string.format(tr("On ground  %d","На земле  %d"),#list)))
        refs.ground_state()
    end
    refs.ground_state=function()
        local budget=rules.budget(native_inventory.weight(inventory))
        local count=0
        local blocked=next(rules.excluded) or next(opt.excluded)
        for _,item in ipairs(refs.ground_items or {}) do
            if not blocked and rules.reserve(budget,autoloot.ground_mass(item)) then count=count+1 end
        end
        local title=take_text()
        if count>0 then title=title.."  ("..count..")"
        elseif refs.ground_items and #refs.ground_items>0 then
            title=blocked and tr("FILTERED","ЕСТЬ ИСКЛЮЧЕНИЯ") or budget.reason=="limit" and tr("WEIGHT LIMIT","ЛИМИТ ВЕСА") or tr("UNKNOWN WEIGHT","ВЕС НЕИЗВЕСТЕН")
        end
        ground_label:SetText(FText(title))
        enable(ground_btn,ground_label,count>0,theme.take_hi)
        local basic=ground_ammo_only and tr("GROUND AMMO","ПАТРОНЫ С ЗЕМЛИ") or take_text()
        if count>0 then basic=basic.."  ("..count..")"
        elseif refs.ground_items and #refs.ground_items>0 then
            basic=basic.."  ·  "..(blocked and tr("Filter","Фильтр") or budget.reason=="limit" and tr("Limit","Лимит") or tr("Unknown weight","Вес неизвестен"))
        end
        refs.basic_ground_text:SetText(FText(basic))
        enable(refs.basic_ground,refs.basic_ground_text,count>0,theme.raised)
    end
    refs.update_ground_counter=update_ground_counter
    local filters={}
    for i,title in ipairs({tr("All items","Весь лут"),tr("Ammo only","Патроны")}) do
        local ammo=i==2
        filters[i]=button(outer,layer,368+(i-1)*124,422,120,31,title,function()
            ground_ammo_only=ammo
            for j,b in ipairs(filters) do tone(b,(j==2)==ammo and theme.selected or theme.rail) end
            update_ground_counter()
        end,ground_ammo_only==ammo and theme.selected or theme.rail,11)
    end
    refs.take_ground=function()
        if busy then return end
        busy=true
        ground_label:SetText(FText(tr("PICKING UP…","СБОР…")))
        refs.basic_ground_text:SetText(FText(tr("PICKING UP…","СБОР…")))
        tone(ground_btn,theme.rail)
        M.result(tr("FROM GROUND","С ЗЕМЛИ"),tr("Updating backpack…","Обновление рюкзака…"))
        autoloot.collect_ground_weapons(current_controller,current_pawn,loot_radius,ground_ammo_only,function(_,sent,delta,state)
            if not is_current() then return end
            busy=false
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
        end, is_current, session.source)
    end
    ground_btn,ground_label=button(outer,layer,368,464,244,40,take_text(),refs.take_ground,theme.take_hi,13)
    refs.categories={}
    local function collect_button(x,y,w,h,caption,mode)
        local b,l=button(outer,layer,x,y,w,h,caption,function()
            collect(mode or weapon_mode,caption,nil,is_current)
        end,theme.raised,10)
        refs.categories[#refs.categories+1]={b=b,l=l,title=caption,mode=mode}
    end
    collect_button(14,583,159,46,tr("SUPPLIES","ПРИПАСЫ"),"needed")
    collect_button(181,583,159,46,tr("WEAPONS","ОРУЖИЕ"))
    collect_button(14,636,159,46,tr("ARTIFACTS","АРТЕФАКТЫ"),"artifacts")
    collect_button(181,636,159,46,tr("FOR SALE","НА ПРОДАЖУ"),"valuable")
    build_options(outer,is_current)
    refs.take_btn,refs.take_label=button(outer,layer,368,372,244,40,tr("COLLECT ALL","СОБРАТЬ ВСЁ"),function()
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
        if not body or not original or original.id~=body.id or not autoloot.reachable(pawn,body.actor,loot_radius,controller) then
            M.result(tr("TAKE","ВЗЯТЬ"),tr("Source unavailable.","Источник недоступен.")); return
        end
        if rules.query~="" and not next(chosen_slots) then
            if #gallery==0 then return end
            for i in ipairs(gallery) do chosen_slots[i]=true end
        end
        busy=true
        local moved,why=autoloot.take_selected(inventory,gallery,chosen_slots)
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
    end,theme.rail,13)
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
    local weight=native_inventory.weight(inventory)
    current_status=weight and {tr("BACKPACK","РЮКЗАК"),
        string.format(tr("%.1f / %.1f kg","%.1f / %.1f кг"),weight.kg,weight.limit)} or {"",""}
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
    if opening then return false end
    if opened then
        local visible=active_screen(inventory,controller)
        close(visible)
        return true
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
function M.start()
    autoloot.watch_drops()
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
        if not opened or not busy then return end
        local session=refs
        ExecuteInGameThread(function()
            if session==refs and busy then close() end
        end)
    end
    if Key.ESCAPE then pcall(RegisterKeyBind,Key.ESCAPE,cancel_collection) end
    if Key.I then pcall(RegisterKeyBind,Key.I,cancel_collection) end
    if Key.LEFT_MOUSE_BUTTON then
        local UEHelpers=require("UEHelpers")
        RegisterKeyBind(Key.LEFT_MOUSE_BUTTON,function()
            if not opened then return end
            ExecuteInGameThread(function()
                if not opened then return end
                local controller=get(function() return UEHelpers.GetPlayerController() end)
                if not active_screen(inventory,controller) then return end
                for _,item in ipairs(click_targets) do
                    if item.canvas==(refs.advanced and layer or refs.basic) and valid(item.button) and get(function()return item.button:GetVisibility()end)==0
                       and get(function()return item.button:IsHovered()end)==true then
                        local closing=item.button==refs.hide or item.button==refs.basic_close
                        if not refs.advanced and not closing and not busy then
                            if not refs.commit_limit() and item.button~=refs.basic_dump then return end
                        end
                        if not refs.disabled[item.button] and (not busy or closing) then
                            if refs.advanced and not busy and refs.read_query then refs.read_query() end
                            if not busy and refs.read_amount and (item.button==refs.take_btn or item.button==refs.less or item.button==refs.more) and not refs.read_amount() then return end
                            item.go()
                        end
                        return
                    end
                end
            end)
        end)
    end
end
return M
