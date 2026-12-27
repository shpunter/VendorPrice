-- What an item disenchants into, and what that sells for at the lowest auction
-- prices now. The materials of the items listed are looked up in the background
-- (Auto.lua), once the list is shown.
--
-- Bands go by item level and are those of the WoW Forever client
-- (https://wago.tools/db2/ItemDisenchantLoot). The client does not say what a
-- band gives; that is older data, from
-- https://warcraft.wiki.gg/wiki/Disenchanting_tables, so it is corrected by what your
-- own disenchants give.
--
-- This is the only place that knows any of it. Other addons ask through the globals
-- AuctionMagic_CanDisenchant, AuctionMagic_Disenchant and
-- AuctionMagic_AddDisenchantTooltip.

local _, ns = ...

local Disenchant = {}
ns.Disenchant = Disenchant

local PRICE_TTL = 300     -- seconds until a material's price is looked up again
local RARE = 1            -- outcomes below this chance (%) are only in the tooltip
local LINES = 2           -- materials shown in the column; the tooltip has them all
local CUT = 0.05          -- the auction house keeps this share of a sale
local MIN_LEVEL = 5       -- item level; below this nothing can be disenchanted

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

local WEAPON, ARMOR = 2, 4                                        -- item classes
local NOT_GEAR = { INVTYPE_BODY = true, INVTYPE_TABARD = true }   -- shirts, tabards

local prices = {}         -- by material: { price, time }; price false: none for sale, or no answer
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

---------------------------------------------------------------------------
-- what your own disenchants gave (DisenchantLearn.lua)
--
-- AuctionMagicDisenchants, saved, keeps them by quality, class and item level:
--   ["2:4:18"] = { n = disenchants, got = { [material] = { [amount] = times } } }

local TRUST = 20          -- the table counts as this many disenchants of yours
local DISTRUST = 2        -- the same once something came that isn't in the table
local ENOUGH = 10         -- times a material came until only the amounts seen count

local merged = {}         -- by band key: { list, n }

-- your disenchants of a band: how many, and { [material] = { times, sum, min, max } }
local function Learned(quality, class, bands, band)
    local n, got = 0, {}
    for key, entry in pairs(AuctionMagicDisenchants or {}) do
        local q, c, level = key:match("^(%d+):(%d+):(%d+)$")
        q, c, level = tonumber(q), tonumber(c), tonumber(level)
        if q == quality and (q ~= 2 or c == class) and BandFor(bands, level) == band then
            n = n + entry.n
            for material, amounts in pairs(entry.got) do
                local g = got[material] or { times = 0, sum = 0, min = ANY, max = 0 }
                got[material] = g
                for amount, times in pairs(amounts) do
                    g.times, g.sum = g.times + times, g.sum + amount * times
                    g.min, g.max = math.min(g.min, amount), math.max(g.max, amount)
                end
            end
        end
    end
    return n, got
end

-- the table corrected by what you got: { material, min, max, chance, average }
local function Merge(quality, class, bands, band)
    local list = FromTable(quality, class, band)
    local n, got = Learned(quality, class, bands, band)
    if n == 0 then return list, 0 end
    local inTable = {}
    for _, o in ipairs(list) do inTable[o[1]] = true end
    local trust = #list > 0 and TRUST or 0
    for material in pairs(got) do
        if not inTable[material] then
            trust = math.min(trust, DISTRUST)
            list[#list + 1] = { material, ANY, 0, 0 }
            materials[material] = true
        end
    end
    for _, o in ipairs(list) do
        local g = got[o[1]]
        o[4] = (o[4] * trust + (g and g.times or 0) * 100) / (trust + n)
        if g and g.times >= ENOUGH then
            o[2], o[3], o[5] = g.min, g.max, g.sum / g.times
        elseif g then
            o[2], o[3] = math.min(o[2], g.min), math.max(o[3], g.max)
        end
    end
    return list, n
end

-- Whether an item (an id or a link) can be disenchanted, also if it isn't known what it
-- gives; then its quality, class and level. false while the item isn't loaded.
function Disenchant.Can(item)
    local _, _, quality, level, _, _, _, _, slot, _, _, class = C_Item.GetItemInfo(item)
    if not level or level < MIN_LEVEL or quality < 2 or quality > 4 then return false end
    if (class ~= WEAPON and class ~= ARMOR) or NOT_GEAR[slot] or ns.NoDisenchant[ns.ToItemID(item)] then return false end
    return true, quality, class, level
end

-- Global for Bag and KeyboardNavigator, which offer such items for disenchanting.
function AuctionMagic_CanDisenchant(item)
    return (Disenchant.Can(item))
end

-- list of { material, min, max, chance, average? }, likeliest first, and how many of
-- your disenchants it is based on; nil if the item (an id or a link) can't be
-- disenchanted
function Disenchant.Outcomes(item)
    local can, quality, class, level = Disenchant.Can(item)
    if not can then return nil end
    local bands, band, key = Band(quality, class, level)
    local m = merged[key]
    if not m then
        m = {}
        m.list, m.n = Merge(quality, class, bands, band)
        table.sort(m.list, function(x, y)
            if x[4] ~= y[4] then return x[4] > y[4] end
            return x[1] < y[1]
        end)
        merged[key] = m
    end
    if not m.list[1] then return nil end
    return m.list, m.n
end

-- Global for ProfCalc, which marks them in the bags: every material an item (an id or
-- a link) may give, a list of { material, min, max, chance }, likeliest first; nil if
-- none, or while the item isn't loaded. Not to be changed: it is shared.
function AuctionMagic_Disenchant(item)
    return (Disenchant.Outcomes(item))
end

-- one of your disenchants: the item, and what it gave as { [itemID] = count }
function Disenchant.Learn(link, loot)
    local name, _, quality, level, _, _, _, _, _, _, _, class = C_Item.GetItemInfo(link)
    if not level or quality < 2 or quality > 4 or (class ~= WEAPON and class ~= ARMOR) then return end
    local _, band = Band(quality, class, level)
    local expected = {}
    for _, o in ipairs(FromTable(quality, class, band)) do expected[o[1]] = o end

    AuctionMagicDisenchants = AuctionMagicDisenchants or {}
    local key = quality .. ":" .. class .. ":" .. level
    local entry = AuctionMagicDisenchants[key] or { n = 0, got = {} }
    AuctionMagicDisenchants[key] = entry
    entry.n = entry.n + 1
    for material, amount in pairs(loot) do
        local amounts = entry.got[material] or {}
        entry.got[material] = amounts
        amounts[amount] = (amounts[amount] or 0) + 1
        local o = expected[material]
        if not o or amount < o[2] or amount > o[3] then
            ns.Print(string.format("%s (item level %d) gave %d %s, which the disenchant table didn't expect. Learned.",
                name, level, amount, C_Item.GetItemInfo(material) or ("item " .. material)))
        end
    end
    wipe(merged)
    ns.UpdateDisenchant()
end

-- /amde: everything learned, by item level
function Disenchant.PrintLearned()
    local KINDS = { ["2:2"] = "Green weapons", ["2:4"] = "Green armor", ["3:2"] = "Blue weapons",
        ["3:4"] = "Blue armor", ["4:2"] = "Epic weapons", ["4:4"] = "Epic armor" }
    local entries, total = {}, 0
    for key, entry in pairs(AuctionMagicDisenchants or {}) do
        local kind, level = key:match("^(%d+:%d+):(%d+)$")
        entries[#entries + 1] = { kind = kind, level = tonumber(level), n = entry.n, got = entry.got }
        total = total + entry.n
    end
    if total == 0 then return ns.Print("no disenchants of yours seen yet.") end
    table.sort(entries, function(x, y)
        if x.kind ~= y.kind then return x.kind < y.kind end
        return x.level < y.level
    end)
    ns.Print(string.format("learned from %d disenchants of yours:", total))
    for _, e in ipairs(entries) do
        local parts = {}
        for material, amounts in pairs(e.got) do
            local name = C_Item.GetItemInfo(material) or ("item " .. material)
            for amount, times in pairs(amounts) do
                parts[#parts + 1] = string.format("%d %s (%d times)", amount, name, times)
            end
        end
        table.sort(parts)
        print(string.format("%s, item level %d, %d disenchanted: %s",
            KINDS[e.kind] or e.kind, e.level, e.n, table.concat(parts, ", ")))
    end
end

---------------------------------------------------------------------------
-- prices

local function SetPrice(itemID, price)
    prices[itemID] = { price = price, time = GetTime() }
    ns.UpdateDisenchant()
end

-- have the materials of these rows looked up, unless their prices are recent
function Disenchant.LookUp(rows)
    for _, row in ipairs(rows) do
        for _, o in ipairs(Disenchant.Outcomes(row.itemID) or {}) do
            local known = prices[o[1]]
            if not known or GetTime() - known.time > PRICE_TTL then
                ns.Auto.LookUpMaterial(o[1])
            end
        end
    end
end

-- search results came for a commodity: note the lowest price if it is a material
function Disenchant.Seen(itemID)
    if not materials[itemID] then return end
    local lowest = false
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and (not lowest or info.unitPrice < lowest) then
            lowest = info.unitPrice
        end
    end
    SetPrice(itemID, lowest)
end

-- the auction house didn't answer for this material; an older price stays
function Disenchant.NoAnswer(itemID)
    if not prices[itemID] then SetPrice(itemID, false) end
end

function Disenchant.Clear() wipe(prices) end

-- What one item's materials bring on average, after the auction house's cut: every
-- outcome by its chance, the rare ones too. Second value: "loading" while a price
-- is still to come (no average yet), "partial" if a material without a price
-- counts as nothing. nil alone: none has a price. `priceOf` finds a material's
-- price, { price = copper or false }; the prices of this visit if left out.
local function Average(outcomes, priceOf)
    local sum, any, state = 0, false, nil
    for _, o in ipairs(outcomes) do
        local known
        if priceOf then known = priceOf(o[1]) else known = prices[o[1]] end
        if not known then return nil, "loading" end
        if known.price then
            any = true
            sum = sum + known.price * (o[5] or (o[2] + o[3]) / 2) * o[4] / 100
        else
            state = "partial"
        end
    end
    if not any then return nil end
    return sum * (1 - CUT), state
end
Disenchant.Average = Average

-- the average for one of this item; nil if it can't be disenchanted, or while
-- a price is missing
function Disenchant.Worth(itemID)
    local outcomes = Disenchant.Outcomes(itemID)
    local average = outcomes and Average(outcomes)
    return average and math.floor(average)
end

---------------------------------------------------------------------------
-- showing them

-- without the copper once there is silver, so a range fits its column
local function Short(copper)
    if copper >= 100 then copper = math.floor(copper / 100) * 100 end
    return ns.Money(copper)
end

-- what one outcome sells for, written by `format`: a range if its count varies
local function MoneyText(outcome, format)
    local known = prices[outcome[1]]
    if not known then return "..." end               -- still looked up
    if not known.price then return "no price" end
    local low, high = format(known.price * outcome[2]), format(known.price * outcome[3])
    return low == high and low or low .. " - " .. high
end

-- the material's icon and how many
local function CountText(outcome)
    local low, high = outcome[2], outcome[3]
    return string.format("|T%s:14:14:0:0:64:64:5:59:5:59|t %s",
        tostring(C_Item.GetItemIconByID(outcome[1]) or 134400),    -- 134400: question mark
        low == high and tostring(low) or low .. "-" .. high)
end
Disenchant.CountText = CountText

-- the column: a line with chance, material and money for each of the likeliest materials
function Disenchant.Text(itemID)
    local outcomes = Disenchant.Outcomes(itemID)
    if not outcomes then return "|cff808080-|r" end
    local lines = {}
    for _, o in ipairs(outcomes) do
        if o[4] >= RARE and #lines < LINES then
            lines[#lines + 1] = string.format("|cff33ff99%d%%|r %s  %s",
                math.floor(o[4] + 0.5), CountText(o), MoneyText(o, Short))
        end
    end
    return table.concat(lines, "\n")
end

-- a profit in green, a loss in red
local function ProfitText(profit, format)
    local copper = math.floor(math.abs(profit) + 0.5)
    if profit < 0 and copper > 0 then return "|cffff4040-" .. format(copper) .. "|r" end
    return "|cff1aff1a" .. format(copper) .. "|r"
end

-- the column: average profit of buying one at this auction price to disenchant it
function Disenchant.ProfitText(itemID, auction)
    local outcomes = Disenchant.Outcomes(itemID)
    if not outcomes then return "|cff808080-|r" end
    local average, state = Average(outcomes)
    if state == "loading" then return "|cff808080...|r" end
    if not average then return "|cff808080no price|r" end
    return ProfitText(average - auction, Short)
end

-- the material's icon, how many and its name
local function MaterialText(outcome)
    return CountText(outcome) .. " " .. (C_Item.GetItemInfo(outcome[1]) or ("item " .. outcome[1]))
end

-- an outcome with its chance
local function ChanceText(outcome)
    return string.format("%s%% %s", math.floor(outcome[4] * 10 + 0.5) / 10, MaterialText(outcome))
end

local function AddLearnedLine(tooltip, learnedFrom)
    if learnedFrom == 0 then return end
    tooltip:AddLine(string.format("Corrected by %d |4disenchant:disenchants; of yours", learnedFrom), 0.7, 0.7, 0.7)
end

-- Every material that disenchanting all these items may give: list of
-- { material, min, max, average }, most first, and how many of the items it is
-- unknown for. A material that isn't certain to come has a min of 0.
local function Total(items)
    local list, byMaterial, unknown = {}, {}, 0
    for _, item in ipairs(items) do
        local outcomes = Disenchant.Outcomes(item)
        if not outcomes then unknown = unknown + 1 end
        for _, o in ipairs(outcomes or {}) do
            local t = byMaterial[o[1]]
            if not t then
                t = { o[1], 0, 0, 0 }
                byMaterial[o[1]] = t
                list[#list + 1] = t
            end
            if o[4] >= 100 then t[2] = t[2] + o[2] end
            t[3] = t[3] + o[3]
            t[4] = t[4] + (o[5] or (o[2] + o[3]) / 2) * o[4] / 100
        end
    end
    table.sort(list, function(x, y)
        if x[4] ~= y[4] then return x[4] > y[4] end
        return x[1] < y[1]
    end)
    return list, unknown
end

-- Global for ProfCalc and Bag: adds to a tooltip everything these items (a list of ids
-- or links) may give. One item: each material with its chance. Several: how many of
-- each material all of them together give, at least, at most and on average.
function AuctionMagic_AddDisenchantTooltip(tooltip, items)
    if #items == 1 then
        local outcomes, learnedFrom = Disenchant.Outcomes(items[1])
        if not outcomes then return end
        tooltip:AddLine(" ")
        tooltip:AddLine("Disenchants into")
        for _, o in ipairs(outcomes) do tooltip:AddLine(ChanceText(o), 1, 1, 1) end
        AddLearnedLine(tooltip, learnedFrom)
        return
    end
    local list, unknown = Total(items)
    if list[1] then
        tooltip:AddLine(" ")
        tooltip:AddDoubleLine(string.format("All %d may give", #items), "on average")
        for _, t in ipairs(list) do
            tooltip:AddDoubleLine(MaterialText(t), t[4] < 0.1 and "< 0.1" or string.format("%.1f", t[4]), 1, 1, 1, 1, 1, 1)
        end
    end
    if unknown > 0 then
        tooltip:AddLine(string.format("Not known for %d of them", unknown), 0.7, 0.7, 0.7)
    end
end

-- every outcome with its chance and money, and the average
function Disenchant.AddToTooltip(tooltip, itemID, auction)
    local outcomes, learnedFrom = Disenchant.Outcomes(itemID)
    if not outcomes then return end
    tooltip:AddLine(" ")
    tooltip:AddLine("Disenchants into (lowest auction prices)")
    for _, o in ipairs(outcomes) do
        tooltip:AddDoubleLine(ChanceText(o), MoneyText(o, ns.Money), 1, 1, 1, 1, 1, 1)
    end
    AddLearnedLine(tooltip, learnedFrom)
    local average, state = Average(outcomes)
    if not average then return end
    tooltip:AddDoubleLine("Average disenchant profit each", ProfitText(average - auction, ns.Money), 1, 1, 1, 1, 1, 1)
    if state == "partial" then
        tooltip:AddLine("Materials without a price count as nothing.", 0.7, 0.7, 0.7, true)
    end
end

-- have the materials' names ready for the tooltips
local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
    for itemID in pairs(materials) do C_Item.RequestLoadItemDataByID(itemID) end
end)

-- the game searches only for items it has loaded, so have the materials ready
ns.OnAuctionHouseLoaded(function()
    for _, entry in pairs(AuctionMagicDisenchants or {}) do
        for material in pairs(entry.got) do materials[material] = true end
    end
    for itemID in pairs(materials) do
        C_Item.RequestLoadItemDataByID(itemID)
        C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(itemID))
    end
end)
