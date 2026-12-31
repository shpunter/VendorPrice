-- Adds a "Step" column to the prices of a material on the game's Sell tab, left of the
-- price: how much cheaper each line is than the one below it, as in the Hunter window.

local _, ns = ...

local COLUMN_TITLE = "Step"
local COLUMN_WIDTH = 82   -- fits the texts in Step.xml, with some space around them

-- The next higher price listed; nil if there is none, or it isn't loaded yet. The game
-- doesn't tell a cell which line it is on, so the price is searched for: the list is
-- sorted, the lowest first.
local function NextPrice(itemID, price)
    local function PriceAt(index)
        local result = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, index)
        return result and result.unitPrice or math.huge
    end
    local count = C_AuctionHouse.GetNumCommoditySearchResults(itemID)
    if count < 2 or PriceAt(1) > PriceAt(count) then return nil end
    local low, high = 1, count + 1               -- the first line that costs more is in here
    while low < high do
        local middle = math.floor((low + high) / 2)
        if PriceAt(middle) > price then high = middle else low = middle + 1 end
    end
    local found = low <= count and PriceAt(low)
    return found and found < math.huge and found or nil
end

-- one cell of the column (template in Step.xml)
AuctionMagicStepCellMixin = CreateFromMixins(TableBuilderCellMixin)

function AuctionMagicStepCellMixin:Init(owner) end

function AuctionMagicStepCellMixin:Populate(rowData)
    local price = rowData and rowData.itemID and rowData.unitPrice
    local above = price and NextPrice(rowData.itemID, price)
    ns.PaintStep(self, above and above - price)
end

-- The quantities, under the header of the price, get what width is left, and the game keeps
-- a wide gap after them. The new column takes its width from that gap, or they wouldn't fit.
local function MakeRoom(columns)
    for _, column in ipairs(columns) do
        if column:GetDisplayUnderPreviousHeader() then
            local left, right = column:GetCellPadding()
            column:SetCellPadding(left, math.max(right - COLUMN_WIDTH, 0))
        end
    end
end

local function AddColumn(tableBuilder, owner)
    local column = tableBuilder:AddColumn()
    column:ConstructHeader("BUTTON", "AuctionHouseTableHeaderStringTemplate", owner, COLUMN_TITLE)
    column:ConstructCells("FRAME", "AuctionMagicStepCellTemplate", owner)
    column:SetFixedConstraints(COLUMN_WIDTH, 0)
    local columns = tableBuilder:GetColumns()
    MakeRoom(columns)
    -- before the price
    table.insert(columns, 1, table.remove(columns))
end

ns.OnAuctionHouseLoaded(function()
    local list = AuctionHouseFrame and AuctionHouseFrame.CommoditiesSellList
    local layout = list and list.tableBuilderLayoutFunction
    if not layout then
        ns.Warn("couldn't find the columns of the Sell tab's prices; the Step column is off.")
        return
    end
    list:SetTableBuilderLayout(function(tableBuilder)
        layout(tableBuilder)
        AddColumn(tableBuilder, list)
    end)
end)
