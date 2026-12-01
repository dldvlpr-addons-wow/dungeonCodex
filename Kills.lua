local _, ns = ...

-- The bosses killed on this run of a dungeon, kept per character (DungeonCodexCharDB.run) so a /reload keeps them. Going
-- out and back in is the same run. A new one starts in another dungeon, in another copy of the same dungeon (another
-- group's, or one the game reset: its creatures carry another instance id), after the game's "has been reset" message,
-- or after RESET_AFTER seconds outside, the time an empty instance takes to reset.

local RESET_AFTER = 30 * 60

-- The dungeon the player is in, set on every loading screen.
local here

local function Run()
    DungeonCodexCharDB = DungeonCodexCharDB or {}
    local run = DungeonCodexCharDB.run
    if type(run) ~= "table" or type(run.killed) ~= "table" then
        run = { killed = {} }
        DungeonCodexCharDB.run = run
    end
    return run
end

-- A run the player left longer ago than an empty instance lasts.
local function Expired(run)
    return run.leftAt ~= nil and time() - run.leftAt > RESET_AFTER
end

local function Key(name)
    return strlower(strtrim(name or ""))
end

local function Changed()
    ns.OnKillsChanged()
end

local function Dungeon()
    local _, instanceType, _, _, _, _, _, id = GetInstanceInfo()
    if instanceType == "party" or instanceType == "raid" then
        return id
    end
end

local function NewRun(here, zone)
    DungeonCodexCharDB.run = { map = here, zone = zone, killed = {} }
    Changed()
end

-- A boss counts as killed by its creature id (from the encounter's end, from seeing it dead, or crossed out by hand)
-- or by its encounter's name.
ns.Killed = function(mapId, boss)
    local run = Run()
    if run.map ~= mapId or Expired(run) then
        return false
    end
    return (boss.id ~= nil and run.killed[boss.id] == true) or run.killed[Key(boss.name)] == true
end

-- A boss crossed out or brought back by hand (right-click on its pin or its row), on the run of the dungeon shown;
-- a dungeon with no run of its own starts one.
ns.ToggleKilled = function(mapId, boss)
    local killed = ns.Killed(mapId, boss)
    local run = Run()
    if run.map ~= mapId or Expired(run) then
        run = { map = mapId, killed = {} }
        DungeonCodexCharDB.run = run
    end
    run.killed[Key(boss.name)] = nil
    run.killed[boss.id or Key(boss.name)] = not killed or nil
    Changed()
end

local function Mark(key)
    if not here then
        return
    end
    local run = Run()
    if run.map ~= here then
        run = { map = here, killed = {} }
        DungeonCodexCharDB.run = run
    end
    if not run.killed[key] then
        run.killed[key] = true
        Changed()
    end
end

-- The creature ids of the bosses and rares listed for the dungeon the player is in.
local listed = {}

local function ListBosses()
    wipe(listed)
    local encounters = here and DungeonCodexEncounters[here]
    for _, boss in ipairs(encounters and encounters.list or {}) do
        if boss.id then
            listed[boss.id] = true
        end
    end
end

-- A creature the player sees in the dungeon: a listed boss or rare dead under it is marked killed and, when `place`
-- is given, its instance id (the fifth part of its GUID, the same for every creature of one copy of a dungeon) tells
-- a new copy of the dungeon from the run's.
local function See(unit, place)
    local guid = here and UnitGUID(unit)
    if issecretvalue(guid) or not guid then
        return
    end
    local kind, _, _, _, zone, npcId = strsplit("-", guid)
    if kind ~= "Creature" and kind ~= "Vehicle" then
        return
    end
    if place then
        local run = Run()
        if run.map ~= here or (run.zone ~= nil and run.zone ~= zone) then
            NewRun(here, zone)
        elseif run.zone == nil then
            run.zone = zone
        end
    end
    npcId = tonumber(npcId)
    if listed[npcId] then
        local dead = UnitIsDead(unit)
        if not issecretvalue(dead) and dead then
            Mark(npcId)
        end
    end
end

local SEEN = { PLAYER_TARGET_CHANGED = "target", UPDATE_MOUSEOVER_UNIT = "mouseover" }

-- The game's "%s has been reset." as a pattern for its system message.
local resetPattern = "^" .. INSTANCE_RESET_SUCCESS:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", ".+") .. "$"

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:RegisterEvent("ENCOUNTER_END")
events:RegisterEvent("BOSS_KILL")
events:RegisterEvent("NAME_PLATE_UNIT_ADDED")
for event in pairs(SEEN) do
    events:RegisterEvent(event)
end
events:RegisterUnitEvent("UNIT_HEALTH", "target", "mouseover")
events:RegisterEvent("PLAYER_LOGOUT")
events:SetScript("OnEvent", function(_, event, ...)
    if SEEN[event] then
        See(SEEN[event], true)
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        See(..., true)
    elseif event == "UNIT_HEALTH" then
        See(...)
    elseif event == "PLAYER_ENTERING_WORLD" then
        here = Dungeon()
        local run = Run()
        if not here then
            run.leftAt = run.leftAt or time()
        elseif run.map ~= here or Expired(run) then
            NewRun(here, nil)
        else
            run.leftAt = nil
        end
        ListBosses()
    elseif event == "PLAYER_LOGOUT" then
        -- Also on a /reload, which is back long before RESET_AFTER.
        local run = Run()
        run.leftAt = run.leftAt or time()
    elseif event == "CHAT_MSG_SYSTEM" then
        local message = ...
        if not here and not issecretvalue(message) and message:match(resetPattern) then
            NewRun(nil, nil)
        end
    elseif event == "ENCOUNTER_END" then
        local _, name, _, _, success, units = ...
        if not issecretvalue(success) and success == 1 then
            -- Every creature of the encounter, by id: the encounter's name is not always a boss's name.
            if not issecretvalue(units) then
                for _, status in ipairs(units) do
                    if not issecretvalue(status.creatureID) then
                        Mark(status.creatureID)
                    end
                end
            end
            if not issecretvalue(name) and name then
                Mark(Key(name))
            end
        end
    elseif event == "BOSS_KILL" then
        local _, name = ...
        if not issecretvalue(name) and name then
            Mark(Key(name))
        end
    end
end)
