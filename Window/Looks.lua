-- A "look" is what a lookup of one item found: its auctions that cost less
-- than one is worth (ns.Worth: what a vendor pays, or what disenchanting it
-- brings) by at least the least profit asked for, as tiers (cheapest first), grouped by unit price into
-- look.prices. Items are bought a whole auction at a time, commodities in any
-- amount. Looks are kept a few minutes, by item key.
--
--   look = { worth, time, commodity?, tiers = { {qty, unit, price?, auctionID?} },
--            prices = { {key, unit, qty} }, units }

local _, ns = ...

local Looks = {}
ns.Looks = Looks

local LOOK_TTL = 300      -- seconds a lookup stays trusted
local ALL = math.huge
Looks.ALL = ALL

-- lookups ask for the cheapest auctions first
Looks.SORTS = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }

local looked = {}         -- by item key

function Looks.KeyID(k)
    return string.format("%d:%d:%d:%d", k.itemID, k.itemLevel or 0, k.itemSuffix or 0, k.battlePetSpeciesID or 0)
end

function Looks.Get(id)
    local look = looked[id]
    if look and GetTime() - look.time > LOOK_TTL then
        looked[id] = nil
        return nil
    end
    return look
end

function Looks.Set(id, look) looked[id] = look end
function Looks.Drop(id) looked[id] = nil end
function Looks.Clear() wipe(looked) end

---------------------------------------------------------------------------
-- math

-- Is one unit at this price worth buying? It must cost less than it is worth, by at
-- least the profit asked for (AuctionMagicMinProfit, saved, in copper; nil: any).
function Looks.Pays(unit, worth)
    return unit < worth and worth - unit >= (AuctionMagicMinProfit or 0)
end

-- one key per unit price (item stacks can give a fractional unit price)
local function PriceKey(unit)
    return string.format("%.2f", unit)
end

-- sorts the tiers and groups them by unit price into look.prices
function Looks.Summarize(look)
    table.sort(look.tiers, function(a, b) return a.unit < b.unit end)
    look.prices, look.units = {}, 0
    local byKey = {}
    for _, t in ipairs(look.tiers) do
        local pk = PriceKey(t.unit)
        local p = byKey[pk]
        if not p then
            p = { key = pk, unit = t.unit, qty = 0 }
            byKey[pk] = p
            look.prices[#look.prices + 1] = p
        end
        p.qty = p.qty + t.qty
        look.units = look.units + t.qty
    end
end

-- What buying takes: units, cost, profit, and (items) the auctions used.
-- sel.limit caps all units; sel.only[priceKey] caps the units at that price,
-- and prices not in sel.only are taken only if sel.others.
-- Commodities: the server always sells the cheapest units first, so the
-- cost is the cheapest fill of the total.
function Looks.Plan(look, sel)
    sel = sel or {}
    local limit = sel.limit or ALL
    local function Budget(pk)
        if not sel.only then return ALL end
        return sel.only[pk] or (sel.others and ALL or 0)
    end
    local units, cost, used = 0, 0, {}
    if look.commodity then
        local total = 0
        for _, p in ipairs(look.prices) do
            total = total + math.min(p.qty, Budget(p.key))
        end
        total = math.min(total, limit)
        for _, t in ipairs(look.tiers) do
            local take = math.min(t.qty, total - units)
            if take <= 0 then break end
            units, cost = units + take, cost + take * t.unit
        end
    else
        local left = {}
        for _, t in ipairs(look.tiers) do
            local pk = PriceKey(t.unit)
            if left[pk] == nil then left[pk] = Budget(pk) end
            if t.qty <= left[pk] and units + t.qty <= limit then
                left[pk] = left[pk] - t.qty
                units, cost = units + t.qty, cost + t.price
                used[#used + 1] = t
            end
        end
    end
    return units, cost, look.worth * units - cost, used
end

-- one price row's own numbers: up to n units at exactly that price
function Looks.TierPlan(look, price, n)
    if look.commodity then
        local units = math.min(price.qty, n or ALL)
        return units, units * price.unit, units * (look.worth - price.unit)
    end
    return Looks.Plan(look, { only = { [price.key] = n or ALL } })
end

---------------------------------------------------------------------------
-- reading search results into a look. Each reader returns nil after asking
-- for more results while the last loaded one is still cheap: the next
-- results event calls it again.

function Looks.ReadItem(itemKey, worth)
    local n = C_AuctionHouse.GetNumItemSearchResults(itemKey)
    -- buyoutAmount is the price of one unit, not of the whole auction
    local function Cheap(info)
        return info and info.buyoutAmount and Looks.Pays(info.buyoutAmount, worth)
    end
    local last = n > 0 and C_AuctionHouse.GetItemSearchResultInfo(itemKey, n)
    if Cheap(last) and not C_AuctionHouse.HasFullItemSearchResults(itemKey) then
        C_AuctionHouse.RequestMoreItemSearchResults(itemKey)
        return nil
    end
    local look = { worth = worth, tiers = {}, time = GetTime() }
    for i = 1, n do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if Cheap(info) and not info.containsOwnerItem and not info.containsAccountItem then
            local q = info.quantity or 1
            look.tiers[#look.tiers + 1] = {
                auctionID = info.auctionID, qty = q,
                price = info.buyoutAmount * q, unit = info.buyoutAmount,
            }
        end
    end
    Looks.Summarize(look)
    return look
end

-- is this auction, not one of yours, among the results loaded so far?
function Looks.HasAuction(itemKey, auctionID)
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info and info.auctionID == auctionID then
            return info.buyoutAmount ~= nil and not info.containsOwnerItem and not info.containsAccountItem
        end
    end
    return false
end

function Looks.ReadCommodity(itemID, worth)
    local n = C_AuctionHouse.GetNumCommoditySearchResults(itemID)
    local last = n > 0 and C_AuctionHouse.GetCommoditySearchResultInfo(itemID, n)
    if last and Looks.Pays(last.unitPrice, worth)
            and not C_AuctionHouse.HasFullCommoditySearchResults(itemID) then
        C_AuctionHouse.RequestMoreCommoditySearchResults(itemID)
        return nil
    end
    local look = { commodity = true, worth = worth, tiers = {}, time = GetTime() }
    for i = 1, n do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and Looks.Pays(info.unitPrice, worth) and not info.containsOwnerItem and not info.containsAccountItem then
            look.tiers[#look.tiers + 1] = { qty = info.quantity, unit = info.unitPrice }
        end
    end
    Looks.Summarize(look)
    return look
end
