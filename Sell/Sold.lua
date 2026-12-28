-- Follows what became of the items you put up (Posted.lua): sold, partly sold, cancelled
-- or run out. The game tells only while the auction house is open, and only about the
-- character you play: its list of your auctions is asked for now and then. A single item
-- is also marked sold when the game's message about it comes, wherever you are.
--
-- A post gets: id (of its auction), seen (it was in the game's list), expires (time),
-- sold (how many so far) and state: nil while it is up, or
--   "sold"
--   "cancelled"
--   "ended"      gone, but it may have run out as well as sold
-- and selling = true while some of a stack sold, but not yet known how many; and changed (time): when the last of this was noticed, which may be later than it was.
-- Also upAt (time): when the game last listed it as up. When the money comes: Arriving.lua.
-- For the profit of today: soldDay (as Today() writes it) is the day the last of it sold,
-- and soldBefore how many had sold before that day.

local _, ns = ...
local Buyer, Scan, MyPosts = ns.Buyer, ns.Scan, ns.MyPosts

local RENEW = 30          -- seconds until the game's list is asked for again
local INTERVAL = 0.5      -- seconds between checks whether to ask
local PRESS_HOLD = 3      -- seconds a scan waits for a press
local CANCEL_WAIT = 10    -- seconds after which an auction still listed was not cancelled after all
local SETTLE = 2          -- seconds until a new auction must be in the game's list
local LONGEST = 48        -- hours an auction lasts at most

local atAuctionHouse = false
local asked = nil         -- when the list was last asked for, this visit
local askSoon = false
local askFirst = false    -- ask before anything else is sent, even during a scan
local pressUntil = 0      -- until then a scan waits, so that a cancel gets through

---------------------------------------------------------------------------
-- what sold today, by the clock of your computer

local function Today(at)
    return date("%Y-%m-%d", at)
end

-- the day the units already sold were noticed; posts from before soldDay was saved lack it
local function SoldDay(post)
    return post.soldDay or Today(post.changed or post.time)
end

-- call it before `changed` is set
local function SetSold(post, sold)
    if sold == post.sold then return end
    local today = Today()
    if post.sold and SoldDay(post) ~= today then post.soldBefore = post.sold end
    ns.NoteSale(post, (sold or 0) - (post.sold or 0))
    post.sold, post.soldDay = sold, today
end

function ns.SoldToday(post)
    if not post.sold or SoldDay(post) ~= Today() then return 0 end
    return math.max(post.sold - (post.soldBefore or 0), 0)
end

function ns.IsToday(at)
    return Today(at) == Today()
end

---------------------------------------------------------------------------
-- comparing with the game's list

-- what the game lists, by auction: { active = units, sold = units, left = seconds,
-- sales = { { units, left = seconds until their money comes }, ... } }
local function OwnAuctions()
    local own = {}
    for _, auction in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
        local entry = own[auction.auctionID] or { active = 0, sold = 0, sales = {} }
        own[auction.auctionID] = entry
        entry.itemID = auction.itemKey.itemID
        if auction.status == Enum.AuctionStatus.Sold then
            entry.sold = entry.sold + (auction.quantity or 1)
            table.insert(entry.sales, { units = auction.quantity or 1, left = auction.timeLeftSeconds })
            entry.paid = auction.buyoutAmount or auction.bidAmount      -- for all of them
        else
            entry.active = entry.active + (auction.quantity or 1)
            entry.left = auction.timeLeftSeconds
            entry.price = auction.buyoutAmount or auction.bidAmount
        end
    end
    return own
end

-- could this auction be that post's?
local function Fits(post, entry)
    if entry.active > 0 then return entry.price == post.price and entry.active <= post.quantity end
    return entry.sold == post.quantity and post.price ~= nil and entry.paid == post.price * post.quantity
end

-- finds the auctions of posts saved without one, by item, price and quantity
local function Adopt(posts, own)
    local taken = {}
    for _, post in ipairs(posts) do
        if post.id then taken[post.id] = true end
    end
    for _, post in ipairs(posts) do
        if not post.id and (not post.state or post.state == "ended") then
            local itemID = ns.ToItemID(post.link)
            for id, entry in pairs(own) do
                if not taken[id] and entry.itemID == itemID and Fits(post, entry) then
                    post.id, taken[id] = id, true
                    break
                end
            end
        end
    end
end

-- returns the state and how many are sold
local function Judge(post, entry, now)
    if post.state == "cancelled" then
        -- what the game lists as sold in full was taken for cancelled by mistake
        if entry and entry.active == 0 and entry.sold >= post.quantity then return "sold", post.quantity end
        -- a list from before the cancel, or from just after it, may still have the auction;
        -- a later one has it only if the game refused
        if not (entry and entry.active > 0 and asked > post.changed + CANCEL_WAIT) then
            -- "all sold" was noted by mistake, before cancels were marked at once
            return post.state, post.sold ~= post.quantity and post.sold or nil
        end
    end
    if entry and entry.active > 0 then
        -- also puts right what was taken for sold by mistake
        post.seen, post.upAt = true, now
        if entry.left then post.expires = now + entry.left end
        local sold = post.quantity - entry.active
        return nil, sold > 0 and sold or nil
    end
    if entry then return "sold", post.quantity end
    -- Not listed: it is gone, unless the list is older than the auction. Before its time
    -- is up it can only have sold, as cancelling is noticed.
    if post.state == "sold" or not asked or post.time > asked - SETTLE then return post.state, post.sold end
    local expires = post.expires or post.time + LONGEST * 3600
    if now < expires then return "sold", post.quantity end
    return "ended", post.sold
end

local function Check()
    if not asked then return end
    if C_AuctionHouse.HasFullOwnedAuctionResults and not C_AuctionHouse.HasFullOwnedAuctionResults() then return end
    local posts, own, now, changed = MyPosts(), OwnAuctions(), time(), false
    Adopt(posts, own)
    for _, post in ipairs(posts) do
        local state, sold = Judge(post, post.id and own[post.id], now)
        if post.selling then post.selling, changed = nil, true end
        if state ~= post.state or sold ~= post.sold then
            SetSold(post, sold)
            post.state, post.changed, changed = state, now, true
        end
        if post.id and own[post.id] then ns.NoteListedSales(post, own[post.id].sales) end
    end
    if changed then ns.RefreshPosted() end
end

---------------------------------------------------------------------------
-- asking for the list

-- not while buying, scanning or putting things up, nor while an item is open to buy;
-- the game's own list of your auctions asks by itself
local function MayAsk()
    local house = AuctionHouseFrame
    if not (house and house:IsShown()) or not C_AuctionHouse.IsThrottledMessageSystemReady() then return false end
    if Buyer.state ~= "idle" or Buyer.inFlight or Scan.Running() or ns.Posting.Busy() then return false end
    for _, name in ipairs({ "ItemBuyFrame", "CommoditiesBuyFrame", "AuctionsFrame" }) do
        if house[name] and house[name]:IsShown() then return false end
    end
    return true
end

-- the same when the list can't wait: only buying goes before it
local function MayAskFirst()
    local house = AuctionHouseFrame
    return house and house:IsShown() and Buyer.state == "idle" and not Buyer.inFlight
        and C_AuctionHouse.IsThrottledMessageSystemReady()
end

local function AskFirst()
    if atAuctionHouse and askFirst and MayAskFirst() then C_AuctionHouse.QueryOwnedAuctions({}) end
end

-- Scan.lua asks before each page: does your list, or a cancel, go first?
function ns.ScanMustWait()
    return atAuctionHouse and (askFirst or GetTime() < pressUntil)
end

local function Step()
    if not atAuctionHouse then return end
    if askFirst then return AskFirst() end
    if asked and not askSoon and time() - asked < RENEW then return end
    if MayAsk() then C_AuctionHouse.QueryOwnedAuctions({}) end
end

hooksecurefunc(C_AuctionHouse, "QueryOwnedAuctions", function() asked, askSoon, askFirst = time(), false, false end)
-- Marks the post at once: the game's answer may lack the auction's id, or come after a list
-- without it, which would look like a sale. If the game refuses, Judge puts it back.
hooksecurefunc(C_AuctionHouse, "CancelAuction", function(auctionID)
    local posts, own = MyPosts(), OwnAuctions()
    Adopt(posts, own)
    askSoon = true
    for _, post in ipairs(posts) do
        if post.id == auctionID then
            local entry = own[auctionID]
            if entry and entry.active > 0 then
                local sold = post.quantity - entry.active
                SetSold(post, sold > 0 and sold or nil)
            end
            post.state, post.changed, post.selling = "cancelled", time(), nil
            return ns.RefreshPosted()
        end
    end
end)

---------------------------------------------------------------------------
-- cancelling from the list "Sells" (Posted.lua)

-- may a click on this post cancel it? Only while it is up and the auction house is open.
function ns.CanCancel(post)
    return atAuctionHouse and not post.state
end

-- A click on this post may come: everything else waits a moment, and the game's list is
-- asked for if the post isn't in it, as only what is listed can be cancelled.
function ns.PrepareCancel(post)
    AuctionMagic_PostSoon()
    pressUntil = GetTime() + PRESS_HOLD
    C_Timer.After(PRESS_HOLD + 0.05, Scan.OnThrottleReady)      -- the scan goes on
    if not (post.id and OwnAuctions()[post.id]) then
        askFirst = true
        AskFirst()
    end
end

-- Cancels what is left of a post, without asking; the deposit is lost. Call it from a
-- click or key press only: the game takes one auction for each. The hook above marks the
-- post.
function ns.CancelPost(post)
    if not ns.CanCancel(post) then return end
    local own = OwnAuctions()
    Adopt(MyPosts(), own)
    local entry = post.id and own[post.id]
    ns.PrepareCancel(post)      -- for this press or the next
    if not entry then
        return ns.Warn("Still getting the list of your auctions. Try again in a moment.")
    end
    if entry.active == 0 then return ns.Warn("This auction has already sold.") end
    if not C_AuctionHouse.CanCancelAuction(post.id) then return ns.Warn("You can't cancel this auction.") end
    local cost = C_AuctionHouse.GetCancelCost(post.id) or 0
    if cost > 0 then
        return ns.Warn(("There is a bid on this auction, so cancelling costs %s. Do that in the auction house's Auctions tab.")
            :format(ns.Money(cost)))
    end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        return ns.Warn("The auction house is busy. Try again in a moment.")
    end
    C_AuctionHouse.CancelAuction(post.id)
end

---------------------------------------------------------------------------
-- events

-- your posts still up that a sale may be of: the one of that auction, or else by name
local function PostsSold(name, auctionID)
    local named = {}
    for _, post in ipairs(MyPosts()) do
        if not post.state then
            if auctionID and post.id == auctionID then return { post } end
            if ns.NameInLink(post.link) == name then named[#named + 1] = post end
        end
    end
    return named
end

-- "A buyer has been found for your auction of %s." The game writes that in the chat by
-- itself on this event; CHAT_MSG_SYSTEM does not come for it.
-- Marks the item as sold, the oldest if the auction is not known. Of several units some
-- may be left, which only the game's list tells: a stack is marked as selling until then.
-- Either way it is shown on the screen (SoldToast.lua).
local function OnNotification(kind, text, auctionID)
    if kind ~= Enum.AuctionHouseNotification.AuctionSold then return end
    askSoon = true
    local name = ns.NameInLink(text) or text
    local posts = PostsSold(name, auctionID)
    ns.ShowSale(name, posts)
    local stack
    for _, post in ipairs(posts) do
        if post.quantity == 1 then
            post.saleAt = time()
            SetSold(post, 1)
            post.state, post.changed = "sold", time()
            return ns.RefreshPosted()
        end
        stack = stack or post
    end
    if stack then
        stack.selling, stack.saleAt = true, time()
        ns.RefreshPosted()
    end
end

local HANDLERS = {
    AUCTION_HOUSE_SHOW = function() atAuctionHouse, askFirst = true, true end,
    AUCTION_HOUSE_CLOSED = function()
        atAuctionHouse, asked, askFirst, pressUntil = false, nil, false, 0
    end,
    AUCTION_HOUSE_THROTTLED_SYSTEM_READY = AskFirst,
    OWNED_AUCTIONS_UPDATED = Check,
    AUCTION_CANCELED = function() askSoon = true end,
    AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION = OnNotification,
}

local frame = CreateFrame("Frame")
for event in pairs(HANDLERS) do frame:RegisterEvent(event) end
frame:SetScript("OnEvent", function(_, event, ...) HANDLERS[event](...) end)
local elapsed = 0
frame:SetScript("OnUpdate", function(_, passed)
    elapsed = elapsed + passed
    if elapsed < INTERVAL then return end
    elapsed = 0
    Step()
end)
