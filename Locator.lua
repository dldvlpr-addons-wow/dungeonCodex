local PIN_TYPE = Enum.SuperTrackingMapPinType.TaxiNode
local TRACK = Enum.SuperTrackingType
local MARKER_ALPHA = { Occluded = 0.6, InRange = 1 }
local ACTIVE_ANCHORS = 6
local FIRST_ANCHORS = 4
local SETTLE, SETTLE_MAX = 0.3, 1.0
-- Before the first position nothing tells which pin a distance belongs to. A distance is taken once it differs from
-- the one the game gave just before the switch and holds still from one frame to the next (STEADY yards plus what
-- MAX_SPEED could move). An acquisition that fails at once makes the next one wait longer (ACQUIRE_STEP, doubling,
-- up to SETTLE_MAX) before it believes a distance.
local ACQUIRE_STEP, STEADY = 0.1, 0.5
-- A switch the game answers within the call itself (the distance jumps by more than SAME_READING) is read in the same
-- frame, as long as no acquisition has failed at once. Until the position is confirmed the next pin follows at once,
-- so up to BURST readings can be taken in one frame.
local BURST = 6
local MOVING_GAP, IDLE_GAP = 0.05, 0.15
-- The game redraws its quest tracker every time the tracked pin changes. A character that has stood still for
-- REST_AFTER seconds therefore gets the next pin only every REST_GAP seconds; a distance that moves by more than
-- REST_DRIFT yards while it stands (a lift, a push: movement the game sends no event for) ends the rest.
local REST_GAP, REST_AFTER, REST_DRIFT = 0.5, 2, 0.2
local MAX_AGE = 1.5
local RATE_SPAN = 2
local TIMEOUT = 0.4
local GATE_MIN, GATE_MAX = 6, 80
local HEIGHT_SLACK = 60
local ACQUIRE_SLACK = 0.6
local UNSURE = 40
local RESIDUAL_GOOD, RESIDUAL_LIMIT = 1.5, 15
local REJECTS_TO_LOSE, MISSES_TO_LOSE = 4, 3
local SAME_READING, SAME_DRIFT = 3, 8
local PIN_CHECK = 0.1
local CONFIRM_WAIT = 2
local MAX_SPEED = 45
local MIN_SPEED = 0.4
local HEADING_SPEED = 1.5
local HEIGHT_SAMPLES = 5
local EXTRAPOLATE = 0.3
local AGE_WEIGHT = 3

local Locator = {}
DungeonCodexLocator = Locator

local driver = CreateFrame("Frame")
driver:Hide()

local running, runningMap = false, nil
local acquiring, acquireStart, acquiredAt, acquireFrom = true, 0, 0, 0
local anchors, ours, pool, deaf, candidates = {}, {}, {}, {}, {}
local rotated, reorderDue = false, false
local current, previous = 1, nil
local pinChecked, pinRefused = false, false
local lastValueAt
local confirmed = false
local interval = 0
local outranked
local switchedAt, lastSwitch = 0, 0
local pending, switchAfter = false, 0
local held
local settle = 0
local switchValue, seenValue, seenAt, answered = 0, nil, 0, false
local stats = { start = 0, switches = 0, answered = 0, readings = 0, delay = 0, lost = 0 }
local fix
local velocityX, velocityY = 0, 0
local heading
local unsure = 0
local heights = {}
local misses, rejects, lastSuccess = 0, 0, 0
local moving, motionSince, quietSince = false, 0, 0
local saved
local blockedUntil = 0

local function Range(anchor, x, y, z)
    local dx, dy, dz = x - anchor.x, y - anchor.y, z - anchor.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function Solve3(a11, a12, a13, a21, a22, a23, a31, a32, a33, b1, b2, b3)
    local c11 = a22 * a33 - a23 * a32
    local c12 = a21 * a33 - a23 * a31
    local c13 = a21 * a32 - a22 * a31
    local det = a11 * c11 - a12 * c12 + a13 * c13
    if det == 0 or det ~= det then
        return
    end

    local x = (b1 * c11 - a12 * (b2 * a33 - a23 * b3) + a13 * (b2 * a32 - a22 * b3)) / det
    local y = (a11 * (b2 * a33 - a23 * b3) - b1 * c12 + a13 * (a21 * b3 - b2 * a31)) / det
    local z = (a11 * (a22 * b3 - b2 * a32) - a12 * (a21 * b3 - b2 * a31) + b1 * c13) / det
    return x, y, z
end

local function Estimate(now)
    local ahead = math.min(now - fix.time, EXTRAPOLATE)
    return fix.x + velocityX * ahead, fix.y + velocityY * ahead, fix.z
end

local function Predict(anchor, now)
    return Range(anchor, Estimate(now))
end

local function ForgetMotion(now)
    velocityX, velocityY = 0, 0
    motionSince, quietSince = now, now
end

local function Round()
    return interval * #anchors
end

local function UpdateVelocity(now)
    if not fix then
        return
    end

    local s11, s12, s22, t1, t2, used = 0, 0, 0, 0, 0, 0
    for _, anchor in ipairs(anchors) do
        local earlier = anchor.earlierTime
        if not anchor.bad and anchor.time and earlier and earlier >= motionSince
            and now - anchor.time <= math.max(MAX_AGE, 1.3 * Round())
            and anchor.time - earlier <= math.max(RATE_SPAN, 1.5 * Round()) and anchor.time > earlier then
            local range = Range(anchor, fix.x, fix.y, fix.z)
            if range > 0 then
                local ux, uy = (fix.x - anchor.x) / range, (fix.y - anchor.y) / range
                local rate = (anchor.distance - anchor.earlier) / (anchor.time - earlier)
                s11, s12, s22 = s11 + ux * ux, s12 + ux * uy, s22 + uy * uy
                t1, t2 = t1 + ux * rate, t2 + uy * rate
                used = used + 1
            end
        end
    end
    local det = s11 * s22 - s12 * s12
    if used < 3 or det < 1e-6 then
        return
    end

    local vx, vy = (t1 * s22 - t2 * s12) / det, (s11 * t2 - s12 * t1) / det
    local speed = math.sqrt(vx * vx + vy * vy)
    if speed > MAX_SPEED or speed < MIN_SPEED then
        velocityX, velocityY = 0, 0
        return
    end
    velocityX, velocityY = vx, vy
    if speed >= HEADING_SPEED then
        heading = math.atan2(vy, vx)
    end
end

local function Prepare(list, now, adjust)
    for _, anchor in ipairs(list) do
        local distance, age = anchor.distance, now - anchor.time
        if adjust and fix and (velocityX ~= 0 or velocityY ~= 0) then
            local range = Range(anchor, fix.x, fix.y, fix.z)
            if range > 0 then
                distance = distance + ((fix.x - anchor.x) * velocityX + (fix.y - anchor.y) * velocityY) / range * age
            end
        end
        anchor.use = distance
        anchor.weight = adjust and 1 / (1 + AGE_WEIGHT * age) or 1
    end
end

local function LinearFix(list)
    local first = list[1]
    local base = first.x * first.x + first.y * first.y + first.z * first.z - first.use * first.use
    local s11, s12, s13, s22, s23, s33, t1, t2, t3 = 0, 0, 0, 0, 0, 0, 0, 0, 0
    for index = 2, #list do
        local anchor = list[index]
        local ax, ay, az = 2 * (anchor.x - first.x), 2 * (anchor.y - first.y), 2 * (anchor.z - first.z)
        local b = anchor.x * anchor.x + anchor.y * anchor.y + anchor.z * anchor.z - anchor.use * anchor.use - base
        s11, s12, s13 = s11 + ax * ax, s12 + ax * ay, s13 + ax * az
        s22, s23, s33 = s22 + ay * ay, s23 + ay * az, s33 + az * az
        t1, t2, t3 = t1 + ax * b, t2 + ay * b, t3 + az * b
    end
    return Solve3(s11, s12, s13, s12, s22, s23, s13, s23, s33, t1, t2, t3)
end

local function Residual(x, y, z, list)
    local sum, weights = 0, 0
    for _, anchor in ipairs(list) do
        local miss = Range(anchor, x, y, z) - anchor.use
        sum, weights = sum + anchor.weight * miss * miss, weights + anchor.weight
    end
    return math.sqrt(sum / weights)
end

local function Refine(x, y, z, list)
    for _ = 1, 3 do
        local s11, s12, s13, s22, s23, s33, t1, t2, t3 = 0, 0, 0, 0, 0, 0, 0, 0, 0
        for _, anchor in ipairs(list) do
            local dx, dy, dz = x - anchor.x, y - anchor.y, z - anchor.z
            local range = math.sqrt(dx * dx + dy * dy + dz * dz)
            if range > 0 then
                local weight = anchor.weight
                local ux, uy, uz = dx / range, dy / range, dz / range
                local miss = range - anchor.use
                s11, s12, s13 = s11 + weight * ux * ux, s12 + weight * ux * uy, s13 + weight * ux * uz
                s22, s23, s33 = s22 + weight * uy * uy, s23 + weight * uy * uz, s33 + weight * uz * uz
                t1, t2, t3 = t1 - weight * ux * miss, t2 - weight * uy * miss, t3 - weight * uz * miss
            end
        end
        local stepX, stepY, stepZ = Solve3(s11, s12, s13, s12, s22, s23, s13, s23, s33, t1, t2, t3)
        if not stepX then
            break
        end
        x, y, z = x + stepX, y + stepY, z + stepZ
    end
    return x, y, z, Residual(x, y, z, list)
end

local function Median(values)
    local sorted = {}
    for index, value in ipairs(values) do
        sorted[index] = value
    end
    table.sort(sorted)
    return sorted[math.ceil(#sorted / 2)]
end

local function Accept(x, y, z, residual, count, now)
    heights[#heights + 1] = z
    if #heights > HEIGHT_SAMPLES then
        table.remove(heights, 1)
    end

    fix = { x = x, y = y, z = z, height = Median(heights), time = now, residual = residual, count = count }
    rejects = 0
    if count > 4 and residual < RESIDUAL_GOOD then
        unsure = unsure > 1 and unsure * 0.5 or 0
        confirmed = true
    elseif now - acquiredAt > CONFIRM_WAIT then
        confirmed = true
    end
    if confirmed and not stats.first then
        stats.first = now - stats.start
    end
end

local function Gather(now, maxAge, since)
    local list = {}
    for _, anchor in ipairs(anchors) do
        if not anchor.bad and anchor.time and now - anchor.time <= maxAge and anchor.time >= since then
            list[#list + 1] = anchor
        end
    end
    return list
end

local function Solve(now)
    if acquiring then
        local list = Gather(now, FIRST_ANCHORS * (settle + 0.15) + ACQUIRE_SLACK, acquireStart)
        if #list < FIRST_ANCHORS then
            return
        end
        Prepare(list, now, false)
        local x, y, z = LinearFix(list)
        if not x then
            return
        end
        if #list > 4 then
            x, y, z = Refine(x, y, z, list)
        end
        for index = #heights, 1, -1 do
            heights[index] = nil
        end
        -- The readings of the acquisition were taken moving as the character moves now, so they give the speed too.
        velocityX, velocityY, quietSince = 0, 0, now
        acquiring, acquiredAt, unsure, confirmed = false, now, UNSURE, false
        reorderDue = rotated
        Accept(x, y, z, Residual(x, y, z, list), #list, now)
        return
    end

    local list = Gather(now, math.max(MAX_AGE, 1.3 * Round()), 0)
    if #list < 4 then
        return
    end
    UpdateVelocity(now)
    Prepare(list, now, true)
    local startX, startY, startZ = Estimate(now)
    local x, y, z, residual = Refine(startX, startY, startZ, list)
    if residual <= RESIDUAL_LIMIT + unsure * 0.5 then
        Accept(x, y, z, residual, #list, now)
    else
        rejects = rejects + 1
    end
end

local function GoodAnchors()
    local count = 0
    for _, anchor in ipairs(anchors) do
        if not anchor.bad then
            count = count + 1
        end
    end
    return count
end

local function InFirstRound(index)
    local seen = 0
    for offset = 0, #anchors - 1 do
        local candidate = (acquireFrom + offset) % #anchors + 1
        if not anchors[candidate].bad then
            seen = seen + 1
            if candidate == index then
                return seen <= FIRST_ANCHORS
            end
        end
    end
    return false
end

local function NextAnchor()
    local index = current
    for _ = 1, #anchors do
        index = index % #anchors + 1
        if not anchors[index].bad and (not acquiring or InFirstRound(index)) then
            return index
        end
    end
    return current
end

local function NewAnchor(id)
    local node = DungeonCodexAnchors.nodes[id]
    return { id = id, x = node[1], y = node[2], z = node[3], misses = 0 }
end

local function Replace(index, alone)
    if #pool == 0 then
        return false
    end

    local old = anchors[index]
    anchors[index] = NewAnchor(table.remove(pool, 1))
    if alone then
        deaf[old.id] = true
    else
        pool[#pool + 1] = old.id
        rotated = true
    end
    if previous == old then
        previous = nil
    end
    return true
end

local function Reorder()
    local kept, list = {}, {}
    for _, anchor in ipairs(anchors) do
        kept[anchor.id] = anchor
    end
    for _, id in ipairs(candidates) do
        if not deaf[id] then
            list[#list + 1] = id
        end
    end
    for _, id in ipairs(candidates) do
        if deaf[id] then
            list[#list + 1] = id
        end
    end

    local was = anchors[current].id
    anchors, pool, current = {}, {}, 0
    for index, id in ipairs(list) do
        if index <= ACTIVE_ANCHORS then
            anchors[index] = kept[id] or NewAnchor(id)
            if id == was then
                current = index
            end
        else
            pool[#pool + 1] = id
        end
    end
    rotated, reorderDue = false, false
end

local function PinRefused(anchor)
    local kind, id = C_SuperTrack.GetSuperTrackedMapPin()
    if id ~= nil and not (kind == PIN_TYPE and id == anchor.id) then
        return true
    end

    local top = C_SuperTrack.GetHighestPrioritySuperTrackingType()
    outranked = top ~= nil and top ~= TRACK.MapPin and top or nil
    return outranked ~= nil
end

-- The distance to the tracked pin, or nil while the game keeps it secret (nothing can be read then).
local function ReadDistance()
    local distance = C_Navigation.GetDistance()
    if issecretvalue(distance) then
        return nil
    end
    return distance
end

local function Switch(index, now)
    previous = anchors[current]
    current = index
    pending, pinChecked, pinRefused, held = false, false, false, nil
    local before = ReadDistance()
    C_SuperTrack.SetSuperTrackedMapPin(PIN_TYPE, anchors[index].id)
    local after = ReadDistance()
    switchValue, seenValue, seenAt = before or 0, after, now
    local jumped = before ~= nil and after ~= nil and after > 0 and math.abs(after - before) > SAME_READING
    answered = jumped and settle == 0
    stats.switches = stats.switches + 1
    if jumped then
        stats.answered = stats.answered + 1
    end
    switchedAt, lastSwitch = now, now
end

local function Lose(now)
    if now - acquiredAt < 2 then
        settle = math.min(math.max(settle * 2, ACQUIRE_STEP), SETTLE_MAX)
        acquireFrom = (acquireFrom + 1) % #anchors
    else
        settle = 0
    end
    stats.lost = stats.lost + 1
    -- What was read before is not to be trusted any more: the new acquisition starts from fresh readings only.
    for _, anchor in ipairs(anchors) do
        anchor.distance, anchor.time, anchor.earlier, anchor.earlierTime = nil, nil, nil, nil
    end
    acquiring, acquireStart, confirmed = true, now, false
    misses, rejects = 0, 0
    ForgetMotion(now)
end

local function Store(anchor, distance, now)
    if anchor.time and anchor.time >= motionSince then
        anchor.earlier, anchor.earlierTime = anchor.distance, anchor.time
    else
        anchor.earlier, anchor.earlierTime = nil, nil
    end
    anchor.distance, anchor.time, anchor.misses = distance, now, 0
    if lastValueAt and now - lastValueAt < 1 then
        interval = interval > 0 and interval + 0.25 * (now - lastValueAt - interval) or now - lastValueAt
    end
    lastValueAt = now
    misses, lastSuccess = 0, now
end

local function Missed(anchor, now)
    if anchor.misses == 0 then
        anchor.missedAt = now
    end
    anchor.misses = anchor.misses + 1
    misses = misses + 1
    if anchor.misses >= 2 then
        local alone = lastSuccess > anchor.missedAt
        if alone or acquiring then
            if Replace(current, alone) then
                misses = 0
                return
            elseif alone and GoodAnchors() > 4 then
                anchor.bad = true
                misses = 0
                return
            end
            anchor.misses = 0
        end
    end
    if not acquiring and misses >= MISSES_TO_LOSE then
        Lose(now)
    end
end

local function Step(now)
    if pending then
        if now >= switchAfter then
            Switch(NextAnchor(), now)
            return answered
        elseif held then
            local distance = ReadDistance()
            if distance and distance > 0 and math.abs(distance - held) > REST_DRIFT then
                held, quietSince = nil, now
                switchAfter = math.min(switchAfter, lastSwitch + IDLE_GAP)
            end
        end
        return
    end

    local anchor = anchors[current]
    local distance = ReadDistance()
    if not distance then
        blockedUntil = now + 2
        return
    end

    local waited = now - switchedAt
    local other = previous ~= anchor and previous or nil
    local outcome
    if not pinChecked and waited >= PIN_CHECK then
        pinChecked, pinRefused = true, PinRefused(anchor)
    end
    if pinRefused then
        outcome = "miss"
        if outranked then
            blockedUntil = now + 1
        end
    elseif acquiring or not fix then
        local steady = seenValue ~= nil and math.abs(distance - seenValue) <= STEADY + MAX_SPEED * (now - seenAt)
        seenValue, seenAt = distance, now
        if distance > 0 and (answered or waited >= settle) then
            local unchanged = switchValue > 0 and math.abs(distance - switchValue) <= SAME_READING + SAME_DRIFT * waited
            if answered or (steady and not unchanged) then
                outcome = "reading"
            elseif waited >= settle + TIMEOUT then
                outcome = "miss"
            end
        elseif waited >= settle + TIMEOUT then
            outcome = "miss"
        end
    else
        local wait = math.max(SETTLE, settle)
        local expected = Predict(anchor, now)
        local gate = math.min(GATE_MAX, GATE_MIN + unsure + 3 * fix.residual + 15 * (now - fix.time))
            + HEIGHT_SLACK * math.abs(fix.z - anchor.z) / expected
        local elsewhere = other and Predict(other, now)
        if distance > 0 and math.abs(distance - expected) <= gate then
            if answered or not elsewhere or math.abs(elsewhere - expected) > 2 * gate or waited >= wait then
                outcome = "reading"
            end
        elseif distance > 0 and waited >= wait and not (elsewhere and math.abs(distance - elsewhere) <= gate) then
            Lose(now)
            lastValueAt = nil
            outcome = "lost"
        elseif waited >= TIMEOUT then
            outcome = "miss"
        end
    end
    if not outcome then
        return
    end

    if outcome == "reading" then
        if anchor.time and anchor.time >= quietSince and math.abs(distance - anchor.distance) > REST_DRIFT then
            quietSince = now
        end
        stats.readings, stats.delay = stats.readings + 1, stats.delay + waited
        Store(anchor, distance, now)
        Solve(now)
        if not acquiring and rejects >= REJECTS_TO_LOSE then
            Lose(now)
        end
        if reorderDue and not acquiring then
            Reorder()
        end
    elseif outcome == "miss" then
        Missed(anchor, now)
    end

    pending = true
    local busy = moving or acquiring or velocityX ~= 0 or velocityY ~= 0
    local resting = not busy and now - quietSince >= REST_AFTER
    if acquiring or not confirmed then
        switchAfter = now
    else
        switchAfter = math.max(now, lastSwitch + (busy and MOVING_GAP or resting and REST_GAP or IDLE_GAP))
    end
    held = resting and outcome == "reading" and distance or nil
    if now >= switchAfter then
        Switch(NextAnchor(), now)
        return answered
    end
end

-- The one place where an error is caught. A fault in a step is reported once, through the game's error handler like
-- any other Lua error, and the locator tries again a second later instead of failing in every frame.
local reported = false

driver:SetScript("OnUpdate", function()
    local now = GetTime()
    if now < blockedUntil then
        return
    end
    for _ = 1, BURST do
        local ok, again = pcall(Step, now)
        if not ok then
            blockedUntil = now + 1
            if not reported then
                reported = true
                geterrorhandler()(again)
            end
            return
        end
        if not again or now < blockedUntil then
            return
        end
    end
end)

local motion = CreateFrame("Frame")
motion:RegisterEvent("PLAYER_STARTED_MOVING")
motion:RegisterEvent("PLAYER_STOPPED_MOVING")
-- A character that sets off stood where the position is: the range of every pin from there counts as a reading taken
-- the moment it set off, so the first readings on the way already give the speed.
local function SetOff(now)
    local x, y, z = Estimate(now)
    for _, anchor in ipairs(anchors) do
        if not anchor.bad then
            anchor.distance, anchor.time, anchor.earlier, anchor.earlierTime = Range(anchor, x, y, z), now, nil, nil
        end
    end
end

-- A character that stops is where the speed carried it: every reading taken on the way is moved there, so the
-- position stops with the character instead of settling over the next round of pins.
local function Halt(now)
    local x, y, z = Estimate(now)
    local window = math.max(MAX_AGE, 1.3 * Round())
    for _, anchor in ipairs(anchors) do
        if not anchor.bad and anchor.time and anchor.time >= motionSince and now - anchor.time <= window then
            local range = Range(anchor, fix.x, fix.y, fix.z)
            if range > 0 then
                local along = ((fix.x - anchor.x) * velocityX + (fix.y - anchor.y) * velocityY) / range
                anchor.distance = anchor.distance + along * (now - anchor.time)
                -- Dated a moment before the stop, so that no speed is ever worked out from a moved reading.
                anchor.time, anchor.earlier, anchor.earlierTime = now - 0.001, nil, nil
            end
        end
    end
    fix.x, fix.y, fix.z, fix.time = x, y, z, now
end

motion:SetScript("OnEvent", function(_, event)
    local now = GetTime()
    local starting = event == "PLAYER_STARTED_MOVING"
    if running and fix and confirmed and not acquiring then
        if starting and not moving and velocityX == 0 and velocityY == 0 then
            SetOff(now)
        elseif not starting and moving and (velocityX ~= 0 or velocityY ~= 0) then
            Halt(now)
        end
    end
    moving = starting
    ForgetMotion(now)
    if moving then
        switchAfter = math.min(switchAfter, lastSwitch + MOVING_GAP)
    end
end)

-- The game sets the navigation marker's alpha again in every frame, from a table of alphas per state of the marker;
-- only that table hides it.
local function ShowMarker(shown)
    for name, alpha in pairs(MARKER_ALPHA) do
        SuperTrackedFrame:SetTargetAlphaForState(Enum.NavigationState[name], shown and alpha or 0)
    end
end

-- What the player had tracked before the locator took over its pin: each kind that was set, with how to tell that it
-- still is and how to set it again, and the kind that was on top.
local function Remember()
    local track = C_SuperTrack
    local state = { entries = {}, active = track.GetHighestPrioritySuperTrackingType() }
    local function keep(kind, isSet, set)
        state.entries[#state.entries + 1] = { kind = kind, isSet = isSet, set = set }
    end

    local quest = track.GetSuperTrackedQuestID()
    if quest and quest ~= 0 then
        keep(TRACK.Quest, function()
            return track.GetSuperTrackedQuestID() == quest
        end, function()
            track.SetSuperTrackedQuestID(quest)
        end)
    end
    if track.IsSuperTrackingUserWaypoint() then
        keep(TRACK.UserWaypoint, track.IsSuperTrackingUserWaypoint, function()
            track.SetSuperTrackedUserWaypoint(true)
        end)
    end
    local contentType, contentId = track.GetSuperTrackedContent()
    if contentType ~= nil and contentId ~= nil then
        keep(TRACK.Content, function()
            local nowType, nowId = track.GetSuperTrackedContent()
            return nowType == contentType and nowId == contentId
        end, function()
            track.SetSuperTrackedContent(contentType, contentId)
        end)
    end
    local vignette = track.GetSuperTrackedVignette()
    if vignette then
        keep(TRACK.Vignette, function()
            return track.GetSuperTrackedVignette() == vignette
        end, function()
            track.SetSuperTrackedVignette(vignette)
        end)
    end
    local kind, id = track.GetSuperTrackedMapPin()
    if kind ~= nil and id ~= nil and not (kind == PIN_TYPE and ours[id]) then
        keep(TRACK.MapPin, function()
            local nowKind, nowId = track.GetSuperTrackedMapPin()
            return nowKind == kind and nowId == id
        end, function()
            track.SetSuperTrackedMapPin(kind, id)
        end)
    end
    return state
end

-- Gives back what Remember kept: the locator's pin goes, everything else that is no longer set is set again, the kind
-- that was on top last, so that it is on top again.
local function Restore(state)
    local kind, id = C_SuperTrack.GetSuperTrackedMapPin()
    if kind == PIN_TYPE and ours[id] then
        C_SuperTrack.ClearSuperTrackedMapPin()
    end
    if not state then
        return
    end

    local last
    for _, entry in ipairs(state.entries) do
        if entry.kind == state.active then
            last = entry
        elseif not entry.isSet() then
            entry.set()
        end
    end
    if last and not last.isSet() then
        last.set()
    end
end

function Locator.IsRunning()
    return running
end

function Locator.Start(mapId)
    if running and runningMap == mapId then
        return true
    end
    if running then
        Locator.Stop()
    end

    local nodes = DungeonCodexAnchors.nodes
    local order, late = {}, {}
    for _, id in ipairs(DungeonCodexAnchors.maps[mapId] or DungeonCodexAnchors.fallback) do
        if nodes[id] then
            if deaf[id] then
                late[#late + 1] = id
            else
                order[#order + 1] = id
            end
        end
    end
    for _, id in ipairs(late) do
        order[#order + 1] = id
    end
    if #order < 4 then
        return false
    end

    anchors, ours, pool, candidates = {}, {}, {}, order
    rotated, reorderDue, confirmed, lastValueAt, interval, outranked = false, false, false, nil, 0, nil
    for index, id in ipairs(order) do
        ours[id] = true
        if index <= ACTIVE_ANCHORS then
            anchors[index] = NewAnchor(id)
        else
            pool[#pool + 1] = id
        end
    end
    saved = Remember()
    ShowMarker(false)

    local now = GetTime()
    running, runningMap = true, mapId
    acquiring, acquireStart, acquiredAt, acquireFrom, settle = true, now, 0, 0, 0
    stats = { start = now, switches = 0, answered = 0, readings = 0, delay = 0, lost = 0 }
    fix, heading, unsure, pending, blockedUntil = nil, nil, 0, false, 0
    misses, rejects, lastSuccess = 0, 0, 0
    ForgetMotion(now)
    for index = #heights, 1, -1 do
        heights[index] = nil
    end
    current, previous = 1, nil
    driver:Show()
    Switch(1, now)
    return true
end

function Locator.Stop()
    if not running then
        return
    end

    running, runningMap = false, nil
    driver:Hide()
    fix = nil
    stats.stop = GetTime()
    Restore(saved)
    saved = nil
    ShowMarker(true)
end

-- How the locator has done since it last started, for /codex stats.
function Locator.Stats()
    local finish = running and GetTime() or stats.stop or GetTime()
    return {
        running = running,
        seconds = finish - stats.start,
        switches = stats.switches,
        answered = stats.answered,
        readings = stats.readings,
        delay = stats.readings > 0 and stats.delay / stats.readings or nil,
        first = stats.first,
        lost = stats.lost,
    }
end

function Locator.Get()
    if not running or not fix or not confirmed then
        return
    end

    local now = GetTime()
    local x, y = Estimate(now)
    return x, y, fix.height, heading, now - fix.time, math.sqrt(velocityX * velocityX + velocityY * velocityY), fix.residual
end
