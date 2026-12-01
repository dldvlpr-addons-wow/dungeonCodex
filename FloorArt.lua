local _, ns = ...

-- Blizzard's own illustrated dungeon maps in place of the drawn plan, from FloorArtData.lua. Dungeons not listed there
-- keep their drawing.
-- A floor is drawn as COLUMNS by ROWS tiles of TILE pixels, of which the top left MAP_W by MAP_H is the map.
local COLUMNS, ROWS, TILE = 4, 3, 256
local MAP_W, MAP_H = 1002, 668

local cache = {}

-- A function from a point of the floor's map (0 to 1 across, 0 to 1 down) to plan pixels.
-- A floor fitted by hand (ForeverArtData.lua) gives x and y as a + b * u + c * v instead of edges.
local function FloorToPlan(floor, map)
    local t, fx, fy = map.w2p, floor.x, floor.y
    return function(u, v)
        local x, y
        if fx then
            x, y = fx[1] + fx[2] * u + fx[3] * v, fy[1] + fy[2] * u + fy[3] * v
        else
            x = floor.north - v * (floor.north - floor.south)
            y = floor.west - u * (floor.west - floor.east)
        end
        return t[1] * x + t[2] * y + t[3], t[4] * x + t[5] * y + t[6]
    end
end

-- One tile as the canvas draws it: the file, its rectangle in plan pixels, and the texture corners that land on the
-- rectangle's upper left, lower left, upper right and lower right, since the plan may turn the map. The texture's
-- right and bottom edges are at texRight and texBottom (1 when not given).
local function Tile(file, toPlan, u0, v0, u1, v1, texRight, texBottom)
    local corners = {}
    local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
    for _, s in ipairs({ 0, 1 }) do
        for _, t in ipairs({ 0, 1 }) do
            local x, y = toPlan(s == 0 and u0 or u1, t == 0 and v0 or v1)
            corners[#corners + 1] = { x, y, s * (texRight or 1), t * (texBottom or 1) }
            left, top, right, bottom = math.min(left, x), math.min(top, y), math.max(right, x), math.max(bottom, y)
        end
    end

    local width, height = right - left, bottom - top
    local coords = {}
    for _, corner in ipairs(corners) do
        local onRight, onBottom = corner[1] - left > width / 2, corner[2] - top > height / 2
        local slot = (onRight and 4 or 0) + (onBottom and 2 or 0)
        coords[slot + 1], coords[slot + 2] = corner[3], corner[4]
    end
    return { file, left, top, width, height, coords }
end

local function FloorTiles(floor, map)
    local toPlan = FloorToPlan(floor, map)
    local stepU, stepV = TILE / MAP_W, TILE / MAP_H
    local tiles = {}
    if floor.file then
        tiles[1] = Tile(floor.file, toPlan, 0, 0, 1, 1, floor.texRight, floor.texBottom)
    else
        for row = 0, ROWS - 1 do
            for column = 0, COLUMNS - 1 do
                local file = floor.tiles[row * COLUMNS + column + 1]
                tiles[#tiles + 1] = Tile(file, toPlan, column * stepU, row * stepV, (column + 1) * stepU, (row + 1) * stepV)
            end
        end
    end

    local x1, y1 = toPlan(0, 0)
    local x2, y2 = toPlan(1, 1)
    return {
        tiles = tiles,
        left = math.min(x1, x2), top = math.min(y1, y2), right = math.max(x1, x2), bottom = math.max(y1, y2),
    }
end

local function OnPicture(floor, x, y)
    return x >= floor.left and x <= floor.right and y >= floor.top and y <= floor.bottom
end

local function Inside(floor, group)
    local box = group.box
    return box ~= nil and OnPicture(floor, box[1] + box[3] / 2, box[2] + box[4] / 2)
end

-- Whether the floor shows the room: the floor Blizzard pairs the room with, or one of them for a room on several
-- floors (a hall or a stair between them). A room without a pairing, such as a building around the dungeon, is on
-- every floor whose picture holds the spot, or the room's middle when no spot is given.
local function Shows(art, index, roomIndex, group, x, y)
    local paired = art.rooms and art.rooms[roomIndex]
    if type(paired) == "table" then
        for _, floor in ipairs(paired) do
            if floor == index then
                return true
            end
        end
        return false
    elseif paired then
        return paired == index
    elseif x then
        return OnPicture(art.floors[index], x, y)
    end
    return Inside(art.floors[index], group)
end

-- How many rooms of each level, and of all levels (0), each floor shows.
local function RoomCounts(art, map)
    local counts = {}
    for index in ipairs(art.floors) do
        local count = { [0] = 0 }
        for roomIndex, group in ipairs(map.groups) do
            if Shows(art, index, roomIndex, group) then
                local lvl = group.levels[1]
                count[lvl] = (count[lvl] or 0) + 1
                count[0] = count[0] + 1
            end
        end
        counts[index] = count
    end
    return counts
end

-- The floors of a dungeon, each with its tiles and its rectangle in plan pixels, and the rooms each holds; or nil
-- when the dungeon keeps its drawing. Only one floor is shown at a time, as on Blizzard's own map, since each picture
-- carries its own frame.
ns.FloorArt = function(instanceId, map)
    local known = ns.FloorArtData[instanceId]
    if not known then
        return
    end
    if not cache[instanceId] then
        local art = { floors = {}, rooms = known.rooms, names = known.names or {} }
        for index, floor in ipairs(known.floors) do
            art.floors[index] = FloorTiles(floor, map)
        end
        art.counts = RoomCounts(art, map)
        cache[instanceId] = art
    end
    return cache[instanceId]
end

-- A floor's name in the floor menu: Blizzard's, the dungeon's own for a dungeon of one floor, else its number.
ns.FloorName = function(art, map, index)
    return art.names[index] or (#art.floors == 1 and map.name) or ("Floor " .. index)
end

-- Of the floors that pass, the one that holds most rooms of the level (0: of all levels).
local function Most(art, lvl, passes)
    local best, bestCount
    for index, count in ipairs(art.counts) do
        local held = count[lvl] or 0
        if passes(index) and (not best or held > bestCount) then
            best, bestCount = index, held
        end
    end
    return best
end

-- The floor that shows most rooms of an area the game names, for a player whose position is not known; nil where no
-- room of a floor carries the name.
ns.FloorForArea = function(art, map, area)
    art.areaFloors = art.areaFloors or {}
    if art.areaFloors[area] == nil then
        local best, bestCount = false, 0
        for index in ipairs(art.floors) do
            local count = 0
            for roomIndex, group in ipairs(map.groups) do
                if group.area == area and Shows(art, index, roomIndex, group) then
                    count = count + 1
                end
            end
            if count > bestCount then
                best, bestCount = index, count
            end
        end
        art.areaFloors[area] = best
    end
    return art.areaFloors[area] or nil
end

-- The floor shown for a level picked by hand, or while the player's position is unknown.
ns.FloorForLevel = function(art, lvl)
    return Most(art, lvl, function()
        return true
    end)
end

-- The floor of a spot in the room: the floor that shows the room; where several do, `current` when it is one of them
-- (so a stair between two floors does not flip the picture), else the one that shows more of the level's rooms. Nil
-- where none does.
ns.FloorForRoom = function(art, map, roomIndex, lvl, x, y, current)
    local group = map.groups[roomIndex]
    local function passes(index)
        return Shows(art, index, roomIndex, group, x, y)
    end
    if current and art.floors[current] and passes(current) then
        return current
    end
    return Most(art, lvl, passes)
end

-- The floor shown while the player is out of every room, on open ground such as the cove: the floor whose rectangle
-- holds the place, or, where two do, the one whose middle is nearer. Floors that cover the same ground keep the floor
-- shown now. Nil off every floor.
ns.FloorForPoint = function(art, x, y, current)
    local best, bestDistance
    for index, floor in ipairs(art.floors) do
        if OnPicture(floor, x, y) then
            local dx, dy = x - (floor.left + floor.right) / 2, y - (floor.top + floor.bottom) / 2
            local distance = dx * dx + dy * dy
            local tie = best and math.abs(distance - bestDistance) < 1
            if not best or (distance < bestDistance and not tie) or (tie and index == current) then
                best, bestDistance = index, distance
            end
        end
    end
    return best
end

local function OnLevel(group, lvl)
    for _, groupLevel in ipairs(group.levels) do
        if groupLevel == lvl then
            return true
        end
    end
    return false
end

-- Whether the spot is in the room's box, turned by the room's rotation as the locator's room test turns it.
local function InBox(group, x, y)
    local box = group.box
    if not box then
        return false
    end
    local halfW, halfH = box[3] / 2, box[4] / 2
    local dx, dy = x - (box[1] + halfW), y - (box[2] + halfH)
    if group.r then
        local angle = math.rad(group.r)
        local cos, sin = math.cos(angle), math.sin(angle)
        dx, dy = dx * cos + dy * sin, dy * cos - dx * sin
    end
    return math.abs(dx) <= halfW and math.abs(dy) <= halfH
end

-- The smallest room around the spot, of the level when there is one.
local function RoomAround(map, x, y, lvl)
    local found, foundArea
    for roomIndex, group in ipairs(map.groups) do
        if InBox(group, x, y) and (not lvl or OnLevel(group, lvl)) then
            local box = group.box
            local area = box[3] * box[4]
            if not found or area < foundArea then
                found, foundArea = roomIndex, area
            end
        end
    end
    return found
end

-- The floor of a spot on the plan, such as a boss, given the levels it may be on: by the rooms around it, level by
-- level, or, where they give none, the floor of the place.
ns.FloorForSpot = function(art, map, x, y, levels)
    for _, lvl in ipairs(levels and #levels > 0 and levels or { false }) do
        local room = RoomAround(map, x, y, lvl)
        local floor = room and ns.FloorForRoom(art, map, room, lvl or 0, x, y)
        if floor then
            return floor
        end
    end
    return ns.FloorForPoint(art, x, y)
end

-- A boss's floor and its place in plan pixels on the pictures: where Blizzard's own map pins it (its skull painted on
-- the picture), else its floor there with its own spot, else its spot's floor. Nil for a boss with no place.
ns.BossPlace = function(instanceId, art, map, boss)
    local pins = ns.FloorArtBosses[instanceId]
    local pin = pins and boss.id and pins[boss.id]
    if pin and pin[2] then
        local floor = ns.FloorArtData[instanceId].floors[pin[1]]
        return pin[1], FloorToPlan(floor, map)(pin[2] / MAP_W, pin[3] / MAP_H)
    elseif not boss.x then
        return
    elseif pin then
        return pin[1], boss.x, boss.y
    end
    local floors = ns.BossFloors[instanceId]
    local floor = floors and floors[boss.id] or ns.FloorForSpot(art, map, boss.x, boss.y, boss.levels)
    return floor, boss.x, boss.y
end

-- A portal's floor and its place in plan pixels: the swirl painted for it where there is one, otherwise the spot the
-- plan gives it. No floor for a portal that is not shown or whose spot is off every picture.
ns.PortalPlace = function(instanceId, art, map, index)
    local swirls = ns.FloorArtPortals[instanceId]
    local swirl = swirls and swirls[index]
    if swirl == false then
        return
    elseif swirl then
        local floor = ns.FloorArtData[instanceId].floors[swirl[1]]
        return swirl[1], FloorToPlan(floor, map)(swirl[2] / MAP_W, swirl[3] / MAP_H)
    end
    local lvl, x, y = unpack(map.portals[index])
    return ns.FloorForSpot(art, map, x, y, lvl > 0 and { lvl } or nil), x, y
end
