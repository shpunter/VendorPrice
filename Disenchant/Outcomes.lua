-- What an item disenchants into: the table (Table.lua), corrected by what your own
-- disenchants gave.

local _, ns = ...
-- from the files loaded before this one
local Table = ns.DisenchantTable
local WEAPON, ARMOR, materials = Table.WEAPON, Table.ARMOR, Table.materials
local BandFor, Band, FromTable = Table.BandFor, Table.Band, Table.FromTable

local Disenchant = {}
ns.Disenchant = Disenchant     -- Prices.lua and Display.lua add to it

local MIN_LEVEL = 5       -- item level; below this nothing can be disenchanted
local NOT_GEAR = { INVTYPE_BODY = true, INVTYPE_TABARD = true } -- shirts, tabards
local ANY = math.huge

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

-- Global for Bag, which marks them in the bags: every material an item (an id or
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
