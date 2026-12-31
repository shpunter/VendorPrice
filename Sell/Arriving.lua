-- When the money for what you sold arrives: the auction house mails it an hour after the
-- sale. The tab "Money" of the "Posted" window (Posted.lua) shows how much will have come
-- in 15, 30, 45 and 60 minutes, and above that what has come but is still in the mailbox:
-- what was in it when it was last read (Mail.lua), and what came since.
--
-- A post gets: arriving = { { units, at = when their money comes }, ... }, kept until the
-- mailbox is read after that, and saleAt =
-- when the game last said that some of it sold, until it is known how many (Sold.lua).
-- The time is exact once the game's list of your auctions had the sale; until then it is
-- an hour after the game's message, or after the post was last known to be up.

local _, ns = ...

local DELAY = 3600        -- seconds from a sale until its money comes
local SLACK = 60          -- seconds the game may be off
local STEP = 15           -- minutes from one line to the next
local LINES = 4

-- Saved per account, by character: { at = when the game last fetched the letters that were
-- read, money = what was in them, more = true if there were letters it did not show }.
-- Always read it through the global: the saved copy replaces this table when it loads.
AuctionMagicInbox = AuctionMagicInbox or {}

local function Inbox()
    local inbox = AuctionMagicInbox[ns.Character()]
    if inbox then return inbox end
    -- not read since this is saved: at least when the last letter counted came
    local at = 0
    for _, mail in ipairs(ns.Mine(AuctionMagicMails)) do at = math.max(at, mail.ends - ns.MAIL_LIFE) end
    return { at = at, money = 0 }
end

function ns.NoteInbox(at, money, more)
    AuctionMagicInbox[ns.Character()] = { at = at, money = money, more = more or nil }
end

-- drops what came before the mailbox was last read; returns the units still on their way
local function Prune(post)
    local kept, units, seen = {}, 0, Inbox().at
    for _, part in ipairs(post.arriving or {}) do
        if part.at > seen then
            kept[#kept + 1] = part
            if part.at > time() then units = units + part.units end
        end
    end
    post.arriving = kept[1] and kept or nil
    return units
end

-- `units` more of a post sold; fewer than 0 if some were taken for sold by mistake
function ns.NoteSale(post, units)
    Prune(post)
    local parts = post.arriving or {}
    if units > 0 then
        local at = (post.saleAt or post.upAt or post.time) + DELAY
        if at > Inbox().at then parts[#parts + 1] = { units = units, at = at } end
    end
    while units < 0 and parts[1] do          -- the latest first
        local last = parts[#parts]
        local less = math.min(last.units, -units)
        last.units, units = last.units - less, units + less
        if last.units == 0 then table.remove(parts) end
    end
    post.saleAt = nil
    post.arriving = parts[1] and parts or nil
end

-- A letter with the money of so many was read: they are neither on their way nor uncounted
-- in the mailbox. The time expected may be a little later than the letter's, `arrived`.
function ns.NoteMailed(post, units, arrived, slack)
    local kept = {}
    for _, part in ipairs(post.arriving or {}) do
        if part.at <= arrived + slack then
            local less = math.min(part.units, units)
            part.units, units = part.units - less, units - less
        end
        if part.units > 0 then kept[#kept + 1] = part end
    end
    post.arriving = kept[1] and kept or nil
end

-- What the game's list says of a post's sales: { { units, left = seconds until the money
-- comes }, ... }. It counts, unless it lacks some that are known to be on their way.
function ns.NoteListedSales(post, sales)
    local parts, listed = {}, 0
    for _, sale in ipairs(sales) do
        -- a longer time can't be that of the money
        if sale.left and sale.left > 0 and sale.left <= DELAY + SLACK then
            parts[#parts + 1] = { units = sale.units, at = time() + math.min(sale.left, DELAY) }
            listed = listed + sale.units
        end
    end
    if listed == 0 or listed < Prune(post) then return end
    -- what has come stays, but not what the list says is still to come
    local come = (post.sold or 0) - (post.mailed or 0) - listed
    for _, part in ipairs(post.arriving or {}) do
        local units = part.at <= time() and math.min(part.units, come) or 0
        if units > 0 then
            parts[#parts + 1] = { units = units, at = part.at }
            come = come - units
        end
    end
    post.arriving = parts
end

-- For the character you play, the first to come first: what is on its way, and what has
-- come since the mailbox was read. Both: { post, units, at, money = after the auction
-- house's cut }
local function Arrivals()
    local arrivals, come, seen, now = {}, {}, Inbox().at, time()
    for _, post in ipairs(ns.MyPosts()) do
        for _, part in ipairs(post.arriving or {}) do
            if part.at > seen and post.price then
                table.insert(part.at > now and arrivals or come, {
                    post = post, units = part.units, at = part.at,
                    money = ns.AfterCut(post.price * part.units, post.cut),
                })
            end
        end
    end
    local function Earlier(a, b) return a.at < b.at end
    table.sort(arrivals, Earlier)
    table.sort(come, Earlier)
    return arrivals, come
end

-- The lines, always the same tables, as KeyboardNavigator keeps the selected one: { minutes,
-- at, arrivals = those since the line before, money = theirs, total = all until then }
local lines = {}
for i = 1, LINES do lines[i] = { minutes = i * STEP } end
-- the line above them: in the mailbox. read = the money that was in it when it was last
-- read; arrivals = what came since; more = true if there may be more
local mailLine = { inMail = true }

-- returns the lines, none if nothing is on its way or in the mailbox, all the money on its
-- way, and the line of the mailbox
function ns.ArrivalLines()
    local arrivals, come = Arrivals()
    local inbox, now, place = Inbox(), time(), 1
    mailLine.at, mailLine.arrivals, mailLine.read, mailLine.more = now, come, inbox.money, inbox.more
    mailLine.money = inbox.money
    for _, arrival in ipairs(come) do mailLine.money = mailLine.money + arrival.money end
    mailLine.total = mailLine.money
    local total = mailLine.total
    for i, line in ipairs(lines) do
        line.at, line.arrivals, line.money = now + line.minutes * 60, {}, 0
        -- the last line has the rest, should the clock have been set back
        while arrivals[place] and (arrivals[place].at <= line.at or i == LINES) do
            table.insert(line.arrivals, arrivals[place])
            line.money = line.money + arrivals[place].money
            place = place + 1
        end
        total = total + line.money
        line.total = total
    end
    local shown = {}
    if mailLine.money > 0 or mailLine.more then shown[1] = mailLine end
    if arrivals[1] then
        for _, line in ipairs(lines) do shown[#shown + 1] = line end
    end
    return shown, total - mailLine.money, mailLine
end
