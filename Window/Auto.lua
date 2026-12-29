-- Background lookups: once a category is scanned, its best items are looked up
-- in turn, before they are listed (List.lua). They wait while you
-- have an item open, a purchase is under way, or a scan runs. A listed item
-- whose lookup was dropped or ran out while buying is looked up again.
--
-- Search results also come whenever the auction house shows an item you
-- opened; those are kept too, so buying it needs no new lookup.

local _, ns = ...
local Looks, Gate, ui = ns.Looks, ns.Gate, ns.ui

local Auto = {
    queue = {},       -- items to look up: { id, itemKey, refresh?, material? }
    later = {},       -- looked up once the queue is empty, and not waited for: the
                      -- prices the professions window needs (Craft\Prices.lua)
    current = nil,    -- the one being looked up
    token = 0,        -- changes on every lookup, so stale timers do nothing
    waiting = false,  -- waits for the auction house to accept queries
}
ns.Auto = Auto

-- is a price on screen waiting, such as that of a reagent of the recipe shown, or just bought?
function Auto.Urgent()
    return Auto.later[1] ~= nil and Auto.later[1].urgent == true
end

local function Browsing()
    local browse = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
    return browse and browse:IsShown()
end

local function Allowed()
    -- also while our window is closed: the professions window needs its prices
    return Gate.Free() and ui.frame          -- buying and the category scan go first
        -- the urgent ones on any page of the auction house, unless an item is open there
        and (Browsing() or Auto.Urgent() and Gate.MayLookUp())
        and not ns.Hunter.Busy()             -- and so do the items you hunt
end

function Auto.Next()
    Auto.current = nil
    if (#Auto.queue == 0 and #Auto.later == 0) or not Allowed() then
        Auto.waiting = false                 -- the next Kick starts over
        return
    end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        Auto.waiting = true                  -- AUCTION_HOUSE_THROTTLED_SYSTEM_READY resumes
        return
    end
    -- what you put up for auction goes first, then the prices of what is up already
    if ns.Posting.TakeTurn() or ns.PostedPrices.TakeTurn() then
        Auto.waiting = true
        return
    end
    -- the background scan of categories goes before what nothing waits for
    if #Auto.queue == 0 and not Auto.Urgent() and ns.Sweep.Step() then
        Auto.waiting = true
        return
    end
    Auto.waiting = false
    local entry = table.remove(#Auto.queue > 0 and Browsing() and Auto.queue or Auto.later, 1)
    Auto.current = entry
    Auto.token = Auto.token + 1
    local token = Auto.token
    C_AuctionHouse.SendSearchQuery(entry.itemKey, Looks.SORTS, true)
    C_Timer.After(5, function()              -- no answer: go on without it
        if Auto.token == token and Auto.current == entry then
            if entry.material and not entry.retried then
                entry.retried = true         -- a material gets a second try
                local queue = entry.later and Auto.later or Auto.queue
                queue[#queue + 1] = entry
            elseif entry.material then
                ns.Disenchant.NoAnswer(entry.material)
            end
            Auto.Next()
            ns.RebuildSoon()
        end
    end)
end

-- look up the items of these rows that have no lookup yet, at most `max`;
-- returns how many that is
function Auto.Check(rows, max)
    local n = 0
    for _, row in ipairs(rows) do
        if not row.price and n < max then
            n = n + 1
            Auto.queue[#Auto.queue + 1] = { id = row.keyID, itemKey = row.result.itemKey }
        end
    end
    return n
end

-- look up a listed item again; its rows are redrawn when the answer comes
function Auto.Refresh(row)
    if Auto.current and Auto.current.id == row.keyID then
        Auto.current.refresh = true
        return
    end
    for _, entry in ipairs(Auto.queue) do
        if entry.id == row.keyID then entry.refresh = true return end
    end
    Auto.queue[#Auto.queue + 1] = { id = row.keyID, itemKey = row.result.itemKey, refresh = true }
end

-- look up what a disenchanting material sells for (Disenchant\Prices.lua)
function Auto.LookUpMaterial(itemID)
    local itemKey = C_AuctionHouse.MakeItemKey(itemID)
    local id = Looks.KeyID(itemKey)
    if Auto.current and Auto.current.id == id then
        Auto.current.later = nil             -- now it is waited for
        return
    end
    for _, entry in ipairs(Auto.queue) do
        if entry.id == id then return end
    end
    for i, entry in ipairs(Auto.later) do
        if entry.id == id then table.remove(Auto.later, i) break end
    end
    Auto.queue[#Auto.queue + 1] = { id = id, itemKey = itemKey, material = itemID }
end

-- the same, when there is nothing else to look up; with `first`, before the others
-- that wait for that and the background scan of categories, on any page
function Auto.LookUpLater(itemID, first)
    local itemKey = C_AuctionHouse.MakeItemKey(itemID)
    local id = Looks.KeyID(itemKey)
    if Auto.current and Auto.current.id == id then return end
    for _, entry in ipairs(Auto.queue) do
        if entry.id == id then return end
    end
    for i, entry in ipairs(Auto.later) do
        if entry.id == id then
            if first then
                entry.urgent = true
                table.insert(Auto.later, 1, table.remove(Auto.later, i))
            end
            return
        end
    end
    table.insert(Auto.later, first and 1 or #Auto.later + 1,
        { id = id, itemKey = itemKey, material = itemID, later = true, urgent = first })
end

-- go on with the lookups, unless one is already under way or waiting
function Auto.Kick()
    if not Auto.current and not Auto.waiting then Auto.Next() end
end

-- a lookup for this item arrived: go on with the next one
local function Done(keyID)
    if Auto.current and Auto.current.id == keyID then
        if Auto.current.refresh then ns.ItemChanged(keyID) end
        Auto.current = nil
        C_Timer.After(0, Auto.Kick)
    end
end

-- how many lookups are left that something waits for
function Auto.Left()
    return #Auto.queue + (Auto.current and not Auto.current.later and 1 or 0)
end

-- forget the lookups still to do; those for later stay
function Auto.Cancel()
    wipe(Auto.queue)
    if Auto.current and Auto.current.later then table.insert(Auto.later, 1, Auto.current) end
    Auto.current, Auto.waiting = nil, false
end

function Auto.OnThrottleReady()
    if Auto.waiting then Auto.Next() end
end

---------------------------------------------------------------------------
-- results the buyer didn't ask for

function Auto.SeenItem(itemKey)
    if not (itemKey and itemKey.itemID) then return end
    -- a material that isn't sold as a commodity: nothing to list, so go on
    if Auto.current and Auto.current.material == itemKey.itemID then return Done(Auto.current.id) end
    local worth = ns.Worth(itemKey.itemID)
    if not worth or worth == 0 then return end
    local look = Looks.ReadItem(itemKey, worth)
    if look then
        local id = Looks.KeyID(itemKey)
        Looks.Set(id, look)
        ns.RebuildSoon()
        Done(id)
    end
end

function Auto.SeenCommodity(itemID)
    if not itemID then return end
    ns.Disenchant.Seen(itemID)
    local keyID
    if Auto.current and Auto.current.itemKey.itemID == itemID then
        keyID = Auto.current.id
    else
        for _, row in ipairs(ui.rows) do
            if row.itemID == itemID then keyID = row.keyID break end
        end
    end
    if not keyID then return end              -- not an item on the list
    local look = Looks.ReadCommodity(itemID, ns.Worth(itemID) or 0)
    if look then
        Looks.Set(keyID, look)
        ns.RebuildSoon()
        Done(keyID)
    end
end
