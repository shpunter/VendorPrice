-- The recipe shown on the right of the professions window: beside each reagent what
-- it costs at auction, and below them what the item disenchants into, at which chance
-- and price, and what that leaves. Hovering that part shows the tooltip of the list.

local _, ns = ...
local Prices, Recipes, Disenchant = ns.Prices, ns.Recipes, ns.Disenchant

local LINE = 14                -- height of a line
local LEFT, RIGHT = 28, 20     -- margins; the left one is the game's
local GAP = 10                 -- between the reagents and the lines
local BOTTOM = 38              -- room for the "Track Recipe" box
local ONE_COLUMN = 4           -- with more reagents the game starts a second column

local form, overlay, area
local prices = {}              -- font strings by reagent slot: { cost, note }
local lines = {}               -- font strings: { left, right }
local figures                  -- those on screen
local loading = {}             -- items asked for once

local function Money(copper) return ns.Money(math.floor(copper + 0.5)) end
local function Gray(text) return "|cff808080" .. text .. "|r" end

local function NewText(parent, justify)
    local text = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    text:SetJustifyH(justify)
    text:SetWordWrap(false)
    return text
end

---------------------------------------------------------------------------
-- the reagents

local function PaintReagent(slot, itemID, n, narrow)
    -- they belong to the overlay: the game sizes the reagents' frame by what is in it
    local text = prices[slot]
    if not text then
        text = { cost = NewText(overlay, "RIGHT"), note = NewText(overlay, "RIGHT") }
        prices[slot] = text
    end
    local cost, from = Prices.Cost(itemID, n)
    text.cost:SetText(cost and Money(cost) or Recipes.Missing(itemID))
    text.cost:ClearAllPoints()
    text.cost:Show()
    if narrow then                       -- two columns: only the cost, below the name
        text.cost:SetPoint("BOTTOMLEFT", slot, "BOTTOMLEFT", 46, 1)
        return
    end

    local note = {}
    if cost and n > 1 then note[1] = Money(cost / n) .. " each" end
    if from == "merchant" then note[#note + 1] = "merchant" end
    if from == "short" then note[#note + 1] = "|cffff8000too few for sale|r" end
    local both = #note > 0
    text.cost:SetPoint("RIGHT", slot, "LEFT", form:GetWidth() - LEFT - RIGHT, both and 7 or 0)
    text.note:ClearAllPoints()
    text.note:SetPoint("TOPRIGHT", text.cost, "BOTTOMRIGHT", 0, -2)
    text.note:SetText(Gray(table.concat(note, ", ")))
    text.note:SetShown(both)
end

local function PaintReagents()
    for _, text in pairs(prices) do
        text.cost:Hide()
        text.note:Hide()
    end
    local slots = form:GetSlotsByReagentType(Enum.CraftingReagentType.Basic) or {}
    for _, slot in ipairs(slots) do
        local schematic = slot:GetReagentSlotSchematic()
        local reagent = schematic and schematic.reagents[1]
        if reagent and reagent.itemID and schematic.quantityRequired > 0 then
            PaintReagent(slot, reagent.itemID, schematic.quantityRequired, #slots > ONE_COLUMN)
        end
    end
end

---------------------------------------------------------------------------
-- what it disenchants into

local function OutcomeLine(o)
    local lowest = Prices.Lowest(o[1])
    return {
        string.format("|cff33ff99%s%%|r %s %s", math.floor(o[4] * 10 + 0.5) / 10,
            Disenchant.CountText(o), Recipes.Name(o[1])),
        lowest and lowest.price and Money(lowest.price) .. Gray(" each") or Recipes.Missing(o[1]),
    }
end

-- the lines that fit: { left, right }. The age goes first, then the rarest materials.
local function Lines(f, room)
    local sums = { { "Reagents cost", Money(f.spend) .. (f.complete and "" or " + ?") } }
    if f.average then sums[2] = { "Average sale, after the 5% cut", Money(f.average) } end
    if f.profit then
        local loss = f.profit <= -0.5
        sums[#sums + 1] = { loss and "Average loss" or "Average profit",
            (loss and "|cffff4040-" or "|cff1aff1a+") .. Money(math.abs(f.profit)) .. "|r" }
    end
    local fit = math.floor(room / LINE)
    local list = { { "|cffffd100Disenchants into:|r", "" } }
    for _, o in ipairs(f.outcomes) do
        if #list + #sums >= fit then break end
        list[#list + 1] = OutcomeLine(o)
    end
    if #list == 1 then return {} end      -- no room for even one
    for _, sum in ipairs(sums) do list[#list + 1] = sum end
    local age = Recipes.Age(f)
    if age and #list < fit then
        list[#list + 1] = { Gray("Oldest price: " .. Recipes.AgeText(age) .. " ago"), "" }
    end
    return list
end

local function PaintOutcomes()
    area:Hide()
    if not figures or form.Details:IsShown() then return end
    local above = form.OptionalReagents:IsShown() and form.OptionalReagents or form.Reagents
    local top, bottom = above:GetBottom(), form:GetBottom()
    if not (above:IsShown() and top and bottom) then return end
    local list = Lines(figures, top - GAP - bottom - BOTTOM)
    if not list[1] then return end

    area:ClearAllPoints()
    area:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -GAP)
    area:SetSize(form:GetWidth() - LEFT - RIGHT, #list * LINE)
    for i = 1, math.max(#list, #lines) do
        local line, text = lines[i], list[i]
        if not line then
            line = { left = NewText(area, "LEFT"), right = NewText(area, "RIGHT") }
            line.right:SetPoint("TOPRIGHT", 0, -(i - 1) * LINE)
            line.left:SetPoint("TOPLEFT", 0, -(i - 1) * LINE)
            line.left:SetPoint("RIGHT", line.right, "LEFT", -4, 0)
            line.left:SetHeight(LINE)
            line.right:SetHeight(LINE)
            lines[i] = line
        end
        line.left:SetText(text and text[1] or "")
        line.right:SetText(text and text[2] or "")
    end
    area:Show()
end

---------------------------------------------------------------------------
-- keeping it up to date

local function Paint()
    local info = form:GetRecipeInfo()
    overlay:SetShown(info ~= nil)
    if not info then return end
    figures = Recipes.Figures(Recipes.Get(info.recipeID))
    PaintReagents()
    PaintOutcomes()
end

-- once per frame at most, when the game is done laying the recipe out
local waiting = false
local function Repaint()
    if waiting or not form then return end
    waiting = true
    C_Timer.After(0, function()
        waiting = false
        if form:IsVisible() then Paint() end
    end)
end

-- a recipe came up: have its prices looked up, also if it can't be disenchanted
local function Shown()
    local info = form:GetRecipeInfo()
    if info then
        local recipe = Recipes.Get(info.recipeID)
        if recipe and not C_Item.GetItemInfo(recipe.itemID) and not loading[recipe.itemID] then
            loading[recipe.itemID] = true
            Item:CreateFromItemID(recipe.itemID):ContinueOnItemLoad(Shown)
        end
        for _, slot in ipairs(form:GetSlotsByReagentType(Enum.CraftingReagentType.Basic) or {}) do
            local schematic = slot:GetReagentSlotSchematic()
            local reagent = schematic and schematic.reagents[1]
            if reagent and reagent.itemID then Prices.Want(reagent.itemID, true) end
        end
        Recipes.Want(recipe, true)
        for _, o in ipairs(recipe and Disenchant.Outcomes(recipe.itemID) or {}) do
            if not C_Item.GetItemInfo(o[1]) and not loading[o[1]] then      -- for its name
                loading[o[1]] = true
                Item:CreateFromItemID(o[1]):ContinueOnItemLoad(Repaint)
            end
        end
    end
    Repaint()
end

hooksecurefunc(ns, "CraftPricesChanged", Repaint)

EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", function()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local found = page and page.SchematicForm
    if not (found and found.Init and found.GetSlotsByReagentType and found.Reagents
        and found.OptionalReagents and found.Details and found.UpdateRecipeDescription) then
        ns.Warn("couldn't find the recipe's page; its auction prices are off.")
        return
    end
    form = found
    overlay = CreateFrame("Frame", nil, form)
    overlay:SetAllPoints()
    area = CreateFrame("Frame", nil, overlay)
    area:Hide()
    area:EnableMouse(true)
    area:SetScript("OnEnter", function(self)
        if not figures then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(Recipes.Name(figures.recipe.itemID))
        Recipes.AddToTooltip(GameTooltip, figures)
        GameTooltip:Show()
    end)
    area:SetScript("OnLeave", GameTooltip_Hide)
    hooksecurefunc(form, "Init", Shown)
    hooksecurefunc(form, "UpdateRecipeDescription", Repaint)   -- it moves the reagents
    form:HookScript("OnShow", Shown)
    Shown()
end)
