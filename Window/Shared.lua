-- State the files of the Auction Magic window share. Loaded first of them.
--
--   Looks.lua    what a lookup of one item found, and the math on it
--   Scan.lua     scanning the category picked in the auction house
--   Rows.lua     which scanned items get a row
--   Buyer.lua    buying: look up, queue, one purchase per click
--   Spending.lua the money left, the spending limit, bids the game refuses
--   Auto.lua     background lookups of the listed items
--   Sweep.lua    scanning the categories of gear once per visit, in the background
--   Marks.lua    the dots on the auction house's categories
--   RowView.lua  one row of the list (template in Row.xml)
--   List.lua     the list of items found
--   Keys.lua     Ctrl+Enter and Ctrl+Backspace: scan and buy without the mouse
--   Window.lua   the window, its buttons and events
--
-- What items disenchant into, and what that sells for, is in the Disenchant folder;
-- its files are listed in Disenchant\Table.lua.

local _, ns = ...

ns.ui = {
    -- frames, made by Window.lua once the auction house loads
    frame = nil,
    status = nil,
    nextLine = nil,
    limitBox = nil,
    profitBoxes = {},   -- least profit: gold, silver, copper
    scanButton = nil,
    buyButton = nil,
    postedButton = nil,
    toggleButton = nil, -- on the auction house itself
    title = nil,
    list = nil,

    sortButtons = {},   -- "vendor" and "disenchant"
    rows = {},          -- the rows shown now
    wantQty = {},       -- units typed into a row's box, by row key; unset = max
}
