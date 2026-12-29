// Builds the generated tables of this addon from the game's own data, as published by
// wago.tools: Craft/Items.lua, Craft/Spells.lua, Craft/Reagents.lua,
// Craft/SkillUps.lua and Disenchant/NoDisenchant.lua.
//
// The game never loads this file. Run it when a new build of WoW Forever is out:
//   node Tools/build_tables.js 1.60.1.71619
//   node Tools/build_tables.js 1.60.1.71619 some/folder    (writes there instead of the addon)
// The tables it reads are kept in Tools/cache (not in git), so a second run downloads nothing.
//
// Checked against the files it replaces: build 1.60.1.71619 gives the same Items.lua and
// Spells.lua, build 1.60.1.71346 the same NoDisenchant.lua, to the byte (0 entries differ).
// To get there, two things differ between Items.lua and Spells.lua, as they always did:
//   - Spells.lua also has bags and quivers, Items.lua only weapons and armor
//   - Items.lua keeps reagents the game lists with a count of 0 ("11082:0", 30 recipes),
//     Spells.lua leaves them out
"use strict";
const fs = require("fs");
const os = require("os");
const path = require("path");

const SITE = "https://wago.tools/db2";
const CACHE = path.join(__dirname, "cache");

const CREATE_ITEM = 24;            // SpellEffect.Effect
const LEARN = 6;                   // ItemEffect.TriggerType: using the item teaches the spell
const WEAPON = 2, ARMOR = 4;       // Item.ClassID
const TABARD = 19, AMMO = 24;      // ItemSparse.InventoryType; 0: can't be equipped
const GREEN = 2, EPIC = 4;         // ItemSparse.OverallQualityID
const NO_DISENCHANT = 0x8000;      // ItemSparse.Flags_0
const OWN_REWARD = 0x40000000;     // ItemSparse.Flags_1
const REAGENTS = 8;                // columns in SpellReagents
const WIDTH = 96;                  // longest line of the runs in NoDisenchant.lua

const [build, out = path.join(__dirname, "..")] = process.argv.slice(2);
if (!/^\d+\.\d+\.\d+\.\d+$/.test(build || "")) {
    console.error("usage: node Tools/build_tables.js <build, like 1.60.1.71619> [output folder]");
    process.exit(1);
}

// ---------------------------------------------------------------------------
// the game's tables

function parseCsv(text) {
    const rows = [];
    let row = [], field = "", quoted = false;
    for (let i = 0; i < text.length; i++) {
        const c = text[i];
        if (quoted) {
            if (c !== '"') field += c;
            else if (text[i + 1] === '"') { field += '"'; i++; }
            else quoted = false;
        } else if (c === '"') quoted = true;
        else if (c === ",") { row.push(field); field = ""; }
        else if (c === "\n") { row.push(field); rows.push(row); row = []; field = ""; }
        else if (c !== "\r") field += c;
    }
    if (field || row.length) { row.push(field); rows.push(row); }
    return rows;
}

// The rows of a table as arrays of numbers, in the order of the columns asked for. A
// column the build doesn't have is an error: a new layout must not give an empty table.
async function load(table, columns) {
    const file = path.join(CACHE, `${table}.${build}.csv`);
    if (!fs.existsSync(file)) {
        const url = `${SITE}/${table}/csv?build=${build}`;
        console.log(`downloading ${url}`);
        const res = await fetch(url, { headers: { "User-Agent": "Mozilla/5.0" } });
        if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
        if (!/text\/csv/.test(res.headers.get("content-type"))) throw new Error(`${url}: not a CSV`);
        const text = await res.text();
        fs.mkdirSync(CACHE, { recursive: true });
        fs.writeFileSync(file, text);
    }
    const [names, ...rows] = parseCsv(fs.readFileSync(file, "utf8"));
    const at = columns.map(name => {
        const i = names.indexOf(name);
        if (i < 0) throw new Error(`${table} of build ${build} has no column ${name}`);
        return i;
    });
    return rows.map(row => at.map(i => Number(row[i])));
}

// ---------------------------------------------------------------------------
// the Lua files

function write(name, lines) {
    const file = path.join(out, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, lines.join(os.EOL) + os.EOL);
    console.log(`wrote ${file}`);
}

// entries: Map of ID -> text
function writeEntries(name, header, variable, entries, what = "recipes") {
    const ids = [...entries.keys()].sort((a, b) => a - b);
    write(name, [...header, "local _, ns = ...", "", `ns.${variable} = {`,
        ...ids.map(id => `    [${id}] = "${entries.get(id)}",`), "}"]);
    console.log(`  ${ids.length} ${what}`);
}

function writeNoDisenchant(ids) {
    const runs = [];
    for (const id of [...ids].sort((a, b) => a - b)) {
        const last = runs[runs.length - 1];
        if (last && id === last[1] + 1) last[1] = id;
        else runs.push([id, id]);
    }
    const lines = [];
    let line = "   ";
    for (const [first, last] of runs) {
        const pair = ` ${first},${last},`;
        if (line.length + pair.length > WIDTH) { lines.push(line); line = "   "; }
        line += pair;
    }
    if (line.trim()) lines.push(line);
    write("Disenchant/NoDisenchant.lua", [
        "-- Green, blue and epic weapons and armor that do not give the usual materials: the game",
        "-- flags them as impossible to disenchant (ItemSparse Flags_0 0x8000: enchanter-made wands,",
        "-- PvP gear, ...) or as giving a reward of their own (Flags_1 0x40000000).",
        `-- Generated from WoW Forever build ${build}, https://wago.tools/db2/ItemSparse`,
        "local _, ns = ...",
        "",
        "-- first and last item id of each run",
        "local RUNS = {",
        ...lines,
        "}",
        "",
        "ns.NoDisenchant = {}",
        "for i = 1, #RUNS, 2 do",
        "    for id = RUNS[i], RUNS[i + 1] do ns.NoDisenchant[id] = true end",
        "end",
    ]);
    console.log(`  ${ids.length} items in ${runs.length} runs`);
}

// ---------------------------------------------------------------------------

(async () => {
    const classes = new Map(await load("Item", ["ID", "ClassID"]));
    const items = new Map();       // green to epic ones only
    for (const [id, quality, slot, flags0, flags1] of await load("ItemSparse",
        ["ID", "OverallQualityID", "InventoryType", "Flags_0", "Flags_1"])) {
        if (quality < GREEN || quality > EPIC) continue;
        const gear = classes.get(id) === WEAPON || classes.get(id) === ARMOR;
        items.set(id, { gear, slot, special: !!(flags0 & NO_DISENCHANT || flags1 & OWN_REWARD) });
    }

    const makes = new Map();       // spell -> the item it makes
    const makesAny = new Map();    // the same for items of any quality: [item, how many]
    for (const [spell, effect, item, count] of await load("SpellEffect",
        ["SpellID", "Effect", "EffectItemType", "EffectBasePointsF"])) {
        if (effect !== CREATE_ITEM) continue;
        if (items.has(item)) makes.set(spell, item);
        if (item > 0) makesAny.set(spell, [item, Math.max(1, count)]);
    }

    const reagents = new Map();    // spell -> [[item, count], ...]
    const columns = ["SpellID"];
    for (let i = 0; i < REAGENTS; i++) columns.push(`Reagent_${i}`, `ReagentCount_${i}`);
    for (const [spell, ...cells] of await load("SpellReagents", columns)) {
        const list = [];
        for (let i = 0; i < cells.length; i += 2) if (cells[i] > 0) list.push([cells[i], cells[i + 1]]);
        reagents.set(spell, list);
    }
    const text = (spell, list) => [makes.get(spell), ...list.map(([item, count]) => `${item}:${count}`)].join(" ");

    const effects = new Map();     // item effect -> the spell it teaches
    for (const [id, trigger, spell] of await load("ItemEffect", ["ID", "TriggerType", "SpellID"])) {
        if (trigger === LEARN) effects.set(id, spell);
    }
    const limits = new Map();      // spell -> the skill where it turns yellow, and gray
    for (const [spell, yellow, gray] of await load("SkillLineAbility",
        ["Spell", "TrivialSkillLineRankLow", "TrivialSkillLineRankHigh"])) {
        if (gray > 0) limits.set(spell, `${yellow} ${gray}`);
    }

    const byItem = new Map(), skillUps = new Map();
    for (const [item, effect] of await load("ItemXItemEffect", ["ItemID", "ItemEffectID"])) {
        const spell = effects.get(effect);
        if (limits.has(spell)) skillUps.set(item, limits.get(spell));
        if (!makes.has(spell) || !reagents.has(spell) || !items.get(makes.get(spell)).gear) continue;
        byItem.set(item, text(spell, reagents.get(spell)));
    }

    const bySpell = new Map();
    const abilities = await load("SkillLineAbility", ["Spell", "SkillLine"]);
    const used = new Set();        // "skill item": the reagents of those recipes
    for (const [spell, skill] of abilities) {
        if (!makes.has(spell) || !reagents.has(spell)) continue;
        const { slot } = items.get(makes.get(spell));
        if (slot === 0 || slot === AMMO) continue;
        const list = reagents.get(spell).filter(([, count]) => count > 0);
        bySpell.set(spell, text(spell, list));
        for (const [item] of list) used.add(`${skill} ${item}`);
    }

    // what is made only once in hours or days is no way to get many of it
    const slow = new Set();
    for (const [spell, category, own] of await load("SpellCooldowns",
        ["SpellID", "CategoryRecoveryTime", "RecoveryTime"])) {
        if (category > 0 || own > 0) slow.add(spell);
    }
    const crafted = new Map();
    for (const [spell, skill] of abilities.sort((a, b) => a[0] - b[0])) {
        const [item, count] = makesAny.get(spell) || [];
        if (!used.has(`${skill} ${item}`) || slow.has(spell) || !reagents.has(spell) || crafted.has(item)) continue;
        const list = reagents.get(spell).filter(([, n]) => n > 0);
        if (list.length) crafted.set(item, [spell, count, ...list.map(([id, n]) => `${id}:${n}`)].join(" "));
    }

    writeEntries("Craft/Items.lua", [
        "-- Recipe items (patterns, plans, ...) that teach to make something that may be",
        "-- disenchanted: green to epic weapons and armor. For each its item ID, then what it",
        "-- makes, then the reagents as item:count.",
        `-- Generated from WoW Forever build ${build}, https://wago.tools/db2: ItemEffect,`,
        "-- SpellEffect, SpellReagents, ItemSparse",
    ], "RecipeItems", byItem);
    writeEntries("Craft/Spells.lua", [
        "-- Spells of the professions that make something that may be disenchanted: green to",
        "-- epic weapons and armor. For each its spell ID, then what it makes, then the",
        "-- reagents as item:count. For the trainers' windows (Trainer.lua).",
        `-- Generated from WoW Forever build ${build}, https://wago.tools/db2: SpellEffect,`,
        "-- SpellReagents, SkillLineAbility, ItemSparse",
    ], "RecipeSpells", bySpell);
    writeEntries("Craft/Reagents.lua", [
        "-- Reagents of the recipes in Spells.lua that the same profession makes itself, such as",
        "-- cured hides. For each its item ID, then the spell that makes it, how many that makes,",
        "-- then what it takes as item:count. Without those that have a cooldown (Mooncloth, ...).",
        `-- Generated from WoW Forever build ${build}, https://wago.tools/db2: SpellEffect,`,
        "-- SpellReagents, SkillLineAbility, SpellCooldowns",
    ], "CraftedReagents", crafted, "reagents");
    writeEntries("Craft/SkillUps.lua", [
        "-- Up to what profession skill crafting still raises it, for every recipe item (patterns,",
        "-- plans, ...). For each its item ID, then the skill where the recipe turns yellow and",
        "-- the one where it turns gray. It turns green halfway between (SkillColumn.lua).",
        `-- Generated from WoW Forever build ${build}, https://wago.tools/db2: ItemEffect,`,
        "-- ItemXItemEffect, SkillLineAbility",
    ], "SkillUps", skillUps);
    // Tabards are never disenchanted anyway (Disenchant.lua).
    writeNoDisenchant([...items.keys()].filter(id => {
        const item = items.get(id);
        return item.gear && item.special && item.slot !== TABARD;
    }));
})().catch(e => { console.error(e.message); process.exitCode = 1; });
