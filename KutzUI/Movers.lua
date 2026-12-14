---------------------------------------------------------------------------
-- KutzUI / Movers
--
-- 1. Bags: press B, drag the bag by any empty part of it (title area, edges),
--    close it, press B again -> it opens where you left it. Remembered across
--    logins.
--
-- 2. Tooltips: up to three locations you drag into place, and for each kind of
--    thing you point at (a player, an NPC, a bag item, an action button, a
--    party or raid member ...) a choice of Blizzard's spot, the cursor or a
--    location. The tooltip grows toward the middle of the screen so it never
--    runs off-screen. See the section below.
--
-- No hooks on Blizzard bag frames: a hook runs inside Blizzard's own call and
-- taints it. Positions are kept by a small per-frame poller instead.
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

ns.Module("movers", function()

local issecret = issecretvalue or function() return false end
local DB

-- Which Blizzard bag frames can be dragged. "CombinedBags" is the single
-- all-in-one bag; ContainerFrame1 is the backpack in separate-bag mode.
local BAG_FRAMES = { "ContainerFrameCombinedBags", "ContainerFrame1" }

local MOVER_W, MOVER_H = 220, 70

---------------------------------------------------------------------------
-- Bags
---------------------------------------------------------------------------
local function AtSavedPosition(frame, p)
    if frame:GetNumPoints() ~= 1 then return false end
    local point, rel, relPoint, x, y = frame:GetPoint(1)
    return point == "BOTTOMLEFT" and rel == UIParent and relPoint == "BOTTOMLEFT"
        and x and y and math.abs(x - p.x) < 0.5 and math.abs(y - p.y) < 0.5
end

local function ApplyBag(frame)
    local p = DB and DB.bags[frame:GetName()]
    if not p then return end
    if InCombatLockdown() and frame:IsProtected() then return end
    frame:ClearAllPoints()
    frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", p.x, p.y)
end

local UpdateBagWatch

local function SetupBag(frame)
    if frame.kutzSetup then return end
    frame.kutzSetup = true

    frame:SetMovable(true)
    frame:SetClampedToScreen(true)

    local function start()
        if InCombatLockdown() then return end
        frame.kutzDragging = true
        frame:StartMoving()
    end
    local function stop()
        if not frame.kutzDragging then return end
        frame:StopMovingOrSizing()
        frame.kutzDragging = false
        local x, y = frame:GetLeft(), frame:GetBottom()
        if x and y then
            DB.bags[frame:GetName()] = { x = x, y = y }
            ApplyBag(frame)
        end
        if UpdateBagWatch then UpdateBagWatch() end
    end

    frame:RegisterForDrag("LeftButton")
    frame:HookScript("OnDragStart", start)
    frame:HookScript("OnDragStop", stop)
    frame:HookScript("OnShow", function() if UpdateBagWatch then UpdateBagWatch() end end)
    frame:HookScript("OnHide", function() if UpdateBagWatch then UpdateBagWatch() end end)

    -- the title strip often swallows the mouse, so let it start the drag too
    local tc = frame.TitleContainer
    if tc and tc.RegisterForDrag then
        tc:EnableMouse(true)
        tc:RegisterForDrag("LeftButton")
        tc:HookScript("OnDragStart", start)
        tc:HookScript("OnDragStop", stop)
    end
end

-- Blizzard anchors a bag when it opens (and again on some layout changes).
-- Instead of hooking Blizzard's anchoring code, check every frame ONLY while a bag with a
-- saved position is actually open, and put it back if Blizzard moved it.
local bagWatch = CreateFrame("Frame")
bagWatch:Hide()

local function BagWatchTick()
    if not DB then return end
    local anyOpen = false
    for i = 1, #BAG_FRAMES do
        local name = BAG_FRAMES[i]
        local p = DB.bags[name]
        if p then
            local f = _G[name]
            if f and f.kutzSetup and f:IsShown() then
                anyOpen = true
                if not f.kutzDragging and not AtSavedPosition(f, p) then
                    ApplyBag(f)
                end
            end
        end
    end
    if not anyOpen then
        bagWatch:SetScript("OnUpdate", nil)
        bagWatch:Hide()
    end
end

UpdateBagWatch = function()
    if DB and DB.bags then
        for i = 1, #BAG_FRAMES do
            local name = BAG_FRAMES[i]
            if DB.bags[name] then
                local f = _G[name]
                if f and f.kutzSetup and f:IsShown() then
                    bagWatch:SetScript("OnUpdate", BagWatchTick)
                    bagWatch:Show()
                    return
                end
            end
        end
    end
    bagWatch:SetScript("OnUpdate", nil)
    bagWatch:Hide()
end

local function SetupBags()
    for i = 1, #BAG_FRAMES do
        local f = _G[BAG_FRAMES[i]]
        if f then SetupBag(f) end
    end
    UpdateBagWatch()
end

---------------------------------------------------------------------------
-- Tooltip placement: WHERE a tooltip goes depends on WHAT you are pointing at.
--
--   * up to three LOCATIONS you make by dragging blue boxes (menu: Tooltip placement);
--   * for each kind of thing you can point at, one of: Blizzard's usual spot, on the cursor, or one of
--     the locations.
--
-- What the tooltip belongs to is worked out from the frame it is attached to (its "owner"): an action
-- button, a bag slot, a party or raid frame, a buff, or - for the world - the mouse-over unit. The
-- tooltip's CONTENT is never touched, only where it sits. A slow-and-cheap per-frame check keeps it
-- there while it is shown (Blizzard re-attaches some tooltips to their button a few frames after they
-- appear). The one hook is the same sanctioned post-hook as before, on the call Blizzard makes when it
-- builds a default tooltip, so those never flash in the wrong place.
---------------------------------------------------------------------------
ns.TT_SCENARIOS = {
    { key = "player",    name = "A player in the world" },
    { key = "npc",       name = "An NPC or creature in the world" },
    { key = "object",    name = "An object in the world" },
    { key = "item",      name = "Items (bags, bank, character, vendor, loot)" },
    { key = "actionbar", name = "Action bar buttons" },
    { key = "party",     name = "Party members" },
    { key = "raid",      name = "Raid members" },
    { key = "myframes",  name = "Your own frames (player, target, focus, pet)" },
    { key = "aura",      name = "Buffs and debuffs" },
    { key = "other",     name = "Everything else" },
}

local LOCATIONS = 3
ns.TT_PLACES = {
    { key = "default", name = "Blizzard's usual spot" },
    { key = "cursor",  name = "On the cursor" },
    { key = "loc1",    name = "Location 1" },
    { key = "loc2",    name = "Location 2" },
    { key = "loc3",    name = "Location 3" },
}

local mover = {}                 -- the draggable boxes, by location number
local idle = 0

-- where each location sits until you drag it: bottom right, top left, top middle
local function DefaultLocation(i)
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    if i == 1 then return sw - MOVER_W - 60, 160 end
    if i == 2 then return 60, sh - MOVER_H - 160 end
    return sw / 2 - MOVER_W / 2, sh - MOVER_H - 100
end

local function LocationPos(i)
    local p = DB and DB.ttLoc and DB.ttLoc[i]
    if p and p.x and p.y then return p.x, p.y end
    return DefaultLocation(i)
end

-- pre-cached 4 corner anchor strings (zero per-frame concatenation)
local function CornerPoint(top, left)
    if top then return left and "TOPLEFT" or "TOPRIGHT" end
    return left and "BOTTOMLEFT" or "BOTTOMRIGHT"
end

local LOC_INDEX = { loc1 = 1, loc2 = 2, loc3 = 3 }
local SyncTipWatch
local lastOwner, lastWhere = nil, "default"

-- corner of the tooltip + where on screen it goes: the tooltip's corner is attached to the matching
-- corner of the box, so it grows toward the middle of the screen
function ns.TTAnchorFor(i)
    local px, py = LocationPos(i)
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    local onLeft = (px + MOVER_W / 2) < sw / 2
    local onTop  = (py + MOVER_H / 2) > sh / 2
    local point = CornerPoint(onTop, onLeft)
    local x = onLeft and px or (px + MOVER_W)
    local y = onTop  and (py + MOVER_H) or py
    return point, x, y
end

function ns.TTWhere(scenario)
    local w = DB and DB.ttWhere and DB.ttWhere[scenario]
    return w or "default"
end

function ns.SetTTWhere(scenario, where)
    if not DB then return end
    DB.ttWhere = DB.ttWhere or {}
    DB.ttWhere[scenario] = (where ~= "default") and where or nil
    lastOwner = nil
    if SyncTipWatch then SyncTipWatch() end
end

local function OwnerUsable(owner)
    if type(owner) ~= "table" then return false end
    if owner.IsForbidden and owner:IsForbidden() then return false end
    return true
end

-- Put the tooltip in place - but only write when it isn't already there. (Blizzard can re-anchor a
-- tooltip a few frames after it appears without clearing points first, which would stretch it between
-- two corners; and the anchor it reports can be a SECRET value, which must never be compared.)
-- x, y are in screen pixels; the tooltip's own size setting is divided out.
local function EnforceAt(tt, point, x, y)
    local s = tt:GetScale() or 1
    local ex, ey = x / s, y / s
    local ok, pt, rel, relPt, ox, oy = pcall(tt.GetPoint, tt, 1)
    if ok and not (issecret(pt) or issecret(rel) or issecret(relPt) or issecret(ox) or issecret(oy))
        and tt:GetNumPoints() == 1 and pt == point and rel == UIParent and relPt == "BOTTOMLEFT"
        and ox and oy and math.abs(ox - ex) < 0.5 and math.abs(oy - ey) < 0.5 then
        return
    end
    tt:ClearAllPoints()
    tt:SetPoint(point, UIParent, "BOTTOMLEFT", ex, ey)
end

-- next to the cursor, on the side with room
local lastRawX, lastRawY, lastCursorPoint, lastCursorX, lastCursorY
local function FollowCursor(tt)
    local rawX, rawY = GetCursorPosition()
    if not rawX or not rawY then return end
    if rawX ~= lastRawX or rawY ~= lastRawY or not lastCursorPoint then
        lastRawX, lastRawY = rawX, rawY
        local us = UIParent:GetEffectiveScale() or 1
        local cx, cy = rawX / us, rawY / us
        local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
        local right, top = cx > sw * 0.6, cy > sh * 0.6
        lastCursorPoint = CornerPoint(top, not right)
        lastCursorX = cx + (right and -18 or 18)
        lastCursorY = cy + (top and -18 or 18)
    end
    EnforceAt(tt, lastCursorPoint, lastCursorX, lastCursorY)
end

local function ApplyWhere(tt, where)
    if where == "cursor" then
        FollowCursor(tt)
    else
        local idx = LOC_INDEX[where]
        if idx then
            local point, x, y = ns.TTAnchorFor(idx)
            EnforceAt(tt, point, x, y)
        end                                     -- "default": Blizzard's spot, left alone
    end
end

---------------------------------------------------------------------------
-- What is the tooltip about?
---------------------------------------------------------------------------
local function NameOf(frame)
    if not frame.GetName then return nil end
    local ok, n = pcall(frame.GetName, frame)
    return (ok and type(n) == "string") and n or nil
end

local function UnitOf(frame)
    local u = frame.unit
    if type(u) ~= "string" and frame.GetAttribute then
        local ok, a = pcall(frame.GetAttribute, frame, "unit")
        u = ok and a or nil
    end
    return type(u) == "string" and u or nil
end

local function ParentOf(frame)
    if not frame.GetParent then return nil end
    local ok, p = pcall(frame.GetParent, frame)
    return ok and p or nil
end

local ACTION_NAMES = { "^ActionButton%d+$", "^MultiBar%w*Button%d+$", "^StanceButton%d+$", "^PetActionButton%d+$",
    "^OverrideActionBarButton%d+$", "^PossessButton%d+$", "^ExtraActionButton%d+$", "^ZoneAbilityFrame" }
local ITEM_NAMES = { "^ContainerFrame", "^BankFrame", "^ReagentBank", "^AccountBank", "^Character%a*Slot$", "^Inspect%a*Slot$",
    "^MerchantItem", "^LootButton", "^PaperDoll", "^BuybackItem", "^TradeRecipientItem", "^TradePlayerItem", "^MailItem",
    "^SendMailAttachment", "^OpenMailAttachment", "^GuildBank" }
local AURA_NAMES = { "^BuffButton", "^DebuffButton", "^TempEnchant", "^Aura" }

local function NameMatches(name, patterns)
    if not name then return false end
    for _, p in ipairs(patterns) do
        if name:find(p) then return true end
    end
    return false
end

-- the kind of unit a unit token names, for frames: party / raid / myframes, or nil
local function FrameUnitKind(u)
    if u:find("^party") then return "party" end
    if u:find("^raid") then return "raid" end
    if u == "player" or u == "pet" or u == "vehicle" or u:find("^target") or u:find("^focus") or u:find("^boss") or u:find("^arena") then
        return "myframes"
    end
    return nil
end

local function WorldUnitKind(unit)
    if not UnitExists(unit) then return nil end
    local ok, isPlayer = pcall(UnitIsPlayer, unit)
    if ok and not issecret(isPlayer) and isPlayer then return "player" end
    return "npc"
end

local classifyCache = setmetatable({}, { __mode = "k" })   -- static owner frame -> scenario

-- owner = the frame the tooltip is attached to (UIParent for the world's default tooltips)
function ns.TTClassify(owner)
    if type(owner) ~= "table" then return "other" end
    if owner == UIParent then                   -- the world: a default-anchored tooltip
        return WorldUnitKind("mouseover") or "object"
    end
    local cached = classifyCache[owner]
    if cached then return cached end

    local name = NameOf(owner)

    if type(owner.auraInstanceID) == "number" or NameMatches(name, AURA_NAMES) then
        classifyCache[owner] = "aura"
        return "aura"
    end
    if NameMatches(name, ACTION_NAMES) or (owner.action ~= nil and type(owner.action) == "number") then
        classifyCache[owner] = "actionbar"
        return "actionbar"
    end
    if NameMatches(name, ITEM_NAMES) or type(owner.GetBagID) == "function" or type(owner.GetSlotAndBagID) == "function" then
        classifyCache[owner] = "item"
        return "item"
    end

    -- unit frames: the frame itself, or a frame a few levels up (a name text, a portrait ...)
    local frame, depth = owner, 0
    while frame and depth < 4 do
        local u = UnitOf(frame)
        if u then
            local kind = FrameUnitKind(u)
            if kind then
                classifyCache[owner] = kind
                return kind
            end
            if u:find("^nameplate") then return WorldUnitKind(u) or "other" end
        end
        local fname = NameOf(frame)
        if fname and (fname:find("^PartyMemberFrame") or fname:find("^CompactPartyFrame")) then
            classifyCache[owner] = "party"
            return "party"
        end
        if fname and fname:find("^CompactRaidFrame") then
            classifyCache[owner] = "raid"
            return "raid"
        end
        frame = ParentOf(frame)
        depth = depth + 1
    end

    classifyCache[owner] = "other"
    return "other"
end

---------------------------------------------------------------------------
-- The draggable tooltip-location cards (dark translucent + colored header + live X, Y + corner indicator)
---------------------------------------------------------------------------
local COLORS = { { 0.30, 0.65, 1.00 }, { 1.00, 0.64, 0.18 }, { 0.22, 0.85, 0.55 } }
local CORNER_LABEL = {
    TOPLEFT = "top-left", TOPRIGHT = "top-right",
    BOTTOMLEFT = "bottom-left", BOTTOMRIGHT = "bottom-right",
}

local function UpdateMoverReadout(m, x, y)
    if not (m and x and y) then return end
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    local onLeft = (x + MOVER_W / 2) < sw / 2
    local onTop  = (y + MOVER_H / 2) > sh / 2
    local pt = CornerPoint(onTop, onLeft)
    m.coords:SetFormattedText("X: %d   Y: %d  (%s)", math.floor(x + 0.5), math.floor(y + 0.5), CORNER_LABEL[pt] or pt)
    m.cornerDot:ClearAllPoints()
    m.cornerDot:SetPoint(pt, m, pt, onLeft and 3 or -3, onTop and -3 or 3)
end

local function PositionMover(i)
    local x, y = LocationPos(i)
    mover[i]:ClearAllPoints()
    mover[i]:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
    UpdateMoverReadout(mover[i], x, y)
end

local function HideMovers()
    for i = 1, LOCATIONS do
        if mover[i] then
            mover[i]:SetScript("OnUpdate", nil)
            mover[i]:Hide()
        end
    end
end

local function CreateMover(i)
    local Kit = ns.Kit
    local C = Kit.C
    local m = CreateFrame("Frame", "KutzTooltipMover" .. i, UIParent)
    m:SetSize(MOVER_W, MOVER_H)
    m:SetFrameStrata("DIALOG")
    m:SetClampedToScreen(true)
    m:SetMovable(true)
    m:EnableMouse(true)
    m:RegisterForDrag("LeftButton")

    local c = COLORS[i]
    local bg = Kit.Fill(m, "BACKGROUND", { C.BG_WINDOW[1], C.BG_WINDOW[2], C.BG_WINDOW[3], 0.88 })
    bg:SetAllPoints()
    Kit.Border(m, c, "BORDER")

    local head = m:CreateTexture(nil, "ARTWORK")
    head:SetPoint("TOPLEFT", 1, -1); head:SetPoint("TOPRIGHT", -1, -1); head:SetHeight(20)
    head:SetColorTexture(c[1], c[2], c[3], 0.28)
    local strip = m:CreateTexture(nil, "ARTWORK", nil, 1)
    strip:SetPoint("TOPLEFT", 1, -1); strip:SetPoint("TOPRIGHT", -1, -1); strip:SetHeight(2)
    strip:SetColorTexture(c[1], c[2], c[3], 1)

    local title = Kit.Text(m, Kit.SMALL, C.TEXT_PRIMARY, "CENTER")
    title:SetPoint("TOP", 0, -5)
    title:SetText("Tooltip Location " .. i)

    m.coords = Kit.Text(m, Kit.MICRO, C.ACCENT_GOLD, "CENTER")
    m.coords:SetPoint("CENTER", 0, -4)
    m.coords:SetWidth(MOVER_W - 14)

    local hint = Kit.Text(m, Kit.MICRO, C.TEXT_SECONDARY, "CENTER")
    hint:SetPoint("BOTTOM", 0, 7)
    hint:SetText("Drag to move  ·  Right-click to save")

    m.cornerDot = m:CreateTexture(nil, "OVERLAY")
    m.cornerDot:SetSize(7, 7)
    m.cornerDot:SetColorTexture(C.ACCENT_GOLD[1], C.ACCENT_GOLD[2], C.ACCENT_GOLD[3], 1)

    local function DragTick(self)
        UpdateMoverReadout(self, self:GetLeft(), self:GetBottom())
    end

    m:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then
            HideMovers()
            ns.Print("Tooltip locations saved.")
        end
    end)
    m:SetScript("OnDragStart", function(self)
        self:StartMoving()
        self:SetScript("OnUpdate", DragTick)
    end)
    m:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        self:StopMovingOrSizing()
        local x, y = self:GetLeft(), self:GetBottom()
        if x and y then
            DB.ttLoc = DB.ttLoc or {}
            DB.ttLoc[i] = { x = x, y = y }
            UpdateMoverReadout(self, x, y)
        end
    end)
    m:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
    m:Hide()
    mover[i] = m
end

local function ToggleMover()
    if mover[1] and mover[1]:IsShown() then
        HideMovers()
        ns.Print("Tooltip locations saved.")
        return
    end
    for i = 1, LOCATIONS do
        if not mover[i] then CreateMover(i) end
        PositionMover(i)
        mover[i]:Show()
    end
    ns.Print("Drag each box where you want it, then right-click one (or press the button again). Then pick, for each kind of tooltip, which location it uses.")
end

-- used by the menu's buttons and /kutz move
ns.ToggleTooltipMover = ToggleMover

function ns.ResetTooltip()
    DB.ttLoc, DB.ttWhere = nil, nil
    DB.tooltip, DB.tooltipCursor = nil, nil
    lastOwner = nil
    for i = 1, LOCATIONS do if mover[i] then PositionMover(i) end end
    if SyncTipWatch then SyncTipWatch() end
    ns.Print("Tooltips back to Blizzard's default spot; the three locations are back where they started.")
end

-- Older versions had one box and one "follow the cursor" switch, for the tooltips Blizzard places
-- itself (the world). Turn that into the new settings once, so nothing jumps.
function ns.TTMigrate()
    if not DB then return end
    if DB.tooltip and not DB.ttLoc then DB.ttLoc = { [1] = DB.tooltip } end
    if not DB.ttWhere and (DB.tooltipCursor or DB.tooltip) then
        local where = DB.tooltipCursor and "cursor" or "loc1"
        DB.ttWhere = { player = where, npc = where, object = where, other = where }
    end
    DB.tooltip, DB.tooltipCursor = nil, nil
    if SyncTipWatch then SyncTipWatch() end
end

---------------------------------------------------------------------------
-- Keeping tooltips where they belong
---------------------------------------------------------------------------
-- Blizzard calls this whenever it builds a default-anchored tooltip (units, objects in the world).
if GameTooltip_SetDefaultAnchor then
    hooksecurefunc("GameTooltip_SetDefaultAnchor", function(tt, parent)
        if tt ~= GameTooltip or tt:IsForbidden() or not DB then return end
        if not OwnerUsable(parent) then return end   -- a forbidden owner (e.g. a nameplate aura button) can't be anchored to
        local where = ns.TTWhere(ns.TTClassify(parent))
        if where ~= "default" then ApplyWhere(tt, where) end
    end)
end

-- Every frame while a tooltip is shown and at least one placement rule is configured:
-- classify it (when its owner changes, and again every 0.1 s for the world) and keep it in place.
local tipWatch = CreateFrame("Frame")
tipWatch:Hide()

local function TipWatchTick(_, elapsed)
    if not DB or not DB.ttWhere or next(DB.ttWhere) == nil then
        lastOwner, idle = nil, 0
        tipWatch:SetScript("OnUpdate", nil)
        tipWatch:Hide()
        return
    end
    local tt = GameTooltip
    if tt:IsForbidden() or not tt:IsShown() then lastOwner = nil; idle = 0; return end
    local ok, owner = pcall(tt.GetOwner, tt)
    if not ok or not OwnerUsable(owner) then return end
    idle = idle + elapsed
    if owner ~= lastOwner or (owner == UIParent and idle > 0.1) then
        lastOwner, idle = owner, 0
        lastWhere = ns.TTWhere(ns.TTClassify(owner))
    end
    if lastWhere ~= "default" then ApplyWhere(tt, lastWhere) end
end

SyncTipWatch = function()
    if DB and DB.ttWhere and next(DB.ttWhere) ~= nil then
        tipWatch:SetScript("OnUpdate", TipWatchTick)
        tipWatch:Show()
    else
        lastOwner, idle = nil, 0
        tipWatch:SetScript("OnUpdate", nil)
        tipWatch:Hide()
    end
end

---------------------------------------------------------------------------
-- Setup + slash commands (called from CombatLog.lua's /kutz handler)
---------------------------------------------------------------------------
KutzUIDB = KutzUIDB or {}
KutzUIDB.bags = KutzUIDB.bags or {}
DB = KutzUIDB       -- the module only starts once the saved settings have loaded
ns.TTMigrate()
SyncTipWatch()

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("DISPLAY_SIZE_CHANGED")
ev:RegisterEvent("UI_SCALE_CHANGED")
ev:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        SetupBags()
        self:UnregisterEvent("PLAYER_LOGIN")
    else
        lastCursorPoint = nil
    end
end)

ns.RegisterSlash("move", function(arg)
    if arg == "reset" then ns.ResetTooltip() else ToggleMover() end
end)
ns.ResetBags = function()
    wipe(DB.bags)
    UpdateBagWatch()
    ns.Print("Bag position reset. Close and reopen your bag (or /reload) to see it.")
end
ns.RegisterSlash("bags", function(arg)
    if arg == "reset" then
        ns.ResetBags()
    else
        ns.Print("Press B, then drag the bag by an empty part of it. '/kutz bags reset' puts it back.")
    end
end)

function ns.DebugMovers()
    for _, name in ipairs(BAG_FRAMES) do
        local f = _G[name]
        local saved = DB and DB.bags[name]
        ns.Print(string.format("%-28s exists=%s saved=%s", name, tostring(f ~= nil),
            saved and string.format("%.0f,%.0f", saved.x, saved.y) or "no"))
    end
    ns.Print("GameTooltip_SetDefaultAnchor=" .. tostring(GameTooltip_SetDefaultAnchor ~= nil)
        .. " GameTooltipDefaultContainer=" .. tostring(_G.GameTooltipDefaultContainer ~= nil)
        .. " tooltip rules: " .. (function()
            local parts = {}
            for _, sc in ipairs(ns.TT_SCENARIOS) do parts[#parts + 1] = sc.key .. "=" .. ns.TTWhere(sc.key) end
            return table.concat(parts, " ")
        end)()
        .. " | last tooltip: owner=" .. tostring(lastOwner and NameOf(lastOwner) or "-") .. " -> " .. lastWhere)
end

ns.RegisterDebug(ns.DebugMovers)

end)
