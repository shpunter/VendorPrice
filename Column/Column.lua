-- Adds a "Vendor" column to the auction house browse results: a green dot on
-- every row whose vendor sell price is higher than the cheapest auction.

local _, ns = ...

local COLUMN_TITLE = "Vendor"
local COLUMN_WIDTH = 60

-- one cell of the column (template in Column.xml)
AuctionMagicVendorCellMixin = CreateFromMixins(TableBuilderCellMixin)

function AuctionMagicVendorCellMixin:Init(owner) end

function AuctionMagicVendorCellMixin:Populate(rowData)
    self.Dot:Hide()
    local itemKey = rowData and rowData.itemKey
    local auctionPrice = rowData and rowData.minPrice
    if not (itemKey and itemKey.itemID and auctionPrice and auctionPrice > 0) then
        self.itemID = nil
        return
    end
    local itemID = itemKey.itemID
    self.itemID, self.auctionPrice = itemID, auctionPrice

    local vendor = ns.VendorPrice(itemID)
    if vendor then
        self.Dot:SetShown(vendor > auctionPrice)
    else
        -- item not in the cache yet: fill in once it arrives, if this cell still shows it
        Item:CreateFromItemID(itemID):ContinueOnItemLoad(function()
            if self.itemID == itemID then
                local price = ns.VendorPrice(itemID)
                self.Dot:SetShown(price ~= nil and price > self.auctionPrice)
            end
        end)
    end
end

local function AddVendorColumn(tableBuilder, owner)
    local column = tableBuilder:AddColumn()
    column:ConstructHeader("BUTTON", "AuctionHouseTableHeaderStringTemplate", owner, COLUMN_TITLE)
    column:ConstructCells("FRAME", "AuctionMagicVendorCellTemplate", owner)
    column:SetFixedConstraints(COLUMN_WIDTH, 0)
end

-- the list keeps the function that lays out its columns; wrap it so ours is added last
local wrapped = {}
local function WrapLayout(list)
    local layout = list.tableBuilderLayoutFunction
    if not layout or wrapped[layout] then return end
    local owner = list:GetParent()
    local function WithVendorColumn(tableBuilder)
        layout(tableBuilder)
        AddVendorColumn(tableBuilder, owner)
        ns.AddCraftColumn(tableBuilder, owner)    -- if recipes are listed (Craft\Column.lua)
    end
    wrapped[WithVendorColumn] = true
    list.tableBuilderLayoutFunction = WithVendorColumn
    list.tableBuilderLayoutDirty = true
end

local function SetUp()
    local list = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
        and AuctionHouseFrame.BrowseResultsFrame.ItemList
    if not (list and list.tableBuilderLayoutFunction) then
        ns.Warn("couldn't find the auction list's columns; the Vendor column is off.")
        return
    end
    WrapLayout(list)
    ns.WatchForRecipes(list)
    -- the game sets a new layout when the columns change (e.g. the Level column)
    hooksecurefunc(list, "SetTableBuilderLayout", function(self)
        WrapLayout(self)
        if self:IsShown() and self.UpdateTableBuilderLayout then
            self:UpdateTableBuilderLayout()
        end
    end)
end

ns.OnAuctionHouseLoaded(SetUp)
