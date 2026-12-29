-- Scanning the category picked in the auction house, all its pages. Only one that
-- isn't split any further can be scanned ("Weapons" can't, a kind of weapon can).
-- Picking one starts its scan. A search of your own, or buying, stops it.
--
-- What a scan finds is kept in a pool, by item key: only the items a vendor may
-- pay more for, or that can be disenchanted, as the rest never get a row. Your own searches don't add to
-- it. The next scan replaces it, and closing the auction house empties it.

local _, ns = ...
local Looks = ns.Looks

local TIMEOUT = 10        -- seconds to wait for a page before going on
local AUTO_DELAY = 0.3    -- seconds from picking a category to its scan
local LOAD_WAIT = 6       -- seconds a scanned category waits for item data
local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }

local Scan = {
    current = nil,    -- category scanned last, or now: { node, name, filters, implicit }
    running = false,
    pages = 0,        -- pages of it loaded so far
    done = false,     -- scanned to the end
    ended = nil,      -- when the scan ended, finished or stopped
    token = 0,        -- changes on every step, so stale timers do nothing
    waiting = nil,    -- "query" or "more": waits for the auction house to accept queries
    sending = false,  -- set while the scan sends its own query
    pool = {},        -- browse results that may get a row, by item key
    loads = { left = 0 },   -- of this scan: items whose data the game is still loading
}
ns.Scan = Scan

---------------------------------------------------------------------------
-- the pool

local asked = {}          -- items we already waited for once

local function WaitForItem(itemID)
    if asked[itemID] then return end    -- once only, so a missing price can't loop
    asked[itemID] = true
    local loads = Scan.loads           -- each scan has its own, so late items don't count for the next
    loads.left = loads.left + 1
    Item:CreateFromItemID(itemID):ContinueOnItemLoad(function()
        loads.left = loads.left - 1
        ns.RebuildSoon()
    end)
end

-- Is the scanned category ready to be listed? Not while item data is loading;
-- some items never load, so it waits only a few seconds.
function Scan.Settled()
    return not Scan.ended or Scan.loads.left == 0 or GetTime() - Scan.ended > LOAD_WAIT
end

-- Keeps the given browse results (a new page, or a whole new search) if they
-- belong to the scan.
function Scan.Collect(results)
    if not Scan.running or Scan.waiting == "query" or not results then return end
    for _, r in ipairs(results) do
        local k = r.itemKey
        if k and k.itemID then
            local id = Looks.KeyID(k)
            local auction = r.minPrice
            local vendor = ns.VendorPrice(k.itemID)
            if not auction or auction <= 0 then
                Scan.pool[id] = nil
            elseif vendor == nil then
                Scan.pool[id] = r                -- not cached yet: decide once it loads
                WaitForItem(k.itemID)
            elseif vendor > auction or ns.Disenchant.Outcomes(k.itemID) then
                Scan.pool[id] = r
            else
                Scan.pool[id] = nil              -- a later, dearer result replaces a cheap one
            end
        end
    end
end

---------------------------------------------------------------------------
-- what to scan

-- every item quality, so nothing is left out (greys are often the cheapest)
local function QualityFilters()
    local list = {}
    for name, value in pairs(Enum.AuctionHouseFilter or {}) do
        if type(name) == "string" and name:match("Quality$") then
            list[#list + 1] = value
        end
    end
    return list
end

-- The category picked in the auction house, or nil and why it can't be scanned.
function Scan.Active()
    local list = AuctionHouseFrame and AuctionHouseFrame.CategoriesList
    local node = list and list.GetCategoryData and list:GetCategoryData()
    if not node then return nil, "Pick a category in the auction house to scan it." end
    if node.HasFlag and node:HasFlag("WOW_TOKEN_FLAG") then
        return nil, "The WoW Token can't be scanned. Pick another category."
    end
    if node.subCategories and #node.subCategories > 0 then
        return nil, string.format("Pick a category inside %s to scan it.", node.name)
    end
    -- without a filter the search would be for the whole auction house
    if not (node.filters and #node.filters > 0) and not node.implicitFilter then
        return nil, string.format("%s can't be scanned. Pick another category.", node.name)
    end
    local name, parent = node.name, node.parent
    while parent do
        name, parent = parent.name .. " > " .. name, parent.parent
    end
    return { node = node, name = name, filters = node.filters, implicit = node.implicitFilter }
end

-- is this the category scanned last, or now?
function Scan.IsCurrent(cat)
    return Scan.current ~= nil and Scan.current.node == cat.node
end

---------------------------------------------------------------------------
-- stepping through the pages

local SendQuery, RequestMore

-- may the scan send something now? Cancelling your auctions goes first (Sell\Sold.lua).
local function Ready()
    return C_AuctionHouse.IsThrottledMessageSystemReady() and not ns.ScanMustWait()
end

-- The scan ended, finished or stopped: what was found gets listed, after the
-- price lookups.
local function Finish()
    Scan.running = false
    Scan.waiting = nil
    Scan.token = Scan.token + 1
    Scan.ended = GetTime()
    ns.RefreshMarks()
    ns.RebuildSoon()
    C_Timer.After(LOAD_WAIT + 0.5, ns.RebuildSoon)   -- item data is waited for until then
    ns.UpdateStatus()
end

-- every step restarts the timeout; one that runs out retries or gives up
local function Step()
    Scan.token = Scan.token + 1
    local token = Scan.token
    C_Timer.After(TIMEOUT, function()
        if Scan.token ~= token or not Scan.running then return end
        if Scan.waiting == "more" then RequestMore()
        elseif Scan.waiting == "query" then SendQuery()
        else Finish() end                -- no answer: list what there is
    end)
end

-- a search for everything these filters let through, cheapest first
function Scan.Query(classFilters, implicit)
    local filters = QualityFilters()
    if implicit then filters[#filters + 1] = implicit end
    return {
        searchString = "",
        sorts = SORTS,
        minLevel = 0,
        maxLevel = 0,
        filters = filters,
        itemClassFilters = classFilters or {},
    }
end

function SendQuery()
    local cat = Scan.current
    Step()
    if not Ready() then
        Scan.waiting = "query"           -- AUCTION_HOUSE_THROTTLED_SYSTEM_READY resumes
        return
    end
    Scan.waiting = nil
    Scan.sending = true
    local ok, err = pcall(C_AuctionHouse.SendBrowseQuery, Scan.Query(cat.filters, cat.implicit))
    Scan.sending = false
    if not ok then
        ns.Warn("couldn't scan " .. cat.name .. ": " .. tostring(err))
        Finish()
    end
end

function RequestMore()
    Step()
    if not Ready() then
        Scan.waiting = "more"
        return
    end
    Scan.waiting = nil
    C_AuctionHouse.RequestMoreBrowseResults()
end

---------------------------------------------------------------------------
-- control

-- scan the category picked in the auction house
function Scan.Start()
    if Scan.running then return end
    local cat, why = Scan.Active()
    if not cat then return ns.Warn(why) end
    if ns.Buyer.state ~= "idle" then ns.Buyer.Reset() end   -- one search at a time
    ns.Auto.Cancel()
    Looks.Clear()                        -- a scan looks prices up afresh
    wipe(Scan.pool)
    Scan.loads = { left = 0 }
    Scan.current, Scan.running = cat, true
    Scan.pages, Scan.done, Scan.ended = 0, false, nil
    ns.ScanStarted()
    ns.RefreshMarks()
    SendQuery()
    ns.UpdateStatus()
end

function Scan.Stop()
    if Scan.running then Finish() end
end

-- A category was picked: scan it, and no longer the one before. A moment later,
-- as whatever picked it may also search there itself (KeyboardNavigator does), which would
-- stop the scan.
local picks = 0           -- changes on every pick, so stale timers do nothing
function Scan.Picked()
    picks = picks + 1
    local pick = picks
    local cat = Scan.Active()
    if not (cat and Scan.IsCurrent(cat)) then Scan.Stop() end
    if not cat then return end
    C_Timer.After(AUTO_DELAY, function()
        if pick ~= picks or not (ns.ui.frame and ns.ui.frame:IsVisible()) then return end
        local now = Scan.Active()
        if now and now.node == cat.node then Scan.Start() end   -- nothing if it is under way
    end)
end

-- the auction house closed
function Scan.Reset()
    picks = picks + 1
    Scan.running, Scan.waiting = false, nil
    Scan.token = Scan.token + 1
    Scan.current, Scan.done, Scan.ended = nil, false, nil
    wipe(Scan.pool)
    ns.ClearList()
    ns.UpdateStatus()
end

function Scan.Running()
    return Scan.running
end

---------------------------------------------------------------------------
-- auction house events

-- browse results arrived
function Scan.OnBrowseResults()
    if not Scan.running or Scan.waiting == "query" then return end
    Scan.pages = Scan.pages + 1
    if C_AuctionHouse.HasFullBrowseResults() then
        Scan.done = true
        Finish()
    else
        RequestMore()
        ns.UpdateStatus()
    end
end

function Scan.OnThrottleReady()
    if not Scan.running then return end
    if Scan.waiting == "query" then SendQuery()
    elseif Scan.waiting == "more" then RequestMore() end
end

-- a browse search the scan didn't send (yours, or the game's) stops it
local function OtherSearch()
    if not Scan.sending then Scan.Stop() end
end

if C_AuctionHouse then
    for _, name in ipairs({ "SendBrowseQuery", "SearchForFavorites", "SearchForItemKeys" }) do
        if C_AuctionHouse[name] then hooksecurefunc(C_AuctionHouse, name, OtherSearch) end
    end
end
