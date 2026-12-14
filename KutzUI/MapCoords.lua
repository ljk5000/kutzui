---------------------------------------------------------------------------
-- KutzUI / MapCoords        (part of module "minimap")
--
-- Coordinates along the bottom of the WORLD MAP: where you are and where the mouse is on the map,
-- like  Player 45.2, 63.1     Cursor 51.0, 70.3   (menu: Minimap page).
--
-- (The minimap's own "coordinates under the map" are Blizzard's: the switch for them on the
-- Minimap page just turns Blizzard's setting on. This file only adds the world map line.)
--
-- Nothing of Blizzard's is hooked: our own small frame is a child of the world map, so it shows
-- and hides with it, and reads the position through the map APIs. Inside dungeons and raids the
-- game hides your position from addons; the line then shows "--".
---------------------------------------------------------------------------
local ADDON_NAME, ns = ...

ns.Module("minimap", function()

local issecret = issecretvalue or function() return false end

function ns.MapCoordsOn()
    local v = KutzUIDB and KutzUIDB.mmMapCoords
    if v == nil then return true end
    return v
end

local frame
local Sync

function ns.SetMapCoords(on)
    if KutzUIDB then
        if on == nil then KutzUIDB.mmMapCoords = nil
        else KutzUIDB.mmMapCoords = on and true or false end
    end
    if Sync then Sync() end
end

local function Num(v)
    if type(v) == "number" and not issecret(v) then return v end
    return nil
end

local function PlayerXY(map)
    if not (_G.C_Map and C_Map.GetPlayerMapPosition) then return nil end
    local mapId = Num(map.GetMapID and map:GetMapID())
    if not mapId then return nil end
    local pos = C_Map.GetPlayerMapPosition(mapId, "player")
    if not pos or not pos.GetXY then return nil end
    local x, y = pos:GetXY()
    x, y = Num(x), Num(y)
    if x and y then return x * 100, y * 100 end
    return nil
end

local function CursorXY(map)
    local container = map.ScrollContainer
    if not (container and container.GetNormalizedCursorPosition) then return nil end
    local x, y = container:GetNormalizedCursorPosition()
    x, y = Num(x), Num(y)
    if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then return x * 100, y * 100 end
    return nil
end

local function Format(px, py, cx, cy)
    local p = px and string.format("%.1f, %.1f", px, py) or "--"
    local c = cx and string.format("%.1f, %.1f", cx, cy) or "--"
    return "Player " .. p .. "      Cursor " .. c
end
ns.MapCoordsFormat = Format

local sinceUpdate = 0
local lastPxi, lastPyi, lastCxi, lastCyi
local function Update(self, elapsed)
    sinceUpdate = sinceUpdate + elapsed
    if sinceUpdate < 0.05 then return end
    sinceUpdate = 0
    local map = _G.WorldMapFrame
    if not map then return end
    local px, py = PlayerXY(map)
    local cx, cy = CursorXY(map)
    local pxi = px and math.floor(px * 10 + 0.5) or -1
    local pyi = py and math.floor(py * 10 + 0.5) or -1
    local cxi = cx and math.floor(cx * 10 + 0.5) or -1
    local cyi = cy and math.floor(cy * 10 + 0.5) or -1
    if pxi == lastPxi and pyi == lastPyi and cxi == lastCxi and cyi == lastCyi then return end
    lastPxi, lastPyi, lastCxi, lastCyi = pxi, pyi, cxi, cyi
    if px and cx then
        self.text:SetFormattedText("Player %.1f, %.1f      Cursor %.1f, %.1f", px, py, cx, cy)
    elseif px then
        self.text:SetFormattedText("Player %.1f, %.1f      Cursor --", px, py)
    elseif cx then
        self.text:SetFormattedText("Player --      Cursor %.1f, %.1f", cx, cy)
    else
        self.text:SetText("Player --      Cursor --")
    end
end

local function Build()
    local map = _G.WorldMapFrame
    if frame or not (map and map.ScrollContainer) then return end
    local Kit = ns.Kit
    local C = Kit.C
    frame = CreateFrame("Frame", "KutzMapCoords", map)
    frame:SetSize(336, 22)
    frame:SetPoint("BOTTOM", map.ScrollContainer, "BOTTOM", 0, 6)
    frame:SetFrameLevel(map:GetFrameLevel() + 50)
    frame:EnableMouse(false)
    frame.bg = Kit.Fill(frame, "BACKGROUND", { C.BG_WINDOW[1], C.BG_WINDOW[2], C.BG_WINDOW[3], 0.85 })
    frame.bg:SetAllPoints()
    frame.border = Kit.Border(frame, C.BORDER_STRONG)
    frame.text = Kit.Text(frame, Kit.BODY, C.TEXT_PRIMARY, "CENTER")
    frame.text:SetAllPoints()
    frame:SetScript("OnUpdate", Update)
    ns.mapCoordsFrame = frame
end

local ev = CreateFrame("Frame")
Sync = function()
    Build()
    if frame then
        frame:SetShown(ns.MapCoordsOn())
        ev:UnregisterEvent("ADDON_LOADED")
    end
end
ns.SyncMapCoords = Sync

ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function() pcall(Sync) end)
pcall(Sync)

end)
