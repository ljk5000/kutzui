---------------------------------------------------------------------------
-- KutzUI / Menu            (open it with  /kutz )
--
--   +-----------+---------------------------------------------------------+
--   | [Search]  |  Page title                                             |
--   | Unit      |  one line saying what this page is for                  |
--   |  frames   |  +----------------------+  +----------------------+     |
--   | Cast bars |  | SECTION              |  | SECTION              |  |  |
--   | Fonts     |  |  controls            |  |  controls            |  |  |
--   | ...       |  +----------------------+  +----------------------+  |  |
--   +-----------+---------------------------------------------------------+
--   | [Toggle grid]      (status)                              [Close]    |
--   +---------------------------------------------------------------------+
--
-- * Built on ns.Kit (KutzKit.lua): 840x660 at native 1.0 scale on 1080p+,
--   elevated cards, semantic buttons, dropdowns, and a scrollable content area.
-- * Hover any control for a short explanation; every change applies live.
---------------------------------------------------------------------------
local ADDON_NAME = "KutzUI"
local ns = _G.KutzUI
local Kit = ns.Kit
local C = Kit.C

local DB
local L                                  -- ns.L: the layout module's interface

---------------------------------------------------------------------------
-- Look & geometry (all tokens come from ns.Kit)
---------------------------------------------------------------------------
local W, H          = 840, 660
local SIDEBAR_W     = 184
local HEADER_H      = Kit.HEADER_H       -- 44
local FOOTER_H      = Kit.FOOTER_H       -- 44
local VIEW_H        = H - HEADER_H - FOOTER_H - 2
local SCROLL_GUTTER = 12
local CONTENT_W     = W - SIDEBAR_W - 2 - SCROLL_GUTTER
local PAD, GAP      = 16, 14
local CARD_PAD      = 12
local CARD_GAP      = 10
local BAR           = "Interface\\Buttons\\WHITE8X8"

local GOLD   = C.ACCENT_GOLD
local GREY   = C.TEXT_SECONDARY
local MUTED  = C.TEXT_MUTED
local WHITE  = C.TEXT_PRIMARY
local EDGE   = C.BORDER_SUBTLE
local DIM    = C.TEXT_DISABLED
local NAV    = { 0.86, 0.88, 0.93, 1 }

-- Icons reinforce familiar actions; the wording stays on ordinary buttons.
local ACTION_ICONS = {
    ["Close"] = "x", ["Toggle grid"] = "grid-2x2", ["Reload UI"] = "rotate-cw",
    ["Save as"] = "save", ["Create export text"] = "upload", ["Import as profile"] = "download",
    ["<"] = "chevron-left", [">"] = "chevron-right", ["-"] = "minus", ["+"] = "plus",
}

local function Text(parent, size, justify, color)
    return Kit.Text(parent, size or Kit.BODY, color or WHITE, justify or "LEFT")
end

local function Fill(parent, layer, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND")
    t:SetColorTexture(r, g, b, a or 1)
    return t
end

-- Kit-backed button; preserves the Btn(parent, label, w, h, onClick, opts) signature
local function Btn(parent, label, w, h, onClick, opts)
    opts = opts or {}
    local icon = opts.icon ~= nil and opts.icon or ACTION_ICONS[label]
    local iconOnly = (label == "<" or label == ">" or label == "-" or label == "+")
    local b = Kit.CreateButton(parent, {
        text = iconOnly and "" or label,
        width = w, height = h,
        variant = opts.variant or "default",
        icon = icon or nil,
        iconSize = iconOnly and 12 or 14,
        tooltip = opts.tip or opts.tooltip,
        onClick = onClick,
    })
    return b
end

local function Tip(widget, text, title)
    if not text then return end
    if widget.kitTip ~= nil then
        widget.kitTip = text
        if title then widget.kitTipTitle = title end
    else
        Kit.SetTooltip(widget, text, title)
    end
end

local function HexToRGB(hex)
    return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

local function RGBToHex(r, g, b)
    return string.format("%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

-- Blizzard's color picker; live updates while you drag, Cancel puts the old color back
local function PickColor(startHex, apply)
    local r, g, b = HexToRGB(startHex)
    local function onChange()
        local nr, ng, nb = ColorPickerFrame:GetColorRGB()
        apply(RGBToHex(nr, ng, nb))
    end
    local function onCancel() apply(startHex) end
    local ok
    if ColorPickerFrame.SetupColorPickerAndShow then
        ok = pcall(ColorPickerFrame.SetupColorPickerAndShow, ColorPickerFrame,
            { r = r, g = g, b = b, hasOpacity = false, swatchFunc = onChange, cancelFunc = onCancel })
    else
        ColorPickerFrame.func, ColorPickerFrame.cancelFunc, ColorPickerFrame.hasOpacity = onChange, onCancel, false
        ColorPickerFrame:SetColorRGB(r, g, b)
        ColorPickerFrame:Hide(); ColorPickerFrame:Show()
        ok = true
    end
    if not ok then ns.Print("Couldn't open the color picker on this client.") end
end

---------------------------------------------------------------------------
-- Sliders must be movable from code without firing their own callback
---------------------------------------------------------------------------
local silent = false

local function Clamp(slider, v)
    v = math.floor(v + 0.5)
    local lo, hi = slider:GetMinMaxValues()
    return math.max(lo, math.min(hi, v))
end

local function ShowSliderValue(slider, v)
    local vt = slider.valueText
    if not (vt.HasFocus and vt:HasFocus()) then      -- never overwrite what is being typed
        vt:SetText(slider.fmt and slider.fmt(v) or tostring(v))
    end
    if slider.fill then                      -- the gold part of the track shows how far along it is
        local lo, hi = slider:GetMinMaxValues()
        local frac = (hi > lo) and math.max(0, math.min(1, (v - lo) / (hi - lo))) or 0
        slider.fill:SetWidth(math.max(1, frac * slider.fullW))
    end
end

local function SetSlider(slider, v)
    if slider:GetValue() ~= v then
        silent = true
        slider:SetValue(v)
        silent = false
    end
    ShowSliderValue(slider, v)
end

---------------------------------------------------------------------------
-- Search index (populated as pages are built)
---------------------------------------------------------------------------
local optionIndex = {}
local indexingKey
local tabLabels = {}

local function NoteOption(page, label, tip, target, yPos)
    if not indexingKey or type(label) ~= "string" or label == "" then return end
    if label:match("^[%+%<%>%-]+$") then return end
    optionIndex[#optionIndex + 1] = {
        label = label, tip = tip or "", page = indexingKey,
        pageName = tabLabels[indexingKey] or "",
        sub = page and page.buildingSub or nil,
        target = target or nil,
        y = yPos or 0,
    }
end

---------------------------------------------------------------------------
-- The flow toolkit: a Page lays controls out top to bottom in 1 or 2 columns
-- inside elevated Kit cards on a scrollable viewport.
---------------------------------------------------------------------------
local Page = {}
Page.__index = Page

local content, viewport, scrollbar      -- set when the window is built

local function MakeLayers(host)
    local base = host:GetFrameLevel() or 1
    local cardLayer = CreateFrame("Frame", nil, host)
    cardLayer:SetAllPoints(host)
    cardLayer:SetFrameLevel(base + 1)
    local ctrlLayer = CreateFrame("Frame", nil, host)
    ctrlLayer:SetAllPoints(host)
    ctrlLayer:SetFrameLevel(base + 3)
    return cardLayer, ctrlLayer
end

local function SyncScrollFor(p)
    if not (viewport and content and scrollbar and p) then return end
    local used = p:ActiveUsed()
    local h = math.max(VIEW_H, used + PAD)
    content:SetHeight(h)
    local root = p.main or p.root
    if root then root:SetHeight(h) end
    if p.subs then
        for _, s in ipairs(p.subs) do s.pane:SetHeight(h) end
    end
    scrollbar:Update()
end

local function NewPage(title, desc)
    local p = setmetatable({ refreshers = {}, openCards = {} }, Page)
    local root = CreateFrame("Frame", nil, content)
    root:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    root:SetWidth(CONTENT_W)
    root:SetHeight(VIEW_H)
    root:Hide()
    p.root = root
    p.cardLayer, p.frame = MakeLayers(root)

    local t = Text(root, 16, "LEFT", GOLD)
    t:SetPoint("TOPLEFT", PAD, -PAD)
    t:SetText(title)
    local d = Text(root, Kit.SMALL, "LEFT", GREY)
    d:SetPoint("TOPLEFT", PAD, -PAD - 22)
    d:SetWidth(CONTENT_W - 2 * PAD)
    d:SetWordWrap(true)
    d:SetText(desc)

    p.fullW = CONTENT_W - 2 * PAD
    p.colW = p.fullW
    p.cols = 1
    p.ys = { -(PAD + 54) }
    p.cur = 1
    return p
end

function Page:Refresh()
    for i = 1, #self.refreshers do self.refreshers[i]() end
end

function Page:Lowest()
    local m = self.ys[1]
    for i = 2, #self.ys do if self.ys[i] < m then m = self.ys[i] end end
    return m
end

function Page:ActiveUsed()
    if self.subs then
        for _, s in ipairs(self.subs) do
            if s.key == self.activeSub then return -(s.lowest or -VIEW_H) end
        end
    end
    return -math.min(self:Lowest(), self.lowestAll or 0)
end

function Page:CloseCard(col)
    local open = self.openCards and self.openCards[col]
    if not open then return end
    local bottom = self.ys[col]
    open.card:SetHeight(math.max(44, open.topY - bottom + 8))
    self.openCards[col] = nil
    self.ys[col] = bottom - CARD_GAP
    if self.curSub then
        self.curSub.lowest = math.min(self.curSub.lowest or 0, self.ys[col])
    end
end

function Page:CloseAllCards()
    if not self.openCards then return end
    for i = 1, self.cols do self:CloseCard(i) end
end

-- split the rest of the page into n columns (call before adding controls)
function Page:Columns(n)
    self:CloseAllCards()
    local y = self:Lowest()
    self.cols = n
    self.colW = math.floor((self.fullW - (n - 1) * GAP) / n)
    self.ys = {}
    for i = 1, n do self.ys[i] = y end
    self.cur = 1
end

function Page:Col(i) self.cur = i end

-- go back to one full-width column below everything added so far
function Page:Below()
    self:CloseAllCards()
    local y = self:Lowest() - 4
    self.cols, self.colW, self.ys, self.cur = 1, self.fullW, { y }, 1
end

function Page:X()
    local pad = (self.openCards and self.openCards[self.cur]) and CARD_PAD or 0
    return PAD + (self.cur - 1) * (self.colW + GAP) + pad
end

function Page:W()
    local pad = (self.openCards and self.openCards[self.cur]) and (2 * CARD_PAD) or 0
    return self.colW - pad
end

function Page:Y() return self.ys[self.cur] end

function Page:Advance(h)
    self.ys[self.cur] = self.ys[self.cur] - h
    local open = self.openCards and self.openCards[self.cur]
    if open then
        open.card:SetHeight(math.max(44, open.topY - self.ys[self.cur] + 8))
    end
    if self.curSub then
        self.curSub.lowest = math.min(self.curSub.lowest or 0, self.ys[self.cur])
    end
end

function Page:Section(label)
    self:CloseCard(self.cur)
    local colX = PAD + (self.cur - 1) * (self.colW + GAP)
    local y = self.ys[self.cur]
    local card = Kit.CreateCard(self.cardLayer, { title = label, width = self.colW, height = 44 })
    card:SetPoint("TOPLEFT", colX, y)
    self.openCards[self.cur] = { card = card, topY = y }
    self.ys[self.cur] = y - card.top - 2
    if self.curSub then
        self.curSub.lowest = math.min(self.curSub.lowest or 0, self.ys[self.cur])
    end
    NoteOption(self, label, "", card, -y)
    return card
end

function Page:Note(text, lines)
    local w = self:W()
    local fs = Text(self.frame, Kit.SMALL, "LEFT", GREY)
    fs:SetPoint("TOPLEFT", self:X(), self:Y())
    fs:SetWidth(w)
    fs:SetWordWrap(true)
    fs:SetText(text)
    self:Advance((lines or 2) * 14 + 6)
    return fs
end

function Page:Check(label, get, set, tip)
    local x, y, w = self:X(), self:Y(), self:W()
    local page = self
    local sw = Kit.CreateSwitch(self.frame, {
        label = label, width = w, height = 24, tooltip = tip,
        onToggle = function() set(not get()); page:Refresh() end,
    })
    sw:SetPoint("TOPLEFT", x, y)
    NoteOption(self, label, tip, sw, -y)
    self.refreshers[#self.refreshers + 1] = function() sw:SetKitChecked(get() and true or false) end
    self:Advance(26)
    return sw
end

-- several switches in a grid (perRow per row); items = { {label=, get=, set=, tip=}, ... }
function Page:CheckGrid(items, perRow)
    perRow = perRow or 2
    local x, y, w = self:X(), self:Y(), self:W()
    local cell = math.floor(w / perRow)
    local page = self
    for i, item in ipairs(items) do
        local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
        local cy = y - row * 26
        local sw = Kit.CreateSwitch(self.frame, {
            label = item.label, width = cell - 4, height = 24, tooltip = item.tip,
            onToggle = function() item.set(not item.get()); page:Refresh() end,
        })
        sw:SetPoint("TOPLEFT", x + col * cell, cy)
        NoteOption(self, item.label, item.tip, sw, -cy)
        self.refreshers[#self.refreshers + 1] = function() sw:SetKitChecked(item.get() and true or false) end
    end
    self:Advance(math.ceil(#items / perRow) * 26 + 2)
end

-- label, a value readout, [-] slider [+]
-- opts: step (default 1), wheel (mouse-wheel step, default 10), fmt(v)->text, bounds()->lo,hi, tip
function Page:Slider(label, lo, hi, get, set, opts)
    opts = opts or {}
    local x, y, w, f = self:X(), self:Y(), self:W(), self.frame
    local wheel = opts.wheel or 10

    local title = Text(f, Kit.BODY, "LEFT", WHITE)
    title:SetPoint("TOPLEFT", x, y)
    title:SetWidth(w - 72)
    title:SetWordWrap(false)
    title:SetText(label)

    -- the number is a box: click it, type a value, press Enter (Esc puts the old one back)
    local value = CreateFrame("EditBox", nil, f)
    value:SetSize(74, 18)
    value:SetPoint("TOPRIGHT", f, "TOPLEFT", x + w, y + 3)
    value:SetAutoFocus(false)
    value:SetJustifyH("RIGHT")
    value:SetMaxLetters(9)
    Kit.StyleText(value, Kit.BODY, "")
    value:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    local vbox = Kit.Fill(value, "BACKGROUND", C.BG_INPUT)
    vbox:SetPoint("TOPLEFT", -4, 1); vbox:SetPoint("BOTTOMRIGHT", 3, -1)
    vbox:Hide()
    local vline = Kit.Fill(value, "BORDER", C.BORDER_STRONG)       -- the underline says "type here"
    vline:SetPoint("BOTTOMLEFT", 0, -1); vline:SetPoint("BOTTOMRIGHT", 0, -1); vline:SetHeight(1)

    local s = CreateFrame("Slider", nil, f)
    s:SetOrientation("HORIZONTAL")
    s:SetHeight(16)
    s:SetPoint("TOPLEFT", f, "TOPLEFT", x + 26, y - 22)
    s:SetPoint("TOPRIGHT", f, "TOPLEFT", x + w - 26, y - 22)
    s:SetMinMaxValues(lo, hi)
    s:SetValueStep(1)
    s:SetObeyStepOnDrag(true)
    s.valueText, s.fmt = value, opts.fmt
    NoteOption(self, label, opts.tip, s, -y)

    local track = Fill(s, "BACKGROUND", 0.20, 0.21, 0.27, 1)
    track:SetPoint("LEFT"); track:SetPoint("RIGHT"); track:SetHeight(4)
    s.fullW = math.max(1, w - 52)            -- the slider runs from x + 26 to x + w - 26
    s.fill = Fill(s, "BORDER", GOLD[1], GOLD[2], GOLD[3], 0.85)
    s.fill:SetPoint("LEFT", track, "LEFT")
    s.fill:SetHeight(4)
    s.fill:SetWidth(1)
    s:SetThumbTexture(BAR)
    local thumb = s:GetThumbTexture()
    thumb:SetSize(10, 18)
    thumb:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])

    local page = self
    local function onChange(v)
        v = Clamp(s, v)
        set(v)
        page:Refresh()
    end
    s:SetScript("OnValueChanged", function(_, v) if not silent then onChange(v) end end)
    local function ApplyTyped()
        if not value.typed then return end
        value.typed = false
        local n = tonumber((value:GetText() or ""):match("-?%d+%.?%d*"))
        if n then onChange(n) else page:Refresh() end
    end
    value:SetScript("OnEditFocusGained", function(self2)
        self2:SetText(tostring(s:GetValue())); self2:HighlightText(); vbox:Show(); self2.typed = false
    end)
    value:SetScript("OnTextChanged", function(self2, user) if user then self2.typed = true end end)
    value:SetScript("OnEnterPressed", function(self2) ApplyTyped(); self2:ClearFocus() end)
    value:SetScript("OnEscapePressed", function(self2) self2.typed = false; self2:ClearFocus() end)
    value:SetScript("OnEditFocusLost", function(self2) ApplyTyped(); vbox:Hide(); page:Refresh() end)
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(self2, delta) onChange(self2:GetValue() + delta * wheel) end)

    local minus = Btn(f, "-", 20, 20, function() onChange(s:GetValue() - (opts.step or 1)) end, { tip = "Decrease " .. label })
    minus:SetPoint("TOPLEFT", x, y - 20)
    local plus = Btn(f, "+", 20, 20, function() onChange(s:GetValue() + (opts.step or 1)) end, { tip = "Increase " .. label })
    plus:SetPoint("TOPLEFT", x + w - 20, y - 20)

    Tip(s, opts.tip and (opts.tip .. "  (Click the number to type a value.)") or "Click the number to type a value.")
    self.refreshers[#self.refreshers + 1] = function()
        if opts.bounds then
            local a, b = opts.bounds()
            silent = true
            s:SetMinMaxValues(a, b)
            silent = false
        end
        SetSlider(s, get())
    end
    self:Advance(48)
    return s
end

-- boxes you type a number into (2 per row): items = { {label=, get=, set=, tip=}, ... }
-- Enter or clicking away applies it; Esc puts the old number back; Tab jumps to the next box.
function Page:Numbers(items)
    local x, y, w, f = self:X(), self:Y(), self:W(), self.frame
    local cell = math.floor(w / 2)
    local page = self
    local boxes = {}
    for i, item in ipairs(items) do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local cx, cy = x + col * cell, y - row * 48

        local label = Text(f, Kit.SMALL, "LEFT", GREY)
        label:SetPoint("TOPLEFT", cx, cy)
        label:SetText(item.label)

        local holder = CreateFrame("Frame", nil, f)
        holder:SetSize(cell - 10, 24)
        holder:SetPoint("TOPLEFT", cx, cy - 16)
        local inner = Kit.Fill(holder, "BACKGROUND", C.BG_INPUT)
        inner:SetAllPoints()
        holder.kitBorder = Kit.Border(holder, C.BORDER_STRONG)

        local eb = CreateFrame("EditBox", nil, holder)
        eb:SetPoint("TOPLEFT", 6, 0); eb:SetPoint("BOTTOMRIGHT", -6, 0)
        eb:SetAutoFocus(false)
        eb:SetNumeric(true)
        eb:SetMaxLetters(5)
        eb:SetJustifyH("CENTER")
        Kit.StyleText(eb, Kit.HEADING, "")
        eb:SetTextColor(GOLD[1], GOLD[2], GOLD[3])

        local function Show() eb:SetText(tostring(item.get())) end
        local function Apply()
            local v = tonumber(eb:GetText())
            if v then item.set(math.floor(v + 0.5)) end
            page:Refresh()
        end
        eb:SetScript("OnEnterPressed", function(self2) Apply(); self2:ClearFocus() end)
        eb:SetScript("OnEditFocusLost", function() Kit.SetBorderColor(holder.kitBorder, C.BORDER_STRONG); Apply() end)
        eb:SetScript("OnEscapePressed", function(self2) Show(); self2:ClearFocus() end)
        eb:SetScript("OnTabPressed", function()
            local nextBox = boxes[(i % #boxes) + 1]
            if nextBox then nextBox:SetFocus() end
        end)
        eb:SetScript("OnEditFocusGained", function(self2) Kit.SetBorderColor(holder.kitBorder, C.BORDER_ACCENT); self2:HighlightText() end)
        Tip(holder, item.tip)
        Tip(eb, item.tip)
        NoteOption(self, item.label, item.tip, holder, -cy)
        boxes[i] = eb
        self.refreshers[#self.refreshers + 1] = function() if not eb:HasFocus() then Show() end end
    end
    self:Advance(math.ceil(#items / 2) * 48 + 4)
end

-- a row of buttons: list = { {text=, w=, click=, tip=, variant=, icon=}, ... }
-- wraps onto a second row automatically if a button would overflow the card width.
function Page:Buttons(list)
    local x0, y, maxW = self:X(), self:Y(), self:W()
    local x, row = x0, 0
    local page = self
    local made = {}
    for i, spec in ipairs(list) do
        local width = math.min(spec.w or 120, maxW)
        if i > 1 and (x - x0 + width) > maxW then
            x = x0
            row = row + 1
        end
        local cy = y - row * 30
        local b = Btn(self.frame, spec.text, width, 24, function() spec.click(); page:Refresh() end, {
            variant = spec.variant, icon = spec.icon, tip = spec.tip,
        })
        b:SetPoint("TOPLEFT", x, cy)
        NoteOption(page, spec.text, spec.tip, b, -cy)
        made[i] = b
        x = x + width + 8
    end
    self:Advance((row + 1) * 30 + 2)
    return made
end

-- Kit.CreateDropdown wrapped in the page flow
-- opts: tip, previewTint (table or fn()->{r,g,b,1}), popoverWidth, makePreview(parent, x, y, w)->update(item)
function Page:Dropdown(label, items, getKey, setKey, opts)
    opts = opts or {}
    local x, y, w, f = self:X(), self:Y(), self:W(), self.frame
    local title = Text(f, Kit.SMALL, "LEFT", GREY)
    title:SetPoint("TOPLEFT", x, y)
    title:SetWidth(w)
    title:SetWordWrap(false)
    title:SetText(label)

    local page = self
    local update
    local dd = Kit.CreateDropdown(f, {
        width = w, height = 24,
        items = items,
        get = getKey,
        set = function(k, item)
            setKey(k, item)
            page:Refresh()
        end,
        tooltip = opts.tip,
        popoverWidth = opts.popoverWidth or math.max(w, 220),
    })
    dd:SetPoint("TOPLEFT", x, y - 16)
    NoteOption(self, label, opts.tip, dd, -y)

    local height = 46
    if opts.makePreview then
        update = opts.makePreview(f, x, y - 44, w)
        height = 70
    end
    self.refreshers[#self.refreshers + 1] = function()
        if type(opts.previewTint) == "function" then
            dd.kitOpts.previewTint = opts.previewTint()
        elseif opts.previewTint then
            dd.kitOpts.previewTint = opts.previewTint
        end
        dd:Refresh()
        if update then
            local cur = getKey()
            local list = type(items) == "function" and items() or items
            for i = 1, #list do
                if list[i].key == cur then update(list[i]); break end
            end
        end
    end
    self:Advance(height)
    return dd
end

-- choose one of several items with [<] [>]; shows its name and (optionally) a preview
-- opts: tip, makePreview(parent, x, y, w) -> update(item) , previewBelow (preview gets its own line)
function Page:Cycler(label, items, getKey, setKey, opts)
    opts = opts or {}
    local x, y, w, f = self:X(), self:Y(), self:W(), self.frame

    local title = Text(f, Kit.SMALL, "LEFT", GREY)
    title:SetPoint("TOPLEFT", x, y)
    title:SetText(label)
    local nameText = Text(f, Kit.BODY, "LEFT", WHITE)
    nameText:SetPoint("TOPLEFT", x, y - 16)
    nameText:SetWidth(w - 60)
    nameText:SetWordWrap(false)

    local function Index()
        local key = getKey()
        for i, it in ipairs(items) do if it.key == key then return i end end
        return 1
    end
    local page = self
    local update
    local function Show()
        local item = items[Index()]
        nameText:SetText(item.name)
        if update then update(item) end
    end
    local function Step(delta)
        local i = Index() + delta
        if i < 1 then i = #items elseif i > #items then i = 1 end
        setKey(items[i].key)
        page:Refresh()
    end

    local prev = Btn(f, "<", 24, 22, function() Step(-1) end, { tip = opts.tip or ("Previous " .. label) })
    prev:SetPoint("TOPLEFT", x + w - 52, y - 13)
    local nxt = Btn(f, ">", 24, 22, function() Step(1) end, { tip = opts.tip or ("Next " .. label) })
    nxt:SetPoint("TOPLEFT", x + w - 24, y - 13)
    NoteOption(self, label, opts.tip, prev, -y)

    local height = 44
    if opts.makePreview then
        if opts.previewBelow then
            update = opts.makePreview(f, x, y - 40, w)
            height = 66
        else
            nameText:SetWidth(w - 156)
            update = opts.makePreview(f, x + w - 52 - 8 - 96, y - 16, 96)
        end
    end
    self.refreshers[#self.refreshers + 1] = Show
    self:Advance(height)
end

-- a grid of color swatches; clicking one opens the color picker
-- defs = { {key=, label=} ... }   getHex(key) / setHex(key, hex)
function Page:Swatches(defs, getHex, setHex, perRow, afterChange)
    perRow = perRow or 3
    local x, y, w = self:X(), self:Y(), self:W()
    local cell = math.floor(w / perRow)
    local page = self
    for i, d in ipairs(defs) do
        local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
        local cy = y - row * 26
        local b = CreateFrame("Button", nil, self.frame)
        b:SetSize(cell - 4, 22)
        b:SetPoint("TOPLEFT", x + col * cell, cy)
        local hl = Kit.Fill(b, "HIGHLIGHT", C.BG_ROW_HOVER)
        hl:SetAllPoints()
        local frame = Kit.Fill(b, "BACKGROUND", C.BORDER_STRONG)
        frame:SetSize(18, 18); frame:SetPoint("LEFT", 2, 0)
        local sw = Fill(b, "ARTWORK", 1, 1, 1, 1)
        sw:SetSize(16, 16); sw:SetPoint("CENTER", frame)
        local fs = Text(b, Kit.SMALL, "LEFT", WHITE)
        fs:SetPoint("LEFT", frame, "RIGHT", 6, 0)
        fs:SetWidth(cell - 30); fs:SetWordWrap(false)
        fs:SetText(d.label)
        b:SetScript("OnClick", function()
            PickColor(getHex(d.key), function(hex)
                setHex(d.key, hex)
                if afterChange then afterChange() end
                page:Refresh()
            end)
        end)
        local tip = "Click to choose the color of: " .. d.label
        Tip(b, tip)
        NoteOption(self, d.label, tip, b, -cy)
        self.refreshers[#self.refreshers + 1] = function() sw:SetColorTexture(HexToRGB(getHex(d.key))) end
    end
    self:Advance(math.ceil(#defs / perRow) * 26 + 4)
end

-- a dark box showing sample lines (full width; use after Page:Below() or on a 1-column page)
-- render(raw) -> text [, r, g, b]    sizeFn() -> font size     flags: "" (no outline)
function Page:Preview(lines, render, sizeFn)
    local x, y, w = self:X(), self:Y(), self:W()
    local lineH = 16
    local box = CreateFrame("Frame", nil, self.frame)
    box:SetSize(w, lineH * #lines + 14)
    box:SetPoint("TOPLEFT", x, y)
    local bg = Kit.Fill(box, "BACKGROUND", C.BG_INPUT)
    bg:SetAllPoints()
    Kit.Border(box, C.BORDER_SUBTLE)
    local fss = {}
    for i = 1, #lines do
        local fs = box:CreateFontString(nil, "OVERLAY")
        fs:SetPoint("TOPLEFT", 8, -7 - (i - 1) * lineH)
        fs:SetWidth(w - 16)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        fss[i] = fs
    end
    self.refreshers[#self.refreshers + 1] = function()
        local size = sizeFn()
        for i, raw in ipairs(lines) do
            Kit.StyleText(fss[i], size, "")
            local text, r, g, b = render(raw)
            fss[i]:SetTextColor(r or 1, g or 1, b or 1)
            fss[i]:SetText(text)
        end
    end
    self:Advance(lineH * #lines + 22)
end

-- Sub-tabs: split a long page into panes with a row of Kit-styled tabs under the title.
-- p:SubTab("key", "Label") starts a pane; the controls added after it (until the next SubTab) are in it.
function Page:SubTab(key, label)
    self:CloseAllCards()
    self.buildingSub = key
    if not self.subs then
        self.main = self.root
        self.subs = {}
        self.subX = 0
        self.lowestAll = 0
        self.subBar = CreateFrame("Frame", nil, self.main)
        self.subBar:SetPoint("TOPLEFT", PAD, -(PAD + 50))
        self.subBar:SetSize(self.fullW, 28)
        local base = Kit.Fill(self.subBar, "BORDER", C.BORDER_SUBTLE)
        base:SetPoint("BOTTOMLEFT"); base:SetPoint("BOTTOMRIGHT"); base:SetHeight(1)
    else
        self.lowestAll = math.min(self.lowestAll, self:Lowest())
    end
    local pane = CreateFrame("Frame", nil, self.main)
    pane:SetPoint("TOPLEFT", self.main, "TOPLEFT", 0, 0)
    pane:SetWidth(CONTENT_W)
    pane:SetHeight(VIEW_H)
    pane:Hide()
    self.cardLayer, self.frame = MakeLayers(pane)

    local width = math.max(80, 7 * #label + 28)
    local b = CreateFrame("Button", nil, self.subBar)
    b:SetSize(width, 28)
    b:SetPoint("BOTTOMLEFT", self.subX, 0)
    self.subX = self.subX + width + 2
    b.hl = Kit.Fill(b, "HIGHLIGHT", C.BG_ROW_HOVER)
    b.hl:SetAllPoints()
    b.under = Kit.Fill(b, "ARTWORK", C.ACCENT_GOLD)
    b.under:SetPoint("BOTTOMLEFT"); b.under:SetPoint("BOTTOMRIGHT"); b.under:SetHeight(2)
    b.text = Text(b, Kit.BODY, "CENTER", GREY)
    b.text:SetPoint("CENTER", 0, 1)
    b.text:SetText(label)
    local page = self
    b:SetScript("OnClick", function() page:ShowSub(key) end)
    local entry = { key = key, pane = pane, btn = b, lowest = -(PAD + 50 + 38) }
    self.subs[#self.subs + 1] = entry
    self.curSub = entry
    if not self.activeSub then self.activeSub = key end
    self:ShowSub(self.activeSub, true)

    -- a fresh layout under the tab row
    self.cols, self.colW, self.ys, self.cur = 1, self.fullW, { -(PAD + 50 + 38) }, 1
end

function Page:ShowSub(key, quiet)
    self.activeSub = key
    for _, s in ipairs(self.subs) do
        local on = (s.key == key)
        s.pane:SetShown(on)
        s.btn.under:SetShown(on)
        local tc = on and GOLD or GREY
        s.btn.text:SetTextColor(tc[1], tc[2], tc[3], 1)
    end
    if not quiet then
        if viewport then viewport:SetVerticalScroll(0) end
        SyncScrollFor(self)
        self:Refresh()
    end
end

---------------------------------------------------------------------------
-- Window, sidebar, footer
---------------------------------------------------------------------------
local window, footerStatus
local pages, tabButtons, tabKeys = {}, {}, {}
local builders = {}            -- page key -> function that builds it (each page is built the first time it is opened)
local currentTab

-- which module(s) a page belongs to (its sidebar label dims when all of them are switched off)
local TAB_MODULE = {
    frames = "frames", cast = "castbars", fonts = "fonts", combat = "combatlog", chat = "chat",
    windows = "windows", actionbars = "actionbars", minimap = "minimap", damagemeter = "damagemeter",
    fps = "fpsreadout", tooltipplace = "movers", more = { "tooltip", "movers", "itemlevel", "junkhint" },
    convenience = "convenience", nameplates = "nameplates", party = { "partytargets", "frames" },
}
local TAB_ICONS = {
    package = "package", profiles = "user-round", modules = "sliders-horizontal",
    frames = "user-round", cast = "wand-sparkles", party = "users", nameplates = "panel-top",
    combat = "scroll-text", damagemeter = "chart-no-axes-combined", fonts = "type",
    chat = "messages-square", windows = "panels-top-left", actionbars = "grid-2x2",
    minimap = "compass", tooltipplace = "mouse-pointer-2", more = "backpack", fps = "gauge",
    convenience = "sparkles", gamesettings = "settings-2", gamesettings2 = "volume-2",
}

local function TabModuleEnabled(mod)
    if not mod then return true end
    if type(mod) == "table" then
        for i = 1, #mod do
            if ns.Enabled(mod[i]) then return true end
        end
        return false
    end
    return ns.Enabled(mod)
end

local function TabTextColor(key, on)
    local b = tabButtons[key]
    if not b then return end
    local mod = TAB_MODULE[key]
    local color = on and GOLD or (mod and not TabModuleEnabled(mod) and DIM) or NAV
    b.text:SetTextColor(color[1], color[2], color[3], 1)
    if b.icon then b.icon:SetVertexColor(color[1], color[2], color[3], 1) end
end

local function BuildPage(key)
    if pages[key] or not builders[key] then return end
    indexingKey = key
    builders[key]()
    indexingKey = nil
    local p = pages[key]
    if p then p:CloseAllCards() end
    local name = tabLabels[key]
    if name then
        optionIndex[#optionIndex + 1] = { label = name, tip = "", page = key, pageName = name, isPage = true }
    end
end

local function ShowTab(key)
    Kit.ClosePopover()
    currentTab = key
    BuildPage(key)
    for k, p in pairs(pages) do (p.main or p.root):SetShown(k == key) end
    for k, b in pairs(tabButtons) do
        local on = (k == key)
        b.selected:SetShown(on)
        local bg = on and C.BG_SURFACE_2 or C.BG_SURFACE
        b.bg:SetColorTexture(bg[1], bg[2], bg[3], 1)
        TabTextColor(k, on)
    end
    if viewport then viewport:SetVerticalScroll(0) end
    if pages[key] then
        SyncScrollFor(pages[key])
        pages[key]:Refresh()
    end
end

local function RefreshCurrent()
    if currentTab and pages[currentTab] then pages[currentTab]:Refresh() end
end

function ns.UpdateMenuStatus(pending)
    if footerStatus then
        footerStatus:SetText(pending and "In combat - the frames move when combat ends" or "")
    end
end

local sidebarY = -42
local sidebarHeaders = {}

-- a small caps heading that groups the tabs under it
local function AddHeader(label)
    local t = Text(window.sidebar, Kit.MICRO, "LEFT", MUTED)
    t:SetPoint("TOPLEFT", 14, sidebarY - 5)
    t:SetText(string.upper(label))
    sidebarHeaders[#sidebarHeaders + 1] = t
    sidebarY = sidebarY - 18
end

local function AddTab(key, label)
    local b = CreateFrame("Button", nil, window.sidebar)
    b:SetSize(SIDEBAR_W, 22)
    b:SetPoint("TOPLEFT", 0, sidebarY)
    sidebarY = sidebarY - 22
    b.bg = Kit.Fill(b, "BACKGROUND", C.BG_SURFACE)
    b.bg:SetAllPoints()
    b.hl = Kit.Fill(b, "HIGHLIGHT", C.BG_ROW_HOVER)
    b.hl:SetAllPoints()
    b.selected = Kit.Fill(b, "ARTWORK", C.ACCENT_GOLD)
    b.selected:SetPoint("TOPLEFT"); b.selected:SetPoint("BOTTOMLEFT"); b.selected:SetWidth(3)
    b.selected:Hide()
    b.icon = ns.CreateIcon(b, TAB_ICONS[key], 14)
    b.icon:SetPoint("LEFT", b, "LEFT", 14, 0)
    b.text = Text(b, Kit.BODY, "LEFT", NAV)
    b.text:SetPoint("LEFT", 35, 0)
    b.text:SetPoint("RIGHT", -8, 0)
    b.text:SetWordWrap(false)
    b.text:SetText(label)
    tabLabels[key] = label
    b:SetScript("OnClick", function() ShowTab(key) end)
    tabButtons[key] = b
    tabKeys[#tabKeys + 1] = key
    TabTextColor(key, false)
end

---------------------------------------------------------------------------
-- The pages
---------------------------------------------------------------------------
-- A page whose module is switched off shows this instead of its controls.
-- Returns true when it did (the builder should stop there).
local function Off(p, key, what)
    if ns.Enabled(key) then return false end
    p:Section("Module disabled")
    p:Note(what .. " is switched off, so there is nothing to set here. Turn it on in the UI features tab, then press Reload UI there.", 3)
    p:Buttons({ { text = "Open the UI features tab", w = 200, variant = "primary", click = function() ShowTab("modules") end } })
    return true
end

-- a Kit-styled text box (returns eb, box for compatibility with existing pages)
local function MakeEditBox(parent, w, opts)
    opts = opts or {}
    opts.width = w
    opts.clear = opts.clear ~= nil and opts.clear or false
    local box = Kit.CreateEditBox(parent, opts)
    return box.edit, box
end

---------------------------------------------------------------------------
-- Shared with the page files (Pages*.lua, loaded after this one).
-- DB and L are filled in when the window is first opened, before any page is built.
---------------------------------------------------------------------------
local M = {
    NewPage = NewPage, pages = pages, builders = builders, Off = Off, ShowTab = ShowTab,
    Text = Text, Fill = Fill, Btn = Btn, Tip = Tip, Kit = Kit, C = C,
    GOLD = GOLD, GREY = GREY, MUTED = MUTED, WHITE = WHITE, EDGE = EDGE,
    HexToRGB = HexToRGB, ADDON_NAME = ADDON_NAME, MakeEditBox = MakeEditBox,
    SyncScrollFor = SyncScrollFor,
}
ns._opt = M

---------------------------------------------------------------------------
-- Sidebar search: Kit EditBox (Lucide search + inline clear), scrollable results,
-- and scroll + gold highlight flash on the jumped-to section/control.
---------------------------------------------------------------------------
local SEARCH_ROWS = 12
local SEARCH_ROW_H = 38

local function Lower(s)
    return type(s) == "string" and s:lower() or ""
end

local function FindOptions(query)
    local q = Lower(strtrim(query or ""))
    if q == "" then return nil end
    for _, key in ipairs(tabKeys) do BuildPage(key) end
    local hits = {}
    for _, opt in ipairs(optionIndex) do
        local label = Lower(opt.label)
        local score
        if label == q then score = 0
        elseif #q <= #label and label:sub(1, #q) == q then score = 1
        elseif label:find(q, 1, true) then score = 2
        elseif opt.tip ~= "" and Lower(opt.tip):find(q, 1, true) then score = 4
        end
        if score then hits[#hits + 1] = { opt = opt, score = score } end
    end
    table.sort(hits, function(a, b)
        if a.score ~= b.score then return a.score < b.score end
        if a.opt.isPage ~= b.opt.isPage then return not a.opt.isPage end
        return a.opt.label < b.opt.label
    end)
    return hits
end

local function InstallSidebarSearch(sidebar)
    local resultHost = CreateFrame("Frame", nil, sidebar)
    resultHost:SetPoint("TOPLEFT", 0, -40)
    resultHost:SetPoint("BOTTOMRIGHT", 0, 0)
    resultHost:Hide()

    local empty = Text(resultHost, Kit.SMALL, "LEFT", MUTED)
    empty:SetPoint("TOPLEFT", 12, -8)
    empty:SetWidth(SIDEBAR_W - 24)
    empty:SetWordWrap(true)
    empty:SetText("No matching setting")
    empty:Hide()

    local moreText = Text(resultHost, Kit.MICRO, "LEFT", MUTED)
    moreText:SetPoint("BOTTOMLEFT", 10, 6)
    moreText:SetWidth(SIDEBAR_W - 20)

    local foundList, offset = {}, 0
    local searchBox

    local function OpenOption(opt)
        searchBox:SetText("")
        searchBox.edit:ClearFocus()
        ShowTab(opt.page)
        local p = pages[opt.page]
        if opt.sub and p and p.ShowSub then p:ShowSub(opt.sub) end
        if opt.y and opt.y > 0 and scrollbar then
            scrollbar:SetValue(math.max(0, opt.y - 80))
        end
        if opt.target then Kit.Flash(opt.target) end
    end

    local rows = {}
    for i = 1, SEARCH_ROWS do
        local b = CreateFrame("Button", nil, resultHost)
        b:SetSize(SIDEBAR_W - 10, SEARCH_ROW_H)
        b:SetPoint("TOPLEFT", 0, -(i - 1) * SEARCH_ROW_H)
        b.hl = Kit.Fill(b, "HIGHLIGHT", C.BG_ROW_HOVER)
        b.hl:SetAllPoints()
        b.title = Text(b, Kit.BODY, "LEFT", WHITE)
        b.title:SetPoint("TOPLEFT", 10, -4)
        b.title:SetPoint("RIGHT", -6, 0)
        b.title:SetWordWrap(false)
        b.where = Text(b, Kit.MICRO, "LEFT", MUTED)
        b.where:SetPoint("BOTTOMLEFT", 10, 4)
        b.where:SetPoint("RIGHT", -6, 0)
        b.where:SetWordWrap(false)
        b:SetScript("OnClick", function(self) if self._opt then OpenOption(self._opt) end end)
        b:SetScript("OnEnter", function(self)
            if not (self._opt and self._opt.tip ~= "") then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self._opt.tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:Hide()
        rows[i] = b
    end

    local searchBar
    local function RenderResults()
        local total = #foundList
        offset = math.max(0, math.min(offset, total - SEARCH_ROWS))
        empty:SetShown(total == 0)
        for i = 1, SEARCH_ROWS do
            local b, hit = rows[i], foundList[offset + i]
            if hit then
                b._opt = hit.opt
                b.title:SetText(hit.opt.label)
                b.where:SetText(hit.opt.isPage and "Open this screen" or (hit.opt.pageName or ""))
                b:Show()
            else
                b._opt = nil
                b:Hide()
            end
        end
        if searchBar then
            searchBar:SetShown(total > SEARCH_ROWS)
            searchBar:Update()
        end
        if total > SEARCH_ROWS then
            moreText:SetText(string.format("%d-%d of %d (+%d more)", offset + 1, math.min(total, offset + SEARCH_ROWS), total, total - SEARCH_ROWS))
        elseif total > 0 then
            moreText:SetText(string.format("%d match%s", total, total == 1 and "" or "es"))
        else
            moreText:SetText("")
        end
    end

    searchBar = Kit.CreateScrollbar(resultHost, nil, {
        width = 6, wheelTarget = resultHost,
        total = function() return #foundList end,
        visible = function() return SEARCH_ROWS end,
        getOffset = function() return offset end,
        setOffset = function(v) offset = v; RenderResults() end,
    })
    searchBar:SetPoint("TOPRIGHT", -2, 0)
    searchBar:SetPoint("BOTTOMRIGHT", -2, 22)
    searchBar:Hide()

    local function ApplySearch(text)
        local found = FindOptions(text)
        local searching = found ~= nil
        for _, h in ipairs(sidebarHeaders) do h:SetShown(not searching) end
        for _, b in pairs(tabButtons) do b:SetShown(not searching) end
        resultHost:SetShown(searching)
        if not searching then
            foundList, offset = {}, 0
            for _, b in ipairs(rows) do b._opt = nil; b:Hide() end
            moreText:SetText("")
            return
        end
        foundList, offset = found, 0
        RenderResults()
    end

    searchBox = Kit.CreateEditBox(sidebar, {
        width = SIDEBAR_W - 16, height = 24,
        search = true, clear = true, placeholder = "Search settings",
        tooltip = "Find a setting by name or description. Click a result to jump right to it.",
        onTextChanged = function(text) ApplySearch(text) end,
        onEscape = function(self) self:SetText(""); self:ClearFocus() end,
    })
    searchBox:SetPoint("TOPLEFT", 8, -8)
end

---------------------------------------------------------------------------
-- Build the window (first time it is opened)
---------------------------------------------------------------------------
local function CreateWindow()
    L = ns.L
    DB = KutzUIDB
    M.L = L
    M.DB = DB

    local getMeta = (_G.C_AddOns and _G.C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
    local version = getMeta and getMeta(ADDON_NAME, "Version")

    window = Kit.CreateWindow({
        name = "KutzLayoutPanel", width = W, height = H,
        title = "Kutz UI", subtitle = "settings  -  drag the header to move",
        version = version, footer = true,
        headerHeight = HEADER_H, footerHeight = FOOTER_H,
    })
    window:ClearAllPoints()
    window:SetPoint("CENTER", UIParent, "CENTER", 0, 10)
    -- on a short screen, shrink the whole window to fit (native 1.0 on 1080p+)
    local fit = (UIParent:GetHeight() - 40) / H
    if fit < 1 then window:SetScale(math.max(0.5, fit)) end

    -- sidebar
    local sidebar = CreateFrame("Frame", nil, window.body)
    sidebar:SetPoint("TOPLEFT", 0, 0)
    sidebar:SetPoint("BOTTOMLEFT", 0, 0)
    sidebar:SetWidth(SIDEBAR_W)
    local sbg = Kit.Fill(sidebar, "BACKGROUND", C.BG_SURFACE)
    sbg:SetAllPoints()
    local sdiv = Kit.Fill(sidebar, "ARTWORK", C.BORDER_SUBTLE)
    sdiv:SetPoint("TOPRIGHT"); sdiv:SetPoint("BOTTOMRIGHT"); sdiv:SetWidth(1)
    window.sidebar = sidebar

    -- scrollable content viewport
    viewport = CreateFrame("ScrollFrame", nil, window.body)
    viewport:SetPoint("TOPLEFT", SIDEBAR_W + 1, 0)
    viewport:SetPoint("BOTTOMRIGHT", -SCROLL_GUTTER, 0)
    content = CreateFrame("Frame", nil, viewport)
    content:SetSize(CONTENT_W, VIEW_H)
    viewport:SetScrollChild(content)

    scrollbar = Kit.CreateScrollbar(window.body, viewport, { width = 8, wheelSteps = 40 })
    scrollbar:SetPoint("TOPRIGHT", -2, -4)
    scrollbar:SetPoint("BOTTOMRIGHT", -2, 4)

    -- footer controls
    local gridBtn = Btn(window.footer, "Toggle grid", 122, 26, function() ns.ToggleGrid() end, {
        tip = "Shows a faint alignment grid over the whole screen. The red lines are the middle of the screen.",
    })
    gridBtn:SetPoint("LEFT", 14, 0)
    local closeBtn = Btn(window.footer, "Close", 96, 26, function() window:Hide() end)
    closeBtn:SetPoint("RIGHT", -14, 0)
    footerStatus = Text(window.footer, Kit.SMALL, "CENTER", C.WARNING)
    footerStatus:SetPoint("CENTER", 0, 0)

    local needed = { "frames", "cast", "party", "nameplates", "fonts", "chat", "combat", "actionbars", "minimap", "damagemeter", "fps", "windows", "tooltipplace", "more", "convenience", "gamesettings", "gamesettings2", "profiles", "modules", "package" }
    for _, k in ipairs(needed) do
        if not builders[k] then error("KutzUI settings is missing the " .. k .. " page") end
    end

    InstallSidebarSearch(sidebar)
    sidebarY = -38

    AddHeader("Setup")
    AddTab("package", "KutzUI package")
    AddTab("profiles", "Profiles")
    AddTab("modules", "UI features")
    AddHeader("Units and combat")
    AddTab("frames", "Unit frames")
    AddTab("cast", "Cast bars")
    AddTab("party", "Party and targets")
    AddTab("nameplates", "Nameplates")
    AddTab("combat", "Combat log")
    AddTab("damagemeter", "Damage meter")
    AddHeader("Interface")
    AddTab("fonts", "Fonts")
    AddTab("chat", "Chat")
    AddTab("windows", "Window positions")
    AddTab("actionbars", "Action bars")
    AddTab("minimap", "Minimap")
    AddTab("tooltipplace", "Tooltip placement")
    AddTab("more", "Tooltips and bags")
    AddTab("fps", "FPS and latency")
    AddTab("convenience", "Convenience")
    AddHeader("Game")
    AddTab("gamesettings", "Game settings")
    AddTab("gamesettings2", "Sound / advanced")

    window:SetScript("OnShow", function()
        if L and L.SetCastPreview then L.SetCastPreview(true) end
        ns.UpdateMenuStatus(L and L.IsPending())
        RefreshCurrent()
        if currentTab and pages[currentTab] then SyncScrollFor(pages[currentTab]) end
    end)
    window:SetScript("OnHide", function()
        Kit.ClosePopover()
        if L and L.SetCastPreview then L.SetCastPreview(false) end
        GameTooltip:Hide()
    end)

    ShowTab("package")
    window:Hide()
end

function ns.ToggleLayoutPanel()
    if not KutzUIDB then return end
    if not window then CreateWindow() end
    if window:IsShown() then window:Hide() else window:Show() end
end

-- how far down each built page's controls reach, against the scroll canvas room
function ns.MenuLayoutReport()
    local out = {}
    for key, p in pairs(pages) do
        local cols = {}
        for i, y in ipairs(p.ys) do cols[i] = -y end
        local panes = 0
        for _, s in ipairs(p.subs or {}) do if s.pane:IsShown() then panes = panes + 1 end end
        local used = -math.min(p:Lowest(), p.lowestAll or 0)
        local room = math.max(VIEW_H, used + PAD)
        out[#out + 1] = { key = key, used = used, room = room, cols = cols,
            visible = (p.main or p.root):IsShown() and true or false, current = (key == currentTab),
            subs = p.subs and #p.subs or 0, panesShown = panes }
    end
    return out
end

-- the page you are on, for /kutz debug
function ns.DebugMenu()
    ns.Print("menu: built=" .. tostring(window ~= nil) .. "  page=" .. tostring(currentTab))
end
