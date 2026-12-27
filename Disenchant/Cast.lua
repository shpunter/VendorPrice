-- The Disenchant spell, and whether it can be cast now. For the Bag and
-- KeyboardNavigator addons, whose buttons and keys cast it.

-- the spell's ID
AuctionMagic_DISENCHANT_SPELL = 13262

-- profession spells are not always in the spellbook's list
local function KnowsDisenchant()
    return (IsPlayerSpell and IsPlayerSpell(AuctionMagic_DISENCHANT_SPELL))
        or C_SpellBook.IsSpellKnown(AuctionMagic_DISENCHANT_SPELL)
end

-- with one of these open, the item would be sold, put up for sale, mailed, banked
-- or traded instead
local TRADING = { "MerchantFrame", "AuctionHouseFrame", "MailFrame", "BankFrame",
                  "TradeFrame", "GuildBankFrame" }
local function TradingOpen()
    for _, name in ipairs(TRADING) do
        local frame = _G[name]
        if frame and frame:IsVisible() then return true end
    end
    return false
end

-- Why Disenchant can't be cast now, as a sentence to show; nil if it can. It doesn't
-- check for combat: there the secure buttons can't be changed anyway.
function AuctionMagic_DisenchantProblem()
    if not KnowsDisenchant() then
        return "You don't know how to disenchant."
    elseif TradingOpen() then
        return "Close the vendor, auction house, mailbox, bank or trade to disenchant."
    elseif CursorHasItem() or SpellIsTargeting() then
        return "Put down what is on your cursor first."
    elseif UnitCastingInfo("player") then
        -- a queued Disenchant would stay on the cursor without its item
        return "Wait until this disenchant is done."
    end
    return nil
end
