-- The recipe list of the professions window: every recipe whose item can be
-- disenchanted gets, on its right, the likeliest material as an icon, what the
-- reagents cost (white) and the average profit of disenchanting it (green, a loss
-- red). The tooltip has it all. The game loads that window when you first open it.

local _, ns = ...
local Prices, Recipes = ns.Prices, ns.Recipes

local ICON, MONEY = 14, 60     -- widths
local FONT = 9                 -- two lines fit a row
local LABEL_LEFT = 21          -- where the recipe's name starts
local LOCK = 18                -- room for the lock the game shows on the right

local marks = setmetatable({}, { __mode = "k" })   -- by row: { icon, spend, profit }
local scrollBox

-- the game's coin icons, as small as the text
local function Coin(name)
    return string.format("|TInterface\\MoneyFrame\\UI-%sIcon:%d:%d:1:0|t", name, FONT, FONT)
end
local GOLD, SILVER, COPPER = Coin("Gold"), Coin("Silver"), Coin("Copper")

-- the two largest coins at most, so it fits: gold and silver, or silver and copper
local function Short(copper)
    copper = math.floor(copper + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g > 0 then return g .. GOLD .. (s > 0 and g < 100 and " " .. s .. SILVER or "") end
    if s > 0 then return s .. SILVER .. (c > 0 and " " .. c .. COPPER or "") end
    return c .. COPPER
end

local function NewText(row)
    local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetDrawLayer("OVERLAY", 3)      -- over the selected row's highlight
    text:SetFont(text:GetFont(), FONT, "")
    text:SetSize(MONEY, FONT)
    text:SetJustifyH("RIGHT")
    text:SetWordWrap(false)
    return text
end

local function Mark(row)
    local mark = marks[row]
    if not mark then
        mark = { icon = row:CreateTexture(nil, "OVERLAY", nil, 3), spend = NewText(row), profit = NewText(row) }
        mark.icon:SetSize(ICON, ICON)
        mark.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        mark.icon:SetPoint("RIGHT", mark.spend, "LEFT", -1, -5)
        mark.profit:SetPoint("TOPRIGHT", mark.spend, "BOTTOMRIGHT", 0, 0)
        marks[row] = mark
    end
    return mark
end

local function ProfitText(profit)
    if not profit then return "|cff808080?|r" end
    if profit <= -0.5 then return "|cffff4040-" .. Short(-profit) .. "|r" end
    return "|cff1aff1a+" .. Short(profit) .. "|r"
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
-- returns their texts; without figures it hides them. Also for trainers (Trainer.lua).
function ns.ShowFigures(row, f, right, top)
    if not f then
        local mark = marks[row]
        if mark then
            mark.icon:Hide()
            mark.spend:Hide()
            mark.profit:Hide()
        end
        return nil
    end
    local mark = Mark(row)
    mark.spend:SetPoint("TOPRIGHT", row, "TOPRIGHT", -right, -top)
    mark.icon:SetTexture(C_Item.GetItemIconByID(f.outcomes[1][1]))
    if f.spend == 0 and not f.complete then
        mark.spend:SetText("|cff808080?|r")
    else
        mark.spend:SetText(Short(f.spend) .. (f.complete and "" or "+?"))
    end
    mark.profit:SetText(ProfitText(f.profit))
    mark.icon:Show()
    mark.spend:Show()
    mark.profit:Show()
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
local waiting = false
local function Repaint()
    if waiting or not scrollBox then return end
    waiting = true
    C_Timer.After(0, function()
        waiting = false
        if scrollBox:IsVisible() then scrollBox:ForEachFrame(function(row, node) Paint(row, node) end) end
    end)
end
ns.CraftPricesChanged = Repaint

-- A list came up: note the prices it needs. What an item is, is only known once the
-- game has loaded it.
local loading = {}        -- items asked for once
local pending = false
local function ReadList()
    if pending then return end
    pending = true
    C_Timer.After(0.1, function()
        pending = false
        if not (scrollBox:IsVisible() and scrollBox:HasDataProvider()) then return end
        for _, node in scrollBox:GetDataProvider():Enumerate(nil, nil, TreeDataProviderConstants.IncludeCollapsed) do
            local recipeID = RecipeID(node)
            local recipe = recipeID and Recipes.Get(recipeID)
            if recipe and not C_Item.GetItemInfo(recipe.itemID) then
                if not loading[recipe.itemID] then
                    loading[recipe.itemID] = true
                    Item:CreateFromItemID(recipe.itemID):ContinueOnItemLoad(ReadList)
                end
            elseif recipe then
                Recipes.Want(recipe)
            end
        end
        Prices.LookUp()
        Repaint()
    end)
end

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
