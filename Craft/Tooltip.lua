-- The tooltip of a recipe item (a pattern, plans, ...), wherever it is shown: bags,
-- loot, auctions, merchants, chat links. If what it makes can be disenchanted, it says what
-- crafting that costs and brings, like the professions window (Recipes.lua).

local _, ns = ...
local Recipes = ns.Recipes

local last, lastID        -- the tooltip that showed a recipe last, and which
local LoadItem = ns.OncePerItem()

-- a price came: draw the tooltip again, if it still shows that recipe
local Refresh = ns.Soon(0.2, function()
    if not (last:IsShown() and last.RefreshData and last.GetPrimaryTooltipData) then return end
    local data = last:GetPrimaryTooltipData()
    if data and data.id == lastID then last:RefreshData() end
end, function() return last end)
hooksecurefunc(ns, "CraftPricesChanged", Refresh)

local function AddFigures(tooltip, data)
    if tooltip.isShopping or not tooltip.AddDoubleLine then return end   -- comparison tooltips
    local itemID = data and data.id
    if not itemID or (issecretvalue and issecretvalue(itemID)) then return end
    local recipe = Recipes.Taught(itemID)
    if not recipe then return end
    last, lastID = tooltip, itemID
    local made = C_Item.GetItemInfo(recipe.itemID)
    if not made then                          -- what it makes isn't loaded yet
        LoadItem(recipe.itemID, Refresh)
        return
    end
    Recipes.Want(recipe, true)
    local f = Recipes.Figures(recipe)
    if not f then return end
    tooltip:AddLine(" ")
    tooltip:AddLine("Craft and disenchant: " .. made, 0.2, 1, 0.6)
    Recipes.AddToTooltip(tooltip, f)
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, AddFigures)
