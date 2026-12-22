-- Almogàvers Bingo: settings and tile rules.
-- WARNING: this file describes the tasks. Don't hand out the addon before the event starts.
local _, ns = ...

ns.Config = {
  -- Event start as a timestamp, e.g. time({year=2027, month=1, day=15, hour=19}).
  -- nil = players start tracking by hand with /bingo start.
  eventStart = time({ year = 2026, month = 12, day = 13, hour = 9 }), -- Sunday 13/12/2026 09:00 (your clock)
  eventEnd   = time({ year = 2027, month = 1, day = 3, hour = 9 }),   -- Sunday 03/01/2027 09:00: tracking stops

  screenshot = true,     -- take a screenshot when a proof is shown
  sound = true,          -- Media/tier1-3.ogg (by tier) with each proof panel, Media/step.ogg on each step (/bingo so)
  guildAnnounce = true,  -- each tier reached: "He completat la tasca <name> (<tier>)" in guild chat (/bingo gremi)
  overlaySeconds = 5,    -- how long the proof panel stays on screen

  tiers = { "Bronze", "Plata", "Or" },

  tiles = {
    murlocs   = { id = "murlocs", name = "Caçador de murlocs", tiers = { 400, 1200, 2400 } },
    quests    = { id = "quests", name = "Aventurer", tiers = { 120, 480, 1200 } },
    -- Bosses killed inside dungeons and raids: encounter bosses, bosses, rares and rare elites.
    instance  = { id = "instance", name = "Bosses d'instància", tiers = { 20, 50, 100 } },
    -- Blueprints that drop (looted, not bought), by item ID (Wowhead Forever).
    -- TODO before the start: confirm 273141 ("Plano: expositor de pesca", Fishing Rack) is the fish dryer.
    recipes1  = { id = "recipes1", name = "Caçador de receptes I", tiers = { 1, 3, 6 },
                  itemIDs = { 273085,   -- Plano: fermentador
                              273086,   -- Plano: yunque
                              273097,   -- Plano: jardín de piedra
                              273106,   -- Plano: invernadero
                              273098,   -- Plano: guía de campo
                              273099 } },  -- Plano: rueca
    recipes2  = { id = "recipes2", name = "Caçador de receptes II", tiers = { 1, 3, 5 },
                  itemIDs = { 273103,   -- Plano: recuperador Arcano
                              273092,   -- Plano: robot de reparaciones
                              273105,   -- Plano: estudio sobre toxinas
                              273141,   -- Plano: expositor de pesca (Fishing Rack): to confirm
                              273096 } },  -- Plano: bastidor para pieles
    hug       = { id = "hug", name = "Abraçada fúnebre", tiers = { 1, 10, 20 } },
    gather    = { id = "gather", name = "Recol·lector", tiers = { 120, 480, 1200 } },  -- herbs + ore
    worlddrop = { id = "worlddrop", name = "Drop del món", minQuality = 2 },  -- 2 green, 3 blue, 4 epic
    -- Merchant's Favor (currency 3402, Azeroth Commerce Authority): amount earned during the event.
    favor     = { id = "favor", name = "Favor de mercader", currencyID = 3402, tiers = { 100, 500, 1000 } },
    -- Bronze: entering Lordaeron (zone or subzone name). Silver / gold: enemy flight master kills
    -- (the same one counts again), so killTiers are tiers 2 and 3.
    enemy     = { id = "enemy", name = "Terres enemigues", killTiers = { 1, 20 },
                  lordaeronPatterns = { "Lordaeron", "Entrañas", "Undercity" } },
    rare      = { id = "rare", name = "Caçador de rares", tiers = { 3, 10 } },
    -- Profession tiles: skill levels to reach (counted only when crossed during the event).
    fishing   = { id = "fishing",   name = "Pesca",          milestones = { 100, 200, 300 } },
    cookmed   = { id = "cookmed",   name = "Cuiner i metge", milestones = { 150, 225, 300 } },
    processor = { id = "processor", name = "Mestre artesà",  milestones = { 150, 225, 300 } },
    honor     = { id = "honor", name = "Honor", tiers = { 160, 600, 1600 } },
    wpvp      = { id = "wpvp", name = "PvP al món", tiers = { 40, 120, 320 } },
    -- Blue (or better) items you crafted, usable or equippable, deposited in the guild bank.
    craft     = { id = "craft", name = "Artesà solidari", tiers = { 2, 6, 16 }, minQuality = 3 },
    -- Book donations to Garion Wendell <Librarian>, Stormwind Mage Quarter (Wowhead Classic).
    -- Not counted: Friend / Greater Friend of the Library, A Taste of Knowledge, A Lesson in Literacy.
    library   = { id = "library", name = "Biblioteca de la Torre dels Mags", tiers = { 4, 10, 20 },
                  questIDs = { 78124, 78127, 78142, 78143, 78145, 78146, 78147, 78148, 78149,
                               79091, 79092, 79093, 79095, 79096, 79097, 79535,
                               79947, 79948, 79949, 79950, 79951, 79952, 79953,
                               81947, 81949, 81951, 81952, 81953, 81954, 81955, 81956 },
                  subzonePatterns = {} },
    flyer     = { id = "flyer", name = "Viatger freqüent", minutes = { 50, 240, 720 } },
    levelup   = { id = "levelup", name = "Pujar de nivell", tiers = { 25, 60, 120 } },
    -- Someone outside the guild says something in Catalan (say, yell or whisper) in the open world.
    -- Each different player once; alts of guild members can't be detected (organizers check).
    catala    = { id = "catala", name = "Ambaixador del català", tiers = { 1, 4, 8 } },
    wave      = { id = "diplomacy", name = "Diplomàcia", tiers = { 2, 5, 12 } },
    -- Seats in the Old Town tavern (Casco Antiguo). Sitting has no event: after a right-click or the
    -- interact key, the addon watches where you come to rest for up to attemptSeconds.
    pub       = { id = "pub", name = "Ruta de tavernes", tiers = { 3, 9, 19 },
                  attemptSeconds = 3,        -- how long after the click/key a sit can still be recognised
                  settleSeconds = 0.25,      -- at rest this long = arrived
                  snapYards = 0.15,          -- unknown seats: moved at least this far without walking
                  snapDistance = 0.02,       -- the same in map %, when the client gives no yards
                  sameSeatYards = 0.4,       -- closer spots are the same seat
                  sameSeatDistance = 0.02,   -- the same in map %
                  -- Known seats, { x, y } in world yards: the exact spot sitting puts you on (the same
                  -- for every character). Resting on one after a click/key counts, walked or not.
                  seatTolerance = 0.15,
                  seats = { { 394.3, -8617.6 }, { 391.6, -8618.1 }, { 390.0, -8616.9 }, { 389.7, -8614.0 },
                            { 392.7, -8613.6 }, { 394.2, -8614.8 }, { 392.6, -8604.0 }, { 395.0, -8603.5 },
                            { 392.3, -8601.6 }, { 371.6, -8614.9 }, { 371.3, -8612.4 }, { 373.2, -8608.4 },
                            { 375.8, -8608.2 } } },
    manual    = { name = "Captura manual" },
    start     = { name = "Inici del seguiment" },
    selftest  = { name = "Comprovació de l'addon" },
  },

  -- Which tile each profession counts for: by skill line ID (any language)...
  skillTiles = {
    [356] = "fishing",
    [185] = "cookmed", [129] = "cookmed",
    [171] = "processor", [164] = "processor", [333] = "processor", [202] = "processor",
    [165] = "processor", [197] = "processor", [755] = "processor", [773] = "processor",
  },
  -- ...or by name, when the client doesn't give the ID.
  skillTileNames = {
    fishing   = { "Fishing", "Pesca" },
    cookmed   = { "Cooking", "Cocina", "First Aid", "Primeros auxilios" },
    processor = { "Alchemy", "Alquimia", "Blacksmithing", "Herrería", "Enchanting", "Encantamiento",
                  "Engineering", "Ingeniería", "Leatherworking", "Peletería", "Tailoring", "Sastrería",
                  "Jewelcrafting", "Joyería", "Inscription", "Inscripción" },
  },

  -- Tile IDs as on the website and the bot, for /bingo foto <id> <text>.
  boardIds = { "murlocs", "quests", "instance", "recipes1", "hug", "gather", "worlddrop", "favor",
    "enemy", "rare", "fishing", "pub", "free", "roof", "honor", "craft", "cookmed", "library", "flyer",
    "wpvp", "levelup", "processor", "recipes2", "catala", "diplomacy" },

  -- Rows of the board panel (minimap button), in board order.
  --   key: counter; kind: "proofs" (screenshots taken with that tile ID), "skill", "level".
  --   Names and tiers come from the tile with that id unless given here.
  progress = {
    { id = "murlocs",   key = "murlocs" },
    { id = "quests",    key = "quests" },
    { id = "instance",  key = "bosses" },
    { id = "recipes1",  key = "recipes1" },
    { id = "hug",       key = "hugs" },
    { id = "gather",    key = "nodes" },
    { id = "worlddrop", kind = "proofs", note = "verd, blau o èpic" },
    { id = "favor",     key = "favor" },
    { id = "enemy",     key = "fmkills", name = "Terres enemigues: mestres de vol morts", tiers = { 1, 20 },
      firstTier = 2, firstMark = "enemy:lordaeron", note = "Bronze: entrar a Lordaeron" },
    { id = "rare",      key = "rare" },
    { id = "fishing",   kind = "skill" },
    { id = "pub",       key = "chairs", note = "cadires de la taverna del Casc Antic" },
    { id = "roof",      kind = "proofs", name = "Teulada de Goldshire", note = "/bingo foto roof <text>" },
    { id = "honor",     key = "honor" },
    { id = "craft",     key = "craft" },
    { id = "cookmed",   kind = "skill" },
    { id = "library",   key = "library" },
    { id = "flyer",     key = "fly", unit = "min" },
    { id = "wpvp",      key = "wpvp" },
    { id = "levelup",   key = "levels" },
    { id = "processor", kind = "skill" },
    { id = "recipes2",  key = "recipes2" },
    { id = "catala",    key = "catalans" },
    { id = "diplomacy", key = "waves" },
  },

  -- Counters the team adds up: each member sends a screenshot of the board panel and organizers
  -- sum the numbers. The panel marks these rows "(equip)" and shows the team tiers.
  pooled = { murlocs = true, quests = true, nodes = true, honor = true, wpvp = true,
             craft = true, library = true, fly = true, levels = true,
             -- Different recipes across the team: one that two members have counts once.
             recipes1 = true, recipes2 = true },

  -- Murlocs whose name doesn't say "murloc", by NPC ID (works in any client language).
  -- IDs from Wowhead Classic; names from warcraft.wiki.gg tribe pages.
  murlocNpcIDs = {
    -- Greymist (Darkshore)
    2201, 2202, 2203, 2204, 2205, 2206, 2207, 2208,
    -- Bluegill (Wetlands)
    1024, 1025, 1026, 1027, 1028, 1029, 1418,
    -- Mirefin (Dustwallow Marsh)
    4358, 4359, 4360, 4361, 4362, 4363,
    -- Torn Fin (Hillsbrad Foothills)
    2374, 2375, 2376, 2377,
    -- Marsh (Swamp of Sorrows)
    747, 750, 751, 752,
    -- Saltscale (Stranglethorn)
    871, 873, 875, 877, 879,
    -- Vile Fin (Tirisfal / Silverpine)
    1543, 1544, 1545, 1767, 1768, 1908, 1909, 1957, 1958,
    -- Murkgill (Desolace)
    4457, 4458, 4459, 4460, 4461,
    -- Saltspittle (Ashenvale / Azshara coast)
    3737, 3739, 3740, 3742,
    -- Blindlight (Blackfathom Deeps)
    4818, 4819, 4820,
    -- Named: Old Murk-Eye, Slark, Brack (Westfall), Murkdeep, Flagglemurk the Cruel (Darkshore),
    -- Gobbler (Wetlands), Burgle Eye (Dustwallow), Scargil (Hillsbrad), Swamp Talker (Swamp of Sorrows),
    -- Gelihast (Blackfathom Deeps), Mutanus the Devourer (Wailing Caverns)
    391, 519, 520, 10323, 7015, 1259, 14230, 14276, 950, 6243, 3654,
    -- Forever only: Mudfin (Aletalodo) Oracle and Warrior, Dustwallow Marsh (Wowhead Forever)
    258573, 258574,
    -- Forever only: Vile Fin (Anca Vil) Attacker and Seer, Tirisfal Glades (Forever 1.60.1)
    250283, 250282,
  },

  -- Name patterns (Lua patterns), English and Spanish clients.
  murlocPatterns       = { "[Mm]urloc", "[Mm]úrloc", "MÚRLOC" },
  flightMasterPatterns = { "Flight Master", "Wind Rider Master", "[Mm]aestr[oa] de vuelo", "[Mm]aestr[oa] de jinetes del viento" },
  waveToMePatterns     = { "waves at you", "te saluda" },
  hugPatterns          = { "^You hug ", "^Abrazas a " },  -- your own /hug as a text emote
  -- Seats (object names) and where they count: Stormwind's Old Town subzone, indoors or out.
  seatPatterns         = { "[Ss]illa", "[Ss]ill[óo]n", "[Bb]anco", "[Tt]aburete", "[Bb]anqueta",
                           "[Cc]hair", "[Bb]ench", "[Ss]tool", "[Ss]eat" },
  seatZonePatterns     = { "Casco Antiguo", "Old Town" },
  -- Organizers: the characters whose /bingo set is obeyed (character name, realm left out).
  organizers = { "Xamphur Arceuus", "Urpael Shadowmane" },
  -- People who may not use the addon: hash of a BattleTag ("Name#1234") or character name = the
  -- reason they are shown. Make a line with: node scripts/block-entry.js "Name#1234" "reason"
  blocked = {
    ["f447e491"] = "No pots apuntar-te a \"merda\", potser torna-ho a provar a la pròxima.",
  },
  -- Words only Catalan uses (lowercase); one in a message is enough. Matched as whole words.
  catalanWords = { "gràcies", "gracies", "adéu", "adeu", "bon dia", "bona tarda", "bona nit", "perquè",
                   "això", "aixo", "també", "tambe", "molt", "molts", "moltes", "nosaltres", "vosaltres",
                   "tinc", "vull", "estic", "doncs", "avui", "demà", "dema", "si us plau", "siusplau",
                   "d'acord", "dacord", "català", "catala", "sóc", "però", "amb", "fins aviat",
                   "què tal", "com estàs", "com va", "noi", "noia", "gent", "gairebé", "força" },
}
