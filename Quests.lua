local _, ns = ...

-- The player's quests for the dungeon shown, in a panel against the right side of the map window: the quests the
-- quest log files under that dungeon's header, each with its objectives. A click opens the quest in the game's log.
-- /codex quests turns the panel on or off.

local WIDTH, PAD, GAP = 250, 10, 8

local panel, heading, rows = nil, nil, {}

-- "The Deadmines" and "Deadmines" are the same header.
local function Key(name)
    return (strlower(strtrim(name or "")):gsub("^the ", ""))
end

-- The quests under the header named like the dungeon, in log order.
local function DungeonQuests(name)
    local wanted, under, result = Key(name), false, {}
    for index = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(index)
        if info then
            if info.isHeader then
                under = Key(info.title) == wanted
            elseif under and not info.isHidden and info.questID then
                result[#result + 1] = info
            end
        end
    end
    return result
end

local function Describe(info)
    local done = C_QuestLog.IsComplete(info.questID)
    local lines = { (done and "|cff73ff80" or "|cffffd100") .. info.title .. "|r" }
    for _, objective in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
        if objective.text and objective.text ~= "" then
            lines[#lines + 1] = (objective.finished and "|cff8a8577" or "|cffd8d2c6") .. "  - " .. objective.text .. "|r"
        end
    end
    if done then
        lines[#lines + 1] = "|cff73ff80  Ready to hand in|r"
    end
    return table.concat(lines, "\n")
end

local function OpenInLog(row)
    if row.questID and QuestMapFrame_OpenToQuestDetails and not InCombatLockdown() then
        QuestMapFrame_OpenToQuestDetails(row.questID)
    end
end

local function Row(index)
    local row = rows[index]
    if not row then
        row = CreateFrame("Button", nil, panel)
        row:SetWidth(WIDTH - 2 * PAD)
        row.text = ns.Text(row, 12)
        row.text:SetPoint("TOPLEFT")
        row.text:SetWidth(WIDTH - 2 * PAD)
        row.text:SetJustifyV("TOP")
        local glow = row:CreateTexture(nil, "HIGHLIGHT")
        glow:SetAllPoints()
        glow:SetColorTexture(1, 1, 1, 0.06)
        row:SetScript("OnClick", OpenInLog)
        rows[index] = row
    end
    return row
end

local function Build()
    panel = CreateFrame("Frame", nil, DungeonCodexFrame)
    ns.Dress(panel, ns.C.panel, ns.C.panelEdge, 3, ns.C.panelOuter)
    panel:SetWidth(WIDTH)
    panel:SetPoint("TOPLEFT", DungeonCodexFrame, "TOPRIGHT", 4, 0)
    heading = ns.Heading(panel, 14, "Quests")
    heading:SetPoint("TOPLEFT", PAD, -PAD)
    heading.rule:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -3)
    heading.rule:SetWidth(WIDTH - 2 * PAD)
end

ns.RefreshQuests = function()
    if not (DungeonCodexFrame and DungeonCodexFrame:IsShown()) then
        return
    end
    local map = ns.mapId and DungeonCodexData[ns.mapId]
    local quests = (map and DungeonCodexDB.quests ~= false) and DungeonQuests(map.name) or {}
    if #quests == 0 then
        if panel then
            panel:Hide()
        end
        return
    end

    if not panel then
        Build()
    end
    local y = PAD + heading:GetStringHeight() + GAP
    for index, info in ipairs(quests) do
        local row = Row(index)
        row.questID = info.questID
        row.text:SetText(Describe(info))
        row:SetHeight(row.text:GetStringHeight())
        row:SetPoint("TOPLEFT", PAD, -y)
        row:Show()
        y = y + row:GetHeight() + GAP
    end
    for index = #quests + 1, #rows do
        rows[index]:Hide()
    end
    panel:SetHeight(y + PAD - GAP)
    panel:Show()
end

ns.ToggleQuests = function()
    DungeonCodexDB.quests = DungeonCodexDB.quests == false
    ns.RefreshQuests()
end

local events = CreateFrame("Frame")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:SetScript("OnEvent", ns.RefreshQuests)
