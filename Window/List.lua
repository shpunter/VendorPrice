-- The list in the window: the items of the scanned category with the highest
-- return (Rows.lua), highest first. It is drawn once the category is scanned and
-- the prices of its best items are looked up; after that only buying changes it, and only the
-- rows of the item bought. The rows themselves are in ui.rows.

local _, ns = ...
local Scan, Auto, ui = ns.Scan, ns.Auto, ns.ui

local ROWS, ROW_HEIGHT = 10, 32    -- rows in view; the rest scroll
local HEADING_HEIGHT, HEADER_HEIGHT = 20, 16
local MAX_LOOKUPS = 20    -- per scan, before the list is shown: the best items. The others
                          -- show their cheapest price, and are looked up when you buy them

ns.LIST_HEIGHT = HEADING_HEIGHT + HEADER_HEIGHT + ROWS * ROW_HEIGHT + 8

local found = 0           -- items worth buying the scan found, listed or not
local pending = false     -- scanned (or being scanned), but not listed yet
local lookups = 0         -- done for this scan so far
local pricedAll = false   -- materials of everything scanned were looked up

---------------------------------------------------------------------------
-- building

local function Header(parent, text, width, right)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetText(text)
    if width then
        fs:SetWidth(width)
        fs:SetJustifyH("RIGHT")
        fs:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -right, -HEADING_HEIGHT - 2)
    else
        fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, -HEADING_HEIGHT - 2)
    end
end

-- fills the bottom LIST_HEIGHT of the window
function ns.BuildList(window)
    local list = CreateFrame("Frame", nil, window)
    list:SetPoint("BOTTOMLEFT")
    list:SetPoint("BOTTOMRIGHT")
    list:SetHeight(ns.LIST_HEIGHT)
    ui.list = list

    list.Status = list:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    list.Status:SetPoint("TOPRIGHT", -10, -4)
    list.Category = list:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    list.Category:SetPoint("TOPLEFT", 12, -3)
    list.Category:SetPoint("RIGHT", list.Status, "LEFT", -8, 0)
    list.Category:SetJustifyH("LEFT")
    list.Category:SetWordWrap(false)

    -- lined up with the row template (Row.xml)
    Header(list, "Item")
    Header(list, "Auction", 82, 603)
    Header(list, "Vendor", 82, 517)
    Header(list, "Disenchant", 226, 287)
    Header(list, "Avg profit", 82, 201)
    Header(list, "Return", 50, 147)
    Header(list, "Qty", 46, 91)

    local scrollBox = CreateFrame("Frame", nil, list, "WowScrollBoxList")
    scrollBox:SetPoint("TOPLEFT", 4, -HEADING_HEIGHT - HEADER_HEIGHT)
    scrollBox:SetPoint("BOTTOMRIGHT", -23, 8)
    local bar = CreateFrame("EventFrame", nil, list, "MinimalScrollBar")
    bar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 4, -2)
    bar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 4, 2)
    local view = CreateScrollBoxListLinearView()
    view:SetElementInitializer("AuctionMagicResultRowTemplate", ns.InitRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, bar, view)
    list.ScrollBox = scrollBox           -- KeyboardNavigator moves through the list by this

    list.Empty = list:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    list.Empty:SetPoint("TOP", 0, -HEADING_HEIGHT - HEADER_HEIGHT - 20)
    list.Empty:SetWidth(480)
end

---------------------------------------------------------------------------
-- filling

local function CountItems(rows)
    local n, seen = 0, {}
    for _, row in ipairs(rows) do
        if not seen[row.keyID] then n, seen[row.keyID] = n + 1, true end
    end
    return n
end

-- the scanned category, how far it is, and the text of an empty list
function ns.UpdateListTitle()
    local list = ui.list
    if not list then return end
    local listed = CountItems(ui.rows)
    local status, empty = "", ""
    if not Scan.current then
        local cat, why = Scan.Active()
        empty = cat and "Click Scan to look for items in " .. cat.name .. "." or why
    elseif Scan.Running() then
        status = string.format("scanning, page %d", Scan.pages + 1)
        empty = "Scanning..."
    elseif pending then
        local left = Auto.Left()
        status = left > 0 and string.format("checking prices, %d left", left) or "loading items"
        empty = "Checking prices..."
    elseif listed > 0 then
        status = found > listed and string.format("%d of %d items found", listed, found)
            or string.format("%d |4item:items;", listed)
        if not Scan.done then status = status .. ", not fully scanned" end
    elseif found > 0 then
        status = "nothing left"
        empty = "Nothing left here. Scan again to look for more."
    elseif Scan.done then
        status = "nothing to buy"
        empty = AuctionMagicMinProfit
            and string.format("Nothing here brings a profit of %s or more each.", ns.Money(AuctionMagicMinProfit))
            or ns.ByDisenchant() and "Nothing here is worth buying to disenchant."
            or "Nothing here sells to a vendor for more than its auction price."
    else
        status = "not fully scanned"
        empty = "The scan stopped before it found anything."
    end
    list.Category:SetText(Scan.current and Scan.current.name or "")
    list.Status:SetText(status)
    list.Empty:SetText(empty)
    list.Empty:SetShown(#ui.rows == 0)
end

-- changes whenever the rows would look different
local function Signature(rows)
    local parts = {}
    for i, r in ipairs(rows) do
        parts[i] = string.format("%s/%s/%s", r.rowKey, tostring(r.quantity), tostring(r.auction))
    end
    return table.concat(parts, ";")
end

local function SetRows(rows)
    local same = Signature(rows) == Signature(ui.rows)
    ui.rows = rows
    if Scan.done and not pending then ns.Sweep.Listed(rows) end    -- marks the category
    if not same then
        ui.list.ScrollBox:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
    end
end

-- a scan starts: the list is emptied until the new one is ready
function ns.ScanStarted()
    pending, lookups, found, pricedAll = true, 0, 0, false
    SetRows({})
end

-- Vendor or Disenchant was picked, or another least profit: list what was scanned anew
function ns.SortChanged()
    if Scan.current then ns.ScanStarted() end
end

-- the auction house closed
function ns.ClearList()
    pending, found = false, 0
    SetRows({})
end

-- Lists the scanned category once its best items are looked up. Those with
-- nothing to buy make room for the next ones, which are looked up too, before
-- anything is shown.
local function List()
    if Scan.Running() or not Scan.Settled() or Auto.Left() > 0 then return end
    -- by disenchant profit, the materials' prices decide what is listed
    if ns.ByDisenchant() and not pricedAll then
        pricedAll = true
        local items = {}
        for _, result in pairs(Scan.pool) do items[#items + 1] = { itemID = result.itemKey.itemID } end
        ns.Disenchant.LookUp(items)
        if Auto.Left() > 0 then return end
    end
    local rows, count = ns.BestRows()
    local n = Auto.Check(rows, MAX_LOOKUPS - lookups)
    if n > 0 then
        lookups = lookups + n
        return
    end
    pending, found = false, count
    SetRows(rows)
    ns.Disenchant.LookUp(rows)
end

-- Puts the current rows of the items in `changed` in place of their old ones.
-- An item without a lookup keeps its old rows until it is looked up again: all
-- there is to show otherwise is every unit listed, whatever its price.
local function UpdateItems(changed)
    local rows, seen = {}, {}
    for _, row in ipairs(ui.rows) do
        if not changed[row.keyID] then
            rows[#rows + 1] = row
        elseif not ns.Looks.Get(row.keyID) then
            rows[#rows + 1] = row
            Auto.Refresh(row)
        elseif not seen[row.keyID] then
            seen[row.keyID] = true
            for _, new in ipairs(ns.ItemRows(row.result)) do rows[#rows + 1] = new end
        end
    end
    if next(seen) then
        ns.SortRows(rows)
        SetRows(rows)
    end
end

-- Brings the list up to date: fills it if the scanned category is ready, or
-- redraws the items bought (`changed`, by item key).
function ns.FillList(changed)
    if pending then
        List()
    elseif next(changed) then
        UpdateItems(changed)
    end
end

-- is the category scanned, but not listed yet?
function ns.ListPending()
    return pending
end
