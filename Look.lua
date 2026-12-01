local _, ns = ...

-- The window's look, after the Forever UI settings window: a warm dark panel in a bronze edge, darker boxes with a
-- brown edge, gold headings over a brown rule, the game's Friz font and the game's grey buttons. Every texture is the
-- game's own; the panels and boxes are plain colour.

local ARROW = "Interface\\ChatFrame\\ChatFrameExpandArrow"
local FACE = "common-dropdown-c-button"

local function Hex(value)
    return { tonumber(value:sub(1, 2), 16) / 255, tonumber(value:sub(3, 4), 16) / 255, tonumber(value:sub(5, 6), 16) / 255 }
end

local C = {
    panel = Hex("34302b"), panelEdge = Hex("3a2a16"), panelLine = Hex("584d3a"), panelOuter = Hex("100a06"),
    box = Hex("1a1814"), boxEdge = Hex("514635"), boxOuter = Hex("150f08"), card = Hex("221f1a"),
    menuEdge = Hex("8c6b3d"), rule = Hex("64533c"), gold = { 1, 0.82, 0 }, white = { 1, 1, 1 },
    muted = Hex("9a9184"), note = Hex("b3ab9d"), killed = Hex("8a8577"), status = Hex("d8d2c6"),
    here = Hex("ffb84d"), current = Hex("73ff80"), warn = Hex("ff8c1a"), track = Hex("403b33"),
    ring = Hex("f2f2f2"), ringOther = Hex("b9b9b9"), dark = Hex("0b0a08"), darkEdge = Hex("3d3b38"),
}
ns.C = C

local fonts = {}

-- The game's font (Friz Quadrata in the Latin locales) at a size, with the game's shadow.
local function Font(size)
    local font = fonts[size]
    if not font then
        font = CreateFont("DungeonCodexFont" .. size)
        font:SetFont(STANDARD_TEXT_FONT, size, "")
        font:SetShadowColor(0, 0, 0, 1)
        font:SetShadowOffset(1, -1)
        fonts[size] = font
    end
    return font
end

local function Text(parent, size, color, layer)
    local text = parent:CreateFontString(nil, layer or "OVERLAY")
    text:SetFontObject(Font(size))
    text:SetJustifyH("LEFT")
    local c = color or C.white
    text:SetTextColor(c[1], c[2], c[3])
    return text
end

-- A filled rectangle with an edge `size` wide and, when `outer` is given, a 1 px line around it.
local function Dress(frame, fill, edge, size, outer)
    if outer then
        local line = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
        line:SetPoint("TOPLEFT", -1, 1)
        line:SetPoint("BOTTOMRIGHT", 1, -1)
        line:SetColorTexture(outer[1], outer[2], outer[3], 1)
    end
    local border = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    border:SetAllPoints()
    border:SetColorTexture(edge[1], edge[2], edge[3], 1)
    local back = frame:CreateTexture(nil, "BACKGROUND", nil, -6)
    back:SetPoint("TOPLEFT", size, -size)
    back:SetPoint("BOTTOMRIGHT", -size, size)
    back:SetColorTexture(fill[1], fill[2], fill[3], 1)
    frame.back = back
    return back, border
end

local function Box(parent)
    local box = CreateFrame("Frame", nil, parent)
    Dress(box, C.box, C.boxEdge, 1, C.boxOuter)
    return box
end

-- A gold heading of `size` with a 2 px rule under it, `width` wide or as wide as the heading's parent.
local function Heading(parent, size, text)
    local heading = Text(parent, size, C.gold)
    heading:SetText(text or "")
    heading:SetWordWrap(false)
    local rule = parent:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(C.rule[1], C.rule[2], C.rule[3], 1)
    rule:SetHeight(2)
    heading.rule = rule
    return heading
end

local function PaintFace(button)
    local atlas = FACE
    if not button:IsEnabled() then
        atlas = FACE .. "-disabled"
    elseif button.down and button.over then
        atlas = FACE .. "-pressedhover-1"
    elseif button.down then
        atlas = FACE .. "-pressed-1"
    elseif button.over then
        atlas = FACE .. "-hover-1"
    elseif button.pressed then
        atlas = FACE .. "-open"
    end
    button.face:SetAtlas(atlas)
end

-- The game's grey button face (the art of its dropdown box, as Forever UI's settings window wears it) with a label of
-- 13 in `color`. button:SetPressed(true) shows it held in, for a page that is open.
local function Button(parent, label, color)
    local button = CreateFrame("Button", nil, parent)
    button.face = button:CreateTexture(nil, "BACKGROUND", nil, 2)
    button.face:SetPoint("TOPLEFT", -7, 7)
    button.face:SetPoint("BOTTOMRIGHT", 7, -7)
    button.label = Text(button, 13, color or C.gold)
    button.label:SetPoint("LEFT", 8, 0)
    button.label:SetPoint("RIGHT", -8, 0)
    button.label:SetJustifyH("CENTER")
    button.label:SetWordWrap(false)
    button.label:SetText(label or "")
    button:HookScript("OnEnter", function(self)
        self.over = true
        PaintFace(self)
    end)
    button:HookScript("OnLeave", function(self)
        self.over = nil
        PaintFace(self)
    end)
    button:HookScript("OnMouseDown", function(self)
        if self:IsEnabled() then
            self.down = true
            PaintFace(self)
        end
    end)
    button:HookScript("OnMouseUp", function(self)
        self.down = nil
        PaintFace(self)
    end)
    button:HookScript("OnEnable", PaintFace)
    button:HookScript("OnDisable", function(self)
        self.down, self.over = nil, nil
        PaintFace(self)
    end)
    function button:SetText(text)
        self.label:SetText(text)
    end
    function button:GetText()
        return self.label:GetText()
    end
    -- As wide as its label and 14 on each side.
    function button:FitLabel()
        self:SetWidth(math.ceil(self.label:GetUnboundedStringWidth()) + 28)
    end
    function button:SetPressed(pressed)
        self.pressed = pressed and true or false
        PaintFace(self)
    end
    PaintFace(button)
    return button
end

-- A menu button: the grey face, a white label on the left and the gold arrow on the right.
local function MenuButton(parent)
    local button = Button(parent, "", C.white)
    button.arrow = button:CreateTexture(nil, "OVERLAY")
    button.arrow:SetTexture(ARROW)
    button.arrow:SetSize(10, 10)
    button.arrow:SetPoint("RIGHT", -9, 0)
    button.arrow:SetRotation(-math.pi / 2)
    button.arrow:SetVertexColor(C.gold[1], C.gold[2], C.gold[3])
    button.label:ClearAllPoints()
    button.label:SetPoint("LEFT", 10, 0)
    button.label:SetPoint("RIGHT", button.arrow, "LEFT", -6, 0)
    button.label:SetJustifyH("LEFT")
    function button:SetOpen(open)
        self.arrow:SetRotation(open and math.pi / 2 or -math.pi / 2)
        self:SetPressed(open)
    end
    return button
end

-- Cuts the texture to a circle, with the game's round portrait mask.
local function RoundMask(owner, texture)
    local mask = owner:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(texture)
    texture:AddMaskTexture(mask)
end

-- The game's settings checkbox and its gold tick.
local function Check(parent)
    local check = CreateFrame("CheckButton", nil, parent)
    check:SetSize(20, 20)
    check:SetNormalAtlas("checkbox-minimal")
    check:SetPushedAtlas("checkbox-minimal")
    local tick = check:CreateTexture(nil, "ARTWORK")
    tick:SetAtlas("checkmark-minimal")
    tick:SetAllPoints()
    check:SetCheckedTexture(tick)
    local grey = check:CreateTexture(nil, "ARTWORK")
    grey:SetAtlas("checkmark-minimal-disabled")
    grey:SetAllPoints()
    check:SetDisabledCheckedTexture(grey)
    check:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
    return check
end

-- A list that drops from a menu button: gold headings and rows of a name and a grey tag, the current row green on a
-- gold tint, scrolled by the wheel when it has more rows than `rows`. menu:Open(entries, pick, first) shows
-- `entries` ({ header = text } or { text = ..., tag = ..., value = ..., current = true }) from row `first` on, and calls
-- pick(value) for the row clicked; the caller places the menu first.
local ROW_H = 21

local function Menu(parent, width, rows)
    local menu = CreateFrame("Frame", nil, parent)
    menu:SetWidth(width)
    menu:SetFrameStrata("DIALOG")
    Dress(menu, C.box, C.menuEdge, 1, C.panelOuter)
    menu:EnableMouse(true)
    menu:EnableMouseWheel(true)
    menu:Hide()
    local thumb = menu:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(C.menuEdge[1], C.menuEdge[2], C.menuEdge[3], 1)
    thumb:SetWidth(3)
    local list, offset, pick = {}, 0, nil
    local lines = {}

    local function Line(index)
        local line = lines[index]
        if line then
            return line
        end
        line = CreateFrame("Button", nil, menu)
        line:SetHeight(ROW_H)
        line:SetPoint("TOPLEFT", 6, -6 - (index - 1) * ROW_H)
        line:SetPoint("TOPRIGHT", -8, -6 - (index - 1) * ROW_H)
        line.tint = line:CreateTexture(nil, "BACKGROUND")
        line.tint:SetAllPoints()
        line.tint:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.1)
        line.text = Text(line, 12)
        line.text:SetWordWrap(false)
        line.tag = Text(line, 11, C.killed)
        line.tag:SetPoint("RIGHT", -8, 0)
        line.text:SetPoint("RIGHT", line.tag, "LEFT", -6, 0)
        line:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight", "ADD")
        line:SetScript("OnClick", function(self)
            menu:Hide()
            if pick then
                pick(self.value)
            end
        end)
        lines[index] = line
        return line
    end

    local function Show()
        offset = math.max(0, math.min(offset, #list - rows))
        local shown = math.min(rows, #list)
        for index = 1, shown do
            local entry, line = list[index + offset], Line(index)
            line.value = entry.value
            line:EnableMouse(not entry.header)
            line.text:ClearAllPoints()
            line.text:SetPoint("LEFT", entry.header and 2 or 12, entry.header and -2 or 0)
            line.text:SetPoint("RIGHT", line.tag, "LEFT", -6, 0)
            line.text:SetText(entry.header or entry.text)
            local c = (entry.header and C.gold) or (entry.current and C.current) or C.white
            line.text:SetTextColor(c[1], c[2], c[3])
            line.tag:SetText(entry.tag or "")
            line.tint:SetShown(entry.current == true)
            line:Show()
        end
        for index = shown + 1, #lines do
            lines[index]:Hide()
        end
        menu:SetHeight(shown * ROW_H + 12)
        if #list > rows then
            local track = rows * ROW_H
            thumb:SetHeight(track * rows / #list)
            thumb:ClearAllPoints()
            thumb:SetPoint("TOPRIGHT", -3, -6 - track * offset / #list)
            thumb:Show()
        else
            thumb:Hide()
        end
    end

    menu:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        Show()
    end)

    function menu:Open(entries, onPick, first)
        list, pick = entries, onPick
        offset = first or 0
        Show()
        self:Show()
    end

    return menu
end

ns.Font, ns.Text, ns.Dress, ns.Box, ns.Heading = Font, Text, Dress, Box, Heading
ns.Button, ns.MenuButton, ns.Check, ns.Menu, ns.RoundMask = Button, MenuButton, Check, Menu, RoundMask
