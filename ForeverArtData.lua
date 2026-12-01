-- DungeonCodex data, built from Dungeon Journal by Exehn (used with the author's agreement). Do not edit.
-- The illustrated maps of Forever dungeons that have no Blizzard map. Each floor is one picture whose top left
-- texRight by texBottom holds the map; x and y give the world spot of a point of it as a + b * u + c * v, where u runs
-- 0 to 1 across and v 0 to 1 down. The pictures are drawn by hand, so each floor is fitted on its bosses.
local _, ns = ...

for instanceId, art in pairs({
    [2994] = {
        names = { nil, nil },
        -- Rooms of level 1 are on the second picture, of level 2 on the first; 6 to 8 join the two.
        rooms = { 2, 2, 2, 2, 2, { 1, 2 }, { 1, 2 }, { 1, 2 }, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 },
        floors = {
            { file = "Interface\\AddOns\\DungeonCodex\\Media\\Maps\\AlcazPrisonMap", texBottom = 0.667, texRight = 1,
              x = { -8697.609, -291.8962, 0 }, y = { 2811.0848, 0, 216.5992 } },
            { file = "Interface\\AddOns\\DungeonCodex\\Media\\Maps\\AlcazPrisonMap2", texBottom = 0.667, texRight = 1,
              x = { -8697.6856, -291.8962, 0 }, y = { 2820.2444, 0, 216.5992 } },
        },
    },
    [2998] = {
        names = { nil },
        floors = {
            { file = "Interface\\AddOns\\DungeonCodex\\Media\\Maps\\ExcavationSiteMap", texBottom = 0.667, texRight = 1,
              x = { -3547.2128, 0, -659.5718 }, y = { -1600.7489, -838.6621, 0 } },
        },
    },
    [3065] = {
        names = { nil },
        floors = {
            { file = "Interface\\AddOns\\DungeonCodex\\Media\\Maps\\HallOfThanesMap", texBottom = 0.667, texRight = 1,
              x = { 462.0903, 0, -619.0903 }, y = { 413.5731, -814.0964, 0 } },
        },
    },
    [3039] = {
        names = { nil },
        floors = {
            { file = "Interface\\AddOns\\DungeonCodex\\Media\\Maps\\KroldokMap", texBottom = 0.667, texRight = 1,
              x = { -6541.4346, 0, -1350.1946 }, y = { -3296.5959, -1889.1119, 0 } },
        },
    },
    [2999] = {
        names = { nil },
        floors = {
            { file = "Interface\\AddOns\\DungeonCodex\\Media\\Maps\\RuinsOfLordaeronMap", texBottom = 0.667, texRight = 1,
              x = { 1809.8375, 0, -470.5851 }, y = { 710.4555, -893.4752, 0 } },
        },
    },
    [2970] = {
        names = { "The Drowned City", "Atal'Byzal" },
        -- Rooms 1 to 9 (Ataal'Byzal) are on the second picture.
        rooms = { 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 },
        floors = {
            { file = "Interface\\AddOns\\DungeonCodex\\Media\\Maps\\DrownedCityMap", texBottom = 0.667, texRight = 1,
              x = { -12621.9475, 0, -1305.8388 }, y = { 3680.6434, -1755.2571, 0 } },
            { file = "Interface\\AddOns\\DungeonCodex\\Media\\Maps\\DrownedCityAtalByzalMap", texBottom = 0.667, texRight = 1,
              x = { -12768.2615, 0, -1305.8388 }, y = { 3758.1491, -1755.2571, 0 } },
        },
    },
}) do
    ns.FloorArtData[instanceId] = art
end

-- Where the pictures place each boss, in pixels of a 1002 by 668 map.
for instanceId, pins in pairs({
    [2994] = {
        [255391] = { 1, 643.797, 226.2389 },
        [255702] = { 2, 663.2649, 477.0449 },
        [255997] = { 1, 356.4855, 477.5913 },
        [256236] = { 1, 247.6102, 115.739 },
        [257016] = { 2, 391.265, 477.8077 },
    },
    [2998] = {
        [260322] = { 1, 551.3625, 241.5274 },
        [260325] = { 1, 306.099, 323.5418 },
        [260326] = { 1, 325.142, 459.2467 },
        [260808] = { 1, 82.5808, 271.1379 },
    },
    [3065] = {
        [261306] = { 1, 510.9579, 446.3723 },
        [261311] = { 1, 511.9078, 344.2986 },
        [261316] = { 1, 749.6834, 319.3962 },
        [261319] = { 1, 510.3036, 113.739 },
    },
    [3039] = {
        [258964] = { 1, 382.5706, 351.7815 },
        [258966] = { 1, 332.138, 470.0656 },
        [258968] = { 1, 690.2057, 161.8303 },
        [258972] = { 1, 392.9133, 490.4376 },
        [259281] = { 1, 622.8843, 352.3025 },
        [264773] = { 1, 618.4755, 288.8546 },
    },
    [2999] = {
        [250483] = { 1, 706.2387, 246.48 },
        [250631] = { 1, 420.2278, 350.5991 },
        [250657] = { 1, 461.2737, 415.172 },
        [250660] = { 1, 616.9745, 434.4999 },
        [255699] = { 1, 501.5631, 200.7901 },
        [256035] = { 1, 377.5366, 444.3549 },
        [256097] = { 1, 346.4996, 147.0756 },
    },
    [2970] = {
        [258905] = { 1, 699.2146, 382.5148 },
        [260213] = { 1, 350.13, 358.50 },
        [258924] = { 1, 515.8266, 460.7143 },
        [260042] = { 1, 547.1982, 229.8808 },
        [260243] = { 1, 197.3589, 360.3873 },
        [260468] = { 1, 496.9449, 246.2422 },
        [263886] = { 2, 669.0805, 367.575 },
        [264172] = { 1, 546.7463, 554.3211 },
        [264177] = { 1, 447.4381, 342.9752 },
    },
}) do
    ns.FloorArtBosses[instanceId] = pins
end
