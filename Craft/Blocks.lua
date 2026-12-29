-- On the recipe's page (Form.lua), the block around a reagent you can craft yourself: both
-- ways to get it, with what it is crafted from below each other. And the room for the
-- blocks: the reagents below move down.

local _, ns = ...
local Recipes, Page = ns.Recipes, ns.RecipePage
local LINE, LEFT, RIGHT, GAP, BOTTOM = Page.LINE, Page.LEFT, Page.RIGHT, Page.GAP, Page.BOTTOM
local DEARER, NAME_LEFT = Page.DEARER, Page.NAME_LEFT
local NewText, NewPrice, PriceEdge = Page.NewText, Page.NewPrice, Page.PriceEdge
local PaintCost, PlaceAtCost = Page.PaintCost, Page.PlaceAtCost
local Money, Gray = ns.RoundedMoney, ns.Gray

local Blocks = {}
ns.CraftBlocks = Blocks

local PAD = 3                  -- between a block's border and what is in it, at least
local SIDE = 16                -- more of it on the left
local SIDE_RIGHT = 8           -- and on the right, where the page ends sooner
local SPACE, TIGHT = 8, 3      -- more of it above and below, if there is room, and if there isn't
local MARGIN = 7               -- above and below the divider between the two ways
local ICON = 39                -- of a reagent, as the game shows it, in the middle of its slot
local ROW_GAP = 3              -- between the rows of the materials
local ROW, LOW_ROW = ICON + ROW_GAP, 28     -- height of a material's row, and if there is little room
local BETWEEN = 2 * MARGIN - ROW_GAP        -- what the divider takes besides the rows

local blocks = {}              -- by reagent slot: { border, divider, parts = { { button, name, cost, each, total } }, narrow }
local placed = {}              -- where the game put a slot: { point, relativeTo, relativePoint, x, y }
local space = SPACE            -- what the recipe on screen has room for: SPACE or TIGHT
local row = ROW                -- and for each material: ROW or LOW_ROW
local reagentsHeight           -- of the reagents' frame, as the game set it

local function NewBlock()
    local block = { parts = {}, narrow = NewText(Page.overlay, "LEFT") }
    block.border = CreateFrame("Frame", nil, Page.overlay, "BackdropTemplate")
    block.border:SetFrameLevel(Page.overlay:GetFrameLevel())
    block.border:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    block.border:SetBackdropColor(1, 1, 1, 0.04)
    block.border:SetBackdropBorderColor(0.6, 0.5, 0.35)
    block.divider = block.border:CreateTexture(nil, "ARTWORK")
    block.divider:SetColorTexture(0.6, 0.5, 0.35, 0.6)
    block.divider:SetHeight(1)
    return block
end

local function ShowPartTooltip(button)
    local part = button.part
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(part.itemID)
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(Recipes.AmountText(part.itemID, part.n, part.from),
        part.cost and Money(part.cost) or Recipes.Missing(part.itemID), 1, 1, 1, 1, 1, 1)
    GameTooltip:Show()
end

local function NewPart()
    local part = { button = CreateFrame("ItemButton", nil, Page.overlay, "ProfessionsButtonTemplate"),
        cost = NewPrice(Page.overlay), each = NewPrice(Page.overlay), total = NewPrice(Page.overlay),
        name = Page.overlay:CreateFontString(nil, "ARTWORK", "GameFontHighlight_NoShadow") }   -- the game's for reagents
    part.button:SetSize(ICON, ICON)
    part.button:SetScript("OnEnter", ShowPartTooltip)
    part.button:SetScript("OnLeave", GameTooltip_Hide)
    part.name:SetJustifyH("LEFT")
    part.name:SetMaxLines(2)
    return part
end

-- the button to hunt a material; nil if it needs none
local function PartHunt(button, data)
    -- what merchants have needs no hunting, unless you do already
    if data.from == "merchant" and not ns.Hunter.HasItem(data.itemID) then return nil end
    return ns.HuntButton(button, Page.overlay, data.itemID)
end

-- the materials below each other, each with its prices, the first below the divider; the
-- last one has the total too, if there are several
local function PaintParts(block, slot, craft, alpha)
    local size = row - ROW_GAP
    local scale = size / ICON
    local y = -(ICON + size) / 2 - 2 * MARGIN     -- from the middle of the slot
    for i, data in ipairs(craft.parts) do
        local part = block.parts[i] or NewPart()
        block.parts[i] = part
        local button, name = part.button, part.name
        button.part = data
        if C_Item.GetItemInfo(data.itemID) then
            button:SetReagent(data, 0)
        else                                       -- painted again once it is loaded
            button.Icon:SetTexture(C_Item.GetItemIconByID(data.itemID))
        end
        button:SetScale(scale)
        button:ClearAllPoints()
        button:SetPoint("LEFT", slot, "LEFT", 0, y / scale)     -- offsets are scaled too
        button:SetAlpha(alpha)
        button:Show()

        local total = i > 1 and i == #craft.parts and (craft.cost or Gray("?")) or nil
        -- a low row has two lines at most: with the total there is no "each"
        local n = row < ROW and total and 1 or data.n
        local count, taken = PaintCost(part, slot, y, data.cost, n, Recipes.Missing(data.itemID), nil, total)
        local hunt = PartHunt(button, data)
        if hunt then PlaceAtCost(hunt, part.cost, count) end
        for _, text in ipairs({ part.cost, part.each, part.total }) do text:SetAlpha(alpha) end

        local note = data.from == "merchant" and Gray(" (merchant)")
            or data.from == "short" and " |cffff8000(too few for sale)|r" or ""
        name:SetText(string.format("%d/%d %s%s", Recipes.Have(data.itemID), data.n, Recipes.Name(data.itemID), note))
        name:ClearAllPoints()
        name:SetPoint("LEFT", slot, "LEFT", NAME_LEFT, y)
        name:SetSize(math.max(1, PriceEdge() - NAME_LEFT - taken - 4), size)
        name:SetAlpha(alpha)
        name:Show()
        if GameTooltip:IsOwned(button) then ShowPartTooltip(button) end
        y = y - row
    end
end

-- Both ways to get a reagent that can be crafted. In two columns (`narrow`) only
-- the cost of crafting fits, beside the other one: that one's text is `narrow`.
function Blocks.Paint(slot, o, narrow)
    local block = blocks[slot] or NewBlock()
    blocks[slot] = block
    local border, alpha = block.border, not o.crafted and o.cost and DEARER or 1
    border:ClearAllPoints()
    border:Show()
    block.divider:SetShown(not narrow)
    if narrow then
        block.narrow:SetText("craft " .. (o.craft.cost and Money(o.craft.cost) or Gray("?")))
        block.narrow:SetPoint("LEFT", narrow, "RIGHT", 6, 0)
        block.narrow:SetAlpha(alpha)
        block.narrow:Show()
        border:SetPoint("TOPLEFT", narrow, "TOPLEFT", -PAD, PAD)
        border:SetPoint("BOTTOMRIGHT", block.narrow, "BOTTOMRIGHT", PAD, -PAD)
        return
    end
    border:SetPoint("TOPLEFT", slot, "LEFT", -PAD - SIDE, ICON / 2 + PAD + space)
    border:SetSize(Page.form:GetWidth() - LEFT - RIGHT + 2 * PAD + SIDE + SIDE_RIGHT,
        ICON + row * #o.craft.parts + BETWEEN + 2 * (PAD + space))
    local middle = -PAD - space - ICON - MARGIN      -- between the two ways
    block.divider:ClearAllPoints()
    block.divider:SetPoint("TOPLEFT", border, "TOPLEFT", 6, middle)
    block.divider:SetPoint("TOPRIGHT", border, "TOPRIGHT", -6, middle)
    PaintParts(block, slot, o.craft, alpha)
end

function Blocks.HideAll()
    for _, block in pairs(blocks) do
        block.border:Hide()
        block.narrow:Hide()
        for _, part in ipairs(block.parts) do
            for _, piece in pairs(part) do piece:Hide() end
        end
    end
end

-- moves a slot down from where the game put it
local function MoveDown(slot, by)
    local at = placed[slot]
    if not at then
        at = { slot:GetPoint(1) }
        if not at[1] then return end
        placed[slot] = at
    end
    slot:SetPoint(at[1], at[2], at[3], at[4], at[5] - by)
end

-- Makes room for the blocks: `list` has { slot, options? } from top to bottom. What the
-- game shows below the reagents hangs on their frame, so it moves down too.
function Blocks.MakeRoom(list)
    reagentsHeight = reagentsHeight or Page.form.Reagents:GetHeight()
    local count, materials = 0, 0
    for _, entry in ipairs(list) do
        local craft = entry.options and entry.options.craft
        if craft then count, materials = count + 1, materials + #craft.parts end
    end
    -- whether so many lines about disenchanting fit below the reagents
    local top, bottom = Page.form.Reagents:GetTop(), Page.form:GetBottom()
    local function Fits(rowHeight, spacing, lineCount)
        if not (top and bottom) then return true end
        local height = reagentsHeight + materials * rowHeight + count * (BETWEEN + 2 * (PAD + spacing))
        return top - height - GAP - lineCount * LINE >= bottom + BOTTOM
    end
    -- first the blocks get tighter, then the materials' rows lower, to keep the sums
    space = Fits(ROW, SPACE, 5) and SPACE or TIGHT
    row = Fits(ROW, space, 3) and ROW or LOW_ROW
    local down = 0
    for _, entry in ipairs(list) do
        local craft = entry.options and entry.options.craft
        if craft then down = down + PAD + space end
        MoveDown(entry.slot, down)
        if craft then down = down + row * #craft.parts + BETWEEN + PAD + space end
    end
    Page.form.Reagents:SetHeight(reagentsHeight + down)
end

-- the game laid the reagents out anew
function Blocks.LaidOut()
    wipe(placed)
    reagentsHeight = nil
end
