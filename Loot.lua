local _, ns = ...

local SITE = "https://www.wowhead.com/forever/"
local GUIDE = DungeonCodexGuide
local LINK_BUTTON = 250
local BOSS_ROW, BOSS_STEP = 26, 28
local LOOT_ICON, LOOT_STEP = 30, 36
local HEAD, HEAD_SIZE, HEAD_MIN = 36, 15, 11
-- The loot box's bottom: the count line, its margin and clear space above it.
local LOOT_FOOT = 32
local LOOT_MIN = HEAD + 3 * LOOT_STEP + LOOT_FOOT
local BOSS_ICON = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8"
local RARE_ICON = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1"
local UNKNOWN_ICON = 134400
local RING = "Interface\\EncounterJournal\\UI-EncounterJournalTextures"
local RARE_NAME = { 0.78, 0.82, 0.92 }

local GetItemInfo, GetItemInfoInstant, GetItemQualityColor = C_Item.GetItemInfo, C_Item.GetItemInfoInstant,
    C_Item.GetItemQualityColor

local urlBox
local info, guideButton, gearButton
local column, bossBox, lootBox, emptyText
local bossRows, lootRows = {}, {}
local BossRow, LootRow
local bossShown, lootShown = 0, 0
local shownMap, encounters, selected, byHand
local bossOffset, lootOffset = 0, 0
local header, headerHover, linkButton, lootCount
local refreshQueued = false
local view = "map"
-- The pages' names, which the window's title shows in place of the dungeon's while they are open.
local PAGES = { info = "Wowhead guide", settings = "Settings" }

local function ShowUrl(url)
    if not urlBox then
        urlBox = CreateFrame("Frame", "DungeonCodexUrlBox", UIParent, "BackdropTemplate")
        urlBox:SetSize(470, 78)
        urlBox:SetPoint("CENTER", 0, 140)
        urlBox:SetFrameStrata("DIALOG")
        urlBox:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 }
        })
        urlBox:SetBackdropColor(0.06, 0.06, 0.07, 0.97)
        urlBox:EnableMouse(true)
        local text = urlBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("TOP", 0, -12)
        text:SetText("Wowhead link: press Ctrl+C to copy it, Escape to close")
        local edit = CreateFrame("EditBox", nil, urlBox, "InputBoxTemplate")
        edit:SetSize(420, 20)
        edit:SetPoint("BOTTOM", 2, 16)
        edit:SetAutoFocus(false)
        edit:SetScript("OnEscapePressed", function()
            urlBox:Hide()
        end)
        edit:SetScript("OnEnterPressed", function()
            urlBox:Hide()
        end)
        edit:SetScript("OnTextChanged", function(self, userInput)
            if userInput then
                self:SetText(urlBox.url)
                self:HighlightText()
            end
        end)
        urlBox.edit = edit
        local close = CreateFrame("Button", nil, urlBox, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 2, 2)
        tinsert(UISpecialFrames, "DungeonCodexUrlBox")
    end

    urlBox.url = url
    urlBox.edit:SetText(url)
    urlBox:Show()
    urlBox.edit:SetFocus()
    urlBox.edit:HighlightText()
end

local function Clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

local function GuideUrl(page)
    return GUIDE.url .. (page or GUIDE.overview)
end

local function LinkTip(button, title)
    button:HookScript("OnEnter", function(self)
        local url = self.Url and self:Url() or self.url
        if url then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(title, 1, 1, 1)
            GameTooltip:AddLine(url, 0.4, 0.75, 1)
            GameTooltip:Show()
        end
    end)
    button:HookScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

local function OpenLink(self)
    local url = self.Url and self:Url() or self.url
    if url then
        ShowUrl(url)
    end
end

local function LinkButton(parent, width, text, title)
    local button = ns.Button(parent, text)
    button:SetSize(width, 26)
    button:SetScript("OnClick", OpenLink)
    LinkTip(button, title)
    return button
end

local function Count(number, one, many)
    return number .. " " .. (number == 1 and one or many)
end

local function ItemText(itemId)
    local name, link, quality = GetItemInfo(itemId)
    local _, itemType, subType, equipLoc, icon = GetItemInfoInstant(itemId)
    local parts = {}
    local slot = equipLoc and equipLoc ~= "" and _G[equipLoc]
    if slot and slot ~= "" then
        parts[#parts + 1] = slot
    end
    if subType and subType ~= "" then
        parts[#parts + 1] = subType
    elseif itemType and itemType ~= "" then
        parts[#parts + 1] = itemType
    end
    return name, link, quality, icon, table.concat(parts, "  -  ")
end

local Refresh

local function QueueRefresh()
    if refreshQueued then
        return
    end

    refreshQueued = true
    C_Timer.After(0.2, function()
        refreshQueued = false
        if column and column:IsVisible() then
            Refresh()
        end
    end)
end

local function SetPortrait(texture, boss)
    -- A portrait drawn ahead (BakedPortraits.lua) shows even when the game has not loaded the creature's model.
    if boss.display and ns.BakedPortraits[boss.display] then
        texture:SetTexture("Interface\\AddOns\\DungeonCodex\\Media\\Portraits\\" .. boss.display)
    elseif boss.display then
        SetPortraitTextureFromCreatureDisplayID(texture, boss.display)
    else
        texture:SetTexture(boss.rare and RARE_ICON or BOSS_ICON)
    end
    texture:SetTexCoord(0, 1, 0, 1)
end

ns.SetPortrait = SetPortrait

local function List()
    return encounters and encounters.list or {}
end

-- As many boss rows as the dungeon has, while the loot below keeps room for three items; the rest scroll. Then as
-- many loot rows as the loot box holds.
local function FitColumn()
    local height = column:GetHeight()
    local count = math.max(1, #List())
    bossShown = math.max(1, math.min(count, math.floor((height - ns.L.gap - LOOT_MIN - HEAD - 8) / BOSS_STEP)))
    bossBox:SetHeight(HEAD + bossShown * BOSS_STEP + 8)
    for index = #bossRows + 1, bossShown do
        bossRows[index] = BossRow(bossBox, index)
    end
    local lootH = height - ns.L.gap - bossBox:GetHeight()
    lootShown = math.max(1, math.floor((lootH - HEAD - LOOT_FOOT + LOOT_STEP - LOOT_ICON) / LOOT_STEP))
    for index = #lootRows + 1, lootShown do
        lootRows[index] = LootRow(lootBox, index)
    end
end

-- The boss whose loot is shown: the one picked by hand on this map, else the first on the floor shown that is not
-- killed yet, else the first not killed, else the first. Called whenever the pins are drawn, so it follows the floor.
ns.AutoSelect = function()
    if ns.mapId ~= shownMap then
        shownMap = ns.mapId
        encounters = DungeonCodexEncounters[shownMap]
        selected, byHand = nil, false
        bossOffset, lootOffset = 0, 0
        FitColumn()
    end
    local list = List()
    if byHand and list[selected] then
        return selected
    end
    local onFloor, alive, firstOnFloor
    for index, boss in ipairs(list) do
        local here, killed = ns.BossOnShownFloor(boss) == true, ns.Killed(shownMap, boss)
        if here and not killed and not onFloor then
            onFloor = index
        end
        if not killed and not alive then
            alive = index
        end
        if here and not firstOnFloor then
            firstOnFloor = index
        end
    end
    local pick = onFloor or alive or firstOnFloor or (#list > 0 and 1) or nil
    if pick ~= selected then
        selected, lootOffset = pick, 0
    end
    return selected
end

-- The boss name over its loot, up to the link beside it: smaller for a long name, and cut with the whole name in a
-- tooltip when it does not fit at the smallest size either.
local function ShowHeader(name)
    local room = ns.L.right - 20 - (linkButton:IsShown() and linkButton:GetWidth() + 8 or 0)
    header:SetWidth(room)
    header:SetText(name)
    local size = HEAD_SIZE
    header:SetFontObject(ns.Font(size))
    while size > HEAD_MIN and header:GetUnboundedStringWidth() > room do
        size = size - 1
        header:SetFontObject(ns.Font(size))
    end
    header:SetTextColor(ns.C.gold[1], ns.C.gold[2], ns.C.gold[3])
    headerHover.name = name
    headerHover:EnableMouse(header:GetUnboundedStringWidth() > room)
end

local function ShowStrike(row)
    row.strike:SetWidth(math.max(1, row.text:GetStringWidth()))
end

Refresh = function()
    if not column then
        return
    end
    local list = List()
    emptyText:SetShown(#list == 0)

    bossOffset = Clamp(bossOffset, 0, math.max(0, #list - bossShown))
    for index, row in ipairs(bossRows) do
        local boss = index <= bossShown and list[index + bossOffset]
        if boss then
            row.index = index + bossOffset
            SetPortrait(row.portrait, boss)
            row.text:SetText(boss.name)
            local chosen, killed = row.index == selected, ns.Killed(shownMap, boss)
            local away = ns.BossOnShownFloor(boss) == false
            local text = (chosen and ns.C.gold) or (killed and ns.C.killed) or (away and ns.C.muted)
                or (boss.rare and RARE_NAME) or ns.C.white
            local ring = (chosen and ns.C.gold) or (away and not killed and ns.C.ringOther) or ns.C.ring
            row.tint:SetShown(chosen)
            row.text:SetTextColor(text[1], text[2], text[3])
            row.ring:SetVertexColor(ring[1], ring[2], ring[3])
            row.portrait:SetAlpha(killed and 0.45 or 1)
            row.ring:SetAlpha(killed and 0.45 or 1)
            row.strike:SetShown(killed)
            ShowStrike(row)
            row:Show()
        else
            row:Hide()
        end
    end

    local boss = selected and list[selected]
    local loot = boss and boss.loot or {}
    header.rule:SetShown(boss ~= nil)
    linkButton:SetShown(boss ~= nil and boss.id ~= nil)
    ShowHeader(boss and boss.name or "")

    lootOffset = Clamp(lootOffset, 0, math.max(0, #loot - lootShown))
    for index, row in ipairs(lootRows) do
        local itemId = index <= lootShown and loot[index + lootOffset]
        if itemId then
            local name, link, quality, icon, detail = ItemText(itemId)
            row.itemId, row.link = itemId, link
            row.icon:SetTexture(icon or UNKNOWN_ICON)
            if name then
                local r, g, b = GetItemQualityColor(quality or 1)
                row.name:SetText(name)
                row.name:SetTextColor(r, g, b)
            else
                row.name:SetText("Item " .. itemId)
                row.name:SetTextColor(0.6, 0.6, 0.6)
                C_Item.RequestLoadItemDataByID(itemId)
            end
            row.detail:SetText(detail)
            row:Show()
        else
            row:Hide()
        end
    end

    if not boss then
        lootCount:SetText("")
    elseif #loot == 0 then
        lootCount:SetText("No loot is listed for this one yet.")
    else
        lootCount:SetText(string.format("%d - %d of %d", lootOffset + 1, math.min(lootOffset + lootShown, #loot), #loot))
    end
end

ns.RefreshBosses = Refresh

local function RefreshInfo()
    local data = shownMap and DungeonCodexData[shownMap]
    info.dungeon:SetText(data and data.name or "")

    local list = List()
    local bosses, rares, pinned, withLoot = 0, 0, 0, 0
    local pictured = shownMap and DungeonCodexDB.blizzardMaps ~= false and ns.FloorArtBosses[shownMap]
    for _, boss in ipairs(list) do
        if boss.rare then
            rares = rares + 1
        else
            bosses = bosses + 1
        end
        if boss.x or (pictured and boss.id and pictured[boss.id] and pictured[boss.id][2]) then
            pinned = pinned + 1
        end
        if boss.loot and #boss.loot > 0 then
            withLoot = withLoot + 1
        end
    end
    if #list == 0 then
        info.status:SetText("No bosses are listed for this dungeon yet.")
    else
        info.status:SetText(string.format("Listed here: %s and %s. %d of %d have a pin on the plan, %d of %d have a loot table.",
            Count(bosses, "boss", "bosses"), Count(rares, "rare", "rares"), pinned, #list, withLoot, #list))
    end

    local pages = shownMap and GUIDE.maps[shownMap] or {}
    for index, button in ipairs(info.links) do
        local page = pages[index]
        if page then
            button.url = GuideUrl(page[1])
            button:SetText(page[2])
            button:Show()
        else
            button:Hide()
        end
    end
    info.pages = #pages
    info.pagesLabel:SetShown(#pages > 0)
    info.pagesLabel:SetText(#pages > 1 and "Its guides on Wowhead, one for each part of the dungeon:" or "Its guide on Wowhead:")
    info.noPage:SetShown(#pages == 0)
    info.Layout()
end

-- The Wowhead data page: what the boss data is and how far it goes, then two cards: this dungeon's data and guides,
-- and Wowhead's overview of every dungeon.
local function BuildInfo()
    info = ns.ScrollPage(ns.frame)
    info:SetPoint("TOPLEFT", ns.L.left, -ns.L.body)
    info:Hide()
    local page = info.content

    local function Line(parent, size, color, text)
        local line = ns.Text(parent, size, color)
        line:SetSpacing(3)
        line:SetText(text or "")
        return line
    end

    local function Card()
        local card = CreateFrame("Frame", nil, page)
        ns.Dress(card, ns.C.card, ns.C.boxEdge, 1)
        return card
    end

    local title = Line(page, 24, ns.C.gold, "Wowhead data")
    title:SetPoint("TOPLEFT", 28, -22)
    local tag = Line(page, 12, ns.C.warn, "WORK IN PROGRESS")
    tag:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 14, 2)
    local about = Line(page, 13, ns.C.white, "Boss locations and loot tables in this addon use Wowhead data "
        .. "(wowhead.com/forever): which bosses and rares a dungeon has, where they stand on the plan and what they drop.")
    about:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -14)
    local wip = Line(page, 13, ns.C.white, "This part is still a work in progress: a boss can be missing from the "
        .. "list, have no pin on the plan yet, or have a loot table that is not complete. Wowhead has the current data, "
        .. "so check there when something looks wrong.")
    wip:SetPoint("TOPLEFT", about, "BOTTOMLEFT", 0, -14)

    local here = Card()
    info.dungeon = ns.Heading(here, 16)
    info.dungeon:SetPoint("TOPLEFT", 14, -12)
    info.dungeon.rule:SetPoint("TOPLEFT", info.dungeon, "BOTTOMLEFT", 0, -6)
    info.dungeon.rule:SetPoint("RIGHT", -14, 0)
    info.status = Line(here, 13)
    info.status:SetPoint("TOPLEFT", info.dungeon.rule, "BOTTOMLEFT", 0, -10)
    info.pagesLabel = Line(here, 12, ns.C.muted)
    info.pagesLabel:SetPoint("TOPLEFT", info.status, "BOTTOMLEFT", 0, -10)
    info.noPage = Line(here, 12, ns.C.muted, "Wowhead has no guide of its own for this place yet.")
    info.noPage:SetPoint("TOPLEFT", info.status, "BOTTOMLEFT", 0, -10)
    local most = 1
    for _, pages in pairs(GUIDE.maps) do
        most = math.max(most, #pages)
    end
    info.links = {}
    for index = 1, most do
        local button = LinkButton(here, LINK_BUTTON, "", "This dungeon's guide on Wowhead")
        button:SetPoint("TOPLEFT", info.pagesLabel, "BOTTOMLEFT", 0, -10 - (index - 1) * 34)
        info.links[index] = button
    end

    local all = Card()
    local allTitle = ns.Heading(all, 16, "Wowhead's dungeons overview")
    allTitle:SetPoint("TOPLEFT", 14, -12)
    allTitle.rule:SetPoint("TOPLEFT", allTitle, "BOTTOMLEFT", 0, -6)
    allTitle.rule:SetPoint("RIGHT", -14, 0)
    local allText = Line(all, 13, ns.C.white,
        "Every dungeon of World of Warcraft: Forever by level range, with its entrance and its location.")
    allText:SetPoint("TOPLEFT", allTitle.rule, "BOTTOMLEFT", 0, -10)
    local overview = LinkButton(all, LINK_BUTTON, "Dungeons overview on Wowhead", "Wowhead's dungeons overview")
    overview:SetPoint("TOPLEFT", allText, "BOTTOMLEFT", 0, -10)
    overview.url = GuideUrl()
    local url = Line(all, 11, ns.C.muted, overview.url)
    url:SetPoint("TOPLEFT", overview, "BOTTOMLEFT", 0, -10)

    -- Fits the page to its width: the text no wider than 760, the two cards side by side where they fit (else one
    -- under the other), each as tall as the taller, and the height the page scrolls over.
    function info.Layout()
        local width = math.floor(info:GetWidth() + 0.5)
        if width < 1 then
            return
        end
        local textW = width - 56
        about:SetWidth(math.min(760, textW))
        wip:SetWidth(math.min(760, textW))
        local side = textW >= 2 * (LINK_BUTTON + 28) + 16
        local cardW = side and math.floor((textW - 16) / 2) or textW
        for _, line in ipairs({ info.status, info.pagesLabel, info.noPage, allText, url }) do
            line:SetWidth(cardW - 28)
        end
        info.dungeon:SetWidth(cardW - 28)
        allTitle:SetWidth(cardW - 28)
        local hereH = 12 + info.dungeon:GetStringHeight() + 8 + 10 + info.status:GetStringHeight() + 10
            + (info.pages > 0 and (info.pagesLabel:GetStringHeight() + 10 + info.pages * 34 - 8)
                or info.noPage:GetStringHeight()) + 14
        local allH = 12 + allTitle:GetStringHeight() + 8 + 10 + allText:GetStringHeight() + 10 + 26 + 10
            + url:GetStringHeight() + 14
        local cardH = side and math.max(hereH, allH) or nil
        local top = 22 + title:GetStringHeight() + 14 + about:GetStringHeight() + 14 + wip:GetStringHeight() + 20
        here:ClearAllPoints()
        here:SetPoint("TOPLEFT", 28, -top)
        here:SetSize(cardW, cardH or hereH)
        all:ClearAllPoints()
        if side then
            all:SetPoint("TOPLEFT", here, "TOPRIGHT", 16, 0)
        else
            all:SetPoint("TOPLEFT", here, "BOTTOMLEFT", 0, -16)
        end
        all:SetSize(cardW, cardH or allH)
        info:Fit(width, top + (side and cardH or (hereH + 16 + allH)) + 22)
    end
    info.pages = 0
end

local function Select(index)
    selected, byHand, lootOffset = index, true, 0
end

local function ShowView(name)
    view = name
    local plan = name == "map"
    ns.ShowMapParts(plan)
    column:SetShown(plan)
    info:SetShown(name == "info")
    ns.settings:SetShown(name == "settings")
    ns.title:SetText(PAGES[name] or DungeonCodexData[shownMap].name)
    guideButton:SetText(plan and PAGES.info or "Back")
    guideButton:FitLabel()
    guideButton:SetPressed(name == "info")
    gearButton:SetPressed(name == "settings")
    local tint = name == "settings" and ns.C.gold or ns.C.status
    gearButton.icon:SetVertexColor(tint[1], tint[2], tint[3])
    if plan then
        Refresh()
    elseif name == "info" then
        RefreshInfo()
    else
        ns.RefreshSettings()
    end
end

-- A header button's tooltip; `when` says whether it has one now.
local function HeaderTip(button, tip, when)
    button:HookScript("OnEnter", function(self)
        if not when or when() then
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(tip, 1, 1, 1)
            GameTooltip:Show()
        end
    end)
    button:HookScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

BossRow = function(parent, index)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(BOSS_ROW)
    row:SetPoint("TOPLEFT", 10, -HEAD - (index - 1) * BOSS_STEP)
    row:SetPoint("TOPRIGHT", -10, -HEAD - (index - 1) * BOSS_STEP)
    row.tint = row:CreateTexture(nil, "BACKGROUND")
    row.tint:SetPoint("TOPLEFT", -6, 0)
    row.tint:SetPoint("BOTTOMRIGHT", 6, 0)
    row.tint:SetColorTexture(ns.C.gold[1], ns.C.gold[2], ns.C.gold[3], 0.14)
    row.ring = row:CreateTexture(nil, "OVERLAY")
    row.ring:SetTexture(RING)
    row.ring:SetTexCoord(0.8496, 0.9707, 0.4287, 0.4883)
    row.ring:SetSize(24, 24)
    row.ring:SetPoint("LEFT")
    row.portrait = row:CreateTexture(nil, "ARTWORK")
    row.portrait:SetSize(20, 20)
    row.portrait:SetPoint("CENTER", row.ring)
    ns.RoundMask(row, row.portrait)
    row.text = ns.Text(row, 13)
    row.text:SetPoint("LEFT", row.ring, "RIGHT", 8, 0)
    row.text:SetPoint("RIGHT")
    row.text:SetWordWrap(false)
    row.strike = row:CreateTexture(nil, "OVERLAY", nil, 2)
    row.strike:SetColorTexture(ns.C.killed[1], ns.C.killed[2], ns.C.killed[3], 1)
    row.strike:SetHeight(1)
    row.strike:SetPoint("LEFT", row.text, "LEFT", 0, 0)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight", "ADD")
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            -- Crossed out, or back, by hand.
            ns.ToggleKilled(shownMap, List()[self.index])
            return
        end
        Select(self.index)
        ns.ShowBossOnMap(self.index)
    end)
    return row
end

LootRow = function(parent, index)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(LOOT_ICON)
    row:SetPoint("TOPLEFT", 10, -HEAD - (index - 1) * LOOT_STEP)
    row:SetPoint("TOPRIGHT", -10, -HEAD - (index - 1) * LOOT_STEP)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local edge = row:CreateTexture(nil, "BACKGROUND")
    edge:SetSize(LOOT_ICON, LOOT_ICON)
    edge:SetPoint("LEFT")
    edge:SetColorTexture(ns.C.boxEdge[1], ns.C.boxEdge[2], ns.C.boxEdge[3], 1)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(LOOT_ICON - 2, LOOT_ICON - 2)
    row.icon:SetPoint("CENTER", edge)
    row.name = ns.Text(row, 13)
    row.name:SetPoint("TOPLEFT", edge, "TOPRIGHT", 8, -1)
    row.name:SetPoint("RIGHT")
    row.name:SetWordWrap(false)
    row.detail = ns.Text(row, 11, ns.C.muted)
    row.detail:SetPoint("BOTTOMLEFT", edge, "BOTTOMRIGHT", 8, 1)
    row.detail:SetPoint("RIGHT")
    row.detail:SetWordWrap(false)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight", "ADD")
    row:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink("item:" .. self.itemId)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            ShowUrl(SITE .. "item=" .. self.itemId)
        elseif self.link and IsModifiedClick() and HandleModifiedItemClick then
            HandleModifiedItemClick(self.link)
        end
    end)
    return row
end

-- The column on the right of the map: the bosses above, the loot of the boss picked below.
local function BuildColumn()
    column = CreateFrame("Frame", nil, ns.frame)
    column:SetWidth(ns.L.right)

    bossBox = ns.Box(column)
    bossBox:SetPoint("TOPLEFT")
    bossBox:SetPoint("TOPRIGHT")
    bossBox:EnableMouseWheel(true)
    bossBox:SetScript("OnMouseWheel", function(_, delta)
        bossOffset = bossOffset - delta * 3
        Refresh()
    end)
    local bossTitle = ns.Heading(bossBox, 15, "Bosses")
    bossTitle:SetPoint("TOPLEFT", 10, -8)
    bossTitle.rule:SetPoint("TOPLEFT", bossTitle, "BOTTOMLEFT", 0, -5)
    bossTitle.rule:SetPoint("RIGHT", -10, 0)
    emptyText = ns.Text(bossBox, 13, ns.C.muted)
    emptyText:SetPoint("TOPLEFT", 10, -HEAD)
    emptyText:SetPoint("RIGHT", -10, 0)
    emptyText:SetText("No bosses are listed for this place.")

    lootBox = ns.Box(column)
    lootBox:SetPoint("TOPLEFT", bossBox, "BOTTOMLEFT", 0, -ns.L.gap)
    lootBox:SetPoint("BOTTOMRIGHT")
    lootBox:EnableMouseWheel(true)
    lootBox:SetScript("OnMouseWheel", function(_, delta)
        lootOffset = lootOffset - delta * 3
        Refresh()
    end)
    linkButton = CreateFrame("Button", nil, lootBox)
    linkButton:SetPoint("TOPRIGHT", -10, -8)
    linkButton.label = ns.Text(linkButton, 12, ns.C.gold)
    linkButton.label:SetPoint("RIGHT")
    linkButton.label:SetJustifyH("RIGHT")
    linkButton.label:SetText("Boss on Wowhead")
    linkButton:SetSize(math.ceil(linkButton.label:GetUnboundedStringWidth()), 16)
    linkButton:SetScript("OnClick", OpenLink)
    LinkTip(linkButton, "This boss on Wowhead")
    linkButton:HookScript("OnEnter", function(self)
        self.label:SetTextColor(1, 1, 1)
    end)
    linkButton:HookScript("OnLeave", function(self)
        self.label:SetTextColor(ns.C.gold[1], ns.C.gold[2], ns.C.gold[3])
    end)
    linkButton.Url = function()
        local boss = List()[selected]
        return boss and boss.id and (SITE .. "npc=" .. boss.id)
    end
    header = ns.Heading(lootBox, HEAD_SIZE)
    header:SetPoint("LEFT", lootBox, "TOPLEFT", 10, -16)
    headerHover = CreateFrame("Frame", nil, lootBox)
    headerHover:SetAllPoints(header)
    headerHover:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(self.name, ns.C.gold[1], ns.C.gold[2], ns.C.gold[3])
        GameTooltip:Show()
    end)
    headerHover:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    headerHover:EnableMouse(false)
    header.rule:SetPoint("TOPLEFT", 10, -8 - 17 - 5)
    header.rule:SetPoint("RIGHT", -10, 0)
    lootCount = ns.Text(lootBox, 11, ns.C.muted)
    lootCount:SetPoint("BOTTOMLEFT", 10, 10)
    lootCount:SetPoint("BOTTOMRIGHT", -10, 10)
    lootCount:SetWordWrap(false)
end

ns.OnFrameBuilt = function()
    BuildColumn()
    BuildInfo()

    local L = ns.L
    gearButton = ns.Button(ns.frame)
    gearButton:SetSize(30, L.headH)
    gearButton:SetPoint("TOPRIGHT", -(L.left + 18), -L.headY)
    gearButton.icon = gearButton:CreateTexture(nil, "OVERLAY")
    gearButton.icon:SetTexture("Interface\\WorldMap\\Gear_64Grey")
    gearButton.icon:SetSize(18, 18)
    gearButton.icon:SetPoint("CENTER")
    gearButton:SetScript("OnClick", function()
        ShowView(view == "settings" and "map" or "settings")
    end)
    HeaderTip(gearButton, PAGES.settings)

    -- Opens the Wowhead page from the map, and on either page is the way back to the map.
    guideButton = ns.Button(ns.frame, PAGES.info)
    guideButton:SetHeight(L.headH)
    guideButton:FitLabel()
    guideButton:SetScript("OnClick", function()
        GameTooltip:Hide()
        ShowView(view == "map" and "info" or "map")
    end)
    guideButton:SetPoint("RIGHT", gearButton, "LEFT", -L.gap, 0)
    HeaderTip(guideButton, "Wowhead data and links", function()
        return view == "map"
    end)

    -- The game's own world map. Inside a dungeon the world map key opens this window, so this is the way to it there.
    -- The button is off during combat, when the game may block an addon from opening its panels.
    local worldButton = ns.Button(ns.frame, "World map")
    worldButton:SetHeight(L.headH)
    worldButton:FitLabel()
    worldButton:SetPoint("RIGHT", guideButton, "LEFT", -L.gap, 0)
    worldButton:SetScript("OnClick", function()
        GameTooltip:Hide()
        ns.frame:Hide()
        ToggleWorldMap()
    end)
    HeaderTip(worldButton, "Open the game's world map")
    ns.title:SetPoint("RIGHT", worldButton, "LEFT", -L.gap, 0)
    local combat = CreateFrame("Frame")
    combat:RegisterEvent("PLAYER_REGEN_DISABLED")
    combat:RegisterEvent("PLAYER_REGEN_ENABLED")
    combat:SetScript("OnEvent", function(_, event)
        worldButton:SetEnabled(event == "PLAYER_REGEN_ENABLED")
    end)
    worldButton:SetEnabled(not InCombatLockdown())

    local events = CreateFrame("Frame")
    events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    events:SetScript("OnEvent", QueueRefresh)
end

ns.OnMapShown = function(_, _, _, keepView)
    ns.AutoSelect()
    ShowView(keepView and view or "map")
end

-- A boss pin clicked: its loot is shown, and its row scrolled into the list.
ns.OpenLoot = function(index)
    ns.CloseMenus()
    Select(index)
    if index <= bossOffset or index > bossOffset + bossShown then
        bossOffset = index - 1
    end
    ns.RefreshPins()
end

-- The window has a new size (DungeonCodex.lua's Relayout): the boss column at `x`, as tall as the map and its bar
-- (`height`), with as many boss rows as fit while the loot keeps room for three items, and the loot rows under them;
-- the info page `pageW` wide.
ns.OnResize = function(x, height, pageW)
    column:ClearAllPoints()
    column:SetPoint("TOPLEFT", ns.frame, "TOPLEFT", x, -ns.L.body)
    column:SetHeight(height)
    FitColumn()
    info:SetSize(pageW, height)
    info.Layout()
    Refresh()
end
