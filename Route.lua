local _, ns = ...

-- The dungeon drawn on the game's own minimap: the route the player recorded, the bosses still alive, and the next
-- one to go for pinned on the edge when it is out of range. The position comes from DungeonCodexLocator, which runs
-- in every mapped dungeon while this is on (/codex route), not only while the plan is open.
-- A route is a flat list of world points { x1, y1, z1, x2, ... } (yards, x north, y west), recorded by /codex record.

local UPDATE_EVERY = 0.05
local FIX_MAX_AGE = 2
local RECORD_STEP = 3          -- yards between two recorded points
local RECORD_RESIDUAL = 3      -- worst fix accepted in a recording
local SAME_FLOOR = 10          -- yards of height within which a route point counts as on the player's floor
local EDGE_INSET = 6           -- pixels kept between the minimap rim and what is drawn

local overlay, lines, skulls
local driver = CreateFrame("Frame")
local mapId, recording, warnedRotate, refused

local function Settings()
    DungeonCodexDB = DungeonCodexDB or {}
    DungeonCodexDB.routes = DungeonCodexDB.routes or {}
    return DungeonCodexDB
end

ns.RoutePoints = function(id)
    return Settings().routes[id]
end

local function Rotating()
    return GetCVar("rotateMinimap") == "1"
end

-- On while the player is in a mapped dungeon with the overlay and the locator turned on.
local function Active()
    local settings = Settings()
    return mapId ~= nil and settings.minimapRoute ~= false and settings.locate ~= false and not Rotating()
end

ns.MinimapNeedsLocator = function()
    return Active()
end

-- Plan pixels (Encounters x, y) back to world yards, through the inverse of the map's w2p.
local function PlanToWorld(t, px, py)
    local det = t[1] * t[5] - t[2] * t[4]
    if det == 0 then
        return
    end
    local dx, dy = px - t[3], py - t[6]
    return (t[5] * dx - t[2] * dy) / det, (-t[4] * dx + t[1] * dy) / det
end

-- The part of the segment a-b inside the circle of radius r around the centre, or nil.
local function ClipToCircle(ax, ay, bx, by, r)
    local dx, dy = bx - ax, by - ay
    local a = dx * dx + dy * dy
    local b = 2 * (ax * dx + ay * dy)
    local c = ax * ax + ay * ay - r * r
    if a == 0 then
        return
    end
    local disc = b * b - 4 * a * c
    if disc <= 0 then
        return
    end
    local root = math.sqrt(disc)
    local t1, t2 = math.max(0, (-b - root) / (2 * a)), math.min(1, (-b + root) / (2 * a))
    if t1 >= t2 then
        return
    end
    return ax + dx * t1, ay + dy * t1, ax + dx * t2, ay + dy * t2
end

local function Line(index)
    local line = lines[index]
    if not line then
        line = overlay:CreateLine(nil, "ARTWORK")
        line:SetColorTexture(0.25, 0.85, 1, 1)
        line:SetThickness(3)
        lines[index] = line
    end
    return line
end

local function Skull(index)
    local skull = skulls[index]
    if not skull then
        skull = overlay:CreateTexture(nil, "OVERLAY")
        skull:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_8")
        skulls[index] = skull
    end
    return skull
end

local function DrawRoute(points, playerX, playerY, playerZ, scale, radius)
    local count = 0
    if points then
        -- The point nearest the player on its floor splits the route into what is behind (dim) and ahead (bright).
        local nearest, best = 0, math.huge
        for index = 1, #points / 3 do
            local base = index * 3 - 3
            if math.abs(points[base + 3] - playerZ) < SAME_FLOOR then
                local dx, dy = points[base + 1] - playerX, points[base + 2] - playerY
                local distance = dx * dx + dy * dy
                if distance < best then
                    nearest, best = index, distance
                end
            end
        end
        -- ponytail: every segment is looked at on each update; cull by cells if long routes cost frame time.
        for index = 1, #points / 3 - 1 do
            local base = index * 3 - 3
            if math.abs(points[base + 3] - playerZ) < SAME_FLOOR and math.abs(points[base + 6] - playerZ) < SAME_FLOOR then
                -- Screen right is east (-y), up is north (+x).
                local ax, ay = -(points[base + 2] - playerY) * scale, (points[base + 1] - playerX) * scale
                local bx, by = -(points[base + 5] - playerY) * scale, (points[base + 4] - playerX) * scale
                local x1, y1, x2, y2 = ClipToCircle(ax, ay, bx, by, radius)
                if x1 then
                    count = count + 1
                    local line = Line(count)
                    line:SetStartPoint("CENTER", overlay, x1, y1)
                    line:SetEndPoint("CENTER", overlay, x2, y2)
                    line:SetAlpha(index < nearest and 0.35 or 1)
                    line:Show()
                end
            end
        end
    end
    for index = count + 1, #lines do
        lines[index]:Hide()
    end
end

-- The bosses still alive within range, and the first of them in the dungeon's order pinned on the rim when farther.
local function DrawBosses(map, playerX, playerY, scale, radius)
    local count = 0
    local encounters = DungeonCodexEncounters[mapId]
    local nextBoss = true
    if encounters then
        for _, boss in ipairs(encounters.list) do
            if boss.x and boss.y and not ns.Killed(mapId, boss) then
                local worldX, worldY = PlanToWorld(map.w2p, boss.x, boss.y)
                if worldX then
                    local sx, sy = -(worldY - playerY) * scale, (worldX - playerX) * scale
                    local distance = math.sqrt(sx * sx + sy * sy)
                    local inside = distance <= radius
                    if inside or (nextBoss and not boss.rare) then
                        if not inside then
                            sx, sy = sx * radius / distance, sy * radius / distance
                        end
                        count = count + 1
                        local skull = Skull(count)
                        local size = (nextBoss and not boss.rare) and 16 or 12
                        skull:SetSize(size, size)
                        skull:SetPoint("CENTER", overlay, "CENTER", sx, sy)
                        skull:SetAlpha(inside and 1 or 0.5 + 0.5 * math.abs(math.sin(GetTime() * 3)))
                        skull:Show()
                    end
                    if not boss.rare then
                        nextBoss = false
                    end
                end
            end
        end
    end
    for index = count + 1, #skulls do
        skulls[index]:Hide()
    end
end

local function Record(x, y, z, age, residual)
    if age > 0.5 or residual > RECORD_RESIDUAL then
        return
    end
    local points = Settings().routes[mapId]
    local count = #points
    if count >= 3 then
        local dx, dy, dz = x - points[count - 2], y - points[count - 1], z - points[count]
        if dx * dx + dy * dy + dz * dz < RECORD_STEP * RECORD_STEP then
            return
        end
    end
    points[count + 1], points[count + 2], points[count + 3] = x, y, z
    ns.ShowRoute()
end

local function Clear()
    if overlay then
        for _, line in ipairs(lines) do
            line:Hide()
        end
        for _, skull in ipairs(skulls) do
            skull:Hide()
        end
    end
end

local elapsed = 0
local function Update(_, delta)
    elapsed = elapsed + delta
    if elapsed < UPDATE_EVERY then
        return
    end
    elapsed = 0

    local map = mapId and DungeonCodexData[mapId]
    -- "My position" turned back on from the plan's options while the plan hid the viewport.
    -- A map the locator refused (too few anchors) is not tried again until the next place.
    if Active() and not DungeonCodexLocator.IsRunning() and refused ~= mapId then
        if DungeonCodexLocator.Start(mapId) == false then
            refused = mapId
        end
    end
    local x, y, z, _, age, _, residual = DungeonCodexLocator.Get()
    if not (Active() and map and x) or age > FIX_MAX_AGE then
        Clear()
        return
    end
    if recording == mapId then
        Record(x, y, z, age, residual)
    end

    local viewRadius = C_Minimap.GetViewRadius()
    local width = Minimap:GetWidth()
    if not viewRadius or viewRadius <= 0 or width <= 0 then
        Clear()
        return
    end
    local scale = width / (2 * viewRadius)
    local radius = width / 2 - EDGE_INSET
    DrawRoute(Settings().routes[mapId], x, y, z, scale, radius)
    DrawBosses(map, x, y, scale, radius)
end

-- Starts or stops the locator and the drawing for the place the player is in.
local function Refresh()
    local id = ns.CurrentMap()
    local map = id and DungeonCodexData[id]
    mapId = (map and not map.stub) and id or nil
    refused = nil
    if recording and recording ~= mapId then
        recording = nil
    end

    if mapId and Rotating() and not warnedRotate then
        warnedRotate = true
        print("|cff40d9ffDungeon Codex|r: the minimap overlay needs a fixed minimap (Interface options, \"Rotate Minimap\" off).")
    end

    if not overlay then
        overlay = CreateFrame("Frame", nil, Minimap)
        overlay:SetAllPoints(Minimap)
        overlay:SetFrameLevel(Minimap:GetFrameLevel() + 5)
        lines, skulls = {}, {}
    end

    -- Driven by a frame outside the minimap: docking the minimap in the plan hides its children, not the recording.
    if Active() then
        DungeonCodexLocator.Start(mapId)
        driver:SetScript("OnUpdate", Update)
        overlay:Show()
    else
        driver:SetScript("OnUpdate", nil)
        overlay:Hide()
        Clear()
        if not (DungeonCodexFrame and DungeonCodexFrame:IsShown()) then
            DungeonCodexLocator.Stop()
        end
    end
end

local function Say(text)
    print("|cff40d9ffDungeon Codex|r: " .. text)
end

-- /codex record, /codex clear, /codex route. Returns false for a word it does not know.
ns.RouteCommand = function(word)
    if word == "route" then
        local settings = Settings()
        settings.minimapRoute = settings.minimapRoute == false
        Refresh()
        Say(settings.minimapRoute and "minimap route on." or "minimap route off.")
    elseif word == "record" then
        if recording then
            recording = nil
            Say("route recording stopped.")
        elseif not mapId then
            Say("go into a mapped dungeon to record its route.")
        elseif not Active() then
            Say("recording needs the minimap overlay and the locator on (/codex route).")
        else
            Settings().routes[mapId] = {}
            recording = mapId
            ns.ShowRoute()
            Say("recording a new route; walk it, then /codex record again.")
        end
    elseif word == "clear" then
        if mapId then
            Settings().routes[mapId] = nil
            recording = nil
            ns.ShowRoute()
            Clear()
            Say("route of this dungeon cleared.")
        end
    else
        return false
    end
    return true
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:RegisterEvent("CVAR_UPDATE")
events:SetScript("OnEvent", function()
    Refresh()
end)
