-- What disenchanting materials sell for at the lowest auction prices now, and what an
-- item's materials bring on average. The materials of the items listed are looked up
-- in the background (Auto.lua), once the list is shown.

local _, ns = ...
-- from the files loaded before this one
local Disenchant, materials = ns.Disenchant, ns.DisenchantTable.materials

local PRICE_TTL = 300     -- seconds until a material's price is looked up again
local CUT = 0.05          -- the auction house keeps this share of a sale

local prices = {}         -- by material: { price, time }; price false: none for sale, or no answer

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

-- a material's price of this visit, { price = copper or false }; nil: not looked up yet
function Disenchant.Price(itemID) return prices[itemID] end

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
