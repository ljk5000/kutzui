-- Benchmark driver for KutzUI (appended after FILES and MONITOR_FILES by tools/bench.js).
-- Reuses the fake WoW API conventions from harness_driver.lua with accurate parent visibility,
-- RegisterUnitEvent filtering, scheduled C_Timer.After, and zero-allocation stepping.

local problems = {}
local function problem(msg) problems[#problems + 1] = msg end

local chatAdmissionFilters = {}
ChatFrameUtil = { AddMessageEventFilter = function(event, callback) chatAdmissionFilters[event] = callback end }

---------------------------------------------------------------------------
-- Fake widgets with parent-aware IsVisible and unit-event filtering
---------------------------------------------------------------------------
local all = {}
local counts = { Frame = 0, Texture = 0, FontString = 0, other = 0 }
local onUpdateFrames = {}    -- dense array of frames that have EVER had OnUpdate set (fast scan)
local onUpdateSeen = {}
local eventFrames = {}       -- event -> list of frames
local eventSeen = {}         -- event -> { [frame] = true }

local Methods = {}
local OPTIONAL_FIELDS = {
    Background = true, ScrollBar = true, spellbar = true, totFrame = true, healthbar = true, manabar = true,
    TextString = true, LeftText = true, RightText = true, ManaBarText = true, HealthBarText = true,
    header = true, TitleContainer = true, HotKey = true, isDocked = true, isLocked = true,
    historyBuffer = true, FontStringContainer = true, UnpackageEntry = true, TransformMessages = true,
    safeMasked = true, kutzBG = true, kutzOwned = true, kutzHooked = true, kutzSetup = true, kutzDragging = true,
    HealthBar = true, ManaBar = true, Name = true, Portrait = true,
    GetBagID = true, GetSlotAndBagID = true, auraInstanceID = true, action = true, unit = true,
}
local NOOP = function() end
local Widget = { __index = function(t, k)
    local m = Methods[k]
    if m then return m end
    if type(k) == "string" and (k:sub(1, 1) == "_" or OPTIONAL_FIELDS[k]) then return nil end
    return NOOP
end }

local function new(kind, name, parent)
    local o = setmetatable({
        _kind = kind, _name = name, _parent = parent, _scripts = {}, _hooks = {},
        _events = {}, _unitEvents = {}, _shown = true,
        _value = 0, _min = 0, _max = 1, _text = "", _alpha = 1, _scale = 1,
        _w = 100, _h = 20, _kids = {}, _points = 0, _id = 0,
    }, Widget)
    all[#all + 1] = o
    if kind == "Texture" then counts.Texture = counts.Texture + 1
    elseif kind == "FontString" then counts.FontString = counts.FontString + 1
    elseif kind == "Frame" then counts.Frame = counts.Frame + 1
    else counts.other = counts.other + 1 end
    if name then _G[name] = o end
    return o
end

local function trackEvent(s, e)
    local seen = eventSeen[e]
    if not seen then seen = {}; eventSeen[e] = seen; eventFrames[e] = {} end
    if not seen[s] then
        seen[s] = true
        local list = eventFrames[e]
        list[#list + 1] = s
    end
end

function Methods.SetScript(s, e, f)
    s._scripts[e] = f
    if e == "OnUpdate" and f and not onUpdateSeen[s] then
        onUpdateSeen[s] = true
        onUpdateFrames[#onUpdateFrames + 1] = s
    end
end
function Methods.GetScript(s, e) return s._scripts[e] end
function Methods.HookScript(s, e, f)
    local prev = s._hooks[e]
    if prev then
        s._hooks[e] = function(...) prev(...); f(...) end
    else
        s._hooks[e] = f
    end
end
function Methods.RegisterEvent(s, e)
    s._events[e] = true
    s._unitEvents[e] = nil
    trackEvent(s, e)
end
function Methods.RegisterUnitEvent(s, e, u1, u2, u3, u4)
    s._events[e] = true
    local units = {}
    if u1 then units[u1] = true end
    if u2 then units[u2] = true end
    if u3 then units[u3] = true end
    if u4 then units[u4] = true end
    s._unitEvents[e] = units
    trackEvent(s, e)
end
function Methods.UnregisterEvent(s, e)
    s._events[e] = nil
    s._unitEvents[e] = nil
end
function Methods.UnregisterAllEvents(s)
    s._events = {}
    s._unitEvents = {}
end
function Methods.Show(s)
    local was = s._shown
    s._shown = true
    if not was then
        if s._scripts.OnShow then s._scripts.OnShow(s) end
        if s._hooks.OnShow then s._hooks.OnShow(s) end
    end
end
function Methods.Hide(s)
    local was = s._shown
    s._shown = false
    if was then
        if s._scripts.OnHide then s._scripts.OnHide(s) end
        if s._hooks.OnHide then s._hooks.OnHide(s) end
    end
end
function Methods.SetShown(s, b) if b then s:Show() else s:Hide() end end
function Methods.IsShown(s) return s._shown end
function Methods.IsVisible(s)
    local cur = s
    while cur do
        if not cur._shown then return false end
        cur = cur._parent
    end
    return true
end
function Methods.SetAttribute(s, k, v) s._attr = s._attr or {}; s._attr[k] = v end
function Methods.GetAttribute(s, k) return s._attr and s._attr[k] end
function Methods.CreateTexture(s) return new("Texture", nil, s) end
function Methods.CreateMaskTexture(s) return new("Texture", nil, s) end
function Methods.GetStatusBarTexture(s) s._sbtex = s._sbtex or new("Texture", nil, s); return s._sbtex end
function Methods.AddMaskTexture(s, m) s._masks = (s._masks or 0) + 1 end
function Methods.RemoveMaskTexture(s, m) s._masks = (s._masks or 0) - 1 end
function Methods.SetReverseFill(s, v) s._reverse = v end
function Methods.SetTexture(s, path) s._tex = path end
function Methods.SetStatusBarTexture(s, path) s._sbpath = path end
function Methods.SetStatusBarColor(s, r, g, b) s._r, s._g, s._b = r, g, b end
function Methods.SetTextColor(s, r, g, b) s._tr, s._tg, s._tb = r, g, b end
function Methods.GetTextColor(s) return s._tr or 1, s._tg or 1, s._tb or 1 end
function Methods.CreateFontString(s) return new("FontString", nil, s) end
function Methods.GetName(s) return s._name end
function Methods.GetParent(s) return s._parent or UIParent end
function Methods.SetText(s, t) s._text = t end
function Methods.GetText(s) return s._text end
function Methods.SetFormattedText(s, f, ...) s._text = string.format(f, ...) end
function Methods.SetFont(s, p, sz, fl)
    s._fontPath, s._fontSize, s._fontFlags = p, sz, fl
    return true
end
function Methods.GetFont(s)
    return s._fontPath or "Fonts\\FRIZQT__.TTF", s._fontSize or 12, s._fontFlags or ""
end
function Methods.SetSize(s, w, h) s._w, s._h = w, h end
function Methods.SetWidth(s, w) s._w = w end
function Methods.SetHeight(s, h) s._h = h end
function Methods.GetWidth(s) return s._w end
function Methods.GetHeight(s) return s._h end
function Methods.SetAlpha(s, a) s._alpha = a end
function Methods.GetAlpha(s) return s._alpha end
function Methods.SetAlphaFromBoolean(s, b, t, f) s._alpha = b and (t or 1) or (f or 0) end
function Methods.SetScale(s, v) s._scale = v end
function Methods.GetScale(s) return s._scale end
function Methods.SetID(s, id) s._id = id end
function Methods.GetID(s) return s._id or 0 end
function Methods.SetPoint(s, point, rel, relPoint, x, y)
    s._pl = s._pl or {}
    local pl = s._pl
    for i = 1, #pl do
        local e = pl[i]
        if e[1] == point then e[2], e[3], e[4], e[5] = rel, relPoint, x, y; return end
    end
    s._points = s._points + 1
    pl[#pl + 1] = { point, rel, relPoint, x, y }
end
function Methods.ClearAllPoints(s) s._points = 0; s._pl = nil end
function Methods.GetNumPoints(s) return s._points end
function Methods.GetPoint(s, i) local e = s._pl and s._pl[i or 1]; if e then return e[1], e[2], e[3], e[4], e[5] end end
function Methods.GetFontString(s) s._fs = s._fs or new("FontString", nil, s); return s._fs end
function Methods.GetThumbTexture(s) s._thumb = s._thumb or new("Texture", nil, s); return s._thumb end
function Methods.GetStringWidth(s) return 60 end
function Methods.GetUnboundedStringWidth(s) return 60 end
function Methods.GetFrameLevel(s) return 5 end
function Methods.GetFrameStrata(s) return "MEDIUM" end
function Methods.GetObjectType(s) return s._kind end
function Methods.IsObjectType(s, t) return s._kind == t end
function Methods.GetRegions(s) return end
function Methods.GetLeft(s) return 0 end
function Methods.GetBottom(s) return 0 end
function Methods.GetRight(s) return 300 end
function Methods.GetTop(s) return 200 end
function Methods.EnableMouse(s, b) s._mouse = b end
function Methods.IsMouseEnabled(s) return s._mouse ~= false end
function Methods.EnableMouseWheel(s, b) s._wheel = b end
function Methods.IsMouseWheelEnabled(s) return s._wheel == true end
function Methods.IsMouseOver(s) return s._mouseover == true end
function Methods.IsForbidden(s) return false end
function Methods.IsProtected(s) return false end
function Methods.GetFontObject(s) return nil end
function Methods.GetColorRGB(s) return 0.5, 0.25, 0.75 end
function Methods.GetJustifyH(s) return s._justifyH or "CENTER" end
function Methods.SetJustifyH(s, j) s._justifyH = j end
function Methods.SetMinMaxValues(s, lo, hi) s._min, s._max = lo, hi end
function Methods.GetMinMaxValues(s) return s._min, s._max end
function Methods.SetValue(s, v) s._value = v end
function Methods.GetValue(s) return s._value end
function Methods.SetTimerDuration(s, dur) s._dur = dur end
function Methods.AddMessage(s, text) s._lines = s._lines or {}; s._lines[#s._lines + 1] = text end
function Methods.Clear(s) s._lines = {} end
function Methods.GetNumMessages(s) return s._lines and #s._lines or 0 end
function Methods.SetMaxLines(s, n) s._maxlines = n end
function Methods.GetMaxLines(s) return s._maxlines or 128 end

UIParent = new("Frame", "UIParent"); UIParent._w, UIParent._h = 1920, 1080
GameTooltip = new("Frame", "GameTooltip"); GameTooltip._shown = false
GameTooltip.StatusBar = new("StatusBar", "GameTooltipStatusBar", GameTooltip)
ItemRefTooltip = new("Frame", "ItemRefTooltip"); ItemRefTooltip._shown = false
ColorPickerFrame = new("Frame", "ColorPickerFrame"); ColorPickerFrame._shown = false
function ColorPickerFrame.SetupColorPickerAndShow(self, info) ColorPickerFrame._info = info end
function CreateFrame(kind, name, parent, template) return new(kind, name, parent) end

---------------------------------------------------------------------------
-- Fake WoW API state (mutated between benchmark scenarios)
---------------------------------------------------------------------------
SlashCmdList = {}
UISpecialFrames = {}
STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
DAMAGE_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
KEY_BUTTON1 = "Left Button"
KEY_BUTTON3 = "Middle Mouse Button"
KEY_BUTTON4 = "Mouse Button 4"
KEY_BUTTON5 = "Mouse Button 5"
KEY_MOUSEWHEELUP = "Mouse Wheel Up"
KEY_MOUSEWHEELDOWN = "Mouse Wheel Down"
CHAT_SAY_GET, CHAT_YELL_GET, CHAT_WHISPER_GET = "%s says: ", "%s yells: ", "%s whispers: "
LEVEL, PVP = "Level", "PvP"
NUM_BAG_SLOTS = 4
NUM_REAGENTBAG_SLOTS = 1

RAID_CLASS_COLORS = {
    WARRIOR = { r = 0.78, g = 0.61, b = 0.43 },
    MAGE    = { r = 0.25, g = 0.78, b = 0.92 },
    PRIEST  = { r = 1.00, g = 1.00, b = 1.00 },
    ROGUE   = { r = 1.00, g = 0.96, b = 0.41 },
    PALADIN = { r = 0.96, g = 0.55, b = 0.73 },
}
FACTION_BAR_COLORS = {
    [1] = { r = 0.8, g = 0.2, b = 0.2 },
    [2] = { r = 0.8, g = 0.2, b = 0.2 },
    [4] = { r = 0.9, g = 0.7, b = 0.0 },
    [5] = { r = 0.0, g = 0.6, b = 0.1 },
}
PowerBarColor = {
    MANA   = { r = 0.0, g = 0.0, b = 1.0 },
    RAGE   = { r = 1.0, g = 0.0, b = 0.0 },
    ENERGY = { r = 1.0, g = 1.0, b = 0.0 },
    [0]    = { r = 0.0, g = 0.0, b = 1.0 },
    [1]    = { r = 1.0, g = 0.0, b = 0.0 },
}

local clock = 1000.0
local inCombat = false
local inGroup = false
local inRaid = false
local targetExists = false
local secretCastActive = false
local cursorX, cursorY = 500, 400
local cvars = { showTimestamps = "none" }
local timers = {}    -- { fireAt = num, fn = func }

function GetLocale() return "enUS" end
function GetRealmName() return "Forever" end
function InCombatLockdown() return inCombat end
function UnitAffectingCombat(u) return inCombat end
function IsResting() return false end
function IsInGroup() return inGroup end
function IsInRaid() return inRaid end
function GetTime() return clock end
function time() return 1700000000 + math.floor(clock) end
function date() return "12:00:00" end
function IsShiftKeyDown() return false end
function GetBindingKey() return "ENTER" end
function ClearOverrideBindings() end
function SetOverrideBindingClick() end
function collectgarbage() return 0 end
function GetAddOnMemoryUsage() return 512 end
function UpdateAddOnMemoryUsage() end
function ReloadUI() end
function GetCVar(name) return cvars[name] or "classic" end
function SetCVar(name, value) cvars[name] = value end
function GetCVarBool(name) return cvars[name] == "1" end
function GetCVarDefault() return "0" end
function issecretvalue(v) return type(v) == "table" and v._secret == true end
function RegisterUnitWatch() end
function UnregisterUnitWatch() end
function hooksecurefunc() end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function strsplit(sep, str) local a, b = str:match("^(.-)" .. sep .. "(.*)$"); if a then return a, b end return str end
function strtrim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
strlower = string.lower
unpack = unpack or table.unpack
function GetFramerate() return 60.0 end
function GetNetStats() return 0, 0, 25, 38 end
function GetCursorPosition() return cursorX, cursorY end
function GetBuildInfo() return "1.60.1", "70790", "Nov 4 2026", 16001 end
function SetPortraitTexture() end
function GameTooltip_SetDefaultAnchor() end
function PlayerFrame_UpdateStatus() end
function UnitXP() return 1234 end
function UnitXPMax() return 56789 end
function GetXPExhaustion() return nil end
function GetItemQualityColor(q)
    if q == 4 then return 0.64, 0.21, 0.93 end
    if q == 3 then return 0.00, 0.44, 0.87 end
    return 1, 1, 1
end

C_Timer = {
    After = function(delay, fn)
        timers[#timers + 1] = { fireAt = clock + (delay or 0), fn = fn }
    end
}
C_AddOns = {
    GetAddOnMetadata = function() return "0.50.0" end,
    LoadAddOn = function() return false, "MISSING" end,
}
C_CombatLog = { IsCombatLogRestricted = function() return false end }
C_DamageMeter = { IsDamageMeterAvailable = function() return true, nil end }
CurveConstants = { ScaleTo100 = 1 }
Enum = {
    TooltipDataType = { Item = 0, Spell = 1, Unit = 2, Currency = 5, UnitAura = 7 },
    TooltipDataLineType = { UnitName = 2, UnitLevel = 47, UnitType = 48 },
    DamageMeterType = { DamageDone = 0, HealingDone = 2, DamageTaken = 7, Deaths = 9 },
    DamageMeterSessionType = { Overall = 0, Current = 1 },
}
TooltipDataProcessor = { AllTypes = "ALL", AddTooltipPostCall = function() end, AddLinePreCall = function() end }
TooltipUtil = { GetDisplayedUnit = function() return nil end }
C_Map = {
    GetBestMapForUnit = function() return 947 end,
    GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.65 end } end,
}

local SECRET_STR = setmetatable({ _secret = true }, { __tostring = function() return "secret" end })
local SECRET_NUM = setmetatable({ _secret = true }, { __tostring = function() return "secret" end })
local CAST_DUR = {
    GetRemainingDuration = function() return 1.5 end,
    GetElapsedDuration = function() return 1.0 end,
    GetTotalDuration = function() return 2.5 end,
}

local partyUnits = {
    party1 = true, party2 = true, party3 = true, party4 = true,
    party1target = true, party2target = true, party3target = true, party4target = true,
    party1targettarget = true, party2targettarget = true, party3targettarget = true, party4targettarget = true,
}
local plateUnits = {}
for i = 1, 15 do plateUnits["nameplate" .. i] = true end

function UnitExists(u)
    if u == "player" then return true end
    if u == "target" then return targetExists end
    if inGroup and partyUnits[u] then return true end
    if targetExists and plateUnits[u] then return true end
    return false
end
function UnitName(u)
    if u == "player" then return "Tester" end
    if u == "target" then return "Ragnaros" end
    return u or "Unit"
end
function GetUnitName(u) return UnitName(u) end
function UnitClass(u)
    if u == "target" then return "Mage", "MAGE" end
    return "Warrior", "WARRIOR"
end
function UnitIsPlayer(u) return u == "player" or (type(u) == "string" and u:sub(1, 5) == "party" and #u == 6) end
function UnitReaction(u) return u == "target" and 2 or 5 end
function UnitIsUnit(a, b) return a == b or (a == "nameplate1" and b == "target") end
function UnitCanAttack(a, b) return b == "target" end
function UnitHealth(u) return 8500 end
function UnitHealthMax(u) return 10000 end
function UnitHealthPercent(u) return 85 end
function UnitPower(u) return 45 end
function UnitPowerMax(u) return 100 end
function UnitPowerType(u) return 1, "RAGE" end
function UnitPowerPercent(u) return 45 end
function UnitIsConnected(u) return true end
function UnitIsDeadOrGhost(u) return false end
function UnitIsDead(u) return false end
function UnitGroupRolesAssigned(u) return "DAMAGER" end
function UnitLevel(u) return 60 end
function UnitGUID(u) return "Unit-" .. tostring(u) end
function UnitCastingInfo(u)
    if secretCastActive and u == "target" then
        return SECRET_STR, SECRET_STR, 136243, SECRET_NUM, SECRET_NUM, false, 1, false, 12345
    end
    return nil
end
function UnitChannelInfo(u) return nil end
function UnitCastingDuration(u)
    if secretCastActive and u == "target" then return CAST_DUR end
    return nil
end
function UnitChannelDuration(u) return nil end

-- Minimal Blizzard frames present at login
Minimap = new("Frame", "Minimap", UIParent)
Minimap.ZoomIn = new("Button", nil, Minimap); Minimap.ZoomOut = new("Button", nil, Minimap)
local addonIcon = new("Button", "LibDBIcon10_FakeAddon", Minimap)
Minimap.GetChildren = function() return addonIcon end
MinimapCluster = new("Frame", "MinimapCluster", UIParent)
MinimapCluster.ZoneTextButton = new("Button", nil, MinimapCluster)
MinimapCluster.Tracking = new("Frame", nil, MinimapCluster)
MinimapCluster.IndicatorFrame = new("Frame", nil, MinimapCluster)
MinimapCluster.IndicatorFrame.MailFrame = new("Frame", nil, MinimapCluster.IndicatorFrame)
MinimapCluster.IndicatorFrame.CraftingOrderFrame = new("Frame", nil, MinimapCluster.IndicatorFrame)
MinimapCluster.MinimapContainer = new("Frame", nil, MinimapCluster)
MinimapCluster.MinimapContainer.PlayerCoords = new("Frame", nil, MinimapCluster.MinimapContainer)
MinimapCluster.MinimapContainer.Minimap = Minimap
GameTimeFrame = new("Button", "GameTimeFrame", UIParent)
QueueStatusButton = new("Button", "QueueStatusButton", UIParent)
ExpansionLandingPageMinimapButton = new("Button", "ExpansionLandingPageMinimapButton", UIParent)
AddonCompartmentFrame = new("Button", "AddonCompartmentFrame", UIParent)
TimeManagerClockButton = new("Button", "TimeManagerClockButton", UIParent)
TimeManagerClockButton:SetPoint("TOPRIGHT", MinimapCluster.ZoneTextButton, "TOPRIGHT", -4, 0)
DamageMeter = new("Frame", "DamageMeter", UIParent)
local dmWindow = new("Frame", nil, DamageMeter)
DamageMeter.GetWindowDataList = function() return { { sessionWindow = dmWindow } } end
MainActionBar = new("Frame", "MainActionBar", UIParent)
MainActionBar.EndCaps = new("Frame", nil, MainActionBar)
MainActionBar.ActionBarPageNumber = new("Frame", nil, MainActionBar)
MainActionBar.ActionBarPageNumber.UpButton = new("Button", nil, MainActionBar.ActionBarPageNumber)
MainActionBar.ActionBarPageNumber.DownButton = new("Button", nil, MainActionBar.ActionBarPageNumber)
MultiBarBottomLeft = new("Frame", "MultiBarBottomLeft", UIParent)
StatusTrackingBarManager = new("Frame", "StatusTrackingBarManager", UIParent)
StatusTrackingBarInfo = { BarsEnum = { Reputation = 1, Experience = 4 } }
local XPBAR = new("Frame", "FakeXpBar", StatusTrackingBarManager)
XPBAR.OverlayFrame = new("Frame", nil, XPBAR); XPBAR.OverlayFrame.Text = new("FontString", nil, XPBAR.OverlayFrame)
StatusTrackingBarManager.barContainers = { { bars = { [4] = XPBAR } } }
WorldMapFrame = new("Frame", "WorldMapFrame", UIParent); WorldMapFrame._shown = false
WorldMapFrame.GetMapID = function() return 947 end
WorldMapFrame.ScrollContainer = new("Frame", nil, WorldMapFrame)
WorldMapFrame.ScrollContainer.GetNormalizedCursorPosition = function() return 0.5, 0.5 end
PlayerFrame = new("Frame", "PlayerFrame", UIParent); PlayerFrame._w = 232; PlayerFrame._h = 100
TargetFrame = new("Frame", "TargetFrame", UIParent); TargetFrame._w = 232; TargetFrame._h = 100; TargetFrame._shown = false
ChatFrameMenuButton = new("Button", "ChatFrameMenuButton", UIParent)
ChatFrameChannelButton = new("Button", "ChatFrameChannelButton", UIParent)
QuickJoinToastButton = new("Button", "QuickJoinToastButton", UIParent)

-- Create ChatFrame1..10 + Tabs + EditBoxes + historyBuffer on ChatFrame1
local function Buffer()
    local b = { entries = {} }
    function b:GetNumElements() return #self.entries end
    function b:GetEntryAtIndex(i) return self.entries[i] end
    function b:PushFront(text) table.insert(self.entries, 1, { text = text }) end
    function b:Wipe() self.entries = {} end
    return b
end

local chat1Callbacks = {}
local function RefreshChat1()
    for i = 1, #chat1Callbacks do chat1Callbacks[i](ChatFrame1) end
end
for i = 1, 10 do
    local cf = new("ScrollingMessageFrame", "ChatFrame" .. i, UIParent)
    cf.FontStringContainer = new("Frame", nil, cf)
    cf.ScrollBar = new("Frame", nil, cf)
    cf.buttonFrame = new("Frame", nil, cf)
    cf.isDocked = (i ~= 2)
    if i > 2 then cf._shown = false end
    local tab = new("Button", "ChatFrame" .. i .. "Tab", UIParent)
    local eb = new("EditBox", "ChatFrame" .. i .. "EditBox", UIParent)
    eb._shown = false
    if i == 1 then
        cf.historyBuffer = Buffer()
        cf.AddOnDisplayRefreshedCallback = function(self, fn) chat1Callbacks[#chat1Callbacks + 1] = fn end
        cf.TransformMessages = function(self, pred, xform)
            local entries = self.historyBuffer.entries
            for j = 1, #entries do
                local e = entries[j]
                if pred(e.text) then e.text = xform(e.text) end
            end
        end
        cf.UnpackageEntry = function(self, e) return e.text, 1, 1, 1 end
    elseif i == 2 then
        cf.historyBuffer = Buffer()
        cf.AddOnDisplayRefreshedCallback = function() end
        cf.TransformMessages = function() end
        cf.RemoveMessagesByPredicate = function() end
    end
end

-- Create 100 hotkey buttons
do
    local sets = {
        { "ActionButton", 12 }, { "MultiBarBottomLeftButton", 12 }, { "MultiBarBottomRightButton", 12 },
        { "MultiBarRightButton", 12 }, { "MultiBarLeftButton", 12 }, { "MultiBar5Button", 12 },
        { "MultiBar6Button", 12 }, { "MultiBar7Button", 12 }, { "PetActionButton", 4 },
    }
    local samples = { "1", "2", "Mouse Button 4", "Mouse Button 5", "a-Mouse Button 4", "Mouse Wheel Up", "Q", "E", "R", "F" }
    local idx = 0
    for s = 1, #sets do
        local prefix, n = sets[s][1], sets[s][2]
        for i = 1, n do
            idx = idx + 1
            local b = new("Button", prefix .. i, UIParent)
            local hk = new("FontString", prefix .. i .. "HotKey", b)
            hk:SetText(samples[(idx % #samples) + 1])
            b.HotKey = hk
        end
    end
end

-- Nameplates (empty by default, populated in Scenario 3)
local activePlates = {}
local plateByUnit = {}
C_NamePlate = {
    GetNamePlates = function() return activePlates end,
    GetNamePlateForUnit = function(u) return plateByUnit[u] end,
}

-- Bags (hidden by default, populated & shown in Scenario 4)
local bagsFull = false
local bagItems = {}
local bagButtons = {}
ContainerFrameCombinedBags = new("Frame", "ContainerFrameCombinedBags", UIParent)
ContainerFrameCombinedBags._shown = false
ContainerFrameCombinedBags.EnumerateValidItems = function()
    return ipairs(bagButtons)
end
for bag = 0, 4 do
    bagItems[bag] = {}
    for slot = 1, 24 do
        local isGear = ((bag * 24 + slot) % 2 == 0)
        local id = 1000 + bag * 100 + slot
        local link = "|cff0070dd|Hitem:" .. id .. "::::::::60:::::::|h[Item " .. id .. "]|h|r"
        bagItems[bag][slot] = { hyperlink = link, stackCount = 1, hasNoValue = false, isGear = isGear, price = (slot * 100 + bag * 10) }
        local btn = new("Button", nil, ContainerFrameCombinedBags)
        btn._bag = bag
        btn._id = slot
        btn.GetBagID = function(self) return self._bag end
        bagButtons[#bagButtons + 1] = btn
    end
end
C_Container = {
    GetContainerNumFreeSlots = function(bag)
        if bag > 4 then return bagsFull and 0 or 4, 2048 end
        return bagsFull and 0 or 5, 0
    end,
    GetContainerNumSlots = function(bag) return bag <= 4 and 24 or 20 end,
    GetContainerItemInfo = function(bag, slot) return bagItems[bag] and bagItems[bag][slot] end,
}
C_Item = {
    GetItemInfoInstant = function(link)
        local id = tonumber(link:match("item:(%d+)")) or 0
        return id, nil, nil, nil, nil, (id % 2 == 0) and 4 or 0
    end,
    GetDetailedItemLevelInfo = function() return 60 end,
    GetItemQualityByID = function() return 3 end,
    GetItemInfo = function(link)
        local id = tonumber(link:match("item:(%d+)")) or 1
        return "Item", link, 3, 60, 60, "Armor", "Plate", 1, "", 0, id * 5
    end,
}

-- Party frames (hidden by default, shown in Scenario 5)
PartyFrame = new("Frame", "PartyFrame", UIParent); PartyFrame._shown = false
for i = 1, 4 do
    local mf = new("Frame", nil, PartyFrame)
    mf.unit = "party" .. i
    mf.Name = new("FontString", nil, mf)
    mf.HealthBarContainer = new("Frame", nil, mf)
    mf.ManaBar = new("Frame", nil, mf)
    mf.PartyMemberOverlay = { RoleIcon = new("Texture", nil, mf) }
    PartyFrame["MemberFrame" .. i] = mf
end

---------------------------------------------------------------------------
-- Event & Frame stepping helpers (zero allocations in driver)
---------------------------------------------------------------------------
local onUpdateDispatches = 0
local eventDispatches = 0

local function FireEvent(event, a1, a2, a3, a4, a5)
    local list = eventFrames[event]
    if not list then return end
    for i = 1, #list do
        local w = list[i]
        if w._events[event] then
            local units = w._unitEvents[event]
            if not units or units[a1] then
                local fn = w._scripts.OnEvent
                if fn then
                    eventDispatches = eventDispatches + 1
                    __bench_pause(false)
                    fn(w, event, a1, a2, a3, a4, a5)
                    __bench_pause(true)
                end
            end
        end
    end
end

local function CountActiveOnUpdate()
    local n = 0
    for i = 1, #onUpdateFrames do
        local w = onUpdateFrames[i]
        if w._scripts.OnUpdate and w:IsVisible() then n = n + 1 end
    end
    return n
end

local function StepFrame(dt)
    clock = clock + dt
    -- fire any due timers
    local ti = 1
    while ti <= #timers do
        if timers[ti].fireAt <= clock then
            local fn = timers[ti].fn
            table.remove(timers, ti)
            __bench_pause(false)
            fn()
            __bench_pause(true)
        else
            ti = ti + 1
        end
    end
    -- fire OnUpdate on visible frames
    local n = #onUpdateFrames
    for i = 1, n do
        local w = onUpdateFrames[i]
        local fn = w._scripts.OnUpdate
        if fn and w:IsVisible() then
            onUpdateDispatches = onUpdateDispatches + 1
            __bench_pause(false)
            fn(w, dt)
            __bench_pause(true)
        end
    end
end

local function Report(label, extra)
    local t, c, s, ms = __bench_read()
    print(string.format("%-32s | %7.2f ms | activeOU=%2d | dispatches=%6d | tbl=%7d | clo=%6d | str=%8d | %s",
        label, ms, CountActiveOnUpdate(), onUpdateDispatches, t, c, s, extra or ""))
end

---------------------------------------------------------------------------
-- SCENARIO 1: Login load time + widget count
---------------------------------------------------------------------------
local ns = {}
local widgetsBeforeLogin = #all
local texturesBeforeLogin = counts.Texture
__bench_reset()
__bench_pause(false)
for i = 1, #FILES do
    local f = FILES[i]
    local fn, err = load(f.src, "@" .. f.name)
    if not fn then error("LOAD " .. f.name .. ": " .. tostring(err)) end
    fn("KutzUI", ns)
end
__bench_pause(true)
FireEvent("ADDON_LOADED", "KutzUI")
__bench_pause(false)
for i = 1, #MONITOR_FILES do
    local f = MONITOR_FILES[i]
    local fn, err = load(f.src, "@" .. f.name)
    if not fn then error("LOAD " .. f.name .. ": " .. tostring(err)) end
    fn("KutzUI_Monitor", {})
end
__bench_pause(true)
FireEvent("PLAYER_LOGIN")
FireEvent("PLAYER_ENTERING_WORLD", true, false)

print("==============================================================================================================================")
print("KutzUI Benchmark (Fengari Lua VM, exact table/closure/string allocations)")
print("==============================================================================================================================")
Report("1. Login + PEW", string.format("widgets=+%d (total=%d, tex=+%d)", #all - widgetsBeforeLogin, #all, counts.Texture - texturesBeforeLogin))

---------------------------------------------------------------------------
-- SCENARIO 2: Idle 600 frames (10s @ 60 FPS, solo, 100 hotkeys, 100 chat lines, bags closed)
---------------------------------------------------------------------------
for i = 1, 100 do
    ChatFrame1.historyBuffer:PushFront("|Hchannel:PARTY|h[Party]|h |Hplayer:Bob:" .. i .. ":PARTY|h[Bob]|h: idle msg " .. i)
end
RefreshChat1()
-- Warm up 180 frames (3s) so initial login scans / first tag pass settle
for i = 1, 180 do StepFrame(1 / 60) end
-- Also let 10s elapse if needed? No, 3s warmup is realistic steady-state after login. Let's do 600 frames measured!
onUpdateDispatches = 0
eventDispatches = 0
__bench_reset()
for i = 1, 600 do StepFrame(1 / 60) end
Report("2. Idle 600f (10s solo)", string.format("events=%d", eventDispatches))

---------------------------------------------------------------------------
-- SCENARIO 3: Active combat + chat + 15 nameplates + secret target cast (300 frames = 5s)
---------------------------------------------------------------------------
inCombat = true
targetExists = true
secretCastActive = true
TargetFrame._shown = true

-- Populate 15 nameplates
for i = 1, 15 do
    local unit = "nameplate" .. i
    local plate = new("Frame", nil, UIParent)
    plate.namePlateUnitToken = unit
    local uf = new("Frame", nil, plate)
    uf.unit = unit
    uf.HealthBarsContainer = new("Frame", nil, uf)
    uf.HealthBarsContainer.healthBar = new("StatusBar", nil, uf.HealthBarsContainer)
    uf.name = new("FontString", nil, uf)
    uf.name:SetText("Molten Giant " .. i)
    plate.UnitFrame = uf
    activePlates[i] = plate
    plateByUnit[unit] = plate
    FireEvent("NAME_PLATE_UNIT_ADDED", unit)
end
-- Grow chat history to 250 lines
for i = 101, 250 do
    ChatFrame1.historyBuffer:PushFront("|Hplayer:Ann:" .. i .. ":SAY|h[Ann]|h says: older combat chatter " .. i)
end
RefreshChat1()
FireEvent("PLAYER_REGEN_DISABLED")
FireEvent("PLAYER_TARGET_CHANGED")
FireEvent("UNIT_SPELLCAST_START", "target")
for i = 1, 10 do StepFrame(1 / 60) end

onUpdateDispatches = 0
eventDispatches = 0
__bench_reset()
for f = 1, 300 do
    if f % 30 == 0 then
        ChatFrame1.historyBuffer:PushFront("|Hplayer:Bob:" .. f .. ":SAY|h[Bob]|h says: watch the fire " .. f)
        __bench_pause(false)
        RefreshChat1()
        __bench_pause(true)
    end
    if f % 10 == 0 then
        FireEvent("UNIT_HEALTH", "target")
        FireEvent("UNIT_HEALTH", "nameplate1")
        FireEvent("UNIT_POWER_UPDATE", "player", "RAGE")
        FireEvent("UNIT_COMBAT", "target", "WOUND", "", 420, 1)
    end
    StepFrame(1 / 60)
end
Report("3. Combat+15NP+Chat+Cast 300f", string.format("events=%d", eventDispatches))

-- Clean up Scenario 3
inCombat = false
targetExists = false
secretCastActive = false
TargetFrame._shown = false
for i = 15, 1, -1 do
    local unit = "nameplate" .. i
    FireEvent("NAME_PLATE_UNIT_REMOVED", unit)
    activePlates[i] = nil
    plateByUnit[unit] = nil
end
FireEvent("PLAYER_REGEN_ENABLED")
FireEvent("PLAYER_TARGET_CHANGED")
FireEvent("UNIT_SPELLCAST_STOP", "target")

---------------------------------------------------------------------------
-- SCENARIO 4: Bags open & full (120 bag slots with ItemLevel + JunkHint, 180 frames = 3s)
---------------------------------------------------------------------------
bagsFull = true
ContainerFrameCombinedBags:Show()
FireEvent("BAG_UPDATE_DELAYED")
for i = 1, 30 do StepFrame(1 / 60) end

onUpdateDispatches = 0
eventDispatches = 0
__bench_reset()
for f = 1, 180 do
    if f == 90 then FireEvent("BAG_UPDATE_DELAYED") end
    StepFrame(1 / 60)
end
Report("4. Bags open+full 120s 180f", string.format("events=%d", eventDispatches))

bagsFull = false
ContainerFrameCombinedBags:Hide()

---------------------------------------------------------------------------
-- SCENARIO 5: 5-man party + UNIT_TARGET spam (300 frames = 5s)
---------------------------------------------------------------------------
inGroup = true
PartyFrame:Show()
FireEvent("GROUP_ROSTER_UPDATE")
for i = 1, 15 do StepFrame(1 / 60) end

onUpdateDispatches = 0
eventDispatches = 0
__bench_reset()
for f = 1, 300 do
    if f % 3 == 0 then
        FireEvent("UNIT_TARGET", "party" .. ((f % 4) + 1))
        FireEvent("UNIT_TARGET", "raid12")
        FireEvent("UNIT_TARGET", "nameplate3")
    end
    StepFrame(1 / 60)
end
Report("5. 5-man party+UNIT_TARGET 300f", string.format("events=%d", eventDispatches))

inGroup = false
PartyFrame:Hide()
FireEvent("GROUP_ROSTER_UPDATE")

---------------------------------------------------------------------------
-- SCENARIO 6: /kutz grid toggled 20 times
---------------------------------------------------------------------------
-- Suppress print spam during grid toggles
local origPrint = print
print = function() end
local w0, t0 = #all, counts.Texture
onUpdateDispatches = 0
__bench_reset()
__bench_pause(false)
SlashCmdList.KUTZUI("grid")   -- toggle 1 (ON)
SlashCmdList.KUTZUI("grid")   -- toggle 2 (OFF)
__bench_pause(true)
local wAfterFirst, tAfterFirst = #all, counts.Texture
__bench_pause(false)
for i = 3, 20 do
    SlashCmdList.KUTZUI("grid")
end
__bench_pause(true)
print = origPrint
Report("6. /kutz grid x20 toggles", string.format("widgets=+%d (+%d after 1st), tex=+%d (+%d after 1st)",
    #all - w0, #all - wAfterFirst, counts.Texture - t0, counts.Texture - tAfterFirst))
print("==============================================================================================================================")
