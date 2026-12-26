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
local prices = {}              -- by reagent slot: { cost, each = prices, note, narrow = font strings }
local lines = {}               -- { chance, left = font strings, price }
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
-- prices, with gold, silver and copper each in a column of its own: the coins of
-- all prices line up, and so do the words after them ("each")

local UNITS = { 1, 100, 10000 }          -- copper, silver, gold
local coinWidth, wordWidth               -- of the widest coin with its number, and word

local function Measure()
    if coinWidth then return end
    local text = NewText(overlay, "LEFT")
    local function Width(content)
        text:SetText(content)
        return math.ceil(text:GetStringWidth())
    end
    coinWidth = math.max(Width(ns.Money(88)), Width(ns.Money(8800))) + 3
    wordWidth = math.max(Width("each"), Width("+ ?")) + 4
    text:Hide()
end

-- the prices' right edge, from the left one of the reagents
local function PriceEdge() return form:GetWidth() - LEFT - RIGHT - wordWidth end

-- a price; its box ends where the copper does
local function NewPrice(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(3 * coinWidth, LINE)
    box.coins = {}
    for i = 1, #UNITS do
        box.coins[i] = NewText(box, "RIGHT")
        box.coins[i]:SetPoint("RIGHT", box, "RIGHT", -(i - 1) * coinWidth, 0)
    end
    box.word = NewText(box, "LEFT")
    box.word:SetPoint("LEFT", box, "RIGHT", 4, 0)
    return box
end

-- `price`: copper, or a text to show instead; `sign` goes before the first coin.
-- Returns how much room it takes left of its edge.
local function SetPrice(box, price, word, color, sign)
    color = color or HIGHLIGHT_FONT_COLOR
    for _, coin in ipairs(box.coins) do
        coin:SetText("")
        coin:SetTextColor(color.r, color.g, color.b)
    end
    box.word:SetText(word and Gray(word) or "")
    box:Show()
    if type(price) ~= "number" then
        box.coins[1]:SetText(price or "")
        return box.coins[1]:GetStringWidth()
    end
    local left, first = math.floor(price + 0.5), 1
    for i = #UNITS, 1, -1 do
        local n = math.floor(left / UNITS[i])
        left = left - n * UNITS[i]
        if n > 0 or (i == 1 and price < 0.5) then
            box.coins[i]:SetText(ns.Money(n * UNITS[i]))
            first = math.max(first, i)
        end
    end
    local coin = box.coins[first]
    if sign then coin:SetText(sign .. coin:GetText()) end
    return (first - 1) * coinWidth + coin:GetStringWidth()
end

---------------------------------------------------------------------------
-- the reagents

local function PaintReagent(slot, itemID, n, narrow)
    -- they belong to the overlay: the game sizes the reagents' frame by what is in it
    local text = prices[slot]
    if not text then
        text = { cost = NewPrice(overlay), each = NewPrice(overlay),
            note = NewText(overlay, "RIGHT"), narrow = NewText(overlay, "LEFT") }
        text.narrow:SetPoint("BOTTOMLEFT", slot, "BOTTOMLEFT", 46, 1)
        prices[slot] = text
        for _, part in pairs(text) do part:Hide() end
    end
    local cost, from = Prices.Cost(itemID, n)
    if narrow then                       -- two columns: only the cost, below the name
        text.narrow:SetText(cost and Money(cost) or Recipes.Missing(itemID))
        text.narrow:Show()
        return
    end

    -- up to three lines, centered beside the reagent
    local shown = { text.cost }
    SetPrice(text.cost, cost or Recipes.Missing(itemID))
    if cost and n > 1 then
        SetPrice(text.each, cost / n, "each", GRAY_FONT_COLOR)
        shown[#shown + 1] = text.each
    end
    if from then
        text.note:SetText(from == "merchant" and Gray("merchant") or "|cffff8000too few for sale|r")
        text.note:Show()
        shown[#shown + 1] = text.note
    end
    for i, part in ipairs(shown) do
        part:ClearAllPoints()
        part:SetPoint("RIGHT", slot, "LEFT", PriceEdge(), ((#shown + 1) / 2 - i) * (LINE - 1))
    end
end

local function PaintReagents()
    for _, text in pairs(prices) do
        for _, part in pairs(text) do part:Hide() end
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

local LOSS, PROFIT = CreateColor(1, 0.25, 0.25), CreateColor(0.1, 1, 0.1)

local function OutcomeLine(o)
    local lowest = Prices.Lowest(o[1])
    local price = lowest and lowest.price
    return {
        chance = string.format("|cff33ff99%s%%|r", math.floor(o[4] * 10 + 0.5) / 10),
        left = Disenchant.CountText(o) .. " " .. Recipes.Name(o[1]),
        price = price or Recipes.Missing(o[1]),
        word = price and "each",
    }
end

-- the lines that fit: { left, chance?, price?, word?, color?, sign? } (see SetPrice).
-- The age goes first, then the rarest materials.
local function Lines(f, room)
    local sums = { { left = "Reagents cost", price = f.spend, word = not f.complete and "+ ?" or nil } }
    if f.average then sums[2] = { left = "Average sale, after the 5% cut", price = f.average } end
    if f.profit then
        local loss = f.profit <= -0.5
        sums[#sums + 1] = { left = loss and "Average loss" or "Average profit",
            price = math.abs(f.profit), color = loss and LOSS or PROFIT, sign = loss and "-" or "+" }
    end
    local fit = math.floor(room / LINE)
    local list = { { left = "|cffffd100Disenchants into:|r" } }
    for _, o in ipairs(f.outcomes) do
        if #list + #sums >= fit then break end
        list[#list + 1] = OutcomeLine(o)
    end
    if #list == 1 then return {} end      -- no room for even one
    for _, sum in ipairs(sums) do list[#list + 1] = sum end
    local age = Recipes.Age(f)
    if age and #list < fit then
        list[#list + 1] = { left = Gray("Oldest price: " .. Recipes.AgeText(age) .. " ago") }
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
    local chanceWidth = 0                 -- the materials' icons start after the widest
    for i = 1, math.max(#list, #lines) do
        local line, text = lines[i], list[i]
        if not line then
            line = { chance = NewText(area, "LEFT"), left = NewText(area, "LEFT"), price = NewPrice(area) }
            line.chance:SetPoint("TOPLEFT", 0, -(i - 1) * LINE)
            line.chance:SetHeight(LINE)
            line.left:SetHeight(LINE)
            lines[i] = line
        end
        line.chance:SetText(text and text.chance or "")
        line.left:SetText(text and text.left or "")
        if text and text.chance then
            chanceWidth = math.max(chanceWidth, math.ceil(line.chance:GetStringWidth()) + 4)
        end
    end
    local edge = PriceEdge()
    for i, line in ipairs(lines) do
        local text = list[i]
        local y = -(i - 1) * LINE
        line.price:SetPoint("TOPRIGHT", area, "TOPLEFT", edge, y)
        local taken = SetPrice(line.price, text and text.price, text and text.word, text and text.color, text and text.sign)
        local x = text and text.chance and chanceWidth or 0
        line.left:SetPoint("TOPLEFT", x, y)
        line.left:SetWidth(math.max(1, edge - x - taken - 4))
    end
    area:Show()
end

---------------------------------------------------------------------------
-- keeping it up to date

local function Paint()
    local info = form:GetRecipeInfo()
    overlay:SetShown(info ~= nil)
    if not info then return end
    Measure()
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
