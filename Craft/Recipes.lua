-- What crafting an item to disenchant it costs and brings: its reagents at the
-- prices in Prices.lua, against what its materials sell for on average, after the
-- auction house's cut (Disenchant\Prices.lua).

local _, ns = ...
local Prices, Disenchant = ns.Prices, ns.Disenchant

local Recipes = {}
ns.Recipes = Recipes

local known = {}          -- by recipe ID: { itemID, made, reagents = { { itemID, n } } }

-- what a recipe makes, how many, and from what; nil if it makes no item
function Recipes.Get(recipeID)
    local recipe = known[recipeID]
    if recipe then return recipe end
    local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
    if not (schematic and schematic.outputItemID) then return nil end
    recipe = {
        itemID = schematic.outputItemID,
        made = math.max(1, (schematic.quantityMin + schematic.quantityMax) / 2),
        reagents = {},
    }
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        local reagent = slot.reagents[1]
        if slot.reagentType == Enum.CraftingReagentType.Basic and slot.quantityRequired > 0
            and reagent and reagent.itemID then
            recipe.reagents[#recipe.reagents + 1] = { reagent.itemID, slot.quantityRequired }
        end
    end
    if not recipe.reagents[1] then return nil end
    known[recipeID] = recipe
    return recipe
end

-- the same from a line of our lists (Items.lua, Spells.lua)
local function Parse(text)
    local recipe = { itemID = tonumber(text:match("^%d+")), made = 1, reagents = {} }
    for reagent, n in text:gmatch("(%d+):(%d+)") do
        recipe.reagents[#recipe.reagents + 1] = { tonumber(reagent), tonumber(n) }
    end
    return recipe
end

local taught = {}         -- the same, by recipe item ID

-- the recipe that a recipe item (a pattern, plans, ...) teaches; nil if it makes no gear
function Recipes.Taught(itemID)
    local recipe = taught[itemID]
    if recipe then return recipe end
    local text = ns.RecipeItems[itemID]
    if not text then return nil end
    recipe = Parse(text)
    taught[itemID] = recipe
    return recipe
end

local spells = {}         -- the same, by spell ID

-- the recipe of a profession's spell, learned or not; nil if it makes no gear
function Recipes.Spell(spellID)
    local text = ns.RecipeSpells[spellID]
    if text and not spells[spellID] then spells[spellID] = Parse(text) end
    return spells[spellID]
end

-- The figures of a recipe; nil if what it makes can't be disenchanted, or isn't loaded:
--   recipe, outcomes
--   spend     what the reagents with a price cost
--   complete  whether that is all of them
--   average   what the materials bring, nil if not known
--   profit    average - spend, nil if either isn't known
function Recipes.Figures(recipe)
    local outcomes = recipe and Disenchant.Outcomes(recipe.itemID)
    if not outcomes then return nil end
    local f = { recipe = recipe, outcomes = outcomes, spend = 0, complete = true }
    for _, reagent in ipairs(recipe.reagents) do
        local cost = Prices.Cost(reagent[1], reagent[2])
        if cost then f.spend = f.spend + cost else f.complete = false end
    end
    f.average, f.state = Disenchant.Average(outcomes, Prices.Lowest)
    if f.average then f.average = f.average * recipe.made end
    f.profit = f.complete and f.average and f.average - f.spend or nil
    return f
end

-- For other addons (ProfCalc sorts by it): the profit a recipe's row shows, in copper;
-- nil if it isn't known. "AuctionMagic.CraftFiguresChanged" tells when to ask again.
function AuctionMagic_CraftProfit(recipeID)
    local f = Recipes.Figures(Recipes.Get(recipeID))
    return f and f.profit
end

-- have the prices of a recipe looked up, if it makes something to disenchant;
-- `once`: see Prices.Want
function Recipes.Want(recipe, once)
    local outcomes = recipe and Disenchant.Outcomes(recipe.itemID)
    if not outcomes then return end
    local function Want(itemID)
        Prices.Want(itemID, once)
        if not C_Item.GetItemInfo(itemID) then C_Item.RequestLoadItemDataByID(itemID) end   -- for its name
    end
    for _, reagent in ipairs(recipe.reagents) do Want(reagent[1]) end
    for _, o in ipairs(outcomes) do Want(o[1]) end
end

---------------------------------------------------------------------------
-- the tooltip

local function Name(itemID)
    return C_Item.GetItemInfo(itemID) or ("item " .. itemID)
end

local function Round(copper) return math.floor(copper + 0.5) end

local function Line(tooltip, left, right)
    tooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
end

local function Missing(itemID)
    return Prices.NeverSeen(itemID) and "|cff808080not looked up|r" or "|cff808080none for sale|r"
end

-- the age of the oldest price used, and whether one was never looked up
local function Age(f)
    local oldest, never = nil, false
    local function See(itemID)
        local time = Prices.Time(itemID)
        if time and (not oldest or time < oldest) then oldest = time end
        if Prices.NeverSeen(itemID) then never = true end
    end
    for _, reagent in ipairs(f.recipe.reagents) do See(reagent[1]) end
    for _, o in ipairs(f.outcomes) do See(o[1]) end
    return oldest and GetServerTime() - oldest, never
end

local function AgeText(seconds)
    if seconds < 3600 then return string.format("%d min", math.max(1, math.floor(seconds / 60))) end
    if seconds < 86400 then return string.format("%d h", math.floor(seconds / 3600)) end
    return string.format("%d |4day:days;", math.floor(seconds / 86400))
end

-- also for the recipe's page (Form.lua)
Recipes.Name, Recipes.Missing, Recipes.Age, Recipes.AgeText = Name, Missing, Age, AgeText

function Recipes.AddToTooltip(tooltip, f)
    tooltip:AddLine("Spend (lowest auction prices)")
    for _, reagent in ipairs(f.recipe.reagents) do
        local itemID, n = reagent[1], reagent[2]
        local cost, note = Prices.Cost(itemID, n)
        local text = cost and ns.Money(Round(cost)) or Missing(itemID)
        local name = string.format("%d %s", n, Name(itemID))
        if note == "merchant" then name = name .. " |cff808080(merchant)|r" end
        if note == "short" then name = name .. " |cffff8000(fewer for sale)|r" end
        Line(tooltip, name, text)
    end
    Line(tooltip, "Total", ns.Money(Round(f.spend)) .. (f.complete and "" or " + ?"))

    tooltip:AddLine(" ")
    tooltip:AddLine("Disenchants into")
    for _, o in ipairs(f.outcomes) do
        local lowest = Prices.Lowest(o[1])
        local text = Missing(o[1])
        if lowest and lowest.price then
            text = ns.Money(Round(lowest.price * o[2]))
            if o[2] ~= o[3] then text = text .. " - " .. ns.Money(Round(lowest.price * o[3])) end
        end
        Line(tooltip, string.format("%s%% %s %s", math.floor(o[4] * 10 + 0.5) / 10,
            Disenchant.CountText(o), Name(o[1])), text)
    end
    if f.average then Line(tooltip, "Average, after the 5% auction cut", ns.Money(Round(f.average))) end

    if f.profit then
        local copper = Round(math.abs(f.profit))
        local loss = f.profit < 0 and copper > 0
        tooltip:AddLine(" ")
        Line(tooltip, loss and "Average loss" or "Average profit",
            (loss and "|cffff4040-" or "|cff1aff1a") .. ns.Money(copper) .. "|r")
    end
    if f.state == "partial" then
        tooltip:AddLine("Materials without a price count as nothing.", 0.7, 0.7, 0.7, true)
    end
    local age, never = Age(f)
    if age then tooltip:AddLine("Oldest price: " .. AgeText(age) .. " ago", 0.7, 0.7, 0.7) end
    if never then
        tooltip:AddLine("Prices are looked up while the auction house is open on its Buy page.", 0.7, 0.7, 0.7, true)
    end
end
