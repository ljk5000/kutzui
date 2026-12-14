---------------------------------------------------------------------------
-- KutzUI / TooltipCompare       (part of module "tooltip")
--
-- When you hover a piece of gear, Blizzard shows what you are wearing next to it. Both tooltips look
-- alike, and the only hint is a tiny "Equipped" tab on one of them. This makes it obvious:
--
--   * the tooltip of what you are WEARING   blue border + a dark header with a check mark and "EQUIPPED"
--   * the tooltip of what you are HOVERING  orange border + a dark header with a pointer and "NOT EQUIPPED"
--
-- Blue / orange stay apart for every common kind of colour blindness, and each look also has its own
-- icon and word, so the colour is never the only signal.
--
-- (menu: Tooltip and bags page, "Label equipped / not equipped on gear comparisons")
--
-- Nothing is read from the item data and no tooltip line is touched: the bar is a small frame of our own
-- under the tooltip, and the border is tinted the same way TooltipExtras.lua tints the quality border.
-- A slow-ish check (20x a second, and only while a comparison is on screen) decides which tooltip gets
-- which look, so it does not matter in which order Blizzard builds and shows them.
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

ns.Module("tooltip", function()

local issecret = issecretvalue or function() return false end

local Kit = ns.Kit
local C = Kit.C
local EQUIPPED     = { r = C.INFO[1], g = C.INFO[2], b = C.INFO[3], text = "EQUIPPED", icon = "check" }
local NOT_EQUIPPED = { r = C.WARNING[1], g = C.WARNING[2], b = C.WARNING[3], text = "NOT EQUIPPED", icon = "mouse-pointer-2" }

-- the tooltip you hover, and the comparison tooltips Blizzard attaches to it
local GROUPS = {
    { main = "GameTooltip",    shop = { "ShoppingTooltip1", "ShoppingTooltip2" } },
    { main = "ItemRefTooltip", shop = { "ItemRefShoppingTooltip1", "ItemRefShoppingTooltip2" } },
}

local BAR_HEIGHT = 20
local styled  = {}                -- tooltip -> the look we gave it (EQUIPPED / NOT_EQUIPPED)
local banners = {}                -- tooltip -> our label bar

local function Usable(tooltip)
    return tooltip ~= nil and tooltip.IsShown ~= nil and not (tooltip.IsForbidden and tooltip:IsForbidden())
end

-- Blizzard's own little "Equipped" tab above a comparison tooltip (its CompareHeader). Our bar says the same
-- thing more clearly, so the tab is made invisible while ours is up (alpha only: it is never hooked or hidden).
local function HideBlizzardTab(tooltip, hide)
    local header = tooltip.CompareHeader
    if type(header) == "table" and header.SetAlpha then header:SetAlpha(hide and 0 or 1) end
end

local function SetBorder(tooltip, r, g, b)
    local slice = tooltip.NineSlice
    if slice and slice.SetBorderColor then slice:SetBorderColor(r, g, b, 1) end
end

---------------------------------------------------------------------------
-- The label bar
---------------------------------------------------------------------------
local function Place(bar, tooltip)
    -- under the tooltip; above it instead when the tooltip is so low the bar would run off the screen
    local bottom = tooltip:GetBottom()
    local above = type(bottom) == "number" and not issecret(bottom) and bottom < (BAR_HEIGHT + 4)
    if bar.above == above then return end
    bar.above = above
    bar:ClearAllPoints()
    if above then
        bar:SetPoint("BOTTOMLEFT", tooltip, "TOPLEFT", 0, -1)
        bar:SetPoint("BOTTOMRIGHT", tooltip, "TOPRIGHT", 0, -1)
    else
        bar:SetPoint("TOPLEFT", tooltip, "BOTTOMLEFT", 0, 1)
        bar:SetPoint("TOPRIGHT", tooltip, "BOTTOMRIGHT", 0, 1)
    end
end

local function Banner(tooltip)
    local bar = banners[tooltip]
    if bar then return bar end
    bar = CreateFrame("Frame", nil, tooltip)          -- a child, so it hides with the tooltip by itself
    bar:SetHeight(BAR_HEIGHT)
    bar.above = 0                                     -- neither true nor false: the first Place() always anchors it
    -- dark base, a faint wash of the look's colour on top, a 1px border and a 2px accent strip on the left
    bar.bg = Kit.Fill(bar, "BACKGROUND", C.BG_WINDOW)
    bar.bg:SetAllPoints()
    bar.tint = bar:CreateTexture(nil, "BACKGROUND", nil, 1)
    bar.tint:SetAllPoints()
    bar.edges = Kit.Border(bar, C.BORDER_STRONG)
    bar.strip = bar:CreateTexture(nil, "ARTWORK")
    bar.strip:SetPoint("TOPLEFT", 1, -1); bar.strip:SetPoint("BOTTOMLEFT", 1, 1); bar.strip:SetWidth(2)
    bar.text = Kit.Text(bar, Kit.SMALL, C.TEXT_PRIMARY, "CENTER")
    bar.text:SetPoint("CENTER", 8, 0)
    bar.icon = Kit.Icon(bar, "check", 12, C.TEXT_PRIMARY)
    bar.icon:SetPoint("RIGHT", bar.text, "LEFT", -5, 0)
    banners[tooltip] = bar
    return bar
end

---------------------------------------------------------------------------
-- Give a tooltip a look / take it away again
---------------------------------------------------------------------------
local function Style(tooltip, look)
    HideBlizzardTab(tooltip, true)
    SetBorder(tooltip, look.r, look.g, look.b)        -- every time: the quality border may have been put back meanwhile
    local bar = Banner(tooltip)
    Place(bar, tooltip)
    if styled[tooltip] ~= look then
        bar.tint:SetColorTexture(look.r, look.g, look.b, 0.14)
        Kit.SetBorderColor(bar.edges, C.BORDER_STRONG)
        bar.edges[1]:SetColorTexture(look.r, look.g, look.b, 0.9)      -- accent on the edge facing the tooltip
        bar.edges[2]:SetColorTexture(look.r, look.g, look.b, 0.9)
        bar.strip:SetColorTexture(look.r, look.g, look.b, 1)
        bar.text:SetText(look.text)
        bar.text:SetTextColor(look.r, look.g, look.b, 1)
        Kit.SetIcon(bar.icon, look.icon)
        bar.icon:SetVertexColor(look.r, look.g, look.b, 1)
        styled[tooltip] = look
    end
    bar:Show()
end

-- the hovered tooltip's own quality border (green / blue / purple ...) is brought back, as TooltipExtras does
local function RestoreItemBorder(tooltip)
    SetBorder(tooltip, 1, 1, 1)
    local ex = ns.TTExtras
    if not (ex and ex.TintForItem and _G.TooltipUtil and TooltipUtil.GetDisplayedItem) then return end
    local _, link, id = TooltipUtil.GetDisplayedItem(tooltip)
    if issecret(link) or issecret(id) then return end
    if type(id) ~= "number" and type(link) == "string" and _G.C_Item and C_Item.GetItemInfoInstant then
        id = C_Item.GetItemInfoInstant(link)
    end
    if type(id) == "number" then ex.TintForItem(tooltip, id) end
end

local function Unstyle(tooltip, isMain)
    styled[tooltip] = nil
    HideBlizzardTab(tooltip, false)
    local bar = banners[tooltip]
    if bar then bar:Hide() end
    if isMain then RestoreItemBorder(tooltip) else SetBorder(tooltip, 1, 1, 1) end
end

local function UnstyleAll()
    for _, g in ipairs(GROUPS) do
        local main = _G[g.main]
        if styled[main] and Usable(main) then Unstyle(main, true) end
        for _, name in ipairs(g.shop) do
            local s = _G[name]
            if styled[s] and Usable(s) then Unstyle(s, false) end
        end
    end
end

---------------------------------------------------------------------------
-- Which tooltip is which
---------------------------------------------------------------------------
local function Refresh(g)
    local main = _G[g.main]
    if not Usable(main) then return end

    local s1 = _G[g.shop[1]]
    local s2 = _G[g.shop[2]]
    local s1Up = Usable(s1) and s1:IsShown()
    local s2Up = Usable(s2) and s2:IsShown()

    if main:IsShown() and (s1Up or s2Up) then
        Style(main, NOT_EQUIPPED)                     -- you are hovering this one ...
        if s1Up then Style(s1, EQUIPPED) elseif styled[s1] and Usable(s1) then Unstyle(s1, false) end
        if s2Up then Style(s2, EQUIPPED) elseif styled[s2] and Usable(s2) then Unstyle(s2, false) end
    else
        if styled[main] then Unstyle(main, true) end
        if styled[s1] and Usable(s1) then Unstyle(s1, false) end
        if styled[s2] and Usable(s2) then Unstyle(s2, false) end
    end
end

local function CompareTick()
    if not ns.TTOption("ttCompare") then
        if next(styled) ~= nil then pcall(UnstyleAll) end
        return
    end
    -- nothing to do (and nothing to pay) while no tooltip is up
    local anyUp = false
    for i = 1, #GROUPS do
        local main = _G[GROUPS[i].main]
        if main and (main:IsShown() or styled[main]) then anyUp = true; break end
    end
    if not anyUp then return end
    for i = 1, #GROUPS do
        Refresh(GROUPS[i])
    end
end
ns.Ticker.Add("tt_compare", 0.05, CompareTick)

-- Also right when Blizzard (re)builds an item tooltip, so the colours do not flash back for a moment
-- (TooltipExtras puts the quality border on the hovered tooltip at this point).
local function OnItem(tooltip)
    if not ns.TTOption("ttCompare") or not Usable(tooltip) then return end
    for _, g in ipairs(GROUPS) do
        for _, name in ipairs(g.shop) do
            if tooltip == _G[name] then Style(tooltip, EQUIPPED) return end
        end
        if tooltip == _G[g.main] then
            for _, name in ipairs(g.shop) do
                local s = _G[name]
                if Usable(s) and s:IsShown() then Style(tooltip, NOT_EQUIPPED) return end
            end
        end
    end
end

if _G.TooltipDataProcessor and _G.TooltipDataProcessor.AddTooltipPostCall and _G.Enum and _G.Enum.TooltipDataType then
    local item = _G.Enum.TooltipDataType.Item
    if item ~= nil then
        _G.TooltipDataProcessor.AddTooltipPostCall(item, function(tooltip)
            local ok, err = pcall(OnItem, tooltip)
            if not ok and not ns.ttCompareErrored then
                ns.ttCompareErrored = true
                ns.Print("comparison labels error (please report): " .. tostring(err))
            end
        end)
    end
end

end)
