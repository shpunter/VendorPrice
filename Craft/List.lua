-- The recipe list of the professions window: every recipe whose item can be
-- disenchanted gets, on its right, the likeliest material as an icon, what the
-- reagents cost (white) and the average profit of disenchanting it (green, a loss
-- red). The tooltip has it all. The game loads that window when you first open it.

local _, ns = ...
local Prices, Recipes = ns.Prices, ns.Recipes

local ICON = 14                -- width
local COIN, GOLD_COIN = 21, 29 -- width of a coin with its number; gold has the sign too
local MONEY = 2 * COIN + GOLD_COIN
local FONT = 9                 -- two lines fit a row
local LABEL_LEFT = 21          -- where the recipe's name starts
local LOCK = 18                -- room for the lock the game shows on the right

local marks = setmetatable({}, { __mode = "k" })   -- by row: { icon, spend, profit, texts }
local scrollBox

-- the game's coin icons, as small as the text
local function Coin(name)
    return string.format("|TInterface\\MoneyFrame\\UI-%sIcon:%d:%d:1:0|t", name, FONT, FONT)
end
local COINS = { Coin("Copper"), Coin("Silver"), Coin("Gold") }

local function NewText(row)
    local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetDrawLayer("OVERLAY", 3)      -- over the selected row's highlight
    text:SetFont(text:GetFont(), FONT, "")
    text:SetHeight(FONT)                 -- as wide as its content
    text:SetJustifyH("RIGHT")
    text:SetWordWrap(false)
    return text
end

-- a line of money: a text each for copper, silver and gold, each in a place of its
-- own, so the coins line up from row to row; the others hang on the copper
local function NewMoney(row, texts)
    local money = {}
    for i = 1, #COINS do
        money[i] = NewText(row)
        if i > 1 then money[i]:SetPoint("RIGHT", money[1], "RIGHT", -(i - 1) * COIN, 0) end
        texts[#texts + 1] = money[i]
    end
    return money
end

-- From the largest coin it has on, all are shown, even if 0. `sign` goes before the
-- first; `copper` nil: unknown.
local function SetMoney(money, copper, sign, r, g, b)
    for _, text in ipairs(money) do
        text:SetText("")
        text:SetTextColor(r, g, b)
    end
    if not copper then
        money[1]:SetText("|cff808080?|r")
        return
    end
    copper = math.floor(copper + 0.5)
    local first = copper >= 10000 and 3 or copper >= 100 and 2 or 1
    local numbers = { copper % 100, math.floor(copper / 100) % 100, math.floor(copper / 10000) }
    for i = 1, first do
        money[i]:SetText((i == first and sign or "") .. numbers[i] .. COINS[i])
    end
end

local function Mark(row)
    local mark = marks[row]
    if not mark then
        local texts = {}
        mark = { icon = row:CreateTexture(nil, "OVERLAY", nil, 3), texts = texts,
            spend = NewMoney(row, texts), profit = NewMoney(row, texts) }
        mark.icon:SetSize(ICON, ICON)
        mark.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        mark.icon:SetPoint("RIGHT", mark.spend[1], "RIGHT", -MONEY - 1, -5)
        mark.profit[1]:SetPoint("TOPRIGHT", mark.spend[1], "BOTTOMRIGHT", 0, 0)
        marks[row] = mark
    end
    return mark
end

local function SetProfit(money, profit)
    if profit and profit <= -0.5 then
        SetMoney(money, -profit, "-", 1, 0.25, 0.25)
    else
        SetMoney(money, profit, "+", 0.1, 1, 0.1)
    end
end

-- the recipe of a row, as the game shows it; nil for a category
local function RecipeID(node)
    local data = node and node.GetData and node:GetData()
    local info = data and data.recipeInfo
    if not info then return nil end
    local highest = Professions.GetHighestLearnedRecipe(info)
    return (highest or info).recipeID
end

-- Puts the figures of a recipe on a row, this far from its top right corner, and
-- returns its mark; without figures it hides them. Also for trainers (Trainer.lua).
function ns.ShowFigures(row, f, right, top)
    if not f then
        local mark = marks[row]
        if mark then
            mark.icon:Hide()
            for _, text in ipairs(mark.texts) do text:Hide() end
        end
        return nil
    end
    local mark = Mark(row)
    mark.spend[1]:SetPoint("TOPRIGHT", row, "TOPRIGHT", -right, -top)
    mark.icon:SetTexture(C_Item.GetItemIconByID(f.outcomes[1][1]))
    -- ">": the price of some reagent is unknown; before the coins, so they stay in line
    local unknown = f.spend == 0 and not f.complete
    SetMoney(mark.spend, not unknown and f.spend or nil, f.complete and "" or ">", 1, 1, 1)
    SetProfit(mark.profit, f.profit)
    mark.icon:Show()
    for _, text in ipairs(mark.texts) do text:Show() end
    return mark
end

local function Paint(row, node)
    local recipeID = RecipeID(node)
    local f = recipeID and Recipes.Figures(Recipes.Get(recipeID))
    local right = f and row.LockedIcon:IsShown() and LOCK or 2
    if not ns.ShowFigures(row, f, right, 1) then return end
    -- a long name makes room; the tooltip has it whole
    local count = row.Count:IsShown() and row.Count:GetStringWidth() or 0
    local room = row:GetWidth() - LABEL_LEFT - right - MONEY - ICON - 4 - count
    if room > 0 and row.Label:GetWidth() > room then row.Label:SetWidth(room) end
end

-- once per frame at most
local Repaint = ns.Soon(0, function()
    if not scrollBox:IsVisible() then return end
    scrollBox:ForEachFrame(function(row, node) Paint(row, node) end)
    EventRegistry:TriggerEvent("AuctionMagic.CraftFiguresChanged")
end, function() return scrollBox end)
ns.CraftPricesChanged = Repaint

-- A list came up: note the prices it needs. What an item is, is only known once the
-- game has loaded it.
local LoadItem = ns.OncePerItem()
local ReadList
ReadList = ns.Soon(0.1, function()
    if not (scrollBox:IsVisible() and scrollBox:HasDataProvider()) then return end
    for _, node in scrollBox:GetDataProvider():Enumerate(nil, nil, TreeDataProviderConstants.IncludeCollapsed) do
        local recipeID = RecipeID(node)
        local recipe = recipeID and Recipes.Get(recipeID)
        if recipe and not C_Item.GetItemInfo(recipe.itemID) then
            LoadItem(recipe.itemID, ReadList)
        elseif recipe then
            Recipes.Want(recipe)
        end
    end
    Prices.LookUp()
    Repaint()
end)

local function ShowTooltip(_, row, data)
    if not (scrollBox and marks[row] and data and data.recipeInfo) then return end
    local f = Recipes.Figures(Recipes.Get(RecipeID(row:GetElementData())))
    if not f then return end
    local name = C_Item.GetItemInfo(f.recipe.itemID)   -- only the first of its many values
    if not name then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(name)
    Recipes.AddToTooltip(GameTooltip, f)
    GameTooltip:Show()
end

EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", function()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local box = page and page.RecipeList and page.RecipeList.ScrollBox
    if not (box and C_TradeSkillUI.GetRecipeSchematic and Professions.GetHighestLearnedRecipe) then
        ns.Warn("couldn't find the recipe list; crafting profits are off.")
        return
    end
    scrollBox = box
    local owner = {}
    box:RegisterCallback(ScrollBoxListMixin.Event.OnInitializedFrame, function(_, row, node) Paint(row, node) end, owner)
    box:RegisterCallback(ScrollBoxListMixin.Event.OnDataProviderReassigned, ReadList, owner)
    box:HookScript("OnShow", ReadList)
    -- the game sets the rows' own mouse scripts anew each time, but tells this
    EventRegistry:RegisterCallback("Professions.RecipeListOnEnter", ShowTooltip, owner)
    ReadList()
end)
