-- Adds a "Disenchant" column to the auction house browse results: the materials that
-- disenchanting the item may give, likeliest first, each as an icon with its chance.
-- For a recipe item (a pattern, plans, ...) it is about the gear that it teaches to make.
-- Also fades the rows of recipe items that you have already learned.

local _, ns = ...

local COLUMN_TITLE = "Disenchant"
local COLUMN_WIDTH = 122  -- fits the texts in Column.xml
local RARE = 1            -- materials below this chance (%) are left out
local FADED = 0.25        -- opacity of the row of a recipe you already know

local cells = setmetatable({}, { __mode = "k" })
local filled              -- the cell filled last, until its row is known (WatchRows)
local LoadItem = ns.OncePerItem()

local Repaint = ns.Soon(0.1, function()
    for cell in pairs(cells) do
        if cell:IsVisible() then
            cell:Paint()
            cell:FadeRow()
        end
    end
end)

local events = CreateFrame("Frame")
events:RegisterEvent("NEW_RECIPE_LEARNED")
events:SetScript("OnEvent", Repaint)

-- Whether this is a recipe item that you have learned. Only its tooltip tells ("Already known").
local function AlreadyKnown(itemID)
    if select(6, C_Item.GetItemInfoInstant(itemID)) ~= Enum.ItemClass.Recipe then return false end
    local data = C_TooltipInfo.GetItemByID(itemID)
    for _, line in ipairs(data and data.lines or {}) do
        local text = line.leftText
        if not (issecretvalue and issecretvalue(text)) and text == ITEM_SPELL_KNOWN then return true end
    end
    return false
end

-- one cell of the column (template in Column.xml)
AuctionMagicDisenchantCellMixin = CreateFromMixins(TableBuilderCellMixin)

function AuctionMagicDisenchantCellMixin:Init(owner) end

function AuctionMagicDisenchantCellMixin:Populate(rowData)
    cells[self] = true
    filled, self.row = self, nil
    local itemID = rowData and rowData.itemKey and rowData.itemKey.itemID
    local recipe = itemID and ns.Recipes.Taught(itemID)
    self.rowItemID = itemID
    self.itemID = recipe and recipe.itemID or itemID
    -- what an item gives is only known once the game has loaded it
    if self.itemID and not C_Item.GetItemInfo(self.itemID) then LoadItem(self.itemID, Repaint) end
    if itemID and not C_Item.GetItemInfo(itemID) then LoadItem(itemID, Repaint) end
    self:Paint()
end

function AuctionMagicDisenchantCellMixin:Paint()
    local outcomes = self.itemID and ns.Disenchant.Outcomes(self.itemID)
    for i, text in ipairs(self.Materials) do
        local o = outcomes and outcomes[i]
        if o and o[4] >= RARE then
            text:SetText(string.format("|T%s:14:14:0:0:64:64:5:59:5:59|t %d%%",
                tostring(C_Item.GetItemIconByID(o[1]) or 134400),    -- 134400: question mark
                math.floor(o[4] + 0.5)))
        else
            text:SetText("")
        end
    end
end

-- rows are used again, so the opacity is set either way
function AuctionMagicDisenchantCellMixin:FadeRow()
    if not self.row then return end
    self.row:SetAlpha(self.rowItemID and AlreadyKnown(self.rowItemID) and FADED or 1)
end

-- A cell is filled before the game puts it in its row, so the row is only known
-- once the table has added it.
local hooked = setmetatable({}, { __mode = "k" })
local function WatchRows(tableBuilder)
    if hooked[tableBuilder] then return end
    hooked[tableBuilder] = true
    hooksecurefunc(tableBuilder, "AddRow", function(_, row)
        local cell = filled
        filled = nil
        if not cell then return end
        cell.row = row
        cell:FadeRow()
    end)
end

local function AddDisenchantColumn(tableBuilder, owner)
    local column = tableBuilder:AddColumn()
    column:ConstructHeader("BUTTON", "AuctionHouseTableHeaderStringTemplate", owner, COLUMN_TITLE)
    column:ConstructCells("FRAME", "AuctionMagicDisenchantCellTemplate", owner)
    column:SetFixedConstraints(COLUMN_WIDTH, 0)
end

-- the list keeps the function that lays out its columns; wrap it so ours is added last
local wrapped = {}
local function WrapLayout(list)
    local layout = list.tableBuilderLayoutFunction
    if not layout or wrapped[layout] then return end
    local owner = list:GetParent()
    local function WithDisenchantColumn(tableBuilder)
        layout(tableBuilder)
        WatchRows(tableBuilder)
        ns.WidenSkillColumn(tableBuilder, owner)  -- if there is one (Craft\SkillColumn.lua)
        AddDisenchantColumn(tableBuilder, owner)
        ns.AddCraftColumn(tableBuilder, owner)    -- if recipes are listed (Craft\Column.lua)
    end
    wrapped[WithDisenchantColumn] = true
    list.tableBuilderLayoutFunction = WithDisenchantColumn
    list.tableBuilderLayoutDirty = true
end

local function SetUp()
    local list = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
        and AuctionHouseFrame.BrowseResultsFrame.ItemList
    if not (list and list.tableBuilderLayoutFunction) then
        ns.Warn("couldn't find the auction list's columns; the Disenchant column is off.")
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
