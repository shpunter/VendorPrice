-- When the money for what you sold arrives: the auction house mails it an hour after the
-- sale. The tab "Money" of the "Posted" window (Posted.lua) shows how much will have come
-- in 15, 30, 45 and 60 minutes.
--
-- A post gets: arriving = { { units, at = when their money comes }, ... }, and saleAt =
-- when the game last said that some of it sold, until it is known how many (Sold.lua).
-- The time is exact once the game's list of your auctions had the sale; until then it is
-- an hour after the game's message, or after the post was last known to be up.

local _, ns = ...

local DELAY = 3600        -- seconds from a sale until its money comes
local SLACK = 60          -- seconds the game may be off
local STEP = 15           -- minutes from one line to the next
local LINES = 4

-- drops what has come; returns the units still on their way
local function Prune(post)
    local kept, units = {}, 0
    for _, part in ipairs(post.arriving or {}) do
        if part.at > time() then
            kept[#kept + 1] = part
            units = units + part.units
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
        if at > time() then parts[#parts + 1] = { units = units, at = at } end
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
    if listed > 0 and listed >= Prune(post) then post.arriving = parts end
end

-- what is on its way to the character you play, the first to come first:
-- { post, units, at, money = after the auction house's cut }
local function Arrivals()
    local arrivals = {}
    for _, post in ipairs(ns.MyPosts()) do
        for _, part in ipairs(post.arriving or {}) do
            if part.at > time() and post.price then
                arrivals[#arrivals + 1] = {
                    post = post, units = part.units, at = part.at,
                    money = math.floor(post.price * part.units * ns.KEPT + 0.5),
                }
            end
        end
    end
    table.sort(arrivals, function(a, b) return a.at < b.at end)
    return arrivals
end

-- The lines, always the same tables, as KeyboardNavigator keeps the selected one: { minutes,
-- at, arrivals = those since the line before, money = theirs, total = all until then }
local lines = {}
for i = 1, LINES do lines[i] = { minutes = i * STEP } end

-- returns the lines, none if nothing is on its way, and all the money that is
function ns.ArrivalLines()
    local arrivals, now, total, place = Arrivals(), time(), 0, 1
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
    return arrivals[1] and { unpack(lines) } or {}, total
end
