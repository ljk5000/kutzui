---------------------------------------------------------------------------
-- KutzKit: design tokens, formatting helpers and a small widget kit (ns.Kit).
--
-- Standalone on purpose: it reads nothing from the rest of KutzUI. Copy this file into another addon
-- (load it from that addon's .toc) and it works there too:
--   * text uses ns.StyleText when the host addon has one, otherwise STANDARD_TEXT_FONT;
--   * icons use ns.SetIcon when the host has one, otherwise the Lucide atlas at
--     Interface\AddOns\<that addon>\Media\Icons\lucide.tga (same cell layout as tools/lucide/manifest.json);
--   * switches get rounded masks only when Kit.MASK_DIR names a folder holding kutz_mask_pill_1/2.tga.
--
-- Nothing here touches Blizzard's frames. Widgets keep their own state in kit* fields (always set at
-- creation, never read before), and nothing runs per frame unless the user is dragging or a flash is fading.
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

local Kit = {}
ns.Kit = Kit
Kit.VERSION = 1

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local format, tostring, type = string.format, tostring, type

---------------------------------------------------------------------------
-- Design tokens
---------------------------------------------------------------------------
local C = {
    -- surfaces
    BG_WINDOW     = { 0.045, 0.05, 0.07, 0.97 },
    BG_SURFACE    = { 0.075, 0.08, 0.11, 1 },
    BG_SURFACE_2  = { 0.105, 0.112, 0.155, 1 },
    BG_INPUT      = { 0.035, 0.038, 0.055, 1 },
    BG_ROW_ALT    = { 1, 1, 1, 0.025 },
    BG_ROW_HOVER  = { 1, 1, 1, 0.06 },
    BG_ROW_SEL    = { 1, 0.82, 0, 0.12 },
    -- borders
    BORDER_SUBTLE = { 0.15, 0.16, 0.22, 1 },
    BORDER_STRONG = { 0.25, 0.27, 0.36, 1 },
    BORDER_ACCENT = { 1.00, 0.82, 0.00, 0.85 },
    -- text: primary/secondary/muted are >= 5.2:1 on BG_WINDOW and BG_SURFACE. Disabled is deliberately
    -- lower (about 3.4:1), as disabled controls are allowed to be; never use it for text people must read.
    TEXT_PRIMARY   = { 0.94, 0.95, 0.98, 1 },
    TEXT_SECONDARY = { 0.68, 0.72, 0.80, 1 },
    TEXT_MUTED     = { 0.52, 0.55, 0.63, 1 },
    TEXT_DISABLED  = { 0.38, 0.40, 0.46, 1 },
    -- accents: always pair with an icon or a word, never colour alone
    ACCENT_GOLD = { 1.00, 0.82, 0.00, 1 },
    SUCCESS     = { 0.22, 0.85, 0.55, 1 },
    WARNING     = { 1.00, 0.68, 0.18, 1 },
    DANGER      = { 0.95, 0.34, 0.34, 1 },
    INFO        = { 0.38, 0.72, 1.00, 1 },
    COIN_GOLD   = { 1.00, 0.82, 0.00, 1 },
    COIN_SILVER = { 0.78, 0.80, 0.84, 1 },
    COIN_COPPER = { 0.85, 0.52, 0.30, 1 },
    -- item quality 0..7, lifted so each one stays readable on a dark card
    QUALITY = {
        [0] = { 0.62, 0.62, 0.62, 1 }, [1] = { 0.94, 0.95, 0.98, 1 }, [2] = { 0.30, 1.00, 0.25, 1 },
        [3] = { 0.20, 0.55, 1.00, 1 }, [4] = { 0.75, 0.40, 1.00, 1 }, [5] = { 1.00, 0.55, 0.10, 1 },
        [6] = { 0.90, 0.80, 0.50, 1 }, [7] = { 0.00, 0.80, 1.00, 1 },
    },
}
Kit.C = C

-- type scale (points)
Kit.TITLE, Kit.HEADING, Kit.SECTION, Kit.BODY, Kit.SMALL, Kit.MICRO = 15, 13, 11, 12, 11, 10
-- 4px grid
Kit.PAD, Kit.GAP, Kit.ROW_H, Kit.HEADER_H, Kit.FOOTER_H = 16, 12, 28, 44, 44

-- "|cffRRGGBB" for a token
function Kit.Hex(c)
    return format("|cff%02x%02x%02x", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5))
end
local HEX_GOLD, HEX_SILVER, HEX_COPPER = Kit.Hex(C.COIN_GOLD), Kit.Hex(C.COIN_SILVER), Kit.Hex(C.COIN_COPPER)
local HEX_ACCENT, HEX_SECONDARY, HEX_MUTED = Kit.Hex(C.ACCENT_GOLD), Kit.Hex(C.TEXT_SECONDARY), Kit.Hex(C.TEXT_MUTED)
Kit.HEX_ACCENT, Kit.HEX_SECONDARY, Kit.HEX_MUTED = HEX_ACCENT, HEX_SECONDARY, HEX_MUTED

---------------------------------------------------------------------------
-- Formatting (no tables are created)
---------------------------------------------------------------------------
local COIN_ICON = {
    g = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:1:0|t",
    s = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:1:0|t",
    c = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:1:0|t",
}

-- copper -> "12g 34s 56c". opts (all optional): icons = coin icons instead of letters, plain = no colour,
-- full = keep zero silver/copper after gold (default: drop trailing zero units).
function Kit.FormatMoney(copper, opts)
    copper = tonumber(copper) or 0
    local sign = ""
    if copper < 0 then sign, copper = "-", -copper end
    copper = floor(copper + 0.5)
    local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
    local icons = opts and opts.icons
    local plain = opts and opts.plain
    local full = opts and opts.full
    local gl, sl, cl = icons and COIN_ICON.g or "g", icons and COIN_ICON.s or "s", icons and COIN_ICON.c or "c"
    local gc, sc, cc, r = HEX_GOLD, HEX_SILVER, HEX_COPPER, "|r"
    if plain then gc, sc, cc, r = "", "", "", "" end
    if g > 0 then
        if full or (s > 0 and c > 0) then
            return format("%s%s%d%s%s %s%02d%s%s %s%02d%s%s", sign, gc, g, gl, r, sc, s, sl, r, cc, c, cl, r)
        elseif s > 0 then
            return format("%s%s%d%s%s %s%02d%s%s", sign, gc, g, gl, r, sc, s, sl, r)
        elseif c > 0 then
            return format("%s%s%d%s%s %s%02d%s%s", sign, gc, g, gl, r, cc, c, cl, r)
        end
        return format("%s%s%d%s%s", sign, gc, g, gl, r)
    elseif s > 0 then
        if c > 0 or full then return format("%s%s%d%s%s %s%02d%s%s", sign, sc, s, sl, r, cc, c, cl, r) end
        return format("%s%s%d%s%s", sign, sc, s, sl, r)
    end
    return format("%s%s%d%s%s", sign, cc, c, cl, r)
end

-- 999 -> "999", 1234 -> "1.2k", 45600 -> "45.6k", 123456 -> "123k", 1400000 -> "1.4M"
function Kit.FormatCompact(n)
    n = tonumber(n) or 0
    local a = abs(n)
    if a < 1000 then return format("%d", n) end
    if a < 100000 then return format("%.1fk", n / 1000) end
    if a < 1000000 then return format("%dk", floor(n / 1000 + 0.5)) end
    if a < 100000000 then return format("%.1fM", n / 1000000) end
    if a < 1000000000 then return format("%dM", floor(n / 1000000 + 0.5)) end
    return format("%.1fB", n / 1000000000)
end

-- One consistent slash help block. cmds = { { "/kutz mon", "what it does" }, ... }
function Kit.PrintHelp(prefix, cmds, out)
    out = out or print
    out(HEX_ACCENT .. tostring(prefix) .. "|r " .. HEX_SECONDARY .. "commands|r")
    for i = 1, #cmds do
        local cmd = cmds[i]
        out(format("  %s%s|r  %s%s|r", HEX_ACCENT, cmd[1], HEX_SECONDARY, cmd[2] or ""))
    end
end

---------------------------------------------------------------------------
-- Primitives: fills, borders, text, icons, tooltips
---------------------------------------------------------------------------
function Kit.Fill(parent, layer, c, sub)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
    return t
end

local function SetColor(t, c, a)
    t:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
end
Kit.SetColor = SetColor

-- A crisp 1px frame outline made of four edges (works over translucent backgrounds).
function Kit.Border(frame, c, layer, size)
    size = size or 1
    local e = {}
    for i = 1, 4 do e[i] = frame:CreateTexture(nil, layer or "BORDER") end
    e[1]:SetPoint("TOPLEFT"); e[1]:SetPoint("TOPRIGHT"); e[1]:SetHeight(size)
    e[2]:SetPoint("BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT"); e[2]:SetHeight(size)
    e[3]:SetPoint("TOPLEFT"); e[3]:SetPoint("BOTTOMLEFT"); e[3]:SetWidth(size)
    e[4]:SetPoint("TOPRIGHT"); e[4]:SetPoint("BOTTOMRIGHT"); e[4]:SetWidth(size)
    Kit.SetBorderColor(e, c or C.BORDER_SUBTLE)
    return e
end

function Kit.SetBorderColor(e, c, a)
    for i = 1, 4 do e[i]:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1) end
end

function Kit.ShowBorder(e, on)
    for i = 1, 4 do e[i]:SetShown(on) end
end

-- Panel text: crisp drop shadow, no outline. flags="OUTLINE" is for world HUD text only.
function Kit.StyleText(fs, size, flags)
    flags = flags or ""
    local style = ns.StyleText
    if style then
        style(fs, size, flags)
    else
        -- SetFont returns nothing on this client even when it works, so ask GetFont whether it took
        fs:SetFont(Kit.FONT or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size, flags)
        if not fs:GetFont() then fs:SetFont("Fonts\\FRIZQT__.TTF", size, flags) end
    end
    if flags == "" then
        fs:SetShadowColor(0, 0, 0, 0.85)
        fs:SetShadowOffset(1, -1)
    else
        fs:SetShadowOffset(0, 0)
    end
end

function Kit.Text(parent, size, c, justify, layer)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    Kit.StyleText(fs, size or Kit.BODY)
    fs:SetJustifyH(justify or "LEFT")
    c = c or C.TEXT_PRIMARY
    fs:SetTextColor(c[1], c[2], c[3], c[4] or 1)
    return fs
end

-- Fallback cells of the shared atlas (8 x 8 grid of 64px cells); tools/check_kit.js keeps this in step
-- with tools/lucide/manifest.json.
local ICON_GRID = 8
local FALLBACK_ICONS = {
    ["grid-2x2"] = 13, ["gauge"] = 17, ["settings-2"] = 19, ["x"] = 20, ["rotate-cw"] = 21, ["save"] = 22,
    ["upload"] = 23, ["download"] = 24, ["chevron-left"] = 25, ["chevron-right"] = 26, ["minus"] = 27,
    ["plus"] = 28, ["copy"] = 29, ["search"] = 30, ["trash-2"] = 31, ["arrow-left"] = 32,
    ["triangle-alert"] = 33, ["check"] = 34, ["info"] = 35, ["refresh-cw"] = 36, ["filter"] = 37,
    ["play"] = 38, ["pause"] = 39, ["coins"] = 40, ["map-pin"] = 41, ["chevron-down"] = 42, ["chevron-up"] = 43,
}
Kit.FALLBACK_ICONS = FALLBACK_ICONS
Kit.ICON_ATLAS = "Interface\\AddOns\\" .. tostring(ADDON_NAME) .. "\\Media\\Icons\\lucide.tga"

function Kit.SetIcon(tex, name)
    local host = ns.SetIcon
    if host and host(tex, name) then return true end
    local index = FALLBACK_ICONS[name]
    if not index then return false end
    local col, row = index % ICON_GRID, floor(index / ICON_GRID)
    tex:SetTexture(Kit.ICON_ATLAS)
    tex:SetTexCoord(col / ICON_GRID, (col + 1) / ICON_GRID, row / ICON_GRID, (row + 1) / ICON_GRID)
    return true
end

function Kit.Icon(parent, name, size, c, layer)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    t:SetSize(size or 16, size or 16)
    if not Kit.SetIcon(t, name) then t:Hide() end
    c = c or C.TEXT_SECONDARY
    t:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
    return t
end

-- Tooltips. widget.kitTip may be text or function(widget) -> text; kitTipTitle an optional gold title;
-- kitDisabledReason is added (in orange) while the widget is disabled.
local function ShowTip(owner)
    local tip = owner.kitTip
    if type(tip) == "function" then tip = tip(owner) end
    local reason = owner.kitEnabled == false and owner.kitDisabledReason or nil
    if type(reason) ~= "string" then reason = nil end
    if (type(tip) ~= "string" or tip == "") and not reason then return end
    local tt = GameTooltip
    tt:SetOwner(owner, owner.kitTipAnchor or "ANCHOR_RIGHT")
    local title = owner.kitTipTitle
    if type(title) == "string" and title ~= "" then
        tt:SetText(title, C.ACCENT_GOLD[1], C.ACCENT_GOLD[2], C.ACCENT_GOLD[3])
        if type(tip) == "string" and tip ~= "" then tt:AddLine(tip, C.TEXT_PRIMARY[1], C.TEXT_PRIMARY[2], C.TEXT_PRIMARY[3], true) end
    elseif type(tip) == "string" and tip ~= "" then
        tt:SetText(tip, 1, 1, 1, 1, true)
    else
        tt:SetText(reason, C.WARNING[1], C.WARNING[2], C.WARNING[3], 1, true)
        reason = nil
    end
    if reason then tt:AddLine(reason, C.WARNING[1], C.WARNING[2], C.WARNING[3], true) end
    tt:Show()
end
local function HideTip() GameTooltip:Hide() end
Kit.ShowTip, Kit.HideTip = ShowTip, HideTip

-- Give one of YOUR frames a tooltip (never a Blizzard frame: hooking those taints them on this client).
-- Kit widgets already call ShowTip from their own enter/leave scripts.
function Kit.SetTooltip(widget, text, title)
    widget.kitTip = text or false
    widget.kitTipTitle = title or false
    if widget.kitTipWired == true then return end
    widget.kitTipWired = true
    widget:EnableMouse(true)
    if widget:GetScript("OnEnter") then
        widget:HookScript("OnEnter", ShowTip)
        widget:HookScript("OnLeave", HideTip)
    else
        widget:SetScript("OnEnter", ShowTip)
        widget:SetScript("OnLeave", HideTip)
    end
end

-- Esc closes a named frame (the game's own list; nothing is hooked).
function Kit.RegisterEsc(frame)
    local name = frame and frame:GetName()
    local list = UISpecialFrames
    if not name or type(list) ~= "table" then return end
    for i = 1, #list do if list[i] == name then return end end
    list[#list + 1] = name
end

---------------------------------------------------------------------------
-- A short gold flash over a frame (jump-to highlight). One driver; idle when nothing fades.
---------------------------------------------------------------------------
do
    local driver, active = nil, {}
    local function Step(_, elapsed)
        local any = false
        for tex, left in pairs(active) do
            left = left - elapsed
            if left <= 0 then
                tex:Hide(); active[tex] = nil
            else
                tex:SetAlpha(0.35 * left / 0.9); active[tex] = left; any = true
            end
        end
        if not any then driver:SetScript("OnUpdate", nil); driver:Hide() end
    end
    function Kit.Flash(frame)
        if not frame then return end
        local tex = frame.kitFlash
        if type(tex) ~= "table" then
            tex = frame:CreateTexture(nil, "OVERLAY", nil, 7)
            tex:SetPoint("TOPLEFT", -3, 3)
            tex:SetPoint("BOTTOMRIGHT", 3, -3)
            tex:SetColorTexture(C.ACCENT_GOLD[1], C.ACCENT_GOLD[2], C.ACCENT_GOLD[3], 1)
            frame.kitFlash = tex
        end
        tex:SetAlpha(0.35); tex:Show()
        active[tex] = 0.9
        if not driver then driver = CreateFrame("Frame") end
        driver:Show()
        driver:SetScript("OnUpdate", Step)
    end
end

---------------------------------------------------------------------------
-- Buttons: default / primary / danger / ghost
---------------------------------------------------------------------------
local VARIANTS = {
    default = { bg = C.BG_SURFACE_2, hover = { 0.15, 0.16, 0.22, 1 }, border = C.BORDER_STRONG, text = C.TEXT_PRIMARY },
    primary = { bg = { 0.90, 0.72, 0.00, 1 }, hover = { 1.00, 0.84, 0.18, 1 }, border = { 1.00, 0.90, 0.45, 1 }, text = { 0.07, 0.06, 0.02, 1 } },
    danger  = { bg = { 0.32, 0.09, 0.10, 1 }, hover = { 0.45, 0.12, 0.13, 1 }, border = { 0.95, 0.34, 0.34, 0.9 }, text = { 1.00, 0.86, 0.86, 1 } },
    ghost   = { bg = { 0, 0, 0, 0 }, hover = { 1, 1, 1, 0.07 }, border = { 0, 0, 0, 0 }, text = C.TEXT_SECONDARY },
}
Kit.VARIANTS = VARIANTS

local function PaintButton(b)
    local v = VARIANTS[b.kitVariant] or VARIANTS.default
    local bg = (b.kitHover and b.kitEnabled) and v.hover or v.bg
    local k = (b.kitDown and b.kitEnabled) and 0.78 or 1
    if b.kitEnabled then
        b.kitBg:SetColorTexture(bg[1] * k, bg[2] * k, bg[3] * k, bg[4] or 1)
    else
        b.kitBg:SetColorTexture(C.BG_SURFACE[1], C.BG_SURFACE[2], C.BG_SURFACE[3], b.kitVariant == "ghost" and 0 or 1)
    end
    local border = (b.kitFocus and b.kitEnabled) and C.BORDER_ACCENT or (b.kitEnabled and v.border or C.BORDER_SUBTLE)
    Kit.SetBorderColor(b.kitBorder, border)
    local tc = b.kitEnabled and ((b.kitVariant == "ghost" and b.kitHover) and C.TEXT_PRIMARY or v.text) or C.TEXT_DISABLED
    b.kitText:SetTextColor(tc[1], tc[2], tc[3], 1)
    if b.kitIcon then b.kitIcon:SetVertexColor(tc[1], tc[2], tc[3], 1) end
    local dx, dy = 0, 0
    if b.kitDown and b.kitEnabled then dx, dy = 1, -1 end
    b.kitContent:ClearAllPoints()
    b.kitContent:SetPoint("TOPLEFT", dx, dy)
    b.kitContent:SetPoint("BOTTOMRIGHT", dx, dy)
end
Kit.PaintButton = PaintButton

local function LayoutButton(b)
    local text, icon = b.kitText, b.kitIcon
    text:ClearAllPoints()
    local label = text:GetText()
    if icon then
        icon:ClearAllPoints()
        if not label or label == "" then
            icon:SetPoint("CENTER", b.kitContent, "CENTER")
            return
        end
        local size = icon:GetWidth() or 14
        local w = (text:GetStringWidth() or 0) + size + 6
        icon:SetPoint("LEFT", b.kitContent, "CENTER", -w / 2, 0)
        text:SetPoint("LEFT", icon, "RIGHT", 6, 0)
    else
        text:SetPoint("LEFT", b.kitContent, "LEFT", 6, 0)
        text:SetPoint("RIGHT", b.kitContent, "RIGHT", -6, 0)
    end
end

local function BtnEnter(self) self.kitHover = true; PaintButton(self); ShowTip(self) end
local function BtnLeave(self) self.kitHover = false; self.kitDown = false; PaintButton(self); HideTip() end
local function BtnDown(self) self.kitDown = true; PaintButton(self) end
local function BtnUp(self) self.kitDown = false; PaintButton(self) end
local function BtnClick(self, mouse)
    if not self.kitEnabled then return end
    local fn = self.kitOnClick
    if type(fn) == "function" then fn(self, mouse) end
end

local ButtonMethods = {}
function ButtonMethods.SetLabel(b, text) b.kitText:SetText(text or ""); LayoutButton(b) end
function ButtonMethods.SetVariant(b, variant) b.kitVariant = variant or "default"; PaintButton(b) end
function ButtonMethods.SetFocused(b, on) b.kitFocus = on and true or false; PaintButton(b) end
function ButtonMethods.SetIconName(b, name)
    if not b.kitIcon then
        b.kitIcon = Kit.Icon(b.kitContent, name, b.kitIconSize, nil, "ARTWORK")
        b.icon = b.kitIcon
    else
        Kit.SetIcon(b.kitIcon, name)
    end
    LayoutButton(b); PaintButton(b)
end
-- reason (optional): shown in the tooltip while disabled
function ButtonMethods.SetKitEnabled(b, on, reason)
    b.kitEnabled = on and true or false
    b.kitDisabledReason = reason or false
    if on then b:Enable() else b:Disable() end
    PaintButton(b)
end
function ButtonMethods.SetOnClick(b, fn) b.kitOnClick = fn end

local function Mixin(target, methods)
    for k, fn in pairs(methods) do target[k] = fn end
end

-- opts: text, width, height, variant, icon, iconSize, tooltip, tooltipTitle, onClick, size (font), name
function Kit.CreateButton(parent, opts)
    opts = opts or {}
    local b = CreateFrame("Button", opts.name, parent)
    b:SetSize(opts.width or 100, opts.height or 24)
    b.kitBg = b:CreateTexture(nil, "BACKGROUND")
    b.kitBg:SetPoint("TOPLEFT", 1, -1)
    b.kitBg:SetPoint("BOTTOMRIGHT", -1, 1)
    b.kitBorder = Kit.Border(b, C.BORDER_STRONG)
    b.kitContent = CreateFrame("Frame", nil, b)
    b.kitContent:SetAllPoints()
    b.kitText = Kit.Text(b.kitContent, opts.size or Kit.BODY, nil, "CENTER")
    b.kitText:SetWordWrap(false)
    b.text = b.kitText
    b.kitVariant, b.kitEnabled, b.kitHover, b.kitDown, b.kitFocus = opts.variant or "default", true, false, false, false
    b.kitTip, b.kitTipTitle, b.kitDisabledReason = opts.tooltip or false, opts.tooltipTitle or false, false
    b.kitOnClick = opts.onClick or false
    b.kitIconSize = opts.iconSize or 14
    b.kitIcon = false
    Mixin(b, ButtonMethods)
    if opts.icon then
        b.kitIcon = Kit.Icon(b.kitContent, opts.icon, b.kitIconSize, nil, "ARTWORK")
        b.icon = b.kitIcon
    end
    b.kitText:SetText(opts.text or "")
    b:SetScript("OnEnter", BtnEnter)
    b:SetScript("OnLeave", BtnLeave)
    b:SetScript("OnMouseDown", BtnDown)
    b:SetScript("OnMouseUp", BtnUp)
    b:SetScript("OnClick", BtnClick)
    LayoutButton(b)
    PaintButton(b)
    return b
end

-- A square icon-only button (ghost by default). opts: icon, size, iconSize, tooltip, onClick, variant
function Kit.CreateIconButton(parent, opts)
    opts = opts or {}
    local size = opts.size or 24
    local b = Kit.CreateButton(parent, { width = size, height = size, icon = opts.icon, iconSize = opts.iconSize or floor(size * 0.6),
        variant = opts.variant or "ghost", tooltip = opts.tooltip, onClick = opts.onClick, name = opts.name })
    return b
end

-- A small pill label: SetBadge(text, colorToken)
function Kit.CreateBadge(parent, text, c)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(48, 16)
    f.kitBg = f:CreateTexture(nil, "BACKGROUND")
    f.kitBg:SetAllPoints()
    f.kitBorder = Kit.Border(f, C.BORDER_SUBTLE)
    f.kitText = Kit.Text(f, Kit.MICRO, nil, "CENTER")
    f.kitText:SetPoint("CENTER", 0, 0)
    function f.SetBadge(self, label, color)
        color = color or C.TEXT_SECONDARY
        self.kitText:SetText(label or "")
        self.kitText:SetTextColor(color[1], color[2], color[3], 1)
        self.kitBg:SetColorTexture(color[1], color[2], color[3], 0.16)
        Kit.SetBorderColor(self.kitBorder, color, 0.55)
        self:SetWidth(max(28, (self.kitText:GetStringWidth() or 20) + 12))
    end
    f:SetBadge(text, c)
    return f
end

---------------------------------------------------------------------------
-- Window and card
---------------------------------------------------------------------------
-- opts: name (needed for Esc), parent, width, height, title, subtitle, version, strata, footer (bool),
-- movable (default true), closable (default true), onClose
function Kit.CreateWindow(opts)
    opts = opts or {}
    local w = CreateFrame("Frame", opts.name, opts.parent or UIParent)
    w:SetSize(opts.width or 600, opts.height or 400)
    w:SetFrameStrata(opts.strata or "DIALOG")
    w:SetClampedToScreen(true)
    w:EnableMouse(true)
    w.kitBg = Kit.Fill(w, "BACKGROUND", C.BG_WINDOW)
    w.kitBg:SetAllPoints()
    w.kitBorder = Kit.Border(w, C.BORDER_STRONG, "BORDER")
    local headerH = opts.headerHeight or Kit.HEADER_H
    local header = CreateFrame("Frame", nil, w)
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(headerH - 1)
    header.kitBg = Kit.Fill(header, "BACKGROUND", C.BG_SURFACE)
    header.kitBg:SetAllPoints()
    local accent = Kit.Fill(header, "ARTWORK", C.ACCENT_GOLD)
    accent:SetPoint("TOPLEFT"); accent:SetPoint("TOPRIGHT"); accent:SetHeight(2)
    local rule = Kit.Fill(header, "ARTWORK", C.BORDER_SUBTLE)
    rule:SetPoint("BOTTOMLEFT"); rule:SetPoint("BOTTOMRIGHT"); rule:SetHeight(1)
    w.header = header
    w.title = Kit.Text(header, Kit.TITLE, C.ACCENT_GOLD)
    w.title:SetPoint("LEFT", Kit.PAD, 0)
    w.title:SetText(opts.title or "")
    w.subtitle = Kit.Text(header, Kit.SMALL, C.TEXT_SECONDARY)
    w.subtitle:SetPoint("LEFT", w.title, "RIGHT", 10, -1)
    w.subtitle:SetText(opts.subtitle or "")
    w.subtitle:SetWordWrap(false)
    local rightX = -8
    if opts.closable ~= false then
        w.closeButton = Kit.CreateIconButton(header, { icon = "x", size = 26, iconSize = 16, tooltip = "Close (Esc)",
            onClick = function() w:Hide(); if opts.onClose then opts.onClose() end end })
        w.closeButton:SetPoint("RIGHT", rightX, 0)
        rightX = rightX - 30
    end
    if opts.version and opts.version ~= "" then
        w.versionBadge = Kit.CreateBadge(header, "v" .. tostring(opts.version), C.TEXT_MUTED)
        w.versionBadge:SetPoint("RIGHT", rightX, 0)
    end
    if opts.movable ~= false then
        w:SetMovable(true)
        w:RegisterForDrag("LeftButton")
        w:SetScript("OnDragStart", function(self) self:StartMoving() end)
        w:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
        header:EnableMouse(true)
        header:RegisterForDrag("LeftButton")
        header:SetScript("OnDragStart", function() w:StartMoving() end)
        header:SetScript("OnDragStop", function() w:StopMovingOrSizing() end)
    end
    local footerH = 0
    if opts.footer then
        footerH = opts.footerHeight or Kit.FOOTER_H
        local footer = CreateFrame("Frame", nil, w)
        footer:SetPoint("BOTTOMLEFT", 1, 1)
        footer:SetPoint("BOTTOMRIGHT", -1, 1)
        footer:SetHeight(footerH - 1)
        footer.kitBg = Kit.Fill(footer, "BACKGROUND", C.BG_SURFACE)
        footer.kitBg:SetAllPoints()
        local frule = Kit.Fill(footer, "ARTWORK", C.BORDER_SUBTLE)
        frule:SetPoint("TOPLEFT"); frule:SetPoint("TOPRIGHT"); frule:SetHeight(1)
        w.footer = footer
    end
    local body = CreateFrame("Frame", nil, w)
    body:SetPoint("TOPLEFT", 1, -headerH)
    body:SetPoint("BOTTOMRIGHT", -1, footerH)
    w.body = body
    if opts.name and opts.escClose ~= false then Kit.RegisterEsc(w) end
    return w
end

-- opts: title, count, width, height. card.top = y offset where content starts.
function Kit.CreateCard(parent, opts)
    opts = opts or {}
    local card = CreateFrame("Frame", nil, parent)
    if opts.width then card:SetWidth(opts.width) end
    if opts.height then card:SetHeight(opts.height) end
    card.kitBg = Kit.Fill(card, "BACKGROUND", C.BG_SURFACE)
    card.kitBg:SetAllPoints()
    card.kitBorder = Kit.Border(card, C.BORDER_SUBTLE)
    card.top = 12
    if opts.title then
        local bar = Kit.Fill(card, "ARTWORK", C.ACCENT_GOLD)
        bar:SetSize(3, 12)
        bar:SetPoint("TOPLEFT", 12, -12)
        card.titleText = Kit.Text(card, Kit.SECTION, C.ACCENT_GOLD)
        card.titleText:SetPoint("LEFT", bar, "RIGHT", 7, 0)
        card.titleText:SetText(string.upper(opts.title))
        card.kitBadge = false
        if opts.count ~= nil then
            card.kitBadge = Kit.CreateBadge(card, tostring(opts.count), C.TEXT_SECONDARY)
            card.kitBadge:SetPoint("TOPRIGHT", -10, -9)
        end
        card.top = 34
    end
    function card.SetCount(self, n)
        if self.kitBadge then self.kitBadge:SetBadge(tostring(n), C.TEXT_SECONDARY) end
    end
    return card
end

---------------------------------------------------------------------------
-- Switch
---------------------------------------------------------------------------
local TRACK_OFF, TRACK_ON = { 0.20, 0.21, 0.28, 1 }, { 0.85, 0.70, 0.00, 1 }
local KNOB_ON, KNOB_OFF = { 1.00, 0.98, 0.90, 1 }, { 0.72, 0.74, 0.80, 1 }
local function PaintSwitch(b)
    local on, en = b.kitChecked, b.kitEnabled
    local track = on and TRACK_ON or (b.kitHover and en and C.BORDER_STRONG or TRACK_OFF)
    b.kitTrack:SetColorTexture(track[1], track[2], track[3], en and 1 or 0.45)
    local knob = on and KNOB_ON or (en and KNOB_OFF or C.TEXT_DISABLED)
    b.kitKnob:SetColorTexture(knob[1], knob[2], knob[3], 1)
    b.kitKnob:ClearAllPoints()
    b.kitKnob:SetPoint("LEFT", b.kitTrack, "LEFT", on and 16 or 2, 0)
    local tc = en and C.TEXT_PRIMARY or C.TEXT_DISABLED
    b.kitText:SetTextColor(tc[1], tc[2], tc[3], 1)
    b.kitHl:SetShown(b.kitHover and en)
end

local function SwitchEnter(self) self.kitHover = true; PaintSwitch(self); ShowTip(self) end
local function SwitchLeave(self) self.kitHover = false; PaintSwitch(self); HideTip() end
local function SwitchClick(self)
    if not self.kitEnabled then return end
    local fn = self.kitOnToggle
    if type(fn) == "function" then
        fn(self, not self.kitChecked)
    else
        self:SetKitChecked(not self.kitChecked)
    end
end

-- opts: label, width, height, checked, tooltip, onToggle(switch, wanted)  (call switch:SetKitChecked to show it)
function Kit.CreateSwitch(parent, opts)
    opts = opts or {}
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(opts.width or 200, opts.height or 24)
    b.kitHl = Kit.Fill(b, "BACKGROUND", C.BG_ROW_HOVER)
    b.kitHl:SetAllPoints()
    b.kitTrack = b:CreateTexture(nil, "ARTWORK")
    b.kitTrack:SetSize(30, 16)
    b.kitTrack:SetPoint("LEFT", 2, 0)
    b.kitKnob = b:CreateTexture(nil, "OVERLAY")
    b.kitKnob:SetSize(12, 12)
    local dir = Kit.MASK_DIR
    if type(dir) == "string" then
        local tm = b:CreateMaskTexture()
        tm:SetTexture(dir .. "kutz_mask_pill_2", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        tm:SetAllPoints(b.kitTrack)
        b.kitTrack:AddMaskTexture(tm)
        local km = b:CreateMaskTexture()
        km:SetTexture(dir .. "kutz_mask_pill_1", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        km:SetAllPoints(b.kitKnob)
        b.kitKnob:AddMaskTexture(km)
    end
    b.kitText = Kit.Text(b, opts.size or Kit.BODY)
    b.kitText:SetPoint("LEFT", b.kitTrack, "RIGHT", 10, 0)
    b.kitText:SetPoint("RIGHT", -4, 0)
    b.kitText:SetWordWrap(false)
    b.kitText:SetText(opts.label or "")
    b.text = b.kitText
    b.kitChecked, b.kitEnabled, b.kitHover = opts.checked and true or false, true, false
    b.kitTip, b.kitTipTitle, b.kitDisabledReason = opts.tooltip or false, false, false
    b.kitOnToggle = opts.onToggle or false
    function b.SetKitChecked(self, on) self.kitChecked = on and true or false; PaintSwitch(self) end
    function b.SetKitEnabled(self, on, reason)
        self.kitEnabled = on and true or false
        self.kitDisabledReason = reason or false
        PaintSwitch(self)
    end
    b:SetScript("OnEnter", SwitchEnter)
    b:SetScript("OnLeave", SwitchLeave)
    b:SetScript("OnClick", SwitchClick)
    PaintSwitch(b)
    return b
end

---------------------------------------------------------------------------
-- Edit box: focus ring, optional search icon, placeholder, clear button, Esc / Enter
---------------------------------------------------------------------------
-- opts: width, height, placeholder, search (bool), clear (default true), numeric, maxLetters, size,
-- tooltip, onTextChanged(text, userInput), onEnter(text), onEscape()
function Kit.CreateEditBox(parent, opts)
    opts = opts or {}
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(opts.width or 160, opts.height or 24)
    box.kitBg = Kit.Fill(box, "BACKGROUND", C.BG_INPUT)
    box.kitBg:SetAllPoints()
    box.kitBorder = Kit.Border(box, C.BORDER_STRONG)
    local left = 7
    box.kitIcon = false
    if opts.search then
        box.kitIcon = Kit.Icon(box, "search", 13, C.TEXT_MUTED)
        box.kitIcon:SetPoint("LEFT", 7, 0)
        left = 25
    end
    local eb = CreateFrame("EditBox", nil, box)
    eb:SetPoint("TOPLEFT", left, 0)
    eb:SetPoint("BOTTOMRIGHT", opts.clear == false and -6 or -24, 0)
    eb:SetAutoFocus(false)
    if opts.numeric then eb:SetNumeric(true) end
    eb:SetMaxLetters(opts.maxLetters or 0)
    Kit.StyleText(eb, opts.size or Kit.BODY)
    eb:SetTextColor(C.TEXT_PRIMARY[1], C.TEXT_PRIMARY[2], C.TEXT_PRIMARY[3])
    box.edit = eb
    box.kitPlaceholder = Kit.Text(box, opts.size or Kit.BODY, C.TEXT_MUTED)
    box.kitPlaceholder:SetPoint("LEFT", left, 0)
    box.kitPlaceholder:SetText(opts.placeholder or "")
    box.kitClear = false
    if opts.clear ~= false then
        box.kitClear = Kit.CreateIconButton(box, { icon = "x", size = 18, iconSize = 11, tooltip = "Clear",
            onClick = function() eb:SetText(""); if opts.onTextChanged then opts.onTextChanged("", true) end end })
        box.kitClear:SetPoint("RIGHT", -3, 0)
        box.kitClear:Hide()
    end
    box.kitFocused = false
    local function Paint()
        Kit.SetBorderColor(box.kitBorder, box.kitFocused and C.BORDER_ACCENT or C.BORDER_STRONG)
        if box.kitIcon then
            local c = box.kitFocused and C.ACCENT_GOLD or C.TEXT_MUTED
            box.kitIcon:SetVertexColor(c[1], c[2], c[3], 1)
        end
    end
    box.Paint = Paint
    local function Sync(text)
        local empty = text == nil or text == ""
        box.kitPlaceholder:SetShown(empty)
        if box.kitClear then box.kitClear:SetShown(not empty) end
    end
    eb:SetScript("OnEditFocusGained", function(self) box.kitFocused = true; Paint(); self:HighlightText() end)
    eb:SetScript("OnEditFocusLost", function(self) box.kitFocused = false; Paint(); self:HighlightText(0, 0) end)
    eb:SetScript("OnTextChanged", function(self, user)
        local text = self:GetText() or ""
        Sync(text)
        if opts.onTextChanged then opts.onTextChanged(text, user) end
    end)
    eb:SetScript("OnEscapePressed", function(self)
        if opts.onEscape then opts.onEscape(self) else self:ClearFocus() end
    end)
    eb:SetScript("OnEnterPressed", function(self)
        if opts.onEnter then opts.onEnter(self:GetText() or "") end
        self:ClearFocus()
    end)
    box:EnableMouse(true)
    box:SetScript("OnMouseDown", function() eb:SetFocus() end)
    box.kitTip, box.kitTipTitle = opts.tooltip or false, false
    box:SetScript("OnEnter", ShowTip)
    box:SetScript("OnLeave", HideTip)
    if opts.tooltip then
        eb.kitTip, eb.kitTipTitle = opts.tooltip, false
        eb:SetScript("OnEnter", ShowTip)
        eb:SetScript("OnLeave", HideTip)
    end
    function box.SetText(self, text) eb:SetText(text or ""); Sync(text) end
    function box.GetText() return eb:GetText() or "" end
    Sync("")
    Paint()
    return box
end

---------------------------------------------------------------------------
-- Scrollbar: real draggable thumb, clickable track, mouse wheel, hover, "1-12 of N" readout.
-- Two modes:  Kit.CreateScrollbar(parent, scrollFrame, opts)            a ScrollFrame and its child
--             Kit.CreateScrollbar(parent, nil, { total=, visible=, getOffset=, setOffset= })   a virtual list
-- opts: width (default 8), step (wheel pixels, default 40), readout (a FontString to fill), wheelTarget
---------------------------------------------------------------------------
local dragBar
local function ScrollState(bar)
    local o = bar.kitOpts
    if bar.kitTarget then
        local sf = bar.kitTarget
        local range = sf:GetVerticalScrollRange() or 0
        local view = sf:GetHeight() or 1
        return sf:GetVerticalScroll() or 0, max(0, range), view, range + view
    end
    local total, visible = o.total() or 0, o.visible() or 1
    return o.getOffset() or 0, max(0, total - visible), visible, total
end

local function SetScrollValue(bar, v)
    local _, range = ScrollState(bar)
    v = max(0, min(range, v))
    if bar.kitTarget then
        bar.kitTarget:SetVerticalScroll(v)
    else
        v = floor(v + 0.5)
        bar.kitOpts.setOffset(v)
    end
    bar:Update()
end

local function UpdateScrollbar(bar)
    local value, range, view, total = ScrollState(bar)
    local trackH = bar:GetHeight() or 0
    local thumb = bar.kitThumb
    if range <= 0 or trackH <= 0 then
        thumb:Hide()
        bar.kitTrack:SetAlpha(0.4)
    else
        thumb:Show()
        bar.kitTrack:SetAlpha(1)
        local th = max(18, trackH * view / max(1, total))
        local frac = range > 0 and (value / range) or 0
        thumb:SetHeight(th)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOP", bar, "TOP", 0, -frac * (trackH - th))
    end
    local c = (bar.kitHover or dragBar == bar) and C.ACCENT_GOLD or C.BORDER_STRONG
    bar.kitThumbTex:SetColorTexture(c[1], c[2], c[3], (bar.kitHover or dragBar == bar) and 0.9 or 1)
    local ro = bar.kitOpts.readout
    if ro then
        if bar.kitTarget then
            ro:SetText("")
        elseif total <= 0 then
            ro:SetText("0 of 0")
        else
            ro:SetFormattedText("%d-%d of %d", value + 1, min(total, value + view), total)
        end
    end
end

local function DragUpdate(bar)
    local _, y = GetCursorPosition()
    local scale = bar:GetEffectiveScale() or 1
    y = y / scale
    local _, range, view, total = ScrollState(bar)
    local trackH = bar:GetHeight() or 1
    local th = max(18, trackH * view / max(1, total))
    local usable = max(1, trackH - th)
    SetScrollValue(bar, bar.kitDragValue + (bar.kitDragY - y) / usable * range)
end

-- opts.wheelSteps: how much one notch moves (pixels for a ScrollFrame, rows for a virtual list)
function Kit.CreateScrollbar(parent, target, opts)
    opts = opts or {}
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetWidth(opts.width or 8)
    bar.kitTarget, bar.kitOpts = target or false, opts
    bar.kitHover = false
    bar.kitTrack = Kit.Fill(bar, "BACKGROUND", C.BG_INPUT)
    bar.kitTrack:SetAllPoints()
    bar.kitThumb = CreateFrame("Frame", nil, bar)
    bar.kitThumb:SetWidth(opts.width or 8)
    bar.kitThumbTex = Kit.Fill(bar.kitThumb, "ARTWORK", C.BORDER_STRONG)
    bar.kitThumbTex:SetAllPoints()
    bar.kitThumb:EnableMouse(true)
    bar.kitDragY, bar.kitDragValue = 0, 0
    bar.Update = UpdateScrollbar
    function bar.Scroll(self, notches)
        local value = ScrollState(self)
        local step = opts.wheelSteps or (target and 40 or 3)
        SetScrollValue(self, value - notches * step)
    end
    function bar.SetValue(self, v) SetScrollValue(self, v) end
    local function Hover(on) bar.kitHover = on; UpdateScrollbar(bar) end
    bar:EnableMouse(true)
    bar:SetScript("OnEnter", function() Hover(true) end)
    bar:SetScript("OnLeave", function() Hover(false) end)
    bar.kitThumb:SetScript("OnEnter", function() Hover(true) end)
    bar.kitThumb:SetScript("OnLeave", function() Hover(false) end)
    bar.kitThumb:SetScript("OnMouseDown", function()
        local _, y = GetCursorPosition()
        bar.kitDragY = y / (bar:GetEffectiveScale() or 1)
        bar.kitDragValue = ScrollState(bar)
        dragBar = bar
        bar:SetScript("OnUpdate", DragUpdate)
    end)
    bar.kitThumb:SetScript("OnMouseUp", function()
        dragBar = nil
        bar:SetScript("OnUpdate", nil)
        UpdateScrollbar(bar)
    end)
    -- clicking the track pages toward the click
    bar:SetScript("OnMouseDown", function(self)
        local _, y = GetCursorPosition()
        y = y / (self:GetEffectiveScale() or 1)
        local thumbTop = self.kitThumb:GetTop()
        local value, _, view = ScrollState(self)
        if thumbTop and y > thumbTop then SetScrollValue(self, value - view) else SetScrollValue(self, value + view) end
    end)
    local wheel = opts.wheelTarget or target
    if wheel then
        wheel:EnableMouseWheel(true)
        wheel:SetScript("OnMouseWheel", function(_, delta) bar:Scroll(delta) end)
    end
    bar:EnableMouseWheel(true)
    bar:SetScript("OnMouseWheel", function(_, delta) bar:Scroll(delta) end)
    if target then
        target:SetScript("OnScrollRangeChanged", function() UpdateScrollbar(bar) end)
        target:SetScript("OnVerticalScroll", function() UpdateScrollbar(bar) end)
    end
    return bar
end

---------------------------------------------------------------------------
-- Dropdown: a button showing the current choice + a floating list (check mark, hover, scroll past 10,
-- click outside or Esc closes). One list frame per addon, made the first time any dropdown opens.
---------------------------------------------------------------------------
local POP_ROWS, POP_ROW_H = 10, 22
local popover

local function ItemsOf(dd)
    local items = dd.kitOpts.items
    if type(items) == "function" then items = items() end
    return type(items) == "table" and items or {}
end

local function CurrentItem(dd)
    local key = dd.kitOpts.get and dd.kitOpts.get()
    local items = ItemsOf(dd)
    for i = 1, #items do if items[i].key == key then return items[i], i end end
    return items[1], 1
end

local function SetPreview(tex, item, tint)
    if item and item.texture then
        tex:SetTexture(item.texture)
        tex:SetTexCoord(0, 1, 0, 1)
        tint = item.tint or tint or C.ACCENT_GOLD
        tex:SetVertexColor(tint[1], tint[2], tint[3], 1)
        tex:Show()
    elseif item and item.color then
        tex:SetColorTexture(item.color[1], item.color[2], item.color[3], 1)
        tex:SetVertexColor(1, 1, 1, 1)
        tex:Show()
    else
        tex:Hide()
    end
end

local function ClosePopover()
    if popover and popover:IsShown() then popover:Hide() end
end
Kit.ClosePopover = ClosePopover

local function RenderPopover()
    local p = popover
    local dd = p.kitOwner
    if not dd then return end
    local items = p.kitItems
    local current = dd.kitOpts.get and dd.kitOpts.get()
    local n = #items
    local shown = min(POP_ROWS, n)
    p.kitOffset = max(0, min(p.kitOffset, n - shown))
    local hasScroll = n > POP_ROWS
    for i = 1, POP_ROWS do
        local row = p.kitRows[i]
        local item = items[p.kitOffset + i]
        if row and item and i <= shown then
            row.kitItem = item
            row.kitText:SetText(item.name or tostring(item.key))
            local on = item.key == current
            row.kitCheck:SetShown(on)
            local tc = on and C.ACCENT_GOLD or C.TEXT_PRIMARY
            row.kitText:SetTextColor(tc[1], tc[2], tc[3], 1)
            SetPreview(row.kitPreview, item, dd.kitOpts.previewTint)
            row:SetPoint("RIGHT", p, "RIGHT", hasScroll and -14 or -4, 0)
            row:Show()
        elseif row then
            row.kitItem = false
            row:Hide()
        end
    end
    p:SetHeight(shown * POP_ROW_H + 8)
    p.kitBar:SetShown(hasScroll)
    if hasScroll then p.kitBar:Update() end
end

local function PopRowClick(self)
    local p = popover
    local dd = p and p.kitOwner
    local item = self.kitItem
    if not dd or type(item) ~= "table" then return end
    ClosePopover()
    if dd.kitOpts.set then dd.kitOpts.set(item.key, item) end
    dd:Refresh()
end

local function EnsurePopover()
    if popover then return popover end
    local blocker = CreateFrame("Frame", nil, UIParent)
    blocker:SetAllPoints(UIParent)
    blocker:SetFrameStrata("FULLSCREEN_DIALOG")
    blocker:EnableMouse(true)
    blocker:SetScript("OnMouseDown", ClosePopover)
    blocker:Hide()
    local p = CreateFrame("Frame", tostring(ADDON_NAME) .. "KitPopover", UIParent)
    p:SetFrameStrata("FULLSCREEN_DIALOG")
    p:SetFrameLevel((blocker:GetFrameLevel() or 1) + 20)
    p:SetClampedToScreen(true)
    p:EnableMouse(true)
    p.kitBg = Kit.Fill(p, "BACKGROUND", C.BG_SURFACE_2)
    p.kitBg:SetAllPoints()
    p.kitBorder = Kit.Border(p, C.BORDER_STRONG)
    p.kitBlocker, p.kitOwner, p.kitItems, p.kitOffset, p.kitRows = blocker, false, {}, 0, {}
    for i = 1, POP_ROWS do
        local row = CreateFrame("Button", nil, p)
        row:SetHeight(POP_ROW_H)
        row:SetPoint("TOPLEFT", 4, -4 - (i - 1) * POP_ROW_H)
        row:SetPoint("RIGHT", -4, 0)
        local hl = Kit.Fill(row, "HIGHLIGHT", C.BG_ROW_HOVER)
        hl:SetAllPoints()
        row.kitCheck = Kit.Icon(row, "check", 12, C.ACCENT_GOLD)
        row.kitCheck:SetPoint("LEFT", 5, 0)
        row.kitPreview = row:CreateTexture(nil, "ARTWORK")
        row.kitPreview:SetSize(46, 12)
        row.kitPreview:SetPoint("LEFT", 22, 0)
        row.kitText = Kit.Text(row, Kit.BODY)
        row.kitText:SetPoint("LEFT", 74, 0)
        row.kitText:SetPoint("RIGHT", -4, 0)
        row.kitText:SetWordWrap(false)
        row.kitItem = false
        row:SetScript("OnClick", PopRowClick)
        row:Hide()
        p.kitRows[i] = row
    end
    p.kitBar = Kit.CreateScrollbar(p, nil, {
        width = 6, wheelTarget = p,
        total = function() return #p.kitItems end,
        visible = function() return POP_ROWS end,
        getOffset = function() return p.kitOffset end,
        setOffset = function(v) p.kitOffset = v; RenderPopover() end,
    })
    p.kitBar:SetPoint("TOPRIGHT", -4, -4)
    p.kitBar:SetPoint("BOTTOMRIGHT", -4, 4)
    p:SetScript("OnHide", function(self)
        self.kitBlocker:Hide()
        local owner = self.kitOwner
        self.kitOwner = false
        if owner then owner:SetFocused(false) end
        if self.kitKeys == true and not InCombatLockdown() then self:EnableKeyboard(false) end
        self.kitKeys = false
    end)
    p.kitKeys = false
    p:SetScript("OnKeyDown", function(self, key)
        if InCombatLockdown() then return end
        if key == "ESCAPE" then
            self:SetPropagateKeyboardInput(false)
            ClosePopover()
        else
            self:SetPropagateKeyboardInput(true)
        end
    end)
    p:Hide()
    popover = p
    return p
end

local function OpenPopover(dd)
    local p = EnsurePopover()
    if p:IsShown() and p.kitOwner == dd then ClosePopover(); return end
    ClosePopover()
    p.kitOwner = dd
    p.kitItems = ItemsOf(dd)
    local _, index = CurrentItem(dd)
    p.kitOffset = max(0, (index or 1) - POP_ROWS)
    local hasPreview = false
    for i = 1, #p.kitItems do
        if p.kitItems[i].texture or p.kitItems[i].color then hasPreview = true; break end
    end
    for i = 1, POP_ROWS do
        local row = p.kitRows[i]
        row.kitPreview:SetWidth(p.kitItems[1] and p.kitItems[1].texture and 46 or 12)
        row.kitText:ClearAllPoints()
        row.kitText:SetPoint("LEFT", hasPreview and (p.kitItems[1] and p.kitItems[1].texture and 74 or 40) or 22, 0)
        row.kitText:SetPoint("RIGHT", -4, 0)
    end
    p:ClearAllPoints()
    p:SetPoint("TOPLEFT", dd, "BOTTOMLEFT", 0, -2)
    p:SetWidth(max(dd:GetWidth() or 160, dd.kitOpts.popoverWidth or 0))
    RenderPopover()
    p.kitBlocker:Show()
    p:Show()
    p:Raise()
    if not InCombatLockdown() then
        p:EnableKeyboard(true)
        p:SetPropagateKeyboardInput(true)
        p.kitKeys = true
    end
    dd:SetFocused(true)
end

-- opts: width, height, items (list or function -> list of { key=, name=, texture= | color= }),
-- get() -> key, set(key, item), tooltip, previewTint, popoverWidth, size
function Kit.CreateDropdown(parent, opts)
    opts = opts or {}
    local dd = Kit.CreateButton(parent, { width = opts.width or 180, height = opts.height or 24, tooltip = opts.tooltip,
        size = opts.size, onClick = function(self) OpenPopover(self) end })
    dd.kitOpts = opts
    dd.kitText:ClearAllPoints()
    dd.kitText:SetJustifyH("LEFT")
    dd.kitPreview = dd.kitContent:CreateTexture(nil, "ARTWORK")
    dd.kitPreview:SetSize(40, 10)
    dd.kitPreview:SetPoint("RIGHT", -26, 0)
    dd.kitChevron = Kit.Icon(dd.kitContent, "chevron-down", 14, C.TEXT_SECONDARY)
    dd.kitChevron:SetPoint("RIGHT", -7, 0)
    dd.kitIcon = dd.kitChevron
    -- the button layout keeps the label left of the preview / chevron
    function dd.Refresh(self)
        local item = CurrentItem(self)
        self.kitText:SetText(item and (item.name or tostring(item.key)) or "")
        SetPreview(self.kitPreview, item, self.kitOpts.previewTint)
        self.kitText:ClearAllPoints()
        self.kitText:SetPoint("LEFT", 8, 0)
        self.kitText:SetPoint("RIGHT", self.kitPreview:IsShown() and self.kitPreview or self.kitChevron, "LEFT", -6, 0)
    end
    dd.SetLabel = dd.Refresh
    dd:Refresh()
    return dd
end

---------------------------------------------------------------------------
-- Tab bar: a row of tabs with a gold underline on the active one.
-- opts: items = { {key=, label=, icon=} }, onSelect(key), height, tabWidth (fixed) or auto
---------------------------------------------------------------------------
function Kit.CreateTabBar(parent, opts)
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetHeight(opts.height or 28)
    local base = Kit.Fill(bar, "BORDER", C.BORDER_SUBTLE)
    base:SetPoint("BOTTOMLEFT"); base:SetPoint("BOTTOMRIGHT"); base:SetHeight(1)
    bar.kitTabs, bar.kitActive = {}, false
    local x = 0
    for i, item in ipairs(opts.items) do
        local w = opts.tabWidth or max(72, 7 * #item.label + (item.icon and 46 or 28))
        local b = CreateFrame("Button", nil, bar)
        b:SetSize(w, opts.height or 28)
        b:SetPoint("BOTTOMLEFT", x, 0)
        x = x + w + 2
        local hl = Kit.Fill(b, "HIGHLIGHT", C.BG_ROW_HOVER)
        hl:SetAllPoints()
        b.kitUnder = Kit.Fill(b, "ARTWORK", C.ACCENT_GOLD)
        b.kitUnder:SetPoint("BOTTOMLEFT"); b.kitUnder:SetPoint("BOTTOMRIGHT"); b.kitUnder:SetHeight(2)
        b.kitText = Kit.Text(b, Kit.BODY, C.TEXT_SECONDARY, "CENTER")
        b.kitText:SetText(item.label)
        b.kitIcon = false
        if item.icon then
            b.kitIcon = Kit.Icon(b, item.icon, 14)
            b.kitIcon:SetPoint("LEFT", 10, 0)
            b.kitText:SetPoint("LEFT", b.kitIcon, "RIGHT", 6, 0)
        else
            b.kitText:SetPoint("CENTER", 0, 1)
        end
        b.kitKey = item.key
        b.kitTip, b.kitTipTitle = item.tooltip or false, false
        b:SetScript("OnEnter", ShowTip)
        b:SetScript("OnLeave", HideTip)
        b:SetScript("OnClick", function() bar:Select(item.key) end)
        bar.kitTabs[i] = b
    end
    function bar.Select(self, key, quiet)
        self.kitActive = key
        for _, b in ipairs(self.kitTabs) do
            local on = b.kitKey == key
            b.kitUnder:SetShown(on)
            local c = on and C.ACCENT_GOLD or C.TEXT_SECONDARY
            b.kitText:SetTextColor(c[1], c[2], c[3], 1)
            if b.kitIcon then b.kitIcon:SetVertexColor(c[1], c[2], c[3], 1) end
        end
        if not quiet and opts.onSelect then opts.onSelect(key) end
    end
    return bar
end

---------------------------------------------------------------------------
-- Sortable table with pooled virtual rows.
-- cols = { { key=, title=, width=, align="LEFT"|"RIGHT"|"CENTER", sortable=true, text=fn(row)->string,
--            color=fn(row)->r,g,b, tip=header tooltip } }
-- opts: width, height, rowHeight (22), sortKey, sortDesc, onSelect(row), emptyText, tiebreak (key)
---------------------------------------------------------------------------
local TableMethods = {}

local function CellText(col, row)
    if col.text then return col.text(row) end
    local v = row[col.key]
    if v == nil then return "" end
    return tostring(v)
end

function TableMethods.Render(t)
    local data, rows, cols = t.kitData, t.kitRows, t.kitCols
    local n = #data
    t.kitOffset = max(0, min(t.kitOffset, n - #rows))
    for i = 1, #rows do
        local r = rows[i]
        local item = data[t.kitOffset + i]
        if item then
            r.kitItem = item
            for c = 1, #cols do
                local fs, col = r.kitCells[c], cols[c]
                fs:SetText(CellText(col, item))
                if col.color then
                    local cr, cg, cb = col.color(item)
                    fs:SetTextColor(cr or 1, cg or 1, cb or 1, 1)
                else
                    fs:SetTextColor(C.TEXT_PRIMARY[1], C.TEXT_PRIMARY[2], C.TEXT_PRIMARY[3], 1)
                end
            end
            r.kitSel:SetShown(item == t.kitSelected)
            r:Show()
        else
            r.kitItem = false
            r:Hide()
        end
    end
    t.kitEmpty:SetShown(n == 0)
    t.kitBar:Update()
end

function TableMethods.Sort(t)
    if t.kitSortKey then table.sort(t.kitData, t.kitCompare) end
    for _, h in ipairs(t.kitHeaders) do
        local on = h.kitKey == t.kitSortKey
        h.kitArrow:SetShown(on)
        if on then Kit.SetIcon(h.kitArrow, t.kitSortDesc and "chevron-down" or "chevron-up") end
        local c = on and C.ACCENT_GOLD or C.TEXT_SECONDARY
        h.kitText:SetTextColor(c[1], c[2], c[3], 1)
    end
end

function TableMethods.SetData(t, rows)
    t.kitData = rows or {}
    t:Sort()
    t:Render()
end

function TableMethods.SortBy(t, key, desc)
    if desc == nil then
        if t.kitSortKey == key then desc = not t.kitSortDesc else desc = true end
    end
    t.kitSortKey, t.kitSortDesc = key, desc and true or false
    t:Sort()
    t:Render()
end

function Kit.CreateSortableTable(parent, cols, opts)
    opts = opts or {}
    local t = CreateFrame("Frame", nil, parent)
    local width, height = opts.width or 400, opts.height or 240
    t:SetSize(width, height)
    local rowH, headH = opts.rowHeight or 22, 24
    t.kitCols, t.kitData, t.kitOffset, t.kitSelected = cols, {}, 0, false
    t.kitSortKey, t.kitSortDesc = opts.sortKey or false, opts.sortDesc and true or false
    Mixin(t, TableMethods)
    local tiebreak = opts.tiebreak
    t.kitCompare = function(a, b)
        local k = t.kitSortKey
        local va, vb = a[k], b[k]
        if va == vb then
            if tiebreak and a[tiebreak] ~= b[tiebreak] then return tostring(a[tiebreak]) < tostring(b[tiebreak]) end
            return false
        end
        if va == nil then return false end
        if vb == nil then return true end
        if type(va) ~= type(vb) then va, vb = tostring(va), tostring(vb) end
        if type(va) == "string" then va, vb = va:lower(), vb:lower() end
        if t.kitSortDesc then return va > vb end
        return va < vb
    end
    local bg = Kit.Fill(t, "BACKGROUND", C.BG_INPUT)
    bg:SetAllPoints()
    t.kitBorder = Kit.Border(t, C.BORDER_SUBTLE)
    local head = CreateFrame("Frame", nil, t)
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(headH)
    local hbg = Kit.Fill(head, "BACKGROUND", C.BG_SURFACE_2)
    hbg:SetAllPoints()
    local hrule = Kit.Fill(head, "ARTWORK", C.BORDER_SUBTLE)
    hrule:SetPoint("BOTTOMLEFT"); hrule:SetPoint("BOTTOMRIGHT"); hrule:SetHeight(1)
    t.kitHeaders = {}
    local x, xs = 6, {}
    for i, col in ipairs(cols) do
        xs[i] = x
        local h = CreateFrame("Button", nil, head)
        h:SetPoint("TOPLEFT", x, 0)
        h:SetSize(col.width or 80, headH)
        h.kitText = Kit.Text(h, Kit.SMALL, C.TEXT_SECONDARY, col.align or "LEFT")
        h.kitText:SetPoint("LEFT", 2, 0)
        h.kitText:SetPoint("RIGHT", -16, 0)
        h.kitText:SetWordWrap(false)
        h.kitText:SetText(col.title or col.key)
        h.kitArrow = Kit.Icon(h, "chevron-down", 11, C.ACCENT_GOLD)
        h.kitArrow:SetPoint("RIGHT", -3, 0)
        h.kitArrow:Hide()
        h.kitKey = col.key
        h.kitTip, h.kitTipTitle = col.tip or false, false
        h:SetScript("OnEnter", ShowTip)
        h:SetScript("OnLeave", HideTip)
        if col.sortable ~= false then
            local hl = Kit.Fill(h, "HIGHLIGHT", C.BG_ROW_HOVER)
            hl:SetAllPoints()
            h:SetScript("OnClick", function() t:SortBy(col.key) end)
        end
        t.kitHeaders[i] = h
        x = x + (col.width or 80)
    end
    local visible = max(1, floor((height - headH - 2) / rowH))
    t.kitRows = {}
    for i = 1, visible do
        local r = CreateFrame("Button", nil, t)
        r:SetPoint("TOPLEFT", 1, -headH - 1 - (i - 1) * rowH)
        r:SetPoint("RIGHT", t, "RIGHT", -12, 0)
        r:SetHeight(rowH)
        if i % 2 == 0 then
            local z = Kit.Fill(r, "BACKGROUND", C.BG_ROW_ALT)
            z:SetAllPoints()
        end
        r.kitSel = Kit.Fill(r, "BORDER", C.BG_ROW_SEL)
        r.kitSel:SetAllPoints()
        r.kitSel:Hide()
        local hl = Kit.Fill(r, "HIGHLIGHT", C.BG_ROW_HOVER)
        hl:SetAllPoints()
        r.kitCells = {}
        for c, col in ipairs(cols) do
            local fs = Kit.Text(r, opts.size or Kit.SMALL, nil, col.align or "LEFT")
            fs:SetPoint("LEFT", xs[c] + 1, 0)
            fs:SetWidth((col.width or 80) - 8)
            fs:SetWordWrap(false)
            fs:SetMaxLines(1)
            r.kitCells[c] = fs
        end
        r.kitItem = false
        r:SetScript("OnClick", function(self)
            local item = self.kitItem
            if type(item) ~= "table" then return end
            t.kitSelected = item
            if opts.onSelect then opts.onSelect(item) end
            t:Render()
        end)
        r:Hide()
        t.kitRows[i] = r
    end
    t.kitEmpty = Kit.Text(t, Kit.BODY, C.TEXT_MUTED, "CENTER")
    t.kitEmpty:SetPoint("CENTER", 0, -headH / 2)
    t.kitEmpty:SetText(opts.emptyText or "Nothing to show yet")
    t.kitBar = Kit.CreateScrollbar(t, nil, {
        width = 8, wheelTarget = t, readout = opts.readout,
        total = function() return #t.kitData end,
        visible = function() return #t.kitRows end,
        getOffset = function() return t.kitOffset end,
        setOffset = function(v) t.kitOffset = v; t:Render() end,
    })
    t.kitBar:SetPoint("TOPRIGHT", -2, -headH - 2)
    t.kitBar:SetPoint("BOTTOMRIGHT", -2, 2)
    t:Sort()
    t:Render()
    return t
end

-- Rounded switch tracks / knobs need kutz_mask_pill_1/2.tga (tools/make_textures.py). KutzUI ships them;
-- an addon that vendors this file and ships them too can point Kit.MASK_DIR at its own Media\Textures\.
Kit.MASK_DIR = (ADDON_NAME == "KutzUI") and "Interface\\AddOns\\KutzUI\\Media\\Textures\\" or nil
