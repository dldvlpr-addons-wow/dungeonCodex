local ADDON, ns = ...

-- The map area's size: BASE until the window is resized by its corner, then what the player made it (saved), between
-- MIN and MAX.
local BASE_W, BASE_H = 760, 506
local MIN_W, MIN_H = 580, 380
local MAX_W, MAX_H = 2400, 1600
local viewW, viewH = BASE_W, BASE_H
-- The window around the map area: its edge and padding (LEFT on both sides), the header row and the bar above the
-- map (TOP down to the map), the footer (BOTTOM), the boss column on the right (RIGHT_W) and, when the minimap is
-- docked, its box between the two (SIDE_W, the minimap a square of MINI).
local L = { edge = 5, left = 19, gap = 10, headY = 17, headH = 28, barH = 26, barGap = 8, right = 272, side = 300,
    mini = 276 }
L.body = L.headY + L.headH + L.gap
local TOP, BOTTOM = L.body + L.barH + L.barGap, L.gap + 26 + 10 + L.edge
local K = {
    SEE_THROUGH_ALPHA = 0.5,
    MIN_ZOOM_FACTOR = 0.5, MAX_ZOOM = 6,
    OTHER_ALPHA = 0.28, CONTINUING_ALPHA = 0.55,
    MARKER_W = 44, MARKER_H = 18,
    PLAYER_INTERVAL = 0.1,
    TERRAIN_OVERLAP = 0.6,
    BUILDING_MARGIN = 50,
    FIX_MAX_AGE = 2, FIX_MARGIN = 60,
    ROOM_SLACK = 3, ROOM_HOLD = 0.4, ROOM_KEEP = 1.5, ROOM_TRUST = 2,
    LEVEL_RED = { 1, 0.27, 0.23 }, AREA_GOLD = { 1, 0.8, 0.25 },
    LEVEL_LINE = 3, AREA_LINE = 3,
}

local frame, viewport, canvas, title, status, bar
-- The settings page's controls that the rest of the window reads.
local checks = {}
local floors, mapEdges = {}, {}
local player, pin
local groupFrames, markers = {}, {}
local map, mapId
local level = 0
local zoom, offsetX, offsetY = 1, 0, 0
local pinned
-- Where the player is: x and y on the plan while they are known, the Blizzard floor they were last known on, and the
-- area the game names.
local place = {}
local stack = false
local yaw, tilt = math.rad(32), 0.5
-- The lines drawn over the plan: the plates of 3D, the outline of the area the player is in and that of the level.
local drawn = { stackLines = {}, stackCount = 0, outlineLines = {}, outlineCount = 0, levelLines = {}, levelCount = 0 }
local plateLabels = {}
local bossPins = {}
local note
local terrainFrame, homeBuilding
local art, artFrames, artFloor = nil, {}, nil
local handFloor, handPlayerFloor
local settings, minimapButton
local Relayout, settingsLayout
local sideShown = false

BINDING_NAME_DUNGEONCODEX_TOGGLE = "Open or close Dungeon Codex"
local ApplySide, ApplyKeys
-- The position the locator gives: whether there is one, whether it is off the plan, the room and level it falls in and
-- the room about to replace them, and whether the first position still has to choose the level.
local fix = { live = false, outside = false, since = 0, follow = false }
local StartLocator, StopLocator
local Open
local here
local picker, pickList, catalog
local appliedZoom
local UpdateMinimapAlpha

local function WindowAlpha()
    return DungeonCodexDB.seeThrough and (DungeonCodexDB.seeAlpha or K.SEE_THROUGH_ALPHA) or 1
end

local function Live()
    return here ~= nil and here == mapId
end

-- Blizzard's art while its pictures are what the map shows: 3D always shows the drawn plan, stacked by level.
local function Picture()
    return not stack and art or nil
end

local CORNERS = { { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 } }

local function Project(x, y, lvl)
    if not stack then
        return x, y
    end

    local cx, cy = x - map.w / 2, y - map.h / 2
    local c, s = math.cos(yaw), math.sin(yaw)
    local spread = math.max(map.w, map.h) * 0.3
    return map.w / 2 + cx * c - cy * s,
        map.h / 2 + (cx * s + cy * c) * tilt - ((lvl or 1) - (#map.levels + 1) / 2) * spread
end

local function Bounds()
    if not stack then
        return 0, 0, map.w, map.h
    end

    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    for lvl = 1, #map.levels do
        for _, corner in ipairs(CORNERS) do
            local x, y = Project(corner[1] * map.w, corner[2] * map.h, lvl)
            minX, minY, maxX, maxY = math.min(minX, x), math.min(minY, y), math.max(maxX, x), math.max(maxY, y)
        end
    end
    return minX, minY, maxX - minX, maxY - minY
end

local function RotatedCoords(quarterTurns)
    local function corner(index)
        local source = CORNERS[(index - quarterTurns) % 4 + 1]
        return source[1], source[2]
    end

    local ulx, uly = corner(0)
    local urx, ury = corner(1)
    local lrx, lry = corner(2)
    local llx, lly = corner(3)
    return ulx, uly, llx, lly, urx, ury, lrx, lry
end

local function Contains(list, value)
    for _, item in ipairs(list) do
        if item == value then
            return true
        end
    end
    return false
end

local function Place(element, x, y)
    element:ClearAllPoints()
    element:SetPoint("CENTER", viewport, "TOPLEFT", offsetX + x * zoom, -(offsetY + y * zoom))
end

local function PlaceMarks()
    for _, marker in ipairs(markers) do
        if marker:IsShown() then
            Place(marker, marker.mapX, marker.mapY)
        end
    end
    if pin:IsShown() then
        Place(pin, pin.mapX, pin.mapY - K.MARKER_H / zoom)
    end
    if player:IsShown() then
        Place(player, player.mapX, player.mapY)
    end
    for _, label in ipairs(plateLabels) do
        if label:IsShown() then
            Place(label, label.mapX, label.mapY)
        end
    end
    for _, bossPin in ipairs(bossPins) do
        if bossPin:IsShown() then
            Place(bossPin, bossPin.mapX, bossPin.mapY)
        end
    end
end

local function ApplyView()
    if zoom ~= appliedZoom then
        appliedZoom = zoom
        for index = 1, drawn.outlineCount do
            drawn.outlineLines[index]:SetThickness(K.AREA_LINE / zoom)
        end
        for index = 1, drawn.levelCount do
            drawn.levelLines[index]:SetThickness(K.LEVEL_LINE / zoom)
        end
        for index = 1, drawn.stackCount do
            drawn.stackLines[index]:SetThickness(drawn.stackLines[index].weight / zoom)
        end
    end
    canvas:SetScale(zoom)
    canvas:ClearAllPoints()
    canvas:SetPoint("TOPLEFT", viewport, "TOPLEFT", offsetX / zoom, -offsetY / zoom)
    PlaceMarks()
end

local function FitZoom()
    local _, _, width, height = Bounds()
    return math.min(viewW / width, viewH / height)
end

local function FitRect(left, top, width, height)
    zoom = math.min(K.MAX_ZOOM, viewW / width, viewH / height)
    offsetX = (viewW - width * zoom) / 2 - left * zoom
    offsetY = (viewH - height * zoom) / 2 - top * zoom
    ApplyView()
end

-- On Blizzard's art the shown floor's picture fills the view, centred; a drawn plan fits its focus or its bounds.
local function Fit()
    local focus = map.focus
    local floor = art and artFloor and not stack and art.floors[artFloor]
    if floor then
        FitRect(floor.left, floor.top, floor.right - floor.left, floor.bottom - floor.top)
    elseif focus and not stack then
        FitRect(focus[1], focus[2], focus[3], focus[4])
    else
        FitRect(Bounds())
    end
end

local function CursorInView()
    local x, y = GetCursorPosition()
    local scale = viewport:GetEffectiveScale()
    return x / scale - viewport:GetLeft(), viewport:GetTop() - y / scale
end

local function ZoomAt(factor)
    local x, y = CursorInView()
    local target = math.max(FitZoom() * K.MIN_ZOOM_FACTOR, math.min(K.MAX_ZOOM, zoom * factor))
    local mapX, mapY = (x - offsetX) / zoom, (y - offsetY) / zoom
    zoom = target
    offsetX, offsetY = x - mapX * zoom, y - mapY * zoom
    ApplyView()
end

local function CenterOn(mapX, mapY)
    offsetX, offsetY = viewW / 2 - mapX * zoom, viewH / 2 - mapY * zoom
    ApplyView()
end

local function Marker(index)
    local marker = markers[index]
    if marker then
        return marker
    end

    marker = CreateFrame("Button", nil, viewport, "BackdropTemplate")
    marker:SetSize(K.MARKER_W, K.MARKER_H)
    marker:SetFrameLevel(viewport:GetFrameLevel() + 600)
    marker:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    marker.icon = marker:CreateTexture(nil, "ARTWORK")
    marker.icon:SetAllPoints()
    -- The icon again in gold, added over it; the HIGHLIGHT layer draws only under the mouse. Desaturated, since gold
    -- over the icon's own blue or green would come out dark.
    marker.glow = marker:CreateTexture(nil, "HIGHLIGHT")
    marker.glow:SetAllPoints()
    marker.glow:SetBlendMode("ADD")
    marker.swatch = marker:CreateTexture(nil, "ARTWORK")
    marker.swatch:SetSize(6, 10)
    marker.swatch:SetPoint("LEFT", 4, 0)
    marker.arrow = marker:CreateTexture(nil, "ARTWORK")
    marker.arrow:SetSize(12, 12)
    marker.arrow:SetPoint("LEFT", marker.swatch, "RIGHT", 2, 0)
    marker.text = marker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    marker.text:SetPoint("LEFT", marker.arrow, "RIGHT", 1, 0)
    marker:SetScript("OnEnter", function(self)
        marker:SetBackdropBorderColor(1, 1, 1, marker.icon:IsShown() and 0 or 1)
        if self.tip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    marker:SetScript("OnLeave", function()
        marker:SetBackdropBorderColor(0.5, 0.5, 0.55, marker.icon:IsShown() and 0 or 1)
        GameTooltip:Hide()
    end)
    markers[index] = marker
    return marker
end

-- A marker as the game's icon `atlas` alone or, without one, as a small box for a label.
local function DressMarker(marker, atlas)
    marker:SetSize(atlas and 28 or K.MARKER_W, atlas and 28 or K.MARKER_H)
    marker:SetBackdropColor(0.08, 0.08, 0.09, atlas and 0 or 0.92)
    marker:SetBackdropBorderColor(0.5, 0.5, 0.55, atlas and 0 or 1)
    marker.icon:SetShown(atlas ~= nil)
    marker.glow:SetShown(atlas ~= nil)
    if atlas then
        marker.icon:SetAtlas(atlas)
        marker.glow:SetAtlas(atlas)
        marker.glow:SetDesaturated(true)
        marker.glow:SetVertexColor(ns.C.gold[1], ns.C.gold[2], ns.C.gold[3])
    end
end

-- The game's entrance icon for a portal: blue for a dungeon, green where it is a raid's.
local function EntranceAtlas(index)
    local raids = ns.RaidPortals[mapId]
    return (map.raid or raids and raids[index]) and "Raid" or "Dungeon"
end

-- Whether a spot of the plan's level is on what the map shows: on a picture only when the spot is of the floor shown.
local function OnShownFloor(x, y, lvl)
    return not Picture() or ns.FloorForSpot(art, map, x, y, { lvl }) == artFloor
end

-- Where a boss's pin goes: on a picture where the picture's own map pins it (on its painted skull), else its spot.
local function BossSpot(boss)
    if Picture() then
        local _, x, y = ns.BossPlace(mapId, art, map, boss)
        return x, y
    end
    return boss.x, boss.y
end

-- Where a portal is on the map shown, nil when it is not on it: on the drawn plan by its level, on a picture on its
-- own floor only.
local function PortalSpot(index)
    local portal = map.portals[index]
    local lvl = portal[1]
    if Picture() then
        local floor, x, y = ns.PortalPlace(mapId, art, map, index)
        if floor == artFloor then
            return x, y
        end
    elseif stack or level == 0 or lvl == level then
        return Project(portal[2], portal[3], lvl > 0 and lvl or 1)
    end
end

local SelectLevel, PickLevel, UpdateFloorMenu

local function BossPin(index)
    local bossPin = bossPins[index]
    if bossPin then
        return bossPin
    end

    bossPin = CreateFrame("Button", nil, viewport)
    bossPin:SetSize(28, 28)
    bossPin:SetFrameLevel(viewport:GetFrameLevel() + 620)
    bossPin.ring = bossPin:CreateTexture(nil, "BACKGROUND")
    bossPin.ring:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
    bossPin.ring:SetSize(32, 32)
    bossPin.ring:SetPoint("CENTER")
    -- On Blizzard's floor art a thin white ring, the encounter journal's, frames the portrait instead.
    bossPin.thinRing = bossPin:CreateTexture(nil, "OVERLAY")
    bossPin.thinRing:SetTexture("Interface\\EncounterJournal\\UI-EncounterJournalTextures")
    bossPin.thinRing:SetTexCoord(0.8496, 0.9707, 0.4287, 0.4883)
    bossPin.thinRing:SetAllPoints()
    -- The portrait is cut round just inside the ring, so no square corner shows past it.
    bossPin.icon = bossPin:CreateTexture(nil, "ARTWORK")
    bossPin.icon:SetSize(24, 24)
    bossPin.icon:SetPoint("CENTER")
    ns.RoundMask(bossPin, bossPin.icon)
    -- A boss killed on this run: the game's red X in the pin's lower right corner.
    bossPin.killed = bossPin:CreateTexture(nil, "OVERLAY", nil, 2)
    bossPin.killed:SetTexture("Interface\\RaidFrame\\ReadyCheck-NotReady")
    bossPin.killed:SetSize(14, 14)
    bossPin.killed:SetPoint("CENTER", bossPin, "BOTTOMRIGHT", -3, 3)
    bossPin:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    bossPin:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    bossPin:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.tip, 1, 0.82, 0)
        GameTooltip:AddLine(self.rare and "Rare" or "Boss", 1, 1, 1)
        GameTooltip:AddLine("Click for the loot", 0.6, 0.6, 0.6)
        GameTooltip:AddLine(self.dead and "Right-click: not killed after all" or "Right-click: mark as killed", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    bossPin:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    bossPin:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            GameTooltip:Hide()
            ns.ToggleKilled(mapId, DungeonCodexEncounters[mapId].list[self.index])
        else
            ns.OpenLoot(self.index)
        end
    end)
    bossPins[index] = bossPin
    return bossPin
end

local function DrawMarks()
    local used = 0
    local function Next()
        used = used + 1
        return Marker(used)
    end

    -- The ways up and down: on the drawn plan those of the level shown, on a picture every one that stands on it and
    -- leads to another floor, named by that floor.
    local picture = Picture()
    if not stack and (picture or level > 0) then
        for _, link in ipairs(map.links) do
            local from, target = link[1], link[2]
            local label, where
            if picture then
                local floor = OnShownFloor(link[3], link[4], from) and ns.FloorForSpot(art, map, link[3], link[4], { target })
                if floor and floor ~= artFloor then
                    label, where = floor, ns.FloorName(art, map, floor)
                end
            elseif from == level then
                label, where = target, "level " .. target
            end
            if label then
                local marker = Next()
                local color = map.levels[target]
                local up = target > from
                DressMarker(marker)
                marker.mapX, marker.mapY = link[3], link[4]
                marker.swatch:SetColorTexture(color[1], color[2], color[3], 1)
                marker.swatch:Show()
                marker.arrow:SetTexture(up and "Interface\\Buttons\\Arrow-Up-Up" or "Interface\\Buttons\\Arrow-Down-Up")
                marker.arrow:Show()
                marker.text:SetText(label)
                marker.tip = (up and "Up" or "Down") .. " to " .. where .. ". Click to go there; a pin marks where you come out."
                marker:SetScript("OnClick", function()
                    pinned = { level = target, x = link[3], y = link[4], from = from }
                    PickLevel(target, true)
                end)
                marker:Show()
            end
        end
    end

    for index in ipairs(map.portals) do
        local x, y = PortalSpot(index)
        if x then
            local marker = Next()
            marker.mapX, marker.mapY = x, y
            marker.swatch:Hide()
            marker.arrow:Hide()
            DressMarker(marker, EntranceAtlas(index))
            marker.text:SetText("")
            marker.text:ClearAllPoints()
            marker.text:SetPoint("CENTER")
            marker.tip = "Instance portal: the way into or out of the instance."
            marker:SetScript("OnClick", nil)
            marker:Show()
        end
    end

    for index = 1, used do
        local marker = markers[index]
        if marker.arrow:IsShown() then
            marker.text:ClearAllPoints()
            marker.text:SetPoint("LEFT", marker.arrow, "RIGHT", 1, 0)
        end
    end
    for index = used + 1, #markers do
        markers[index]:Hide()
    end

    if pinned and pinned.level == level and not stack and OnShownFloor(pinned.x, pinned.y, level) then
        pin.mapX, pin.mapY = pinned.x, pinned.y
        pin.text:SetText("from " .. pinned.from)
        pin:Show()
    else
        pin:Hide()
    end

    local shown = 0
    local encounters = DungeonCodexEncounters[mapId]
    local selected, picture = ns.AutoSelect(), Picture()
    if encounters then
        for index, boss in ipairs(encounters.list) do
            local killed = ns.Killed(mapId, boss)
            if ns.BossOnShownFloor(boss) and not (killed and DungeonCodexDB.hideKilled) then
                shown = shown + 1
                local bossPin = BossPin(shown)
                local chosen = index == selected
                bossPin.dead = killed
                local levels = boss.levels
                local x, y = BossSpot(boss)
                bossPin.mapX, bossPin.mapY = Project(x, y, levels and levels[1] or 1)
                bossPin.index, bossPin.tip, bossPin.rare = index, boss.name, boss.rare
                -- On the drawn plan the pin sits on a gold disc (silver for a rare); on a picture in the thin
                -- white ring, with the disc as a faint gold glow around the boss whose loot is shown.
                if killed then
                    bossPin.ring:SetVertexColor(0.55, 0.55, 0.55, 1)
                elseif picture then
                    bossPin.ring:SetVertexColor(1, 0.82, 0, 0.35)
                elseif boss.rare then
                    bossPin.ring:SetVertexColor(0.78, 0.8, 0.9, 1)
                else
                    bossPin.ring:SetVertexColor(1, 0.78, 0.1, 1)
                end
                bossPin.ring:SetSize(picture and 36 or 32, picture and 36 or 32)
                bossPin.ring:SetShown(not picture or (chosen and not killed))
                bossPin.thinRing:SetShown(picture ~= nil or chosen)
                local ring = (killed and ns.C.killed) or (chosen and ns.C.gold) or { 1, 1, 1 }
                bossPin.thinRing:SetVertexColor(ring[1], ring[2], ring[3])
                ns.SetPortrait(bossPin.icon, boss)
                bossPin.icon:SetDesaturated(killed)
                bossPin.killed:SetShown(killed)
                bossPin.icon:SetAlpha(killed and 0.7 or 1)
                bossPin.thinRing:SetAlpha(killed and 0.7 or 1)
                bossPin:Show()
            end
        end
    end
    for index = shown + 1, #bossPins do
        bossPins[index]:Hide()
    end
    PlaceMarks()
end

local function ShowMarks()
    DrawMarks()
    ns.RefreshBosses()
end

local function PlayerFloor()
    if not (art and fix.live and not fix.outside) then
        return
    end
    local current = place.floor or artFloor
    return fix.room and ns.FloorForRoom(art, map, fix.room, level > 0 and level or fix.level or 0, fix.x, fix.y, current)
        or ns.FloorForPoint(art, fix.x, fix.y, current)
end

-- The one Blizzard floor shown: the player's (the floor of the room, or out of every room the floor of the place),
-- until a floor or a level is picked by hand; that choice holds until the player reaches another floor. A player off
-- every floor (the far end of the cove tunnel), or whose position is lost, keeps the floor they were last known on.
-- Without a position, the floor of the area the game names, else the floor of the level.
local function ShownFloor()
    local playerFloor = PlayerFloor()
    if playerFloor then
        if handFloor and handPlayerFloor and playerFloor ~= handPlayerFloor then
            handFloor = nil
        end
        handPlayerFloor = playerFloor
        place.floor = playerFloor
    end
    return handFloor or place.floor or (place.area and ns.FloorForArea(art, map, place.area))
        or ns.FloorForLevel(art, level)
end

-- A level chosen by the player, not by the locator: its floor is shown until the player reaches another floor.
PickLevel = function(value, keepPin)
    level = value
    if art then
        -- With a pin to come out at, the floor of the pin.
        local spot = keepPin and pinned and ns.FloorForSpot(art, map, pinned.x, pinned.y, { value })
        handFloor, handPlayerFloor = spot or ns.FloorForLevel(art, value), PlayerFloor() or place.floor
    end
    SelectLevel(value, keepPin)
    if art then
        Fit()
    end
end

-- A Blizzard floor chosen in the floor menu, shown until the player reaches another floor.
local function PickFloor(index)
    handFloor, handPlayerFloor = index, PlayerFloor() or place.floor
    stack = false
    SelectLevel(level)
    Fit()
end

local function ShowOutline()
    if not drawn.outlineFrame then
        drawn.outlineFrame = CreateFrame("Frame", nil, canvas)
        drawn.outlineFrame:SetAllPoints(canvas)
    end
    drawn.outlineFrame:SetFrameLevel(canvas:GetFrameLevel() + 520)

    drawn.outlineCount = 0
    local paths = not Picture() and place.area and map.areas and map.areas[place.area]
    if paths then
        for _, path in ipairs(paths) do
            for index = 1, #path / 2 - 1 do
                drawn.outlineCount = drawn.outlineCount + 1
                local line = drawn.outlineLines[drawn.outlineCount]
                if not line then
                    line = drawn.outlineFrame:CreateLine(nil, "OVERLAY")
                    line:SetColorTexture(K.AREA_GOLD[1], K.AREA_GOLD[2], K.AREA_GOLD[3], 1)
                    drawn.outlineLines[drawn.outlineCount] = line
                end
                local x1, y1 = Project(path[index * 2 - 1], path[index * 2], place.level)
                local x2, y2 = Project(path[index * 2 + 1], path[index * 2 + 2], place.level)
                line:SetStartPoint("TOPLEFT", canvas, x1, -y1)
                line:SetEndPoint("TOPLEFT", canvas, x2, -y2)
                line:SetThickness(K.AREA_LINE / zoom)
                line:Show()
            end
        end
    end
    for index = drawn.outlineCount + 1, #drawn.outlineLines do
        drawn.outlineLines[index]:Hide()
    end
end

local function HeightLevel(cuts, z)
    local found = 1
    for _, cut in ipairs(cuts) do
        if z >= cut then
            found = found + 1
        end
    end
    return found
end

-- The route recorded for this dungeon (Route.lua), in world yards, drawn on the plan: full on the level shown, faint
-- on the others.
local function ShowRoute()
    if not drawn.routeFrame then
        drawn.routeFrame = CreateFrame("Frame", nil, canvas)
        drawn.routeFrame:SetAllPoints(canvas)
        drawn.routeLines = {}
    end
    drawn.routeFrame:SetFrameLevel(canvas:GetFrameLevel() + 530)

    local count = 0
    local points = ns.RoutePoints(mapId)
    local t, cuts = map.w2p, map.cuts or {}
    if points and not map.stub then
        for index = 1, #points / 3 - 1 do
            local base = index * 3 - 3
            local x1, y1, z1 = points[base + 1], points[base + 2], points[base + 3]
            local x2, y2 = points[base + 4], points[base + 5]
            local lvl = HeightLevel(cuts, z1)
            local planX1, planY1 = t[1] * x1 + t[2] * y1 + t[3], t[4] * x1 + t[5] * y1 + t[6]
            -- On a picture, only the segments of the floor it shows.
            if OnShownFloor(planX1, planY1, lvl) then
                count = count + 1
                local line = drawn.routeLines[count]
                if not line then
                    line = drawn.routeFrame:CreateLine(nil, "OVERLAY")
                    line:SetColorTexture(0.25, 0.85, 1, 1)
                    drawn.routeLines[count] = line
                end
                local px1, py1 = Project(planX1, planY1, lvl)
                local px2, py2 = Project(t[1] * x2 + t[2] * y2 + t[3], t[4] * x2 + t[5] * y2 + t[6], lvl)
                line:SetStartPoint("TOPLEFT", canvas, px1, -py1)
                line:SetEndPoint("TOPLEFT", canvas, px2, -py2)
                line:SetThickness(K.AREA_LINE / zoom)
                line:SetAlpha((level == 0 or stack or lvl == level) and 1 or K.OTHER_ALPHA)
                line:Show()
            end
        end
    end
    for index = count + 1, #drawn.routeLines do
        drawn.routeLines[index]:Hide()
    end
end

ns.ShowRoute = function()
    if frame and frame:IsShown() and map then
        ShowRoute()
    end
end

local function ShowLevelOutline()
    if not drawn.levelFrame then
        drawn.levelFrame = CreateFrame("Frame", nil, canvas)
        drawn.levelFrame:SetAllPoints(canvas)
    end
    drawn.levelFrame:SetFrameLevel(canvas:GetFrameLevel() + 510)

    drawn.levelCount = 0
    local loops = not stack and level > 0 and not art and map.outlines and map.outlines[level]
    if loops then
        for _, loop in ipairs(loops) do
            local points = #loop / 2
            for index = 1, points do
                local following = index % points + 1
                drawn.levelCount = drawn.levelCount + 1
                local line = drawn.levelLines[drawn.levelCount]
                if not line then
                    line = drawn.levelFrame:CreateLine(nil, "OVERLAY")
                    line:SetColorTexture(K.LEVEL_RED[1], K.LEVEL_RED[2], K.LEVEL_RED[3], 1)
                    drawn.levelLines[drawn.levelCount] = line
                end
                line:SetStartPoint("TOPLEFT", canvas, loop[index * 2 - 1], -loop[index * 2])
                line:SetEndPoint("TOPLEFT", canvas, loop[following * 2 - 1], -loop[following * 2])
                line:SetThickness(K.LEVEL_LINE / zoom)
                line:Show()
            end
        end
    end
    for index = drawn.levelCount + 1, #drawn.levelLines do
        drawn.levelLines[index]:Hide()
    end
end

local function ShowTerrain()
    if terrainFrame then
        local terrain = map and map.terrain
        terrainFrame:SetShown(terrain ~= nil and #terrain > 0 and not Picture()
            and (map.ground == true or DungeonCodexDB.terrain ~= false))
    end
end

local function LayoutQuad(texture, left, top, width, height, cos, sin, lvl, turned)
    if not stack and not turned then
        for vertex = 1, 4 do
            texture:SetVertexOffset(vertex, 0, 0)
        end
        return
    end

    local halfW, halfH = width / 2, height / 2
    local centerX, centerY = left + halfW, top + halfH
    for vertex = 1, 4 do
        local dx = vertex <= 2 and -halfW or halfW
        local dy = vertex % 2 == 1 and -halfH or halfH
        local x, y = centerX + dx * cos - dy * sin, centerY + dx * sin + dy * cos
        if stack then
            x, y = Project(x, y, lvl)
        end
        texture:SetVertexOffset(vertex, x - (centerX + dx), (centerY + dy) - y)
    end
end

local function LayoutTiles()
    for index, group in ipairs(map.groups) do
        local holder = groupFrames[index]
        local lvl = group.levels[1]
        local cos, sin = 1, 0
        if group.r then
            local angle = math.rad(group.r)
            cos, sin = math.cos(angle), math.sin(angle)
        end
        for tileIndex, tile in ipairs(group.tiles) do
            LayoutQuad(holder.tiles[tileIndex], tile[2], tile[3], tile[4], tile[5], cos, sin, lvl, group.r ~= nil)
        end
    end
    if map.terrain then
        for index, tile in ipairs(map.terrain) do
            LayoutQuad(terrainFrame.tiles[index], tile[2], tile[3], tile[4], tile[4], 1, 0, 1, false)
        end
        terrainFrame:SetAlpha(stack and 0.65 or 1)
    end
end

local function StackLine(x1, y1, x2, y2, color, weight)
    drawn.stackCount = drawn.stackCount + 1
    local line = drawn.stackLines[drawn.stackCount]
    if not line then
        line = drawn.stackFrame:CreateLine(nil, "OVERLAY")
        drawn.stackLines[drawn.stackCount] = line
    end
    line.weight = weight
    line:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
    line:SetStartPoint("TOPLEFT", canvas, x1, -y1)
    line:SetEndPoint("TOPLEFT", canvas, x2, -y2)
    line:SetThickness(weight / zoom)
    line:Show()
end

local function ShowStackLines()
    if not drawn.stackFrame then
        drawn.stackFrame = CreateFrame("Frame", nil, canvas)
        drawn.stackFrame:SetAllPoints(canvas)
    end
    drawn.stackFrame:SetFrameLevel(canvas:GetFrameLevel() + 500)
    drawn.stackCount = 0
    local labels = 0
    if stack then
        for lvl = 1, #map.levels do
            local color = map.levels[lvl]
            local leftX, leftY = math.huge, 0
            local loops = map.outlines and map.outlines[lvl]
            for index = 1, 4 do
                local from, to = CORNERS[index], CORNERS[index % 4 + 1]
                local x1, y1 = Project(from[1] * map.w, from[2] * map.h, lvl)
                local x2, y2 = Project(to[1] * map.w, to[2] * map.h, lvl)
                if DungeonCodexDB.plates and not loops then
                    StackLine(x1, y1, x2, y2, { color[1], color[2], color[3], 0.55 }, 1.5)
                end
                if x1 < leftX then
                    leftX, leftY = x1, y1
                end
            end
            if DungeonCodexDB.plates and loops then
                local plate = { color[1], color[2], color[3], 0.9 }
                for _, loop in ipairs(loops) do
                    local points = #loop / 2
                    for index = 1, points do
                        local following = index % points + 1
                        local x1, y1 = Project(loop[index * 2 - 1], loop[index * 2], lvl)
                        local x2, y2 = Project(loop[following * 2 - 1], loop[following * 2], lvl)
                        StackLine(x1, y1, x2, y2, plate, 1.5)
                    end
                end
            end

            labels = labels + 1
            local label = plateLabels[labels]
            if not label then
                label = CreateFrame("Frame", nil, viewport)
                label:SetSize(22, 18)
                label:SetFrameLevel(viewport:GetFrameLevel() + 590)
                label.back = label:CreateTexture(nil, "BACKGROUND")
                label.back:SetAllPoints()
                label.text = label:CreateFontString(nil, "OVERLAY", "GameFontBlackSmall")
                label.text:SetPoint("CENTER")
                plateLabels[labels] = label
            end
            label.back:SetColorTexture(color[1], color[2], color[3], 1)
            label.text:SetText(lvl)
            label.text:SetTextColor(lvl * 2 > #map.levels and 0 or 1, lvl * 2 > #map.levels and 0 or 1, lvl * 2 > #map.levels and 0 or 1)
            label.mapX, label.mapY = leftX, leftY
            label:Show()
        end
        for _, link in ipairs(map.links) do
            if link[2] > link[1] then
                local x1, y1 = Project(link[3], link[4], link[1])
                local x2, y2 = Project(link[3], link[4], link[2])
                StackLine(x1, y1, x2, y2, { 0, 0, 0, 0.7 }, 4)
                StackLine(x1, y1, x2, y2, { 1, 0.82, 0.25, 1 }, 2)
            end
        end
    end
    for index = drawn.stackCount + 1, #drawn.stackLines do
        drawn.stackLines[index]:Hide()
    end
    for index = labels + 1, #plateLabels do
        plateLabels[index]:Hide()
    end
end

local function ShowGroups()
    LayoutTiles()
    ShowStackLines()
    ShowLevelOutline()
    ShowOutline()
    ShowRoute()
    ShowTerrain()
    local shownBefore = artFloor
    artFloor = art and ShownFloor()
    if artFloor ~= shownBefore then
        ShowMarks()
        -- In 3D the player's floor only names the picture to return to; the view stays as the player turned it.
        if not stack then
            Fit()
        end
        UpdateFloorMenu()
    end
    for floorIndex, artFrame in ipairs(artFrames) do
        artFrame:SetFrameLevel(canvas:GetFrameLevel() + 1)
        artFrame:SetShown(not stack and floorIndex == artFloor)
    end
    local others = checks.others:GetChecked()
    for index, group in ipairs(map.groups) do
        local holder = groupFrames[index]
        local on = stack or level == 0 or Contains(group.levels, level)
        local exact = fix.live and index == fix.room
        local here = (place.area ~= nil and group.area == place.area) or exact
        local continuing = on and not stack and level > 0 and group.levels[1] ~= level and not here
        if (on or others or here) and not Picture() then
            holder:SetAlpha((here and 1) or (on and (continuing and K.CONTINUING_ALPHA or 1)) or K.OTHER_ALPHA)
            if stack then
                holder:SetFrameLevel(canvas:GetFrameLevel() + group.levels[1] * 40 + index % 40)
            else
                holder:SetFrameLevel(canvas:GetFrameLevel() + holder.order + ((on or here) and 250 or 0))
            end
            for _, texture in ipairs(holder.tiles) do
                texture:SetDesaturated(not here and (not on or continuing))
                if exact then
                    texture:SetVertexColor(0.5, 1, 0.55)
                elseif place.area ~= nil and group.area == place.area then
                    texture:SetVertexColor(1, 0.72, 0.3)
                elseif stack then
                    local shade = 0.55 + 0.45 * group.levels[1] / #map.levels
                    texture:SetVertexColor(shade, shade, shade)
                else
                    texture:SetVertexColor(1, 1, 1)
                end
            end
            holder:Show()
        else
            holder:Hide()
        end
    end
end

-- The floor menu above the map names the floor shown: on Blizzard's art the floor by its name (in 3D the floor to
-- return to), on a drawn plan the level ("All" or "Level N"). Beside it 3D, and "Floor N of M" out of 3D.
UpdateFloorMenu = function()
    local count = art and #art.floors or #map.levels
    floors.menu:SetShown(count > 0)
    floors.stack:SetShown(#map.levels > 1)
    floors.stack:SetPressed(stack)
    local index
    if art then
        index = artFloor or 1
        floors.menu:SetText(ns.FloorName(art, map, index))
    else
        index = (not stack and level > 0 and level) or (count == 1 and 1) or nil
        floors.menu:SetText(index and ("Level " .. index) or "All")
    end
    floors.text:ClearAllPoints()
    floors.text:SetPoint("RIGHT", floors.stack:IsShown() and floors.stack or floors.menu, "LEFT", -8, 0)
    floors.text:SetText((index and count > 0 and not stack) and string.format("Floor %d of %d", index, count) or "")
end

SelectLevel = function(value, keepPin)
    level = value
    if not keepPin then
        pinned = nil
    end
    ShowGroups()
    ShowMarks()
    UpdateFloorMenu()
end

local function OpenFloorMenu()
    if floors.list:IsShown() then
        floors.list:Hide()
        return
    end
    pickList:Hide()
    local entries = {}
    if art then
        for index in ipairs(art.floors) do
            entries[index] = { text = ns.FloorName(art, map, index), value = index, current = index == artFloor }
        end
    else
        if #map.levels > 1 then
            entries[1] = { text = "All", value = 0, current = stack or level == 0 }
        end
        for lvl = 1, #map.levels do
            entries[#entries + 1] = { text = "Level " .. lvl, value = lvl, current = not stack and level == lvl }
        end
    end
    floors.list:ClearAllPoints()
    floors.list:SetPoint("TOPRIGHT", floors.menu, "BOTTOMRIGHT", 0, -4)
    floors.list:Open(entries, function(value)
        if art then
            PickFloor(value)
            return
        end
        local was = stack
        stack = false
        PickLevel(value)
        if was then
            Fit()
        end
    end)
end

local function BuildMap(id)
    for _, holder in ipairs(groupFrames) do
        holder:Hide()
    end

    mapId, map = id, DungeonCodexData[id]
    canvas:SetSize(map.w, map.h)
    art = DungeonCodexDB.blizzardMaps ~= false and ns.FloorArt(id, map) or nil
    for _, artFrame in pairs(artFrames) do
        artFrame:Hide()
        for _, texture in ipairs(artFrame.tiles) do
            texture:Hide()
        end
    end
    handFloor, handPlayerFloor, artFloor, place.floor = nil, nil, nil, nil
    for floorIndex, floor in ipairs(art and art.floors or {}) do
        local artFrame = artFrames[floorIndex]
        if not artFrame then
            artFrame = CreateFrame("Frame", nil, canvas)
            artFrame:SetAllPoints(canvas)
            artFrame.tiles = {}
            artFrames[floorIndex] = artFrame
        end
        for index, tile in ipairs(floor.tiles) do
            local texture = artFrame.tiles[index]
            if not texture then
                texture = artFrame:CreateTexture(nil, "BACKGROUND")
                artFrame.tiles[index] = texture
            end
            texture:SetTexture(tile[1])
            texture:SetTexCoord(unpack(tile[6]))
            texture:ClearAllPoints()
            texture:SetPoint("TOPLEFT", canvas, "TOPLEFT", tile[2], -tile[3])
            texture:SetSize(tile[4] + K.TERRAIN_OVERLAP, tile[5] + K.TERRAIN_OVERLAP)
            texture:Show()
        end
    end
    if not terrainFrame then
        terrainFrame = CreateFrame("Frame", nil, canvas)
        terrainFrame:SetAllPoints(canvas)
        terrainFrame.tiles = {}
    end
    terrainFrame:SetFrameLevel(canvas:GetFrameLevel())
    local terrain = map.terrain or {}
    for index, tile in ipairs(terrain) do
        local texture = terrainFrame.tiles[index]
        if not texture then
            texture = terrainFrame:CreateTexture(nil, "BACKGROUND")
            terrainFrame.tiles[index] = texture
        end
        texture:SetTexture(tile[1])
        texture:ClearAllPoints()
        texture:SetPoint("TOPLEFT", canvas, "TOPLEFT", tile[2], -tile[3])
        texture:SetSize(tile[4] + K.TERRAIN_OVERLAP, tile[4] + K.TERRAIN_OVERLAP)
        texture:Show()
    end
    for index = #terrain + 1, #terrainFrame.tiles do
        terrainFrame.tiles[index]:Hide()
    end
    checks.terrain.forced = #terrain > 0 and map.ground == true
    checks.terrain:SetChecked(checks.terrain.forced or DungeonCodexDB.terrain ~= false)
    checks.terrain:SetEnabled(not checks.terrain.forced)
    if checks.terrain.forced then
        checks.terrain.label:SetTextColor(0.5, 0.5, 0.5)
    else
        checks.terrain.label:SetTextColor(1, 1, 1)
    end
    ShowTerrain()
    fix.live, fix.outside, fix.room, fix.level, fix.candidate, fix.candidateLevel = false, false, nil, nil, nil, nil

    local ulx, uly, llx, lly, urx, ury, lrx, lry = RotatedCoords(map.q)
    local order, building = 0, nil
    for index, group in ipairs(map.groups) do
        local holder = groupFrames[index]
        if not holder then
            holder = CreateFrame("Frame", nil, canvas)
            holder:SetAllPoints(canvas)
            holder.tiles = {}
            groupFrames[index] = holder
        end
        if group.b then
            if group.b ~= building then
                building, order = group.b, 0
            end
            order = order % 200 + 1
            holder.order = order
        else
            holder.order = index
        end

        for tileIndex, tile in ipairs(group.tiles) do
            local texture = holder.tiles[tileIndex]
            if not texture then
                texture = holder:CreateTexture(nil, "ARTWORK")
                holder.tiles[tileIndex] = texture
            end
            texture:SetTexture(tile[1])
            texture:SetTexCoord(ulx, uly, llx, lly, urx, ury, lrx, lry)
            texture:ClearAllPoints()
            texture:SetPoint("TOPLEFT", canvas, "TOPLEFT", tile[2], -tile[3])
            texture:SetSize(tile[4], tile[5])
            texture:Show()
        end
        for tileIndex = #group.tiles + 1, #holder.tiles do
            holder.tiles[tileIndex]:Hide()
        end
    end

    ns.mapId = id
    note:SetShown(map.stub == true)
    pinned = nil
    place.x, place.y = nil, nil
    place.area, place.text, place.level = nil, nil, nil
    homeBuilding = nil
    stack = false
    Fit()
    SelectLevel(0)
end

local function AreaKey(value)
    return value and strlower(strtrim(value)) or ""
end

local function UpdateArea(force)
    if not Live() then
        if place.text ~= false then
            place.text, place.area, place.level, place.shown = false, nil, nil, ""
            ShowGroups()
        end
        return
    end

    local minimapText, subText = GetMinimapZoneText() or "", GetSubZoneText() or ""
    local signature = minimapText .. "|" .. subText
    if signature == place.text and not force then
        return
    end

    place.text = signature
    local best, bestCount, bestArea, shown = nil, 0, nil, ""
    for _, candidate in ipairs({ minimapText, subText }) do
        local key = AreaKey(candidate)
        if key ~= "" and shown == "" then
            shown = candidate
        end
        if key ~= "" and not best then
            local counts = {}
            for _, group in ipairs(map.groups) do
                if group.area and AreaKey(group.area) == key then
                    local first = group.levels[1]
                    counts[first] = (counts[first] or 0) + 1
                    if counts[first] > bestCount then
                        best, bestCount, bestArea = first, counts[first], group.area
                    end
                end
            end
            if best then
                shown = candidate
            end
        end
    end

    local home, homeCount = nil, 0
    if bestArea and map.buildings then
        local counts = {}
        for _, group in ipairs(map.groups) do
            if group.b and group.area == bestArea then
                counts[group.b] = (counts[group.b] or 0) + 1
                if counts[group.b] > homeCount then
                    home, homeCount = group.b, counts[group.b]
                end
            end
        end
    end

    place.shown = shown
    -- Without a position, walking into another area ends a floor picked by hand, as reaching another floor does.
    if bestArea ~= place.area and not fix.live then
        handFloor = nil
    end
    place.area = bestArea
    place.level = best
    if stack then
        ShowGroups()
    elseif best and #map.levels > 1 and not fix.live then
        SelectLevel(best)
    else
        ShowGroups()
    end
    if home and home ~= homeBuilding and not stack and not art then
        homeBuilding = home
        local box = map.buildings[home]
        FitRect(box[1] - K.BUILDING_MARGIN, box[2] - K.BUILDING_MARGIN, box[3] + 2 * K.BUILDING_MARGIN, box[4] + 2 * K.BUILDING_MARGIN)
    end
end

local function RoomAt(x, y, z)
    local best, bestRank, bestSize
    local kept, keptRank, keptSize
    local slack = K.ROOM_SLACK * 2
    for index, group in ipairs(map.groups) do
        local range, box = group.z, group.box
        if range and box and z >= range[1] - K.ROOM_SLACK and z <= range[2] + K.ROOM_SLACK then
            local halfW, halfH = box[3] / 2, box[4] / 2
            local dx, dy = x - (box[1] + halfW), y - (box[2] + halfH)
            if group.r then
                local angle = math.rad(group.r)
                local cos, sin = math.cos(angle), math.sin(angle)
                dx, dy = dx * cos + dy * sin, dy * cos - dx * sin
            end
            dx, dy = math.abs(dx), math.abs(dy)
            if dx <= halfW + slack and dy <= halfH + slack then
                local inside = dx <= halfW and dy <= halfH and z >= range[1] and z <= range[2]
                local rank = (inside and 0 or 2) + ((place.area == nil or group.area == place.area) and 0 or 1)
                local size = (box[3] + 1) * (box[4] + 1) * (range[2] - range[1] + 1)
                if not best or rank < bestRank or (rank == bestRank and size < bestSize) then
                    best, bestRank, bestSize = index, rank, size
                end
                if index == fix.room then
                    kept, keptRank, keptSize = index, rank, size
                end
            end
        end
    end
    if not best then
        return
    end
    if kept and keptRank == bestRank and keptSize <= bestSize * K.ROOM_KEEP then
        best = kept
    end

    local group = map.groups[best]
    local levels = group.levels
    local found = levels[1]
    if #levels > 1 then
        local building = group.b and map.buildings and map.buildings[group.b]
        local cuts = building and building.cuts or map.cuts
        if cuts and #cuts > 0 then
            local want = HeightLevel(cuts, z)
            local gap
            for _, candidate in ipairs(levels) do
                local distance = math.abs(candidate - want)
                if not gap or distance < gap then
                    found, gap = candidate, distance
                end
            end
        end
    end
    return best, found
end

local function ReadFix()
    if not DungeonCodexLocator.IsRunning() then
        return
    end

    local x, y, z, heading, age, _, mismatch = DungeonCodexLocator.Get()
    if not x or age > K.FIX_MAX_AGE then
        return
    end
    local t = map.w2p
    return x, y, z, heading, t[1] * x + t[2] * y + t[3], t[4] * x + t[5] * y + t[6], mismatch
end

-- The player's arrow; on a picture only on the player's own floor.
local function ShowArrow()
    local floor = Picture() and (PlayerFloor() or place.floor)
    player:SetShown(not floor or floor == artFloor)
    Place(player, player.mapX, player.mapY)
end

local function ShowFix(heading, px, py)
    player.mapX, player.mapY = Project(px, py, fix.level or (level > 0 and level) or 1)
    place.x, place.y = player.mapX, player.mapY
    local facing = GetPlayerFacing() or heading
    if facing then
        if stack then
            local c, s = math.cos(yaw), math.sin(yaw)
            local dx, dy = -math.sin(facing), -math.cos(facing)
            facing = math.atan2(-(dx * c - dy * s), -(dx * s + dy * c) * tilt)
        end
        player.arrow:SetRotation(facing)
    end
    player.arrow:SetVertexColor(1, 1, 1)
    ShowArrow()
end

local function ForgetRoom()
    fix.room, fix.level, fix.candidate, fix.candidateLevel = nil, nil, nil, nil
end

local function UpdateRoom(px, py, z, mismatch)
    if mismatch > K.ROOM_TRUST then
        return
    end

    local index, found = RoomAt(px, py, z)
    local now = GetTime()
    if index ~= fix.candidate or found ~= fix.candidateLevel then
        fix.candidate, fix.candidateLevel, fix.since = index, found, now
    end
    if (fix.candidate == fix.room and (fix.candidateLevel == nil or fix.candidateLevel == fix.level))
        or now - fix.since < K.ROOM_HOLD then
        return
    end

    fix.room = fix.candidate
    local moved = fix.candidateLevel ~= nil and fix.candidateLevel ~= fix.level
    if moved then
        fix.level = fix.candidateLevel
    end
    if fix.level and (moved or fix.follow) and not stack and #map.levels > 1 and level ~= fix.level
        and (level ~= 0 or fix.follow) then
        fix.follow = false
        SelectLevel(fix.level)
    else
        if fix.level then
            fix.follow = false
        end
        ShowGroups()
        if stack then
            ShowMarks()
        end
    end
end

local function TrackFix()
    local x, y, z, heading, px, py, mismatch = ReadFix()
    if not x then
        return false
    end
    fix.x, fix.y = px, py

    local outside = px < -K.FIX_MARGIN or py < -K.FIX_MARGIN or px > map.w + K.FIX_MARGIN or py > map.h + K.FIX_MARGIN
    if not fix.live or outside ~= fix.outside then
        fix.live, fix.outside = true, outside
        if outside then
            ForgetRoom()
        end
        ShowGroups()
    end
    if outside then
        player:Hide()
        place.x = nil
    else
        ShowFix(heading, px, py)
    end
    return true, x, y, z, px, py, mismatch
end

-- The footer's line: where in the dungeon the player is, by the area the dungeon or the game names.
local function ShowHere(extra)
    local where = place.area or ((place.shown and place.shown ~= "") and place.shown) or "?"
    status:SetText("You are in: |cffffb84d" .. where .. "|r" .. (extra or ""))
end

local function UpdatePlayer()
    if not Live() then
        player:Hide()
        place.x = nil
        status:SetText("You are not in this dungeon.")
        return
    end

    local x, y = UnitPosition("player")
    if not x then
        local live, _, _, fz, px, py, mismatch = TrackFix()
        if live then
            if fix.outside then
                ShowHere("   |cffff9070outside the plan|r")
                return
            end
            UpdateRoom(px, py, fz, mismatch)
            if art and ShownFloor() ~= artFloor then
                ShowGroups()
            end
            ShowHere()
            return
        end
        if fix.live then
            fix.live, fix.outside = false, false
            ForgetRoom()
            ShowGroups()
        end

        player:Hide()
        place.x = nil
        ShowHere(DungeonCodexLocator.IsRunning() and "   |cff80c0fffinding your position...|r" or nil)
        return
    end

    if fix.live then
        fix.live, fix.outside = false, false
        ForgetRoom()
        ShowGroups()
    end
    player.arrow:SetVertexColor(1, 1, 1)
    local t = map.w2p
    player.mapX = t[1] * x + t[2] * y + t[3]
    player.mapY = t[4] * x + t[5] * y + t[6]
    place.x, place.y = player.mapX, player.mapY
    local facing = GetPlayerFacing()
    if facing then
        player.arrow:SetRotation(facing)
    end
    ShowArrow()
    ShowHere()
end

local function Catalog()
    if catalog then
        return catalog
    end

    catalog = {}
    for id, entry in pairs(DungeonCodexData) do
        if (not entry.stub or entry.listed) and entry.name:sub(1, 1) ~= "<" then
            local encounters = DungeonCodexEncounters[id]
            local bosses = 0
            for _, boss in ipairs(encounters and encounters.list or {}) do
                if not boss.rare then
                    bosses = bosses + 1
                end
            end
            catalog[#catalog + 1] = { id = id, name = entry.name, raid = entry.raid == true, bosses = bosses }
        end
    end
    table.sort(catalog, function(a, b)
        if a.raid ~= b.raid then
            return b.raid
        end
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.id < b.id
    end)
    return catalog
end

local function BossCount(entry)
    return entry.bosses > 0 and (entry.bosses .. (entry.bosses == 1 and " boss" or " bosses")) or nil
end

local function PickEntries()
    local entries = {}
    local function Add(entry)
        entries[#entries + 1] = { text = entry.name, tag = BossCount(entry), value = entry.id, current = entry.id == mapId }
    end
    if here then
        local current = { id = here, name = DungeonCodexData[here].name, bosses = 0 }
        for _, entry in ipairs(Catalog()) do
            if entry.id == here then
                current = entry
            end
        end
        entries[1] = { header = "You are here" }
        Add(current)
    end
    local raid
    for _, entry in ipairs(Catalog()) do
        if entry.raid ~= raid then
            raid = entry.raid
            entries[#entries + 1] = { header = raid and "Raids" or "Dungeons" }
        end
        Add(entry)
    end
    return entries
end

-- The dungeon menu at the left of the bar above the map, and the list it drops, which scrolls to the dungeon shown.
local function BuildPicker()
    picker = ns.MenuButton(bar)
    picker:SetHeight(L.barH)
    picker:SetPoint("LEFT")
    pickList = ns.Menu(frame, 290, 22)
    picker:SetScript("OnClick", function()
        if pickList:IsShown() then
            pickList:Hide()
            return
        end
        floors.list:Hide()
        local entries, first = PickEntries(), 0
        for index, entry in ipairs(entries) do
            if entry.value == mapId then
                first = index - 8
            end
        end
        pickList:ClearAllPoints()
        pickList:SetPoint("TOPLEFT", picker, "BOTTOMLEFT", 0, -4)
        pickList:Open(entries, function(id)
            Open(id, true)
        end, math.max(0, first))
    end)
    pickList:HookScript("OnShow", function()
        picker:SetOpen(true)
    end)
    pickList:HookScript("OnHide", function()
        picker:SetOpen(false)
    end)
end

-- A page of the window (settings, info) that scrolls with the mouse wheel when what it holds is taller than the page.
-- page.content holds it; page:Fit(width, height) gives the content its size and sets how far the page scrolls.
local function ScrollPage(parent)
    local page = ns.Box(parent)
    page:SetFrameLevel(parent:GetFrameLevel() + 100)
    local scroll = CreateFrame("ScrollFrame", nil, page)
    scroll:SetPoint("TOPLEFT", 1, -1)
    scroll:SetPoint("BOTTOMRIGHT", -1, 1)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(1, 1)
    scroll:SetScrollChild(content)
    local thumb = page:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(ns.C.menuEdge[1], ns.C.menuEdge[2], ns.C.menuEdge[3], 1)
    thumb:SetWidth(3)
    thumb:Hide()
    local range = 0

    local function ShowThumb()
        local height = page:GetHeight()
        if range <= 0 or not height or height <= 0 then
            thumb:Hide()
            return
        end
        local size = math.max(24, height * height / (height + range))
        thumb:ClearAllPoints()
        thumb:SetPoint("TOPRIGHT", page, "TOPRIGHT", -3, -(height - size) * scroll:GetVerticalScroll() / range)
        thumb:SetHeight(size)
        thumb:Show()
    end

    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40)))
        ShowThumb()
    end)

    function page:Fit(width, height)
        content:SetSize(width, height)
        range = math.max(0, math.floor(height - self:GetHeight() + 0.5))
        scroll:SetVerticalScroll(math.min(scroll:GetVerticalScroll(), range))
        ShowThumb()
    end

    page.content = content
    return page
end

ns.ScrollPage = ScrollPage

local function KeyText(key)
    return GetBindingText(key)
end

local function WorldMapKeyText()
    local key = GetBindingKey("TOGGLEWORLDMAP")
    return key and KeyText(key) or "M"
end

local function RefreshSettings()
    if not settings then
        return
    end
    local key = WorldMapKeyText()
    checks.key.label:SetText(string.format("%s opens this window in a dungeon", key))
    checks.key.note:SetText(string.format("In a dungeon or raid, instead of the world map. Unticked, %s stays the world "
        .. "map there too.", key))
    if not checks.ownKey.listening then
        local own = GetBindingKey("DUNGEONCODEX_TOGGLE")
        checks.ownKey:SetText(own and KeyText(own) or "Not set")
    end
    if checks.terrain.forced then
        checks.terrain.note:SetText("This dungeon is played on the terrain, so its ground map always stays.")
    else
        checks.terrain.note:SetText("The ground map of the zone around the buildings, in dungeons built on terrain "
            .. "(Stratholme, Scholomance, ...). Untick it to see only the buildings of the dungeon.")
    end
    settingsLayout()
end

-- The window's width beyond the map area: its edges and padding, the boss column and, when it is docked, the
-- minimap's box.
local function ExtraWidth()
    return 2 * L.left + L.gap + L.right + (sideShown and L.side + L.gap or 0)
end

-- Sizes the window for the map area the player chose, as far as the screen holds the whole window, and keeps it on the
-- screen with its corner. The corner resizes it between MIN and MAX and within the screen. A screen that does not hold
-- even the smallest window shrinks it by its scale.
local function SizeWindow()
    local extraW, extraH = ExtraWidth(), TOP + BOTTOM
    local screenW, screenH = UIParent:GetWidth(), UIParent:GetHeight()
    local scale = math.min(1, screenW / (MIN_W + extraW), screenH / (MIN_H + extraH))
    screenW, screenH = screenW / scale, screenH / scale
    frame:SetScale(scale)
    local function Fitting(chosen, low, high, extra, screen)
        return math.max(low, math.min(high, chosen, math.floor(screen - extra))) + extra
    end
    local width = Fitting(DungeonCodexDB.viewW or BASE_W, MIN_W, MAX_W, extraW, screenW)
    local height = Fitting(DungeonCodexDB.viewH or BASE_H, MIN_H, MAX_H, extraH, screenH)
    frame:SetResizeBounds(MIN_W + extraW, MIN_H + extraH, Fitting(MAX_W, MIN_W, MAX_W, extraW, screenW),
        Fitting(MAX_H, MIN_H, MAX_H, extraH, screenH))
    local left, top = frame:GetLeft(), frame:GetTop()
    frame:SetSize(width, height)
    if left and top then
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", math.max(0, math.min(left, screenW - width)),
            math.min(screenH, math.max(top, height)))
    end
end

-- The window sized anew; a map area that changes with it shows its plan fitted again.
local function FitScreen()
    local width, height = viewW, viewH
    SizeWindow()
    Relayout(true)
    if map and (viewW ~= width or viewH ~= height) then
        Fit()
    end
end

local function BuildSettings()
    settings = ScrollPage(frame)
    settings:SetPoint("TOPLEFT", L.left, -L.body)
    settings:Hide()
    local content = settings.content

    local intro = ns.Text(content, 12, ns.C.note)
    intro:SetPoint("TOPLEFT", 28, -22)
    intro:SetText("A change applies at once and is remembered.")

    -- A column keeps its rows in order; settingsLayout places them, each under the one before it, `gap` pixels lower
    -- and `indent` pixels from the column's left edge. A row with `cut` is as wide as the column less `cut` (a note, a
    -- rule), so it follows the column's width.
    local function Column()
        local column = { rows = {} }
        function column:Place(region, indent, gap, cut)
            self.rows[#self.rows + 1] = { region = region, indent = indent, gap = gap, cut = cut }
        end
        return column
    end

    local function Section(column, text, gap)
        local header = ns.Heading(content, 16, text)
        column:Place(header, 0, gap)
        column:Place(header.rule, 0, 6, 0)
    end

    local function NoteText(text)
        local note = ns.Text(content, 12, ns.C.note)
        note:SetSpacing(2)
        note:SetText(text or "")
        return note
    end

    -- A checkbox with its label beside it and its note under the label.
    local INDENT = 30
    local function Option(column, text, gap)
        local check = ns.Check(content)
        column:Place(check, 0, gap)
        check.label = ns.Text(check, 13)
        check.label:SetPoint("LEFT", check, "RIGHT", 10, 1)
        check.label:SetText(text)
        check.note = NoteText()
        column:Place(check.note, INDENT, 1, INDENT)
        return check
    end

    local function Note(column, text, gap)
        local note = NoteText(text)
        column:Place(note, INDENT, gap, INDENT)
        return note
    end

    -- A slider 150 wide, starting SLIDER_X from the left of the label of its row, with its value beside it.
    local SLIDER_X = 110
    local function Slider(label, low, high)
        local slider = CreateFrame("Slider", nil, content)
        slider:SetOrientation("HORIZONTAL")
        slider:SetSize(150, 14)
        slider:SetPoint("LEFT", label, "LEFT", SLIDER_X, 0)
        slider:SetMinMaxValues(low, high)
        slider:SetValueStep(5)
        slider:SetObeyStepOnDrag(true)
        slider:EnableMouse(true)
        local track = slider:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT")
        track:SetPoint("RIGHT")
        track:SetHeight(4)
        track:SetColorTexture(ns.C.track[1], ns.C.track[2], ns.C.track[3], 1)
        slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
        slider.percent = ns.Text(slider, 12, ns.C.note)
        slider.percent:SetPoint("LEFT", slider, "RIGHT", 6, 0)
        return slider
    end

    local left, right = Column(), Column()

    Section(left, "Opening the window", 0)
    checks.key = Option(left, "", 10)
    checks.key:SetChecked(DungeonCodexDB.mapKey ~= false)
    checks.key:SetScript("OnClick", function(self)
        DungeonCodexDB.mapKey = self:GetChecked() and true or false
        ApplyKeys()
    end)

    -- The player's own key is a normal key binding of the action Bindings.xml declares, so the game saves it with
    -- the other bindings and lists it in its Key Bindings too (under AddOns).
    local ownLabel = ns.Text(content, 13)
    ownLabel:SetText("Your own key:")
    left:Place(ownLabel, INDENT, 16)
    checks.ownKey = ns.Button(content)
    checks.ownKey:SetSize(160, 22)
    checks.ownKey:SetPoint("LEFT", ownLabel, "RIGHT", 10, 0)
    checks.ownKey:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    Note(left, "Opens and closes the window anywhere: click the button, then press a key (with Ctrl, Shift or Alt "
        .. "if you like). A right click clears it. Also in the game's Key Bindings, under AddOns.", 10)

    local buttonCheck = Option(left, "Hide minimap button", 12)
    buttonCheck:SetChecked(DungeonCodexDB.hideButton == true)
    buttonCheck.note:SetText("The map button at the edge of the minimap. Hidden, the window still opens with your own "
        .. "key, with M in a dungeon or with /codex.")
    buttonCheck:SetScript("OnClick", function(self)
        DungeonCodexDB.hideButton = self:GetChecked() and true or false
        if minimapButton then
            -- While the minimap sits in this window its buttons stay hidden; putting it back applies the choice.
            minimapButton:SetShown(not DungeonCodexDB.hideButton and Minimap:GetParent() ~= frame)
        end
    end)

    local function StopListening()
        checks.ownKey.listening = false
        checks.ownKey:EnableKeyboard(false)
        RefreshSettings()
    end

    local function SetOwnKey(chord)
        if InCombatLockdown() then
            print("DungeonCodex: key bindings cannot be changed during combat.")
            return
        end
        for _, key in ipairs({ GetBindingKey("DUNGEONCODEX_TOGGLE") }) do
            SetBinding(key)
        end
        local replaced
        if chord then
            local old = GetBindingAction(chord)
            if old and old ~= "" and old ~= "DUNGEONCODEX_TOGGLE" then
                replaced = GetBindingName(old)
            end
            SetBinding(chord, "DUNGEONCODEX_TOGGLE")
        end
        SaveBindings(GetCurrentBindingSet())
        if replaced then
            print(string.format("DungeonCodex: %s was bound to \"%s\"; it now opens this window.", KeyText(chord), replaced))
        end
    end

    checks.ownKey:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            StopListening()
            SetOwnKey(nil)
        elseif self.listening then
            StopListening()
        else
            self.listening = true
            self:SetText("Press a key...")
            self:EnableKeyboard(true)
        end
    end)
    checks.ownKey:SetScript("OnKeyDown", function(self, key)
        if not self.listening then
            self:EnableKeyboard(false)
        elseif key == "ESCAPE" then
            StopListening()
        elseif not IsKeyPressIgnoredForBinding(key) then
            local chord = CreateKeyChordStringUsingMetaKeyState(key)
            StopListening()
            SetOwnKey(chord)
        end
    end)
    -- A button takes key presses from the moment it is given a key script. It may take them only between the click
    -- that starts listening and the key that ends it, so the keyboard is turned off here and a key that arrives
    -- while not listening is never made the binding.
    checks.ownKey:EnableKeyboard(false)
    checks.ownKey:SetScript("OnHide", function(self)
        if self.listening then
            StopListening()
        end
    end)

    Section(left, "Window", 22)
    checks.minimap = Option(left, "Show minimap", 10)
    checks.minimap:SetChecked(DungeonCodexDB.minimap == true)
    checks.minimap.note:SetText("In the dungeon you are in, the game's minimap moves into this window beside the plan, "
        .. "and back to its place when the window closes.")
    checks.minimap:SetScript("OnClick", function(self)
        DungeonCodexDB.minimap = self:GetChecked() and true or false
        ApplySide()
    end)

    local clearCheck = Option(left, "See-through", 12)
    clearCheck:SetChecked(DungeonCodexDB.seeThrough == true)
    clearCheck.note:SetText("The whole window faded; the slider sets how much of it stays.")
    local slider = Slider(clearCheck.label, 10, 100)

    local function ApplyAlpha()
        local on = DungeonCodexDB.seeThrough == true
        local value = DungeonCodexDB.seeAlpha or K.SEE_THROUGH_ALPHA
        frame:SetAlpha(on and value or 1)
        if UpdateMinimapAlpha then
            UpdateMinimapAlpha()
        end
        slider:EnableMouse(on)
        slider:SetAlpha(on and 1 or 0.35)
        slider.percent:SetText(string.format("%d%%", value * 100 + 0.5))
    end

    slider:SetValue((DungeonCodexDB.seeAlpha or K.SEE_THROUGH_ALPHA) * 100)
    slider:SetScript("OnValueChanged", function(_, value)
        DungeonCodexDB.seeAlpha = math.floor(value / 5 + 0.5) * 5 / 100
        ApplyAlpha()
    end)
    clearCheck:SetScript("OnClick", function(self)
        DungeonCodexDB.seeThrough = self:GetChecked() and true or false
        ApplyAlpha()
    end)
    ApplyAlpha()

    Section(right, "Plan", 0)
    checks.blizzardMaps = Option(right, "Illustrated dungeon maps", 10)
    checks.blizzardMaps:SetChecked(DungeonCodexDB.blizzardMaps ~= false)
    checks.blizzardMaps.note:SetText("In the dungeons that have one, an illustrated map (Blizzard's, or Dungeon Journal's for Forever dungeons), floor by floor, in "
        .. "place of the plan. Unticked, the plan of the dungeon's levels, as in every other dungeon.")
    checks.blizzardMaps:SetScript("OnClick", function(self)
        DungeonCodexDB.blizzardMaps = self:GetChecked() and true or false
        if map then
            -- The map is built anew, with or without its pictures.
            local id = mapId
            mapId = nil
            Open(id, true)
        end
    end)

    checks.locate = Option(right, "My position", 14)
    checks.locate:SetChecked(DungeonCodexDB.locate ~= false)
    checks.locate.note:SetText("Your arrow, level and room on the plan, in the dungeon you are in. While the plan is open, or in a dungeon "
        .. "with the minimap route on (/codex route), the on-screen arrow to a tracked quest or waypoint is hidden.")
    checks.locate:SetScript("OnClick", function(self)
        DungeonCodexDB.locate = self:GetChecked() and true or false
        if DungeonCodexDB.locate then
            StartLocator()
        else
            place.floor = nil
            StopLocator()
        end
    end)

    checks.terrain = Option(right, "Terrain", 14)
    checks.terrain:SetChecked(DungeonCodexDB.terrain ~= false)
    checks.terrain:SetScript("OnClick", function(self)
        DungeonCodexDB.terrain = self:GetChecked() and true or false
        ShowTerrain()
    end)

    checks.others = Option(right, "Other levels faintly", 14)
    checks.others:SetChecked(DungeonCodexDB.others ~= false)
    checks.others.note:SetText("With one level chosen, the other levels are drawn faintly behind it.")
    checks.others:SetScript("OnClick", function(self)
        DungeonCodexDB.others = self:GetChecked() and true or false
        ShowGroups()
    end)

    checks.plates = Option(right, "Level outlines in 3D", 14)
    checks.plates:SetChecked(DungeonCodexDB.plates == true)
    checks.plates.note:SetText("In 3D, each level's plate is drawn with its real outline in the level's colour.")
    checks.plates:SetScript("OnClick", function(self)
        DungeonCodexDB.plates = self:GetChecked() and true or false
        ShowGroups()
        ApplyView()
    end)

    checks.turn = Option(right, "Turn the other way in 3D", 14)
    checks.turn:SetChecked(DungeonCodexDB.invertTurn == true)
    checks.turn.note:SetText("Dragging with the right mouse button turns the plan the other way round.")
    checks.turn:SetScript("OnClick", function(self)
        DungeonCodexDB.invertTurn = self:GetChecked() and true or false
    end)

    checks.hideKilled = Option(right, "Hide killed bosses", 14)
    checks.hideKilled:SetChecked(DungeonCodexDB.hideKilled == true)
    checks.hideKilled.note:SetText("A boss killed on this run leaves the map; its row stays in the list, crossed out. "
        .. "Right-click a boss's pin or row to mark it killed, or not, by hand.")
    checks.hideKilled:SetScript("OnClick", function(self)
        DungeonCodexDB.hideKilled = self:GetChecked() and true or false
        ns.RefreshPins()
    end)

    -- Places a column's rows from `y` (pixels below the content's top) down, at `x`, `width` wide; the first row is
    -- `first` lower. Returns the y under the last row.
    local function Stack(column, x, y, width, first)
        for index, row in ipairs(column.rows) do
            local region = row.region
            if row.cut then
                region:SetWidth(width - row.cut)
            end
            y = y + (index == 1 and first or row.gap)
            region:ClearAllPoints()
            region:SetPoint("TOPLEFT", content, "TOPLEFT", x + row.indent, -y)
            y = y + (region.GetStringHeight and region:GetStringHeight() or region:GetHeight())
        end
        return y
    end

    -- Two columns side by side in a wide window, the second under the first in a narrow one; the page scrolls when
    -- they are taller than the window.
    settingsLayout = function()
        local width = math.floor(settings:GetWidth() + 0.5)
        if width < 1 then
            return
        end
        local bottom
        if width >= 720 then
            local column = math.floor((width - 84) / 2)
            bottom = math.max(Stack(left, 28, 54, column, 0), Stack(right, 56 + column, 54, column, 0))
        else
            local column = math.min(width - 56, 560)
            bottom = Stack(right, 28, Stack(left, 28, 54, column, 0), column, 26)
        end
        settings:Fit(width, bottom + 24)
    end

    RefreshSettings()
end

-- The bar above the map: the dungeon menu on the left; on the right "Floor N of M", 3D and the floor menu.
local function BuildBar()
    bar = CreateFrame("Frame", nil, frame)
    bar:SetPoint("TOPLEFT", L.left, -L.body)
    bar:SetSize(viewW, L.barH)
    floors.menu = ns.MenuButton(bar)
    floors.menu:SetHeight(L.barH)
    floors.menu:SetPoint("RIGHT")
    floors.stack = ns.Button(bar, "3D")
    floors.stack:SetSize(44, L.barH)
    floors.stack:SetPoint("RIGHT", floors.menu, "LEFT", -8, 0)
    floors.text = ns.Text(bar, 12, ns.C.muted)
    floors.text:SetText("Floor 88 of 88")
    local between = math.ceil(floors.text:GetUnboundedStringWidth()) + floors.stack:GetWidth() + 4 * 8
    -- Both menus 220 wide, less in a narrow window, so that what stands between them keeps its room.
    floors.Fit = function(width)
        local menu = math.min(220, math.floor((width - between) / 2))
        picker:SetWidth(menu)
        floors.menu:SetWidth(menu)
    end
    floors.list = ns.Menu(frame, 220, 22)
    floors.menu:SetScript("OnClick", OpenFloorMenu)
    floors.list:HookScript("OnShow", function()
        floors.menu:SetOpen(true)
    end)
    floors.list:HookScript("OnHide", function()
        floors.menu:SetOpen(false)
    end)
    floors.stack:SetScript("OnClick", function()
        ns.CloseMenus()
        stack = not stack
        -- On Blizzard's art the level stays: without a position it decides the picture to return to.
        SelectLevel(stack and not art and 0 or level)
        Fit()
    end)
    BuildPicker()
end

local function Build()
    viewW = math.floor(math.max(MIN_W, math.min(MAX_W, DungeonCodexDB.viewW or BASE_W)) + 0.5)
    viewH = math.floor(math.max(MIN_H, math.min(MAX_H, DungeonCodexDB.viewH or BASE_H)) + 0.5)
    frame = CreateFrame("Frame", "DungeonCodexFrame", UIParent)
    ns.Dress(frame, ns.C.panel, ns.C.panelEdge, L.edge, ns.C.panelOuter)
    local inner = frame:CreateTexture(nil, "BACKGROUND", nil, -5)
    inner:SetPoint("TOPLEFT", L.edge, -L.edge)
    inner:SetPoint("BOTTOMRIGHT", -L.edge, L.edge)
    inner:SetColorTexture(ns.C.panelLine[1], ns.C.panelLine[2], ns.C.panelLine[3], 1)
    frame.back:SetDrawLayer("BACKGROUND", -4)
    frame.back:SetPoint("TOPLEFT", L.edge + 1, -L.edge - 1)
    frame.back:SetPoint("BOTTOMRIGHT", -L.edge - 1, L.edge + 1)
    frame:SetResizable(true)
    SizeWindow()
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("HIGH")
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:Hide()
    tinsert(UISpecialFrames, "DungeonCodexFrame")

    title = ns.Text(frame, 22, ns.C.gold)
    title:SetPoint("LEFT", frame, "TOPLEFT", L.left, -(L.headY + L.headH / 2))
    title:SetWordWrap(false)

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 6, 6)
    close:SetFrameLevel(frame:GetFrameLevel() + 520)

    BuildBar()
    BuildSettings()

    viewport = CreateFrame("Frame", nil, frame)
    viewport:SetSize(viewW, viewH)
    viewport:SetPoint("TOPLEFT", L.left, -TOP)
    viewport:SetClipsChildren(true)
    viewport:EnableMouse(true)
    viewport:EnableMouseWheel(true)
    local back = viewport:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(ns.C.box[1], ns.C.box[2], ns.C.box[3], 1)
    -- The map box's edge is drawn by the window itself, under the viewport: a frame of its own beside the viewport
    -- would share its level and be drawn over all that the viewport clips.
    for line, color in ipairs({ ns.C.boxEdge, ns.C.boxOuter }) do
        local edge = frame:CreateTexture(nil, "BACKGROUND", nil, -1 - line)
        edge:SetPoint("TOPLEFT", viewport, "TOPLEFT", -line, line)
        edge:SetPoint("BOTTOMRIGHT", viewport, "BOTTOMRIGHT", line, -line)
        edge:SetColorTexture(color[1], color[2], color[3], 1)
        mapEdges[line] = edge
    end

    canvas = CreateFrame("Frame", nil, viewport)

    viewport:SetScript("OnMouseWheel", function(_, delta)
        ZoomAt(delta > 0 and 1.2 or 1 / 1.2)
    end)
    viewport:SetScript("OnMouseDown", function(self, button)
        pickList:Hide()
        floors.list:Hide()
        if button == "RightButton" then
            self.turnX, self.turnY = CursorInView()
            self.startYaw, self.startTilt = yaw, tilt
            return
        end
        if button == "MiddleButton" then
            Fit()
            return
        end
        self.dragX, self.dragY = CursorInView()
        self.startX, self.startY = offsetX, offsetY
    end)
    viewport:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then
            self.turnX = nil
        else
            self.dragX = nil
        end
    end)
    viewport:SetScript("OnUpdate", function(self, elapsed)
        if self.turnX and stack then
            local x, y = CursorInView()
            local newYaw = self.startYaw + (x - self.turnX) * (DungeonCodexDB.invertTurn and -0.01 or 0.01)
            local newTilt = math.max(0.2, math.min(1, self.startTilt + (y - self.turnY) * 0.004))
            if newYaw ~= yaw or newTilt ~= tilt then
                yaw, tilt = newYaw, newTilt
                ShowGroups()
                DrawMarks()
            end
        end
        if self.dragX then
            local x, y = CursorInView()
            offsetX, offsetY = self.startX + x - self.dragX, self.startY + y - self.dragY
            ApplyView()
        end

        self.wait = (self.wait or 0) + elapsed
        -- The first position is drawn in the frame it comes, not at the next tenth of a second.
        local first = false
        if not fix.live and Live() and DungeonCodexLocator.IsRunning() then
            local x, _, _, _, age = DungeonCodexLocator.Get()
            first = x ~= nil and age <= K.FIX_MAX_AGE
        end
        if self.wait >= K.PLAYER_INTERVAL or first then
            self.wait = 0
            UpdatePlayer()
        elseif fix.live then
            TrackFix()
        end

        self.areaWait = (self.areaWait or 0) + elapsed
        if self.areaWait >= 0.3 then
            self.areaWait = 0
            UpdateArea()
        end
    end)

    player = CreateFrame("Frame", nil, viewport)
    player:SetSize(32, 32)
    player:SetFrameLevel(viewport:GetFrameLevel() + 700)
    player.arrow = player:CreateTexture(nil, "OVERLAY")
    player.arrow:SetAllPoints()
    player.arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
    player:Hide()

    pin = CreateFrame("Button", nil, viewport, "BackdropTemplate")
    pin:SetSize(54, K.MARKER_H)
    pin:SetFrameLevel(viewport:GetFrameLevel() + 650)
    pin:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8" })
    pin:SetBackdropColor(1, 0.62, 0.04, 1)
    pin.text = pin:CreateFontString(nil, "OVERLAY", "GameFontBlackSmall")
    pin.text:SetPoint("CENTER")
    pin:SetScript("OnClick", function()
        local back = pinned
        pinned = { level = back.from, x = back.x, y = back.y, from = back.level }
        PickLevel(back.from, true)
    end)
    pin:Hide()

    status = ns.Text(frame, 12, ns.C.status)

    note = ns.Text(viewport, 16, ns.C.muted)
    note:SetPoint("CENTER")
    note:SetJustifyH("CENTER")
    note:SetText("There is no plan of this dungeon yet.\nIts bosses and their loot are listed on the right.")
    note:Hide()

    local center = ns.Button(frame, "Find me")
    center:SetSize(92, 26)
    center:SetPoint("BOTTOMRIGHT", -L.left, L.edge + 10)

    -- The corner to drag to resize the window: the map area follows it, between MIN and MAX, and the size is kept.
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -1, 1)
    grip:SetFrameLevel(frame:GetFrameLevel() + 530)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then
            frame:StartSizing("BOTTOMRIGHT")
        end
    end)
    grip:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        DungeonCodexDB.viewW, DungeonCodexDB.viewH = viewW, viewH
        Relayout(true)
    end)
    grip:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        GameTooltip:SetText("Resize the window", 1, 1, 1)
        GameTooltip:AddLine("Drag this corner. The map area grows or shrinks; text keeps its size.", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    center:SetScript("OnClick", function()
        ns.CloseMenus()
        if place.x then
            if handFloor and Picture() then
                handFloor = nil
                ShowGroups()
            end
            CenterOn(place.x, place.y)
        elseif art then
            -- Without a position, back to the floor of the area the player is in.
            handFloor = nil
            ShowGroups()
            Fit()
        end
    end)
    status:SetPoint("LEFT", frame, "BOTTOMLEFT", L.left, L.edge + 10 + 13)
    status:SetPoint("RIGHT", center, "LEFT", -10, 0)
    status:SetWordWrap(false)

    viewport:HookScript("OnShow", function()
        StartLocator()
    end)
    viewport:HookScript("OnHide", function()
        StopLocator()
    end)
    frame:HookScript("OnHide", function()
        StopLocator()
        pickList:Hide()
        floors.list:Hide()
    end)

    ns.frame, ns.viewport, ns.bar = frame, viewport, bar
    ns.settings, ns.RefreshSettings = settings, RefreshSettings
    ns.L, ns.viewW, ns.viewH, ns.title = L, viewW, viewH, title
    ns.OnFrameBuilt()
    frame:SetScript("OnSizeChanged", function()
        Relayout()
    end)
    Relayout(true)
end

-- Whether the boss's pin is on the floor or level shown: false too for a boss with no place on the plan, nil where
-- there is no plan.
ns.BossOnShownFloor = function(boss)
    if not map or map.stub then
        return nil
    elseif Picture() then
        local floor = ns.BossPlace(mapId, art, map, boss)
        return floor ~= nil and floor == artFloor
    elseif not boss.x then
        return false
    end
    local levels = boss.levels
    return stack or level == 0 or not levels or #levels == 0 or Contains(levels, level)
end

ns.CloseMenus = function()
    pickList:Hide()
    floors.list:Hide()
end

-- Brings the boss's pin into view: its floor or level shown, and the view moved to it when it is outside. 3D of a
-- dungeon with Blizzard's art stays, since it shows every pin.
ns.ShowBossOnMap = function(index)
    ns.CloseMenus()
    local encounters = DungeonCodexEncounters[mapId]
    local boss = encounters and encounters.list[index]
    local floor = boss and Picture() and ns.BossPlace(mapId, art, map, boss)
    if not boss or not (boss.x or floor) then
        ShowMarks()
        return
    end

    if Picture() then
        if floor and floor ~= artFloor then
            PickFloor(floor)
        end
    elseif not art then
        if stack then
            stack = false
            Fit()
        end
        local levels = boss.levels
        if levels and #levels > 0 and not Contains(levels, level) then
            SelectLevel(levels[1])
        elseif not levels or #levels == 0 then
            SelectLevel(0)
        end
    end
    ShowMarks()
    local spotX, spotY = BossSpot(boss)
    local mapX, mapY = Project(spotX, spotY, boss.levels and boss.levels[1] or 1)
    local x, y = offsetX + mapX * zoom, offsetY + mapY * zoom
    if x < 0 or y < 0 or x > viewW or y > viewH then
        CenterOn(mapX, mapY)
    end
end

-- Draws the boss pins anew: a boss killed, or the boss whose loot is shown, changed.
ns.RefreshPins = function()
    if frame and frame:IsShown() and map then
        ShowMarks()
    end
end
ns.OnKillsChanged = ns.RefreshPins

local function CurrentMap()
    local name, instanceType, _, _, _, _, _, id = GetInstanceInfo()
    if not id or (instanceType ~= "party" and instanceType ~= "raid") then
        return
    end
    if not DungeonCodexData[id] then
        DungeonCodexData[id] = {
            name = name or "",
            w = BASE_W, h = BASE_H, q = 0,
            w2p = { 0, 0, 0, 0, 0, 0 },
            levels = {}, groups = {}, links = {}, portals = {}, areas = {},
            stub = true,
        }
    end
    return id
end
ns.CurrentMap = CurrentMap

StartLocator = function()
    if not (frame and map) or map.stub or DungeonCodexDB.locate == false
        or not (frame:IsShown() and viewport:IsShown()) or not Live() then
        return
    end
    if not fix.live then
        fix.follow = true
    end
    DungeonCodexLocator.Start(mapId)
end

StopLocator = function()
    -- The minimap (Route.lua) keeps the locator running in the dungeon while the plan is closed.
    if not ns.MinimapNeedsLocator() then
        DungeonCodexLocator.Stop()
    end
    if fix.live then
        fix.live, fix.outside = false, false
        ForgetRoom()
        if frame and frame:IsShown() and viewport:IsShown() and map then
            ShowGroups()
            UpdatePlayer()
        end
    end
end

Open = function(id, keepView)
    here = CurrentMap()
    id = id or here or DungeonCodexDB.last
    if not (id and DungeonCodexData[id]) then
        id = Catalog()[1].id
    end
    if not frame then
        Build()
    end
    pickList:Hide()

    local isNew = mapId ~= id
    if isNew then
        BuildMap(id)
    end
    if not map.stub then
        DungeonCodexDB.last = id
    end
    frame:Show()
    local live = Live()
    picker:SetText(map.name)
    UpdateArea(true)
    UpdatePlayer()
    ns.OnMapShown(id, isNew, map.stub == true, keepView)
    if not isNew then
        -- Bosses killed while the window was closed.
        ShowMarks()
    end
    -- A dungeon with no plan (a raid entered through a portal while the window is open) stops the locator too.
    if live and not map.stub then
        StartLocator()
    else
        StopLocator()
    end
    ApplySide()
    ns.RefreshQuests()
end

local mini = { saved = nil, covered = false }

local function MinimapChildren()
    local result = { Minimap:GetChildren() }
    local known = {}
    for _, element in ipairs(result) do
        known[element] = true
    end
    for _, element in pairs({ MinimapBackdrop, Minimap.ZoomIn, Minimap.ZoomOut, Minimap.ZoomHitArea }) do
        if not known[element] then
            result[#result + 1] = element
        end
    end
    return result
end

local function SideInfo()
    if not mini.saved then
        return
    end

    local sub = GetSubZoneText()
    local zone = (sub and sub ~= "") and sub or (GetMinimapZoneText() or "")
    local levels = Minimap:GetZoomLevels()
    local radius = C_Minimap.GetViewRadius()
    local across = radius and string.format("   about %d yards across", radius * 2) or ""
    local zoomText = string.format("Zoom %d of %d%s", Minimap:GetZoom() + 1, levels, across)
    local rotating = GetCVar("rotateMinimap") == "1"
    if mini.side and mini.side:IsShown() then
        mini.sideZone:SetText(zone)
        mini.sideInfo:SetText(zoomText .. "\n|cff909090wheel over the minimap: zoom|r")
        mini.sideNorth:SetShown(not rotating)
    end
end

local function RestoreMinimap()
    local saved = mini.saved
    if not saved then
        return
    end

    mini.saved = nil
    mini.dock = nil
    Minimap:SetIgnoreParentAlpha(false)
    Minimap:SetAlpha(1)
    DungeonCodexDB.zoom = Minimap:GetZoom()
    if mini.shield then
        mini.shield:Hide()
    end
    Minimap:SetParent(saved.parent)
    Minimap:ClearAllPoints()
    for _, point in ipairs(saved.points) do
        Minimap:SetPoint(unpack(point))
    end
    Minimap:SetSize(saved.width, saved.height)
    Minimap:SetFrameStrata(saved.strata)
    Minimap:SetFrameLevel(saved.level)
    Minimap:Show()
    for _, element in ipairs(saved.hidden) do
        element:Show()
    end
    if minimapButton then
        minimapButton:SetShown(not DungeonCodexDB.hideButton)
    end
    MinimapCluster:SetAlpha(saved.clusterAlpha)
    MinimapCluster:UpdateMinimapConfig()
    local zoom = math.min(saved.zoom, Minimap:GetZoomLevels() - 1)
    Minimap:SetZoom(zoom > 0 and zoom - 1 or zoom + 1)
    Minimap:SetZoom(zoom)
end

local function PlaceDocked(zoom)
    local dock = mini.dock
    -- A minimap another addon made protected cannot be moved in combat; the shield's check places it after the fight.
    if not mini.saved or not dock or (InCombatLockdown() and Minimap:IsProtected()) then
        return
    end

    local host = dock.host
    MinimapCluster:SetAlpha(0)
    Minimap:SetParent(host)
    Minimap:ClearAllPoints()
    Minimap:SetPoint("TOPLEFT", host, "TOPLEFT", dock.x, dock.y)
    Minimap:SetSize(dock.size, dock.size)
    Minimap:SetFrameStrata(host:GetFrameStrata())
    Minimap:SetFrameLevel(host:GetFrameLevel() + 5)
    mini.maskPercent = nil
    Minimap:SetShown(not mini.covered)
    UpdateMinimapAlpha()
    zoom = math.max(0, math.min(zoom or Minimap:GetZoom(), Minimap:GetZoomLevels() - 1))
    Minimap:SetZoom(zoom > 0 and zoom - 1 or zoom + 1)
    Minimap:SetZoom(zoom)
    SideInfo()
end

UpdateMinimapAlpha = function()
    if mini.saved and mini.dock then
        Minimap:SetIgnoreParentAlpha(true)
        Minimap:SetAlpha(1)
        local percent = math.max(10, math.min(100, math.floor(WindowAlpha() * 20 + 0.5) * 5))
        if percent ~= mini.maskPercent then
            mini.maskPercent = percent
            if percent >= 100 then
                Minimap:SetMaskTexture("Interface\\Buttons\\WHITE8x8")
            else
                Minimap:SetMaskTexture("Interface\\AddOns\\" .. ADDON .. "\\Masks\\mask_" .. percent)
            end
        end
    end
end

local function DockedWrong()
    local dock = mini.dock
    if not mini.saved or not dock then
        return false
    end
    if Minimap:GetParent() ~= dock.host or Minimap:IsShown() == mini.covered then
        return true
    end
    if math.abs(Minimap:GetWidth() - dock.size) > 0.5 or math.abs(Minimap:GetHeight() - dock.size) > 0.5 then
        return true
    end
    local point, relative, _, x, y = Minimap:GetPoint(1)
    return Minimap:GetNumPoints() ~= 1 or point ~= "TOPLEFT" or relative ~= dock.host
        or math.abs((x or 0) - dock.x) > 0.5 or math.abs((y or 0) - dock.y) > 0.5
end

-- Hides the docked minimap, and the frame over it that takes the mouse, while a page covers its place. In combat, where
-- the game may not let it be hidden, this waits for the end of the fight.
mini.Cover = function(covered)
    mini.covered = covered
    if mini.saved and not (InCombatLockdown() and Minimap:IsProtected()) then
        mini.shield:SetShown(not covered)
        Minimap:SetShown(not covered)
    end
end

local function DockMinimap(host, x, y, size)
    if mini.saved then
        return
    end
    if InCombatLockdown() and Minimap:IsProtected() then
        print("DungeonCodex: the minimap cannot be moved during combat.")
        return
    end

    local points = {}
    for index = 1, Minimap:GetNumPoints() do
        points[index] = { Minimap:GetPoint(index) }
    end
    local hidden = {}
    for _, element in ipairs(MinimapChildren()) do
        if element:IsShown() then
            hidden[#hidden + 1] = element
            element:Hide()
        end
    end
    mini.saved = {
        parent = Minimap:GetParent(),
        points = points,
        width = Minimap:GetWidth(),
        height = Minimap:GetHeight(),
        strata = Minimap:GetFrameStrata(),
        level = Minimap:GetFrameLevel(),
        zoom = Minimap:GetZoom(),
        hidden = hidden,
        clusterAlpha = MinimapCluster:GetAlpha(),
    }

    if not mini.shield then
        mini.shield = CreateFrame("Frame", nil, UIParent)
        mini.shield:EnableMouse(true)
        mini.shield:EnableMouseWheel(true)
        mini.shield:SetScript("OnMouseWheel", function(_, delta)
            local zoom = Minimap:GetZoom() + (delta > 0 and 1 or -1)
            Minimap:SetZoom(math.max(0, math.min(zoom, Minimap:GetZoomLevels() - 1)))
            SideInfo()
        end)
        mini.shield:SetScript("OnUpdate", function(self, elapsed)
            self.wait = (self.wait or 0) + elapsed
            if self.wait >= 0.5 then
                self.wait = 0
                if DockedWrong() then
                    PlaceDocked()
                end
            end
        end)
    end
    mini.shield:SetParent(host)
    mini.shield:ClearAllPoints()
    mini.shield:SetPoint("TOPLEFT", host, "TOPLEFT", x, y)
    mini.shield:SetSize(size, size)
    mini.shield:SetFrameStrata(host:GetFrameStrata())
    mini.shield:SetFrameLevel(host:GetFrameLevel() + 40)
    mini.shield:Show()

    mini.dock = { host = host, x = x, y = y, size = size }
    PlaceDocked(DungeonCodexDB.zoom or 0)
end

-- The docked minimap's box between the map and the boss column: the game's minimap in a dark square with N on top,
-- and under it the area the player is in, the zoom and how to change it.
local function PlanSide()
    if mini.side then
        return
    end

    mini.box = ns.Box(frame)
    mini.box:SetFrameLevel(frame:GetFrameLevel() + 2)
    mini.square = CreateFrame("Frame", nil, mini.box)
    mini.square:SetPoint("TOPLEFT", 10, -10)
    mini.square:SetSize(L.mini + 2, L.mini + 2)
    mini.square:SetFrameLevel(frame:GetFrameLevel() + 3)
    ns.Dress(mini.square, ns.C.dark, ns.C.darkEdge, 1)
    local side = CreateFrame("Frame", nil, frame)
    side:SetAllPoints(mini.box)
    side:SetFrameLevel(frame:GetFrameLevel() + 60)
    mini.side = side
    mini.sideNorth = ns.Text(side, 15, ns.C.gold)
    mini.sideNorth:SetPoint("TOP", mini.square, "TOP", 0, -6)
    mini.sideNorth:SetText("N")
    mini.sideZone = ns.Text(side, 16, ns.C.gold)
    mini.sideZone:SetPoint("TOPLEFT", mini.square, "BOTTOMLEFT", 0, -8)
    mini.sideZone:SetPoint("RIGHT", -10, 0)
    mini.sideZone:SetWordWrap(false)
    mini.sideInfo = ns.Text(side, 12)
    mini.sideInfo:SetPoint("TOPLEFT", mini.sideZone, "BOTTOMLEFT", 0, -8)
    mini.sideInfo:SetSpacing(6)
    frame:HookScript("OnHide", RestoreMinimap)
end

-- Fits every part of the window to its size: the map area (keeping the view's centre where it was), the bar above
-- it, the settings page, the docked minimap and, through ns.OnResize, the boss column and the info page.
-- `final` when the size has settled (the corner let go, the window built): the docked minimap is then placed anew in
-- full, which also redraws it at its zoom.
Relayout = function(final)
    if not viewport then
        return
    end
    local frameW, frameH = frame:GetWidth(), frame:GetHeight()
    local width = math.floor(math.max(MIN_W, frameW - ExtraWidth()) + 0.5)
    local height = math.floor(math.max(MIN_H, frameH - TOP - BOTTOM) + 0.5)
    local dx, dy = width - viewW, height - viewH
    viewW, viewH = width, height
    ns.viewW, ns.viewH = width, height
    viewport:SetSize(width, height)
    bar:SetWidth(width)
    floors.Fit(width)
    if map and (dx ~= 0 or dy ~= 0) then
        offsetX, offsetY = offsetX + dx / 2, offsetY + dy / 2
        ApplyView()
    end
    local bodyH, pageW = height + L.barH + L.barGap, frameW - 2 * L.left
    settings:SetSize(pageW, bodyH)
    settingsLayout()

    local sideX = L.left + width + L.gap
    if mini.box then
        mini.box:ClearAllPoints()
        mini.box:SetPoint("TOPLEFT", sideX, -L.body)
        mini.box:SetSize(L.side, bodyH)
    end
    local dock = mini.dock
    if sideShown and dock then
        dock.x = sideX + 11
        mini.shield:ClearAllPoints()
        mini.shield:SetPoint("TOPLEFT", dock.host, "TOPLEFT", dock.x, dock.y)
        if final then
            PlaceDocked()
        else
            Minimap:ClearAllPoints()
            Minimap:SetPoint("TOPLEFT", dock.host, "TOPLEFT", dock.x, dock.y)
        end
    end
    ns.OnResize(sideX + (sideShown and L.side + L.gap or 0), bodyH, pageW)
end

-- Shows the parts of the map view (the bar, the map, the docked minimap's box) or hides them under a page.
ns.ShowMapParts = function(shown)
    ns.CloseMenus()
    bar:SetShown(shown)
    viewport:SetShown(shown)
    for _, edge in ipairs(mapEdges) do
        edge:SetShown(shown)
    end
    if mini.box then
        mini.box:SetShown(shown and sideShown)
        mini.side:SetShown(shown and sideShown)
    end
    mini.Cover(not shown)
    if shown then
        SideInfo()
    end
end

ApplySide = function()
    local wide = DungeonCodexDB.minimap == true and Live()
    if wide then
        PlanSide()
        DockMinimap(frame, L.left + viewW + L.gap + 11, -(L.body + 11), L.mini)
        wide = mini.saved ~= nil
    end
    if not wide then
        RestoreMinimap()
    end
    sideShown = wide
    if mini.box then
        mini.box:SetShown(wide and viewport:IsShown())
        mini.side:SetShown(wide and viewport:IsShown())
    end
    FitScreen()
    if wide then
        mini.Cover(not viewport:IsShown())
        SideInfo()
    end
end

local function ToggleWindow()
    if frame and frame:IsShown() then
        frame:Hide()
    else
        Open()
    end
end

-- The action of the key binding declared in Bindings.xml (the player's own key).
function DungeonCodex_Toggle()
    ToggleWindow()
end

-- Inside a dungeon or raid the world map key is bound over (an override binding) to a button that toggles this window,
-- so the key never opens the world map there. Hiding the world map after the key had opened it is not allowed to an
-- addon in combat, which left both windows open. Override bindings cannot change in combat either: a change asked
-- for then (an option ticked in combat) waits for the combat to end.
local keyButton
local keysApplied, keysPending, keysChanging = nil, false, false

local function BuildKeyButton()
    keyButton = CreateFrame("Button", "DungeonCodexKeyButton", UIParent)
    keyButton:RegisterForClicks("AnyDown", "AnyUp")
    -- A key binding clicks the button on key down, key up or both, as the client is set up: toggle once per press.
    keyButton:SetScript("OnClick", function(self, _, down)
        if down then
            self.pressed = true
            ToggleWindow()
        elseif self.pressed then
            self.pressed = false
        else
            ToggleWindow()
        end
    end)
end

local function DungeonKeys()
    if DungeonCodexDB.mapKey == false then
        return {}
    end
    return { GetBindingKey("TOGGLEWORLDMAP") }
end

ApplyKeys = function()
    if not keyButton then
        return
    end
    if InCombatLockdown() then
        keysPending = true
        return
    end
    keysPending = false
    local keys = CurrentMap() and DungeonKeys() or {}
    local text = table.concat(keys, " ")
    if text == keysApplied then
        return
    end
    keysApplied = text
    keysChanging = true
    ClearOverrideBindings(keyButton)
    for _, key in ipairs(keys) do
        SetOverrideBindingClick(keyButton, true, key, keyButton:GetName())
    end
    keysChanging = false
end

local function BuildMinimapButton()
    local button = CreateFrame("Button", "DungeonCodexMinimapButton", Minimap)
    minimapButton = button
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local back = button:CreateTexture(nil, "BACKGROUND")
    back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    back:SetSize(20, 20)
    back:SetPoint("TOPLEFT", 7, -5)
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
    icon:SetSize(17, 17)
    icon:SetPoint("TOPLEFT", 7, -6)
    icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")

    local function Anchor()
        local angle = math.rad(DungeonCodexDB.button or 205)
        local radius = Minimap:GetWidth() / 2 + 5
        button:ClearAllPoints()
        button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
    end

    button:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local x, y = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            local centerX, centerY = Minimap:GetCenter()
            if centerX then
                DungeonCodexDB.button = math.deg(math.atan2(y / scale - centerY, x / scale - centerX))
                Anchor()
            end
        end)
    end)
    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)
    button:SetScript("OnClick", ToggleWindow)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Dungeon Codex", 1, 1, 1)
        GameTooltip:AddLine("Click: dungeon plans, bosses and loot.", 1, 0.82, 0)
        GameTooltip:AddLine("Drag: move this button around the minimap.", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    Anchor()
    button:SetShown(not DungeonCodexDB.hideButton)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == ADDON then
        DungeonCodexDB = DungeonCodexDB or {}
        BuildMinimapButton()
        BuildKeyButton()
    elseif event == "PLAYER_ENTERING_WORLD" then
        local wasLive, before = Live(), here
        here = CurrentMap()
        if here ~= before then
            -- A floor picked while looking in from outside is not a choice made inside.
            handFloor, place.floor = nil, nil
        end
        ApplyKeys()
        if frame and frame:IsShown() then
            if wasLive and not here then
                frame:Hide()
            else
                Open(here or mapId, true)
            end
        end
    elseif event == "UPDATE_BINDINGS" then
        if not keysChanging then
            ApplyKeys()
            RefreshSettings()
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if keysPending then
            ApplyKeys()
        end
        mini.Cover(mini.covered)
    elseif event == "PLAYER_LOGOUT" then
        RestoreMinimap()
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        if frame then
            FitScreen()
        end
    elseif event ~= "ADDON_LOADED" then
        if event == "ZONE_CHANGED_NEW_AREA" then
            ApplyKeys()
        end
        if frame and frame:IsShown() and map then
            UpdateArea()
        end
        SideInfo()
        if event ~= "MINIMAP_UPDATE_ZOOM" and mini.saved then
            C_Timer.After(0.2, function()
                PlaceDocked()
            end)
        end
    end
end)
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterEvent("MINIMAP_UPDATE_ZOOM")
events:RegisterEvent("ZONE_CHANGED")
events:RegisterEvent("ZONE_CHANGED_INDOORS")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:RegisterEvent("UPDATE_BINDINGS")
events:RegisterEvent("PLAYER_REGEN_ENABLED")

-- /codex stats: how the locator has done since the plan last opened, in one line to read back after a test in play.
local function PrintLocatorStats()
    local stats = DungeonCodexLocator.Stats()
    if stats.switches == 0 then
        print("DungeonCodex: the locator has not run since the last reload. Open the plan inside a dungeon first.")
        return
    end
    print(string.format("DungeonCodex: %s %.1f s, %d switches (%.1f/s), %d%% answered in the call, reading after %s, "
        .. "first position after %s, lost %d times", stats.running and "running" or "ran", stats.seconds, stats.switches,
        stats.switches / math.max(stats.seconds, 0.001), math.floor(100 * stats.answered / stats.switches + 0.5),
        stats.delay and string.format("%.0f ms", stats.delay * 1000) or "-",
        stats.first and string.format("%.2f s", stats.first) or "-", stats.lost))
end

SLASH_DUNGEONCODEX1, SLASH_DUNGEONCODEX2 = "/codex", "/dungeoncodex"
SlashCmdList.DUNGEONCODEX = function(message)
    local word = strlower(strtrim(message or ""))
    if word == "stats" then
        PrintLocatorStats()
    elseif word == "quests" then
        ns.ToggleQuests()
    elseif not ns.RouteCommand(word) then
        ToggleWindow()
    end
end
