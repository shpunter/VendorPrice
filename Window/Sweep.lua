-- Scans the categories whose items can be disenchanted (weapons and armor) in the
-- background, one after the other and once per visit, so that each can be marked with the best return in it (Marks.lua).
--
-- The price a search gives for an item may be a bid, or that of an auction of yours. So,
-- as for the list, the promising items are looked up, and only what can really be bought
-- counts. A category's result is worked out once, when all of that is done. If you scan
-- it yourself, what the list shows replaces it.
--
-- Everything else goes first: buying, your scans and their price checks, putting things
-- up, and an open item. While the sweep has the auction house's one list of results, the
-- game's own list keeps showing what it did before.

local _, ns = ...
local Looks, Scan, Buyer, Auto, ui = ns.Looks, ns.Scan, ns.Buyer, ns.Auto, ns.ui

local PAGE_TIMEOUT = 10   -- seconds to wait for a page before asking again
local LOOKUP_TIMEOUT = 5  -- the same for a lookup
local TRIES = 2           -- times something is asked for before it is given up
local SEARCH_WAIT = 15    -- seconds a search of yours has to be answered
local LOAD_WAIT = 6       -- seconds item data has to load
local MAX_LOOKUPS = 20    -- items looked up per category
local MODES = { "vendor", "disenchant" }
local Table = ns.DisenchantTable
local NOT_GEAR = { [4] = true, [19] = true }   -- shirts and tabards (Enum.InventoryType)
local LIST_EVENTS = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" }

local Sweep = {}
ns.Sweep = Sweep

-- the returns that get a mark of their own, best first
Sweep.LEVELS = { 3, 2, 1, 0.5, 0.4, 0.3 }

local todo = {}           -- categories still to scan, in order
-- The one being scanned: { node, phase, items = { [key] = { itemID, itemKey, price } }, ... }
-- Phases: "browse" (its pages), "load" (item data), "materials" (their prices),
-- "check" (looking up the promising items).
local job = nil
local sent = nil          -- what is waited for: { time, timeout, id?, itemID?, item? }
local tries = 0
local sending = false     -- set while the sweep sends its own search for a category
local ticker = nil        -- runs until every category is scanned
local yourSearch = nil    -- the results are of a search of yours: { time, answered? }
local kept = false        -- the game's list doesn't follow the results now
local asked = {}          -- materials looked up, whether that found a price or not
-- by category, then "vendor" or "disenchant": what can be bought, { { unit, worth }, ... }
local results = {}

---------------------------------------------------------------------------
-- the game's list of results

local function KeepList()
    local browse = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
    if kept or not browse then return end
    kept = true
    for _, event in ipairs(LIST_EVENTS) do browse:UnregisterEvent(event) end
end

local function ReleaseList()
    if not kept then return end
    kept = false
    local browse = AuctionHouseFrame.BrowseResultsFrame
    for _, event in ipairs(LIST_EVENTS) do browse:RegisterEvent(event) end
end

-- are the auction house's results the sweep's, and not what its list shows?
function Sweep.HasResults()
    return kept
end

---------------------------------------------------------------------------
-- results

local function Mode()
    return ns.ByDisenchant() and "disenchant" or "vendor"
end

-- 0: too little for a mark, then higher the better
local function Level(ratio)
    for i, least in ipairs(Sweep.LEVELS) do
        if ratio >= least then return #Sweep.LEVELS - i + 1 end
    end
    return 0
end

local function Best(list)
    local best = 0
    for _, e in ipairs(list) do
        if Looks.Pays(e.unit, e.worth) then best = math.max(best, ns.Return(e.worth - e.unit, e.unit)) end
    end
    return best
end

-- the list shows these rows for the category you scanned (List.lua)
function Sweep.Listed(rows)
    local list = {}
    for _, row in ipairs(rows) do list[#list + 1] = { unit = row.auction, worth = row.worth } end
    local node = Scan.current.node
    results[node] = results[node] or {}
    results[node][Mode()] = list
    ns.RefreshMarks()
end

-- is it a category of gear only, and of a slot whose items can be disenchanted?
local function CanScan(node)
    if not (node.filters and #node.filters > 0) or node.implicitFilter then return false end
    local gear = false
    for _, f in ipairs(node.filters) do
        if f.classID ~= Table.WEAPON and f.classID ~= Table.ARMOR then return false end
        if not NOT_GEAR[f.inventoryType or 0] then gear = true end
    end
    return gear
end

-- does this category hold just what the one around it does?
local function SameAsParent(node)
    return node.parent ~= nil and node.filters == node.parent.filters
end

local function IsLeaf(node)
    return not (node.subCategories and #node.subCategories > 0)
end

-- How far a category is: "waiting", "scanning", or "done"; the best return in it so
-- far; and, if it has others inside, how many of those are scanned, and of how many.
-- They are counted at the lowest level: for "Armor", every slot of every kind of armor.
-- nil if it isn't one the sweep scans.
function Sweep.State(node)
    if not CanScan(node) then return nil end
    if SameAsParent(node) then return Sweep.State(node.parent) end
    if IsLeaf(node) then
        -- your own scan of it, until the list is there
        if Scan.current and Scan.current.node == node and ui.frame and ui.frame:IsShown()
            and (Scan.Running() or ns.ListPending()) then return "scanning", 0 end
        local list = results[node] and results[node][Mode()]
        if list then return "done", Best(list) end
        return job and job.node == node and "scanning" or "waiting", 0
    end
    local best, count, total, scanning = 0, 0, 0, false
    for _, sub in ipairs(node.subCategories) do
        if CanScan(sub) and not SameAsParent(sub) then
            local state, ratio, subCount, subTotal = Sweep.State(sub)
            local known = results[sub] and results[sub][Mode()]
            if known then state, ratio = "done", Best(known) end   -- also while you scan it again
            best, scanning = math.max(best, ratio), scanning or state == "scanning"
            count = count + (subCount or state == "done" and 1 or 0)
            total = total + (subTotal or 1)
        end
    end
    if count == total then return "done", best, count, total end
    return (scanning or count > 0 and ticker) and "scanning" or "waiting", best, count, total
end

---------------------------------------------------------------------------
-- working out a category

local function MaterialPrice(itemID)
    return ns.Disenchant.Price(itemID) or asked[itemID] and { price = false } or nil
end

-- its items are loaded: which materials' prices are needed?
local function NeedMaterials()
    local listed = {}
    job.materials = {}
    for _, item in pairs(job.items) do
        item.outcomes = ns.Disenchant.Outcomes(item.itemID)
        for _, o in ipairs(item.outcomes or {}) do
            local known = ns.Disenchant.Price(o[1])
            if not listed[o[1]] and not asked[o[1]] and not (known and known.price) then
                listed[o[1]] = true
                job.materials[#job.materials + 1] = o[1]
            end
        end
    end
end

-- all prices are known: which items may be worth a mark?
local function Judge()
    job.promising, job.lookups = {}, 0
    job.found = { vendor = {}, disenchant = {} }
    for _, item in pairs(job.items) do
        local average = item.outcomes and ns.Disenchant.Average(item.outcomes, MaterialPrice)
        item.worth = {
            vendor = ns.VendorPrice(item.itemID),
            disenchant = average and math.floor(average) or nil,
        }
        for _, mode in ipairs(MODES) do
            local worth = item.worth[mode]
            if worth and Looks.Pays(item.price, worth)
                and Level(ns.Return(worth - item.price, item.price)) > 0 then
                job.promising[#job.promising + 1] = item
                break
            end
        end
    end
end

-- the next item to look up: the one that may give the best mark, if better than the
-- mark there is already
local function NextToCheck()
    if job.lookups >= MAX_LOOKUPS then return nil end
    local best, bestRatio
    for _, mode in ipairs(MODES) do
        local level = Level(Best(job.found[mode]))
        for _, item in ipairs(job.promising) do
            local worth = item.worth[mode]
            if not item.checked and worth and Looks.Pays(item.price, worth) then
                local ratio = ns.Return(worth - item.price, item.price)
                if Level(ratio) > level and (not best or ratio > bestRatio) then
                    best, bestRatio = item, ratio
                end
            end
        end
    end
    return best
end

-- the cheapest that can be bought was looked up; nil: none
local function Checked(item, unit)
    if not unit then return end
    for _, mode in ipairs(MODES) do
        local worth = item.worth[mode]
        if worth then table.insert(job.found[mode], { unit = unit, worth = worth }) end
    end
end

local function JobDone()
    local known = results[job.node] or {}
    for _, mode in ipairs(MODES) do known[mode] = known[mode] or job.found[mode] end  -- the list's stay
    results[job.node] = known
    job = nil
    ns.RefreshMarks()
end

---------------------------------------------------------------------------
-- asking the auction house

local function Allowed()
    if not ns.Posting.MayLookUp() or ns.Posting.Busy() then return false end
    if ui.frame and ui.frame:IsShown() and ns.ListPending() then return false end
    if Auto.Urgent() then return false end       -- prices on screen go first
    local browse = AuctionHouseFrame.BrowseResultsFrame
    return browse and not (browse:IsShown() and Auto.Left() > 0)
end

-- May the results be replaced? The rest of what you searched for loads as you scroll.
local function MayBrowse()
    if not yourSearch then return true end
    if not yourSearch.answered and GetTime() - yourSearch.time < SEARCH_WAIT then return false end
    return C_AuctionHouse.HasFullBrowseResults()
end

local function Browse()
    sent = { time = GetTime(), timeout = PAGE_TIMEOUT }
    if job.more then return C_AuctionHouse.RequestMoreBrowseResults() end
    KeepList()
    yourSearch, sending = nil, true
    local ok = pcall(C_AuctionHouse.SendBrowseQuery, Scan.Query(job.node.filters))
    sending = false
    if not ok then job, sent = nil, nil end      -- stays unmarked
end

local function LookUp(itemKey, item)
    sent = {
        time = GetTime(), timeout = LOOKUP_TIMEOUT,
        id = Looks.KeyID(itemKey), itemID = itemKey.itemID, item = item,
    }
    C_AuctionHouse.SendSearchQuery(itemKey, Looks.SORTS, true)
end

local function Finish()
    if ticker then ticker:Cancel() end
    ticker, job, sent = nil, nil, nil
    ReleaseList()
    ns.RefreshMarks()
end

-- no answer came for what was asked: go on without it after some tries
local function TimedOut()
    tries = tries + 1
    local late = sent
    sent = nil
    if tries < TRIES then
        if late.item then late.item.checked = false end
        return
    end
    tries = 0
    if job.phase == "browse" then
        job = nil                            -- stays unmarked
        ns.RefreshMarks()
    elseif job.phase == "materials" then
        asked[late.itemID] = true
    end
end

-- Asks for the next thing, if that may be done now; returns whether it did.
function Sweep.Step()
    if ticker and Auto.Urgent() and not Auto.current then Auto.Next() end
    if not ticker or (sent and GetTime() - sent.time < sent.timeout) then return false end
    if not Allowed() or not C_AuctionHouse.IsThrottledMessageSystemReady() then return false end
    if sent then TimedOut() end
    while true do
        if not job then
            if not todo[1] then Finish() return false end
            if not MayBrowse() then return false end
            job, tries = { node = table.remove(todo, 1), phase = "browse", items = {}, loading = 0 }, 0
            ns.RefreshMarks()
        end
        if job.phase == "browse" then
            if not job.more and not MayBrowse() then return false end
            Browse()
            return true
        elseif job.phase == "load" then
            if job.loading > 0 and GetTime() < job.loadUntil then return false end
            NeedMaterials()
            job.phase = "materials"
        elseif job.phase == "materials" then
            while job.materials[1] and asked[job.materials[1]] do table.remove(job.materials, 1) end
            if job.materials[1] then
                LookUp(C_AuctionHouse.MakeItemKey(job.materials[1]))
                return true
            end
            Judge()
            job.phase = "check"
        else
            local item = NextToCheck()
            if item then
                item.checked, job.lookups = true, job.lookups + 1
                LookUp(item.itemKey, item)
                return true
            end
            JobDone()
        end
    end
end

---------------------------------------------------------------------------
-- answers

local function StepSoon()
    C_Timer.After(0, Sweep.Step)             -- the other files get the answer first
end

local function Keep(list)
    local mine = job
    for _, r in ipairs(list) do
        local k, price = r.itemKey, r.minPrice
        if k and k.itemID and price and price > 0 then
            local id = Looks.KeyID(k)
            if not mine.items[id] and ns.VendorPrice(k.itemID) == nil then
                mine.loading = mine.loading + 1
                Item:CreateFromItemID(k.itemID):ContinueOnItemLoad(function()
                    mine.loading = mine.loading - 1
                end)
            end
            mine.items[id] = { itemID = k.itemID, itemKey = k, price = price }
        end
    end
end

-- Browse results came: for the sweep, your scan, or a search of yours
function Sweep.OnBrowseResults(list)
    if Scan.Running() then return end
    if yourSearch then yourSearch.answered = true end
    if not (job and job.phase == "browse" and sent) then return end
    sent, tries = nil, 0
    Keep(list)
    if C_AuctionHouse.HasFullBrowseResults() then
        job.phase, job.loadUntil = "load", GetTime() + LOAD_WAIT
    else
        job.more = true
    end
    StepSoon()
end

-- `priceAt(i)` gives the price of one, or nil if that can't be bought
local function Answered(count, priceAt)
    local unit
    if sent.item then
        for i = 1, count do
            local price = priceAt(i)
            if price and price > 0 and (not unit or price < unit) then unit = price end
        end
        Checked(sent.item, unit)
    else
        asked[sent.itemID] = true            -- Disenchant.Seen notes its price
    end
    sent, tries = nil, 0
    StepSoon()
end

local function Buyable(info)
    return info and not info.containsOwnerItem and not info.containsAccountItem
end

local HANDLERS = {
    ITEM_SEARCH_RESULTS_UPDATED = function(itemKey)
        if not (sent and sent.id and itemKey and itemKey.itemID)
            or Looks.KeyID(itemKey) ~= sent.id then return end
        Answered(C_AuctionHouse.GetNumItemSearchResults(itemKey), function(i)
            local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
            return Buyable(info) and info.buyoutAmount or nil    -- none if it only takes bids
        end)
    end,
    COMMODITY_SEARCH_RESULTS_UPDATED = function(itemID)
        if not (sent and sent.id and sent.itemID == itemID) then return end
        Answered(C_AuctionHouse.GetNumCommoditySearchResults(itemID), function(i)
            local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
            return Buyable(info) and info.unitPrice or nil
        end)
    end,
}

-- Another search replaced the results. That only matters while the pages of a category
-- are loading: it is scanned again from its first page.
local function OtherSearch()
    if sending then return end
    yourSearch = not Scan.sending and { time = GetTime() } or nil
    ReleaseList()
    if job and job.phase == "browse" then
        table.insert(todo, 1, job.node)
        job, sent = nil, nil
        ns.RefreshMarks()
    end
end

for _, name in ipairs({ "SendBrowseQuery", "SearchForFavorites", "SearchForItemKeys" }) do
    if C_AuctionHouse and C_AuctionHouse[name] then hooksecurefunc(C_AuctionHouse, name, OtherSearch) end
end

---------------------------------------------------------------------------
-- a visit to the auction house

local function AddLeaves(nodes)
    for _, node in ipairs(nodes) do
        if CanScan(node) and not SameAsParent(node) then
            if IsLeaf(node) then todo[#todo + 1] = node else AddLeaves(node.subCategories) end
        end
    end
end

HANDLERS.AUCTION_HOUSE_CLOSED = function()
    wipe(todo)
    wipe(results)
    wipe(asked)
    yourSearch = nil
    Finish()
end

HANDLERS.AUCTION_HOUSE_SHOW = function()
    if ticker or not AuctionCategories then return end
    wipe(todo)
    AddLeaves(AuctionCategories)
    ticker = C_Timer.NewTicker(0.5, function() Sweep.Step() end)
    ns.RefreshMarks()
end

local events = CreateFrame("Frame")
for event in pairs(HANDLERS) do events:RegisterEvent(event) end
events:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
