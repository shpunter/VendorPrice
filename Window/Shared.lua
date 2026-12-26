-- State the files of the Auction Magic window share. Loaded first of them.
--
--   Looks.lua    what a lookup of one item found, and the math on it
--   NoDisenchant.lua  gear that can't be disenchanted
--   Disenchant.lua    what an item disenchants into, and what that sells for
--   DisenchantLearn.lua  learns from your own disenchants what items really give
--   Scan.lua     scanning the category picked in the auction house
--   Rows.lua     which scanned items get a row
--   Buyer.lua    buying: look up, queue, one purchase per click
--   Auto.lua     background lookups of the listed items
--   RowView.lua  one row of the list (template in Row.xml)
--   List.lua     the list of items found
--   Keys.lua     Ctrl+Enter and Ctrl+Backspace: scan and buy without the mouse
--   Window.lua   the window, its buttons and events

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
    title = nil,
    list = nil,

    sortButtons = {},   -- "vendor" and "disenchant"
    rows = {},          -- the rows shown now
    wantQty = {},       -- units typed into a row's box, by row key; unset = max
}
