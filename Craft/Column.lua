-- The "Craft profit" column of the auction house browse results, there only while
-- recipe items that teach to make gear are listed: the average profit of crafting
-- that gear once and disenchanting it (Recipes.lua). The recipe's own price isn't in it.

local _, ns = ...
local Prices, Recipes = ns.Prices, ns.Recipes

local COLUMN_TITLE = "Craft profit"
local COLUMN_WIDTH = 106

local cells = setmetatable({}, { __mode = "k" })
local loading = {}        -- items asked for once

---------------------------------------------------------------------------
-- keeping it up to date

local waiting = false
local function Repaint()
    if waiting then return end
    waiting = true
    C_Timer.After(0.1, function()
        waiting = false
        for cell in pairs(cells) do
            if cell:IsVisible() then cell:Paint() end
        end
    end)
end
hooksecurefunc(ns, "CraftPricesChanged", Repaint)

---------------------------------------------------------------------------
-- one cell (template in Column.xml)

-- gold, silver and copper each have their own place, so the coins line up from
-- row to row; from one gold on without the copper
local function ShowProfit(cell, profit)
    local copper = math.floor(math.abs(profit) + 0.5)
    if copper >= 10000 then copper = math.floor(copper / 100) * 100 end
    local loss = profit < 0 and copper > 0
    local color, sign = loss and "|cffff4040" or "|cff1aff1a", loss and "-" or "+"
    local function Part(text, amount, needed)
        if amount == 0 and not needed then return text:SetText("") end
        text:SetText(color .. sign .. ns.Money(amount) .. "|r")
        sign = ""                                    -- only before the first coin
    end
    Part(cell.Gold, copper - copper % 10000)
    Part(cell.Silver, copper % 10000 - copper % 100)
    Part(cell.Copper, copper % 100, copper == 0)
end

-- something else than an amount, at the right edge
local function ShowNote(cell, text)
    cell.Gold:SetText("")
    cell.Silver:SetText("")
    cell.Copper:SetText(text)
end

local function StillToCome(f)
    for _, reagent in ipairs(f.recipe.reagents) do
        if Prices.NeverSeen(reagent[1]) then return true end
    end
    for _, o in ipairs(f.outcomes) do
        if Prices.NeverSeen(o[1]) then return true end
    end
    return false
end

AuctionMagicCraftCellMixin = CreateFromMixins(TableBuilderCellMixin)

function AuctionMagicCraftCellMixin:Init(owner) end

function AuctionMagicCraftCellMixin:Populate(rowData)
    cells[self] = true
    local itemKey = rowData and rowData.itemKey
    self.recipe = itemKey and itemKey.itemID and Recipes.Taught(itemKey.itemID) or nil
    local made = self.recipe and self.recipe.itemID
    if made and not C_Item.GetItemInfo(made) then
        if not loading[made] then
            loading[made] = true
            Item:CreateFromItemID(made):ContinueOnItemLoad(Repaint)
        end
    end
    self:Paint()
end

function AuctionMagicCraftCellMixin:Paint()
    local recipe = self.recipe
    if not recipe then return ShowNote(self, "") end
    if not C_Item.GetItemInfo(recipe.itemID) then return ShowNote(self, "|cff808080...|r") end
    Recipes.Want(recipe, true)
    local f = Recipes.Figures(recipe)
    if not f then
        ShowNote(self, "|cff808080-|r")            -- can't be disenchanted
    elseif not f.profit then
        ShowNote(self, StillToCome(f) and "|cff808080...|r" or "|cff808080?|r")
    else
        ShowProfit(self, f.profit)
    end
end

---------------------------------------------------------------------------
-- the column

local function RecipesListed()
    for _, result in ipairs(C_AuctionHouse.GetBrowseResults()) do
        if result.itemKey and ns.RecipeItems[result.itemKey.itemID] then return true end
    end
    return false
end

local shown = false       -- whether the list was last laid out with the column

function ns.AddCraftColumn(tableBuilder, owner)
    shown = RecipesListed()
    if not shown then return end
    local column = tableBuilder:AddColumn()
    column:ConstructHeader("BUTTON", "AuctionHouseTableHeaderStringTemplate", owner, COLUMN_TITLE)
    column:ConstructCells("FRAME", "AuctionMagicCraftCellTemplate", owner)
    column:SetFixedConstraints(COLUMN_WIDTH, 0)
end

-- lays the list out again when recipes come up in it, or are gone
function ns.WatchForRecipes(list)
    local events = CreateFrame("Frame")
    events:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    events:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    events:SetScript("OnEvent", function()
        if RecipesListed() == shown then return end
        list.tableBuilderLayoutDirty = true          -- if it is hidden, it does the rest once shown
        if list.isInitialized and list:IsShown() then
            list:UpdateTableBuilderLayout()
            list:DirtyScrollFrame()                  -- fills the rows again
        end
    end)
end
