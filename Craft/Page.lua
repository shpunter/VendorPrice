-- What the parts of the recipe's page (Form.lua, Blocks.lua) share: its measures, and the
-- prices on it.

local _, ns = ...
local Gray = ns.Gray

-- form: the game's page; overlay: the frame on it that holds what this addon adds. Form.lua
-- sets both once the professions window loads.
local Page = { form = nil, overlay = nil }
ns.RecipePage = Page

local LINE = 14                -- height of a line
local LEFT, RIGHT = 28, 20     -- margins; the left one is the game's
local GAP = 10                 -- between the reagents and the lines
local BOTTOM = 38              -- room for the "Track Recipe" box
local DEARER = 0.3             -- opacity of the dearer way to get a reagent
local NAME_LEFT = 46           -- where a reagent's name starts in its slot

local function NewText(parent, justify)
    local text = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    text:SetJustifyH(justify)
    text:SetWordWrap(false)
    return text
end

---------------------------------------------------------------------------
-- prices, with gold, silver and copper each in a column of its own: the coins of
-- all prices line up, and so do the words after them ("each")

local coinWidth, wordWidth               -- of the widest coin with its number, and word

local function Measure()
    if coinWidth then return end
    local text = NewText(Page.overlay, "LEFT")
    local function Width(content)
        text:SetText(content)
        return math.ceil(text:GetStringWidth())
    end
    coinWidth = Width(ns.Money(88)) + 3
    wordWidth = math.max(Width("each"), Width("total"), Width("+ ?")) + 4
    text:Hide()
end

-- the prices' right edge, from the left one of the reagents
local function PriceEdge() return Page.form:GetWidth() - LEFT - RIGHT - wordWidth end

-- a price; its box ends where the copper does
local function NewPrice(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(3 * coinWidth, LINE)
    box.coins = {}
    for i = 1, 3 do                      -- copper, silver, gold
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
    local copper = math.floor(price + 0.5)
    ns.SetCoins(box.coins[3], box.coins[2], box.coins[1], copper, sign)
    local first = copper >= 10000 and 3 or copper >= 100 and 2 or 1
    return (first - 1) * coinWidth + box.coins[first]:GetStringWidth()
end

-- What n of a reagent cost, in up to three lines centered `y` above the middle of its
-- slot; `text`: { cost, each, note, total }, `other`: shown if there is no cost,
-- `total`: of all materials.
-- Returns how many lines, and how much room they take left of the prices' edge.
local function PaintCost(text, slot, y, cost, n, other, note, total)
    local shown = { text.cost }
    local taken = SetPrice(text.cost, cost or other)
    if cost and n > 1 then
        taken = math.max(taken, (SetPrice(text.each, cost / n, "each", GRAY_FONT_COLOR)))
        shown[2] = text.each
    end
    if note then
        text.note:SetText(note == "merchant" and Gray("merchant") or "|cffff8000too few for sale|r")
        text.note:Show()
        taken = math.max(taken, text.note:GetStringWidth())
        shown[#shown + 1] = text.note
    end
    if total then
        taken = math.max(taken, (SetPrice(text.total, total, "total")))
        shown[#shown + 1] = text.total
    end
    for i, part in ipairs(shown) do
        part:ClearAllPoints()
        part:SetPoint("RIGHT", slot, "LEFT", PriceEdge(), y + ((#shown + 1) / 2 - i) * (LINE - 1))
    end
    return #shown, taken
end

-- the button to hunt a reagent, right of its cost, where the line below has its "each"
local function PlaceAtCost(hunt, cost, count)
    hunt:ClearAllPoints()
    hunt:SetPoint("LEFT", cost, "RIGHT", 5, count > 1 and 3 or 0)
end

Page.LINE, Page.LEFT, Page.RIGHT, Page.GAP, Page.BOTTOM = LINE, LEFT, RIGHT, GAP, BOTTOM
Page.DEARER, Page.NAME_LEFT = DEARER, NAME_LEFT
Page.NewText, Page.NewPrice, Page.SetPrice = NewText, NewPrice, SetPrice
Page.Measure, Page.PriceEdge = Measure, PriceEdge
Page.PaintCost, Page.PlaceAtCost = PaintCost, PlaceAtCost
