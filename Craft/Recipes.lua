-- What crafting an item to disenchant it costs and brings: its reagents at the
-- prices in Prices.lua, or crafted from others where that is cheaper, against what its materials sell for on average, after the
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

---------------------------------------------------------------------------
-- reagents you can craft yourself (Reagents.lua)

local crafts = {}         -- by item ID: { spellID, made, reagents = { { itemID, n } }, learned }

local function Learned(spellID)
    if IsPlayerSpell and IsPlayerSpell(spellID) then return true end
    -- of the profession that is open, unless it is someone else's
    if C_TradeSkillUI.IsTradeSkillLinked() or C_TradeSkillUI.IsTradeSkillGuild() then return false end
    local info = C_TradeSkillUI.GetRecipeInfo(spellID)
    return info ~= nil and info.learned == true
end

-- how you craft a reagent; nil if you can't
local function Craft(itemID)
    local craft = crafts[itemID]
    if not craft then
        local text = ns.CraftedReagents[itemID]
        if not text then return nil end
        local spellID, made = text:match("^(%d+) (%d+)")
        craft = { spellID = tonumber(spellID), made = tonumber(made), reagents = {} }
        for reagent, n in text:gmatch("(%d+):(%d+)") do
            craft.reagents[#craft.reagents + 1] = { tonumber(reagent), tonumber(n) }
        end
        crafts[itemID] = craft
    end
    craft.learned = craft.learned or Learned(craft.spellID)
    return craft.learned and craft or nil
end

-- how many of an item you have, as the game counts them on a recipe's page
function Recipes.Have(itemID)
    if ItemUtil and ItemUtil.GetCraftingReagentCount then
        return ItemUtil.GetCraftingReagentCount(itemID) or 0
    end
    return C_Item.GetItemCount(itemID, true) or 0
end

-- What n of a reagent cost, bought and crafted:
--   cost, from  bought: see Prices.Cost
--   craft       nil if you can't craft it, else { made, cost, parts }: how many one craft
--               makes, what all of it costs (nil if some price isn't known), and its
--               parts: { itemID, n, cost, from }
--   crafted     whether crafting is the cheaper way
--   best        what the cheaper way costs, nil if neither is known
function Recipes.Options(itemID, n)
    local o = { crafted = false }
    o.cost, o.from = Prices.Cost(itemID, n)
    o.best = o.cost
    local craft = Craft(itemID)
    if not craft then return o end
    local times, total, complete = math.ceil(n / craft.made), 0, true
    o.craft = { made = craft.made, parts = {} }
    for i, reagent in ipairs(craft.reagents) do
        local part = { itemID = reagent[1], n = reagent[2] * times }
        part.cost, part.from = Prices.Cost(part.itemID, part.n)
        if part.cost then total = total + part.cost else complete = false end
        o.craft.parts[i] = part
    end
    if complete then
        o.craft.cost = total
        if not o.cost or total < o.cost then o.crafted, o.best = true, total end
    end
    return o
end

-- the items whose prices decide what a reagent costs: itself, and what you craft it from
function Recipes.Sources(itemID)
    local list, craft = { itemID }, Craft(itemID)
    for _, reagent in ipairs(craft and craft.reagents or {}) do list[#list + 1] = reagent[1] end
    return list
end

-- The figures of a recipe; nil if what it makes can't be disenchanted, or isn't loaded:
--   recipe, outcomes
--   spend     what the reagents with a price cost, each the cheaper way
--   complete  whether that is all of them
--   average   what the materials bring, nil if not known
--   cut       what the auction house keeps of that, in percent; it is taken off already
--   profit    average - spend, nil if either isn't known
function Recipes.Figures(recipe)
    local outcomes = recipe and Disenchant.Outcomes(recipe.itemID)
    if not outcomes then return nil end
    local f = { recipe = recipe, outcomes = outcomes, spend = 0, complete = true }
    for _, reagent in ipairs(recipe.reagents) do
        local cost = Recipes.Options(reagent[1], reagent[2]).best
        if cost then f.spend = f.spend + cost else f.complete = false end
    end
    f.average, f.state = Disenchant.Average(outcomes, Prices.Lowest)
    f.cut = ns.Cut()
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

-- have the prices looked up that decide what a reagent costs; `once`: see Prices.Want
function Recipes.WantReagent(itemID, once)
    for _, source in ipairs(Recipes.Sources(itemID)) do
        Prices.Want(source, once)
        if not C_Item.GetItemInfo(source) then C_Item.RequestLoadItemDataByID(source) end   -- for its name
    end
end

-- have the prices of a recipe looked up, if it makes something to disenchant;
-- `once`: see Prices.Want
function Recipes.Want(recipe, once)
    local outcomes = recipe and Disenchant.Outcomes(recipe.itemID)
    if not outcomes then return end
    for _, reagent in ipairs(recipe.reagents) do Recipes.WantReagent(reagent[1], once) end
    for _, o in ipairs(outcomes) do
        Prices.Want(o[1], once)
        if not C_Item.GetItemInfo(o[1]) then C_Item.RequestLoadItemDataByID(o[1]) end
    end
end

---------------------------------------------------------------------------
-- the tooltip

local function Name(itemID)
    return C_Item.GetItemInfo(itemID) or ("item " .. itemID)
end

local Round = ns.Round

-- `shade`: how bright, 1 if not given
local function Line(tooltip, left, right, shade)
    local s = shade or 1
    tooltip:AddDoubleLine(left, right, s, s, s, s, s, s)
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
    for _, reagent in ipairs(f.recipe.reagents) do
        for _, itemID in ipairs(Recipes.Sources(reagent[1])) do See(itemID) end
    end
    for _, o in ipairs(f.outcomes) do See(o[1]) end
    return oldest and GetServerTime() - oldest, never
end

local function AgeText(seconds)
    if seconds < 3600 then return string.format("%d min", math.max(1, math.floor(seconds / 60))) end
    if seconds < 86400 then return string.format("%d h", math.floor(seconds / 3600)) end
    return string.format("%d |4day:days;", math.floor(seconds / 86400))
end

-- "2 Salt (merchant)"
local function AmountText(itemID, n, from)
    local text = string.format("%d %s", n, Name(itemID))
    if from == "merchant" then text = text .. " |cff808080(merchant)|r" end
    if from == "short" then text = text .. " |cffff8000(fewer for sale)|r" end
    return text
end

local DEARER = 0.6        -- how bright the dearer way to get a reagent is

-- also for the recipe's page (Form.lua)
Recipes.AmountText = AmountText
Recipes.Name, Recipes.Missing, Recipes.Age, Recipes.AgeText = Name, Missing, Age, AgeText

function Recipes.AddToTooltip(tooltip, f)
    tooltip:AddLine("Spend (lowest auction prices)")
    for _, reagent in ipairs(f.recipe.reagents) do
        local itemID, n = reagent[1], reagent[2]
        local o = Recipes.Options(itemID, n)
        Line(tooltip, AmountText(itemID, n, o.from), o.cost and ns.Money(Round(o.cost)) or Missing(itemID),
            o.crafted and DEARER)
        if o.craft then
            local parts = {}
            for i, part in ipairs(o.craft.parts) do parts[i] = AmountText(part.itemID, part.n, part.from) end
            Line(tooltip, "   or craft: " .. table.concat(parts, ", "),
                o.craft.cost and ns.Money(Round(o.craft.cost)) or "|cff808080?|r",
                not o.crafted and o.cost and DEARER)
        end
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
    if f.average then
        Line(tooltip, ("Average, after the %d%% auction cut"):format(f.cut), ns.Money(Round(f.average)))
    end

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
