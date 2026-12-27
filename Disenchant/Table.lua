-- What each band of items disenchants into: the tables, and how to read them.
--
-- Bands go by item level and are those of the WoW Forever client
-- (https://wago.tools/db2/ItemDisenchantLoot). The client does not say what a
-- band gives; that is older data, from
-- https://warcraft.wiki.gg/wiki/Disenchanting_tables, so it is corrected by what your
-- own disenchants give (Outcomes.lua).
--
-- The files of this folder are the only place that knows any of it. Other addons ask
-- through the globals AuctionMagic_CanDisenchant, AuctionMagic_Disenchant,
-- AuctionMagic_AddDisenchantTooltip and AuctionMagic_DisenchantProblem.
--
--   NoDisenchant.lua     gear that can't be disenchanted
--   Table.lua            what each band of items gives
--   Outcomes.lua         what an item gives: the table, corrected by your own disenchants
--   Prices.lua           what the materials sell for at the lowest auction prices now
--   Display.lua          both as text, for the window's columns and for tooltips
--   Cast.lua             the Disenchant spell, and whether it can be cast now
--   DisenchantLearn.lua  notes what your own disenchants give

local _, ns = ...

local STRANGE, SOUL, VISION, DREAM, ILLUSION = 10940, 11083, 11137, 11176, 16204
local L_MAGIC,  G_MAGIC    = 10938, 10939
local L_ASTRAL, G_ASTRAL   = 10998, 11082
local L_MYSTIC, G_MYSTIC   = 11134, 11135
local L_NETHER, G_NETHER   = 11174, 11175
local L_ETERNAL, G_ETERNAL = 16202, 16203
local S_GLIMMERING, L_GLIMMERING = 10978, 11084
local S_GLOWING,    L_GLOWING    = 11138, 11139
local S_RADIANT,    L_RADIANT    = 11177, 11178
local S_BRILLIANT,  L_BRILLIANT  = 14343, 14344
local NEXUS = 20725
local ANY = math.huge

-- { highest item level, dust, min, max, essence, min, max, shard,
--   chances of dust, essence and shard from armor, the same from weapons }
local GREEN = {
    { 15,  STRANGE,  1, 2, L_MAGIC,   1, 2, nil,          80, 20, 0,  20, 80, 0 },
    { 20,  STRANGE,  2, 3, G_MAGIC,   1, 2, S_GLIMMERING, 75, 20, 5,  20, 75, 5 },
    { 25,  STRANGE,  4, 6, L_ASTRAL,  1, 2, S_GLIMMERING, 75, 15, 10, 15, 75, 10 },
    { 30,  SOUL,     1, 2, G_ASTRAL,  1, 2, L_GLIMMERING, 75, 20, 5,  20, 75, 5 },
    { 35,  SOUL,     2, 5, L_MYSTIC,  1, 2, S_GLOWING,    75, 20, 5,  20, 75, 5 },
    { 40,  VISION,   1, 2, G_MYSTIC,  1, 2, L_GLOWING,    75, 20, 5,  20, 75, 5 },
    { 45,  VISION,   2, 5, L_NETHER,  1, 2, S_RADIANT,    75, 20, 5,  20, 75, 5 },
    { 50,  DREAM,    1, 2, G_NETHER,  1, 2, L_RADIANT,    75, 20, 5,  20, 75, 5 },
    { 55,  DREAM,    2, 5, L_ETERNAL, 1, 2, S_BRILLIANT,  75, 20, 5,  22, 75, 3 },
    { 60,  ILLUSION, 1, 2, G_ETERNAL, 1, 2, L_BRILLIANT,  75, 20, 5,  22, 75, 3 },
    { ANY, ILLUSION, 2, 5, G_ETERNAL, 2, 3, L_BRILLIANT,  75, 20, 5,  22, 75, 3 },
}
-- { highest item level, { material, min, max, chance }, ... }
local BLUE = {   -- 5-15 is new in Forever; what it gives is a guess, taken from 16-25
    { 25,  { S_GLIMMERING, 1, 1, 100 } }, { 30, { L_GLIMMERING, 1, 1, 100 } },
    { 35,  { S_GLOWING,    1, 1, 100 } }, { 40, { L_GLOWING,    1, 1, 100 } },
    { 45,  { S_RADIANT,    1, 1, 100 } }, { 50, { L_RADIANT,    1, 1, 100 } },
    { 55,  { S_BRILLIANT,  1, 1, 100 } },
    { ANY, { L_BRILLIANT,  1, 1, 99.5 }, { NEXUS, 1, 1, 0.5 } },
}
local EPIC = {
    { 39 },      -- epics start at 40: nothing is known below
    { 45,  { S_RADIANT,   2, 4, 100 } }, { 50, { L_RADIANT, 2, 4, 100 } },
    { 55,  { S_BRILLIANT, 2, 4, 100 } },
    { 60,  { NEXUS, 1, 1, 100 } }, { ANY, { NEXUS, 1, 2, 100 } },
}

local WEAPON, ARMOR = 2, 4   -- item classes

local materials = {}      -- every material above, as a set

for _, b in ipairs(GREEN) do
    materials[b[2]], materials[b[5]] = true, true
    if b[8] then materials[b[8]] = true end
end
for _, bands in ipairs({ BLUE, EPIC }) do
    for _, b in ipairs(bands) do
        for i = 2, #b do materials[b[i][1]] = true end
    end
end

---------------------------------------------------------------------------
-- what an item gives

local function BandFor(bands, level)
    for _, band in ipairs(bands) do
        if level <= band[1] then return band end
    end
end

-- The band of such an item: its table, its row there, and a key for it. Blue and
-- epic weapons give the same as armor.
local function Band(quality, class, level)
    local bands = quality == 2 and GREEN or quality == 3 and BLUE or EPIC
    local band = BandFor(bands, level)
    return bands, band, quality .. ":" .. (quality == 2 and class or 0) .. ":" .. band[1]
end

-- what the table says: list of { material, min, max, chance }
local function FromTable(quality, class, band)
    local list = {}
    if quality == 2 then
        local c = class == WEAPON and 12 or 9    -- where its chances start
        list[1] = { band[2], band[3], band[4], band[c] }
        list[2] = { band[5], band[6], band[7], band[c + 1] }
        if band[8] then list[3] = { band[8], 1, 1, band[c + 2] } end
    else
        for i = 2, #band do list[#list + 1] = { unpack(band[i]) } end
    end
    return list
end

-- shared with the other files of this folder
ns.DisenchantTable = {
    WEAPON = WEAPON,
    ARMOR = ARMOR,
    materials = materials,     -- every one, as a set; Outcomes.lua and Prices.lua add what else you got
    BandFor = BandFor,
    Band = Band,
    FromTable = FromTable,
}
