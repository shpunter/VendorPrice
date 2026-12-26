-- Which scanned items get a row: those worth more than the cheapest auction, by at
-- least the profit asked for in the window (Looks.Pays). The
-- buttons in the window (AuctionMagicSort) say what an item is worth: what a vendor
-- pays, or what its materials bring on average once disenchanted. Before a lookup an item has one row (its cheapest price, every unit
-- listed); after one, a row per price worth buying.

local _, ns = ...
local Looks = ns.Looks

local ITEMS = 100         -- items listed

-- sorting by average disenchant profit, not vendor profit?
function ns.ByDisenchant()
    return AuctionMagicSort == "disenchant"
end

function ns.ProfitName()
    return ns.ByDisenchant() and "Avg profit" or "Vendor profit"
end

-- What each copper spent earns: 0.25 is a profit of a quarter of the price. The
-- list and the buying go by this, best first.
function ns.Return(profit, cost)
    return cost > 0 and profit / cost or 0
end

-- what one of an item is worth; nil while that isn't known
function ns.Worth(itemID)
    if ns.ByDisenchant() then return ns.Disenchant.Worth(itemID) end
    return ns.VendorPrice(itemID)
end

-- The rows of one item, cheapest price first; none if it isn't worth
-- more, or a lookup found nothing to buy (e.g. only your own auctions).
function ns.ItemRows(result)
    local rows = {}
    local itemKey, auction = result.itemKey, result.minPrice
    if not (itemKey and itemKey.itemID and auction and auction > 0) then return rows end
    local name, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(itemKey.itemID)
    local worth = ns.Worth(itemKey.itemID)
    if not worth or not Looks.Pays(auction, worth) then return rows end   -- nil: not known yet

    local id = Looks.KeyID(itemKey)
    local look = Looks.Get(id)
    local function Add(row)
        row.result, row.itemID, row.keyID = result, itemKey.itemID, id
        row.name, row.quality, row.icon, row.worth = name, quality, icon, worth
        row.vendor = ns.VendorPrice(itemKey.itemID)
        row.listed = result.totalQuantity
        row.profit = worth - row.auction
        row.ratio = ns.Return(row.profit, row.auction)
        rows[#rows + 1] = row
    end
    if not look then
        Add({ rowKey = id, auction = auction, quantity = result.totalQuantity })
    else
        for i, p in ipairs(look.prices) do
            Add({
                rowKey = id .. "@" .. p.key,
                price = p,
                look = look,
                first = i == 1,
                auction = p.unit,
                quantity = p.qty,
            })
        end
    end
    return rows
end

-- Highest return first, whatever item a row belongs to; then most profit per unit.
function ns.SortRows(rows)
    table.sort(rows, function(a, b)
        if a.ratio ~= b.ratio then return a.ratio > b.ratio end
        if a.profit ~= b.profit then return a.profit > b.profit end
        return a.rowKey < b.rowKey
    end)
end

-- The rows of the scanned category's best items, sorted, and how many of its
-- items are worth buying.
function ns.BestRows()
    local items = {}
    for _, result in pairs(ns.Scan.pool) do
        local rows = ns.ItemRows(result)
        if rows[1] then items[#items + 1] = rows end
    end
    table.sort(items, function(a, b)
        if a[1].ratio ~= b[1].ratio then return a[1].ratio > b[1].ratio end
        if a[1].profit ~= b[1].profit then return a[1].profit > b[1].profit end
        return a[1].keyID < b[1].keyID
    end)
    local best = {}
    for i = 1, math.min(#items, ITEMS) do
        for _, row in ipairs(items[i]) do best[#best + 1] = row end
    end
    ns.SortRows(best)
    return best, #items
end
