-- The recipe shown on the right of the professions window: beside each reagent what
-- it costs at auction and a button to hunt it (Hunter\Reagents.lua), and below them what
-- the item disenchants into, at which chance and price, and what that leaves. Hovering
-- that part shows the tooltip of the list.
--
-- A reagent you can craft yourself gets a block around it, with both ways: what it costs
-- bought, and below that, just as large, what it is crafted from and costs that way. The
-- dearer way is dimmed; the sums count the cheaper one. The reagents below move down to
-- make room. Each material has a row of its own like the reagents; the rows get lower if
-- the page is short of room.
--
-- The blocks are in Blocks.lua, the measures of the page and its prices in Page.lua.

local _, ns = ...
local Prices, Recipes, Disenchant = ns.Prices, ns.Recipes, ns.Disenchant
local Page, Blocks = ns.RecipePage, ns.CraftBlocks
local LINE, LEFT, RIGHT, GAP, BOTTOM = Page.LINE, Page.LEFT, Page.RIGHT, Page.GAP, Page.BOTTOM
local DEARER, NAME_LEFT = Page.DEARER, Page.NAME_LEFT
local NewText, NewPrice, SetPrice, PriceEdge = Page.NewText, Page.NewPrice, Page.SetPrice, Page.PriceEdge
local PaintCost, PlaceAtCost = Page.PaintCost, Page.PlaceAtCost

local ONE_COLUMN = 4           -- with more reagents the game starts a second column

local area
local prices = {}              -- by reagent slot: { cost, each = prices, note, narrow = font strings }
local lines = {}               -- { chance, left = font strings, price }
local figures                  -- those on screen
local LoadItem = ns.OncePerItem()

local Money, Gray = ns.RoundedMoney, ns.Gray

---------------------------------------------------------------------------
-- the reagents

local function PaintReagent(slot, itemID, o, n, narrow)
    -- they belong to the overlay: the game sizes the reagents' frame by what is in it
    local text = prices[slot]
    if not text then
        text = { cost = NewPrice(Page.overlay), each = NewPrice(Page.overlay),
            note = NewText(Page.overlay, "RIGHT"), narrow = NewText(Page.overlay, "LEFT") }
        text.narrow:SetPoint("BOTTOMLEFT", slot, "BOTTOMLEFT", NAME_LEFT, 1)
        prices[slot] = text
        for _, part in pairs(text) do part:Hide() end
    end
    local cost, from = o.cost, o.from
    local alpha = o.crafted and DEARER or 1
    slot:SetAlpha(alpha)
    for _, part in pairs(text) do part:SetAlpha(alpha) end
    local hunt = ns.HuntButton(slot, Page.overlay, itemID)
    if hunt then hunt:ClearAllPoints() end
    if narrow then                       -- two columns: only the cost, below the name
        text.narrow:SetText(cost and Money(cost) or Recipes.Missing(itemID))
        text.narrow:Show()
        if hunt then hunt:SetPoint("CENTER", slot, "TOPLEFT", 4, -4) end    -- on the icon's corner
        return
    end

    local count = PaintCost(text, slot, 0, cost, n, Recipes.Missing(itemID), from)
    if hunt then PlaceAtCost(hunt, text.cost, count) end
end

local function PaintReagents()
    for _, text in pairs(prices) do
        for _, part in pairs(text) do part:Hide() end
    end
    Blocks.HideAll()
    ns.StartHuntButtons()
    local slots = Page.form:GetSlotsByReagentType(Enum.CraftingReagentType.Basic) or {}
    local narrow = #slots > ONE_COLUMN
    local list = {}
    for i, slot in ipairs(slots) do
        local schematic = slot:GetReagentSlotSchematic()
        local reagent = schematic and schematic.reagents[1]
        local entry = { slot = slot }
        list[i] = entry
        if reagent and reagent.itemID and schematic.quantityRequired > 0 then
            entry.itemID, entry.n = reagent.itemID, schematic.quantityRequired
            entry.options = Recipes.Options(entry.itemID, entry.n)
        end
    end
    if not narrow then Blocks.MakeRoom(list) end
    for _, entry in ipairs(list) do
        if entry.options then
            PaintReagent(entry.slot, entry.itemID, entry.options, entry.n, narrow)
            if entry.options.craft then Blocks.Paint(entry.slot, entry.options, narrow and prices[entry.slot].narrow) end
        end
    end
    ns.EndHuntButtons()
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
    if f.average then sums[2] = { left = ("Average sale, after the %d%% cut"):format(f.cut), price = f.average } end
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
    if #list == 1 then                    -- no room for even one: only the sums
        if #sums > fit then return {} end
        list = {}
    end
    for _, sum in ipairs(sums) do list[#list + 1] = sum end
    local age = Recipes.Age(f)
    if age and #list < fit then
        list[#list + 1] = { left = Gray("Oldest price: " .. Recipes.AgeText(age) .. " ago") }
    end
    return list
end

local function PaintOutcomes()
    area:Hide()
    if not figures or Page.form.Details:IsShown() then return end
    local above = Page.form.OptionalReagents:IsShown() and Page.form.OptionalReagents or Page.form.Reagents
    local top, bottom = above:GetBottom(), Page.form:GetBottom()
    if not (above:IsShown() and top and bottom) then return end
    local list = Lines(figures, top - GAP - bottom - BOTTOM)
    if not list[1] then return end

    area:ClearAllPoints()
    area:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -GAP)
    area:SetSize(Page.form:GetWidth() - LEFT - RIGHT, #list * LINE)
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
    local info = Page.form:GetRecipeInfo()
    Page.overlay:SetShown(info ~= nil)
    if not info then return end
    Page.Measure()
    figures = Recipes.Figures(Recipes.Get(info.recipeID))
    PaintReagents()
    PaintOutcomes()
end

-- once per frame at most, after what the game changes in this one
local Repaint = ns.Soon(0, function()
    if Page.form:IsVisible() then Paint() end
end, function() return Page.form end)

-- a recipe came up: have its prices looked up, also if it can't be disenchanted.
-- It is painted at once, so that the game's own layout, with the prices of the recipe
-- before, isn't on screen for a frame; and again after, for what the game does later.
local function Shown()
    local info = Page.form:GetRecipeInfo()
    if info then
        local recipe = Recipes.Get(info.recipeID)
        if recipe and not C_Item.GetItemInfo(recipe.itemID) then LoadItem(recipe.itemID, Shown) end
        for _, slot in ipairs(Page.form:GetSlotsByReagentType(Enum.CraftingReagentType.Basic) or {}) do
            local schematic = slot:GetReagentSlotSchematic()
            local reagent = schematic and schematic.reagents[1]
            if reagent and reagent.itemID then
                Recipes.WantReagent(reagent.itemID, true)
                for _, itemID in ipairs(Recipes.Sources(reagent.itemID)) do
                    if not C_Item.GetItemInfo(itemID) then LoadItem(itemID, Repaint) end   -- for its name
                end
            end
        end
        Recipes.Want(recipe, true)
        for _, o in ipairs(recipe and Disenchant.Outcomes(recipe.itemID) or {}) do
            if not C_Item.GetItemInfo(o[1]) then LoadItem(o[1], Repaint) end   -- for its name
        end
    end
    if Page.form:IsVisible() then Paint() end
    Repaint()
end

-- the game laid the reagents out anew, in slots that may have been others' before
local function LaidOut()
    for slot in pairs(prices) do slot:SetAlpha(1) end
    Blocks.LaidOut()
    Shown()
end

hooksecurefunc(ns, "CraftPricesChanged", Repaint)

local events = CreateFrame("Frame")
events:RegisterEvent("BAG_UPDATE_DELAYED")        -- it says how many you have
events:SetScript("OnEvent", Repaint)
ns.RecipePageChanged = Repaint

EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", function()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local found = page and page.SchematicForm
    if not (found and found.Init and found.GetSlotsByReagentType and found.Reagents
        and found.OptionalReagents and found.Details and found.UpdateRecipeDescription) then
        ns.Warn("couldn't find the recipe's page; its auction prices are off.")
        return
    end
    Page.form = found
    Page.overlay = CreateFrame("Frame", nil, Page.form)
    Page.overlay:SetAllPoints()
    area = CreateFrame("Frame", nil, Page.overlay)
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
    hooksecurefunc(Page.form, "Init", LaidOut)
    hooksecurefunc(Page.form, "UpdateRecipeDescription", Repaint)   -- it moves the reagents
    Page.form:HookScript("OnShow", Shown)
    Shown()
end)
