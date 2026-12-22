-- Almogàvers Bingo: detects bingo milestones, shows a proof panel and takes a screenshot.
local ADDON, ns = ...
local C = ns.Config
local T = C.tiles

local f = CreateFrame("Frame")
-- Saved data is account-wide (every character of the WoW account adds to the same counts).
-- CH = this character's own part, DB.chars["Name-Realm"]: starting points that only make sense per
-- character (level, professions, lifetime HKs, Favor held, crafted items in its bags).
local DB, CH
-- Defined near the end of the file, but used earlier (slash commands, event table): declared here.
local block, version
local me, myRealm, myFaction, myGUID

-- API differences between client versions
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local GetZonePVPInfo = (C_PvP and C_PvP.GetZonePVPInfo) or GetZonePVPInfo
local GetQuestTitle = (C_QuestLog and C_QuestLog.GetTitleForQuestID) or function() return nil end

local GOLD = "|cffe8c36a"

------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------
local function say(msg) print(GOLD .. "[Bingo]|r " .. msg) end

local function anyMatch(text, patterns)
  if type(text) ~= "string" then return false end
  for _, p in ipairs(patterns or {}) do
    if text:find(p) then return true end
  end
  return false
end

local function contains(list, value)
  for _, v in ipairs(list or {}) do if v == value then return true end end
  return false
end

-- Turns a game format string (e.g. LOOT_ITEM_SELF = "You receive loot: %s.") into a
-- matcher that works in any client language. Handles positional args like %1$s.
local function compile(fmt)
  if type(fmt) ~= "string" then return nil end
  local order, n = {}, 0
  for pos in fmt:gmatch("%%(%d*)%$?[sd]") do
    n = n + 1
    order[n] = tonumber(pos) or n
  end
  local p = fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
  p = p:gsub("%%%%%d%%%$s", "(.+)"):gsub("%%%%%d%%%$d", "(%%d+)")
  p = p:gsub("%%%%s", "(.+)"):gsub("%%%%d", "(%%d+)")
  return { pat = "^" .. p .. "$", order = order }
end

local function match(c, text)
  if not c or type(text) ~= "string" then return nil end
  local caps = { text:match(c.pat) }
  if #caps == 0 then return nil end
  local out = {}
  for k, pos in ipairs(c.order) do out[pos] = caps[k] end
  return out
end

local MSG = {}
local function initMessages()
  MSG.lootSelf      = compile(LOOT_ITEM_SELF)
  MSG.lootSelfMulti = compile(LOOT_ITEM_SELF_MULTIPLE)
  MSG.createSelf      = compile(LOOT_ITEM_CREATED_SELF)
  MSG.createSelfMulti = compile(LOOT_ITEM_CREATED_SELF_MULTIPLE)
  MSG.xpKill      = compile(COMBATLOG_XPGAIN_FIRSTPERSON)
  MSG.xpKillGroup = compile(COMBATLOG_XPGAIN_FIRSTPERSON_GROUP)
end

local function shortName(name)
  if type(name) ~= "string" then return name end
  return (name:gsub("%-.*$", ""))
end

local function where()
  local z = GetRealZoneText() or "?"
  local s = GetSubZoneText()
  if s and s ~= "" and s ~= z then z = z .. " - " .. s end
  return z
end

local function inEnemyTerritory()
  local pvpType = GetZonePVPInfo and GetZonePVPInfo()
  return pvpType == "hostile"
end

-- Creature GUIDs look like "Creature-0-1234-0-56-391-0000ABCDEF": the 6th part is the NPC ID.
local function npcIDFromGUID(guid)
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

local murlocIDs = {}
for _, id in ipairs(C.murlocNpcIDs or {}) do murlocIDs[id] = true end

local function itemIDFromLink(link)
  return link and tonumber(link:match("item:(%d+)"))
end

------------------------------------------------------------------------
-- Proof panel + screenshot
------------------------------------------------------------------------
local BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 },
}
local PROOF_WIDTH = 420
local SHIELD = "Interface\\AddOns\\" .. ADDON .. "\\Media\\shield"

local ov = CreateFrame("Frame", "AlmogaversBingoProof", UIParent, "BackdropTemplate")
ov:SetSize(PROOF_WIDTH, 60)
ov:SetPoint("TOP", 0, -40)  -- above the game's discovery and error text
ov:SetFrameStrata("FULLSCREEN_DIALOG")
ov:SetClampedToScreen(true)
ov:SetBackdrop(BACKDROP)
ov:SetBackdropColor(0.08, 0.06, 0.04, 0.92)
ov:SetBackdropBorderColor(0.91, 0.76, 0.42)
local TEXT_LEFT, TEXT_WIDTH = 58, PROOF_WIDTH - 70
ov.shield = ov:CreateTexture(nil, "ARTWORK")
ov.shield:SetTexture(SHIELD)
ov.shield:SetSize(40, 40)
ov.shield:SetPoint("LEFT", 10, 0)
ov.motto = ov:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
ov.motto:SetPoint("TOPRIGHT", -10, -9)
ov.motto:SetText("|cffb08d4aAlmogàvers · Desperta ferro!|r")
ov.title = ov:CreateFontString(nil, "OVERLAY", "GameFontNormal")
ov.title:SetPoint("TOPLEFT", TEXT_LEFT, -8)
ov.title:SetPoint("RIGHT", ov.motto, "LEFT", -8, 0)
ov.title:SetJustifyH("LEFT")
ov.title:SetWordWrap(false)
ov.rule = ov:CreateTexture(nil, "ARTWORK")
ov.rule:SetColorTexture(0.91, 0.76, 0.42, 0.35)
ov.rule:SetHeight(1)
ov.rule:SetPoint("TOPLEFT", ov.title, "BOTTOMLEFT", 0, -3)
ov.rule:SetPoint("RIGHT", -10, 0)
ov.body = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
ov.body:SetPoint("TOPLEFT", ov.title, "BOTTOMLEFT", 0, -7)
ov.body:SetWidth(TEXT_WIDTH)
ov.body:SetJustifyH("LEFT")
ov.foot = ov:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
ov.foot:SetPoint("TOPLEFT", ov.body, "BOTTOMLEFT", 0, -4)
ov.foot:SetWidth(TEXT_WIDTH)
ov.foot:SetJustifyH("LEFT")
ov.fade = ov:CreateAnimationGroup()
local fadeIn = ov.fade:CreateAnimation("Alpha")
fadeIn:SetFromAlpha(0)
fadeIn:SetToAlpha(1)
fadeIn:SetDuration(0.2)
ov:Hide()

-- Shift+drag moves it; the place is saved per character.
local function savePos(frame, key)
  local p, _, rp, x, y = frame:GetPoint()
  if DB then DB[key] = { p, rp, x, y } end
end
local function restorePos(frame, key)
  local pos = DB and DB[key]
  if pos then frame:ClearAllPoints(); frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) end
end

local queue, busy = {}, false
local hideTimer
local shotPending = false

-- Whichever screenshot function this client has (none = player presses Print Screen).
local function findScreenshotFn()
  if type(Screenshot) == "function" then return Screenshot, "Screenshot" end
  if type(TakeScreenshot) == "function" then return TakeScreenshot, "TakeScreenshot" end
  if C_Screenshot then
    for _, k in ipairs({ "TakeScreenshot", "Take", "Screenshot" }) do
      if type(C_Screenshot[k]) == "function" then return C_Screenshot[k], "C_Screenshot." .. k end
    end
  end
end

local function takeShot()
  local fn, fnName = findScreenshotFn()
  if not fn then
    say("Aquest client no deixa fer captures als addons: prem |cffffffffImpr Pant|r ara.")
    return
  end
  shotPending = true
  local ok, err = pcall(fn)
  if not ok then
    shotPending = false
    say("No s'ha pogut fer la captura (" .. fnName .. ": " .. tostring(err) .. "). Prem |cffffffffImpr Pant|r ara.")
  end
end

-- Sounds: the full one with each proof panel, the short one on a step of progress.
-- A step right as a panel shows stays quiet, so a tier reached plays only the full sound.
local SOUND_DIR = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"
local lastTierSound = 0
local function soundOn() return C.sound and not (DB and DB.mute) end
-- tier: 1 bronze, 2 silver, 3 gold; panels that aren't a tier (a recipe, a boss...) play bronze.
local function playTierSound(tier)
  if not soundOn() then return end
  lastTierSound = GetTime()
  tier = math.min(math.max(tier or 1, 1), 3)
  pcall(PlaySoundFile, SOUND_DIR .. "tier" .. tier .. ".ogg", "Master")
end

-- The tile tier the next proof panel is for: set by whoever detects the tier, read by proof().
local pendingTier
local function playStepSound()
  if not soundOn() then return end
  C_Timer.After(0.05, function()
    if GetTime() - lastTierSound < 0.5 then return end
    pcall(PlaySoundFile, SOUND_DIR .. "step.ogg", "Master")
  end)
end

local function showNext()
  local e = table.remove(queue, 1)
  if not e then busy = false; return end
  busy = true
  playTierSound(e.tier)
  ov.title:SetText(e.tile)
  ov.body:SetText(e.text)
  ov.foot:SetText(e.who .. "  ·  " .. e.when .. "  ·  " .. e.where)
  ov:SetHeight(math.max(56, ov.title:GetStringHeight() + ov.body:GetStringHeight() + ov.foot:GetStringHeight() + 28))
  ov:Show()
  ov.fade:Play()
  -- Schedule the hide first, so the panel always goes away whatever happens next.
  hideTimer = C_Timer.NewTimer(C.overlaySeconds, function()
    hideTimer = nil
    ov:Hide()
    C_Timer.After(0.3, showNext)
  end)
  if C.screenshot then C_Timer.After(0.3, takeShot) end
end

-- Click the panel to close it early; Shift+drag to move it.
ov:EnableMouse(true)
ov:SetMovable(true)
ov:RegisterForDrag("LeftButton")
ov:SetScript("OnDragStart", function(self)
  if IsShiftKeyDown() then self.dragging = true; self:StartMoving() end
end)
ov:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  savePos(self, "proofPos")
end)
ov:SetScript("OnMouseUp", function(self)
  if self.dragging then self.dragging = false; return end
  if hideTimer then hideTimer:Cancel(); hideTimer = nil end
  ov:Hide()
  C_Timer.After(0.3, showNext)
end)

------------------------------------------------------------------------
-- Progress tracker: small movable panel with the last tile that moved
------------------------------------------------------------------------
-- Tier colours: bronze, silver, gold (tracker bar, board panel fills).
local TIER_RGB = { { 0.80, 0.50, 0.20 }, { 0.78, 0.80, 0.84 }, { 1.00, 0.82, 0.20 } }

local tr = CreateFrame("Frame", "AlmogaversBingoTracker", UIParent, "BackdropTemplate")
tr:SetSize(250, 46)
tr:SetPoint("TOPRIGHT", -240, -200)
tr:SetFrameStrata("MEDIUM")
tr:SetClampedToScreen(true)
tr:SetBackdrop(BACKDROP)
tr:SetBackdropColor(0.08, 0.06, 0.04, 0.85)
tr:SetBackdropBorderColor(0.91, 0.76, 0.42)
tr.icon = tr:CreateTexture(nil, "ARTWORK")
tr.icon:SetTexture(SHIELD)
tr.icon:SetSize(14, 14)
tr.icon:SetPoint("TOPLEFT", 7, -5)
tr.title = tr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
tr.title:SetPoint("TOPLEFT", tr.icon, "TOPRIGHT", 4, -2)
tr.title:SetPoint("TOPRIGHT", -9, -7)
tr.title:SetJustifyH("LEFT")
tr.title:SetWordWrap(false)
tr.bar = CreateFrame("StatusBar", nil, tr)
tr.bar:SetPoint("BOTTOMLEFT", 8, 8)
tr.bar:SetPoint("BOTTOMRIGHT", -8, 8)
tr.bar:SetHeight(15)
tr.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
tr.bar:SetStatusBarColor(0.72, 0.55, 0.22)
tr.bar.bg = tr.bar:CreateTexture(nil, "BACKGROUND")
tr.bar.bg:SetAllPoints()
tr.bar.bg:SetColorTexture(0, 0, 0, 0.55)
tr.text = tr.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
tr.text:SetPoint("LEFT", 4, 0)
tr.text:SetPoint("RIGHT", -4, 0)
tr.text:SetWordWrap(false)
tr:EnableMouse(true)
tr:SetMovable(true)
tr:RegisterForDrag("LeftButton")
tr:SetScript("OnDragStart", tr.StartMoving)
tr:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  savePos(self, "trackPos")
end)
tr:Hide()

local demoTrack  -- /bingo demo: a made-up tile on the progress panel (title, label, value, tiers)
local function renderTracker()
  local t = demoTrack or (DB and DB.lastTrack)
  if not (DB and (DB.active or demoTrack) and not DB.hideTracker) then tr:Hide(); return end
  if not t then
    tr.title:SetText("Almogàvers Bingo")
    tr.bar:SetMinMaxValues(0, 1)
    tr.bar:SetValue(0)
    tr.text:SetText("Aquí sortirà la teva última fita")
    tr:Show()
    return
  end
  local tile = T[t.tile]
  if t.title then
    tr.title:SetText(t.title)
  else
    tr.title:SetText((tile and tile.name or t.tile) .. ((tile and tile.id) and ("  |cffffffff[" .. tile.id .. "]|r") or ""))
  end
  local tiers, v = t.tiers or {}, t.value
  local reached, goal = 0, nil
  for i, th in ipairs(tiers) do
    if v >= th then reached = i else goal = th; break end
  end
  local text = t.label .. ": " .. v
  local off = t.offset or 0  -- tiers before these that aren't numbers
  -- Bar colour = the tier being worked towards (bronze 0→1, silver 1→2, gold 2→3);
  -- once the last numeric tier is reached, the colour of that tier.
  local rgb = TIER_RGB[(goal and (reached + 1) or math.max(reached, 1)) + off] or TIER_RGB[3]
  tr.bar:SetStatusBarColor(rgb[1], rgb[2], rgb[3])
  if goal then
    tr.bar:SetMinMaxValues(0, goal)
    tr.bar:SetValue(v)
    text = text .. " / " .. goal .. "  ·  cap a " .. (C.tiers[reached + 1 + off] or ("nivell " .. (reached + 1 + off)))
  else
    tr.bar:SetMinMaxValues(0, 1)
    tr.bar:SetValue(1)
    if reached > 0 then text = text .. "  ·  " .. (C.tiers[reached + off] or "") .. " fet" end
  end
  tr.text:SetText(text)
  tr:Show()
end

-- Remembers the last tile that made progress and shows it on the tracker.
-- offset: tiers before these that aren't numbers (names and colours shift by it).
local function track(tileKey, label, value, tiers, offset)
  if not DB then return end
  local prev = DB.lastTrack
  local moved = not (prev and prev.tile == tileKey and prev.label == label and prev.value == value)
  DB.lastTrack = { tile = tileKey, label = label, value = value, tiers = tiers, offset = offset }
  renderTracker()
  if moved then playStepSound() end  -- only when the number went up, not a mere refresh
end

-- The player's BattleTag (nil until Battle.net is connected, or if the client hides it): tells
-- organizers which characters belong to the same person.
local function battleTag()
  if not BNGetInfo then return nil end
  local ok, _, tag = pcall(BNGetInfo)
  if not ok or (issecretvalue and issecretvalue(tag)) or type(tag) ~= "string" or tag == "" then return nil end
  return tag
end

-- Hash of a BattleTag or character name (case ignored). The block list and the team lists store
-- only these, so players can't read who is on them. Same hash as the scripts in scripts/.
local function tagHash(text)
  local h = 5381
  text = text:lower()
  for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
  return ("%08x"):format(h)
end

-- This player's team from ns.Teams (generated from data/board.json): coloured name, or nil.
local function myTeam()
  local teams, tag = ns.Teams, battleTag()
  local i = teams and tag and teams.byTag[tagHash(tag)]
  if not i then return nil end
  return "|cff" .. teams.colors[i] .. teams.names[i] .. "|r"
end

-- proof()'s `shot` argument for "screenshot only if cond": nil (panel + screenshot) or false.
-- (Not `cond and nil or false`: in Lua that is always false.)
local function shotIf(cond)
  if cond then return nil end
  return false
end

-- Records a proof, prints it, and (unless shot == false) shows the panel and takes a screenshot.
-- idOverride: board tile ID for manual captures (/bingo foto <id> <text>).
local function proof(tileKey, text, shot, idOverride)
  local tile = (T[tileKey] and T[tileKey].name) or tileKey
  local id = idOverride or (T[tileKey] and T[tileKey].id)
  if id then
    tile = tile .. "  ·  |cffffffff[" .. id .. "]|r"
    DB.counts["proof:" .. id] = (DB.counts["proof:" .. id] or 0) + 1  -- for the board panel
  end
  local tier = pendingTier
  pendingTier = nil
  local tag = battleTag()
  local e = {
    tile = tile, text = text, tier = tier,
    who = me .. myRealm .. " (nv " .. UnitLevel("player") .. ")" .. (tag and ("  ·  " .. tag) or "")
      .. (myTeam() and ("  ·  " .. myTeam()) or ""),
    when = date("%d/%m/%Y %H:%M:%S"),
    where = where(),
  }
  table.insert(DB.log, { t = time(), tile = tile, text = text, where = e.where, shot = shot ~= false })
  say(tile .. ": " .. text)
  -- A tier reached: tell the guild. A mystery tile not yet revealed keeps its name hidden.
  if tier and C.guildAnnounce and not DB.noGuildAnnounce and IsInGuild and IsInGuild() and T[tileKey] then
    local bt = ns.BoardText and ns.BoardText[T[tileKey].id]
    local hidden = bt and bt.revealAt and time() < bt.revealAt
    local name = hidden and "misteriosa" or T[tileKey].name
    local msg = "He completat la tasca " .. name .. " (" .. (C.tiers[tier] or "") .. ")"
    -- Before the official start (tests): only show what would have been sent.
    if C.eventStart and time() < C.eventStart then
      say("|cff999999(Encara no ha començat l'esdeveniment. S'hauria enviat al gremi:)|r " .. msg)
    else
      pcall(SendChatMessage, msg, "GUILD")
    end
  end
  if shot == false then return end
  table.insert(queue, e)
  if not busy then showNext() end
end

-- Adds to a counter; shows a proof when a tier threshold is crossed
-- (or on every step when `every` is set).
local function bump(key, tileKey, amount, tiers, label, detail, every)
  DB.counts[key] = (DB.counts[key] or 0) + (amount or 1)
  local v = DB.counts[key]
  local hit
  for i, th in ipairs(tiers or {}) do
    local mark = key .. ":" .. i
    -- Stores the threshold reached, so a tier raised later (new addon version) counts again.
    if v >= th and not (tonumber(DB.done[mark]) and DB.done[mark] >= th) then DB.done[mark] = th; hit = i end
  end
  track(tileKey, label, v, tiers or (T[tileKey] and T[tileKey].tiers))
  local text = label .. ": " .. v
  if hit then text = text .. "  (" .. (C.tiers[hit] or ("nivell " .. hit)) .. ")" end
  if detail then text = text .. "  ·  " .. detail end
  -- Screenshot only when a tier is reached; `every` steps go to chat and the log only.
  if hit then pendingTier = hit; proof(tileKey, text) elseif every then proof(tileKey, text, false) end
  return v
end

-- Marks the tiers `value` has reached for `key`; returns the newest one reached now (nil = none),
-- and its name for the proof text.
-- offset: tiers before these ones that aren't numbers (e.g. 1 when `tiers` are the tile's 2nd and 3rd).
local function tierHit(key, value, tiers, offset)
  local hit
  for i, th in ipairs(tiers or {}) do
    local mark = key .. ":" .. i
    if value >= th and not (tonumber(DB.done[mark]) and DB.done[mark] >= th) then DB.done[mark] = th; hit = i end
  end
  local n = hit and (hit + (offset or 0))
  if n then pendingTier = n end
  return hit, n and ("  (" .. (C.tiers[n] or ("nivell " .. n)) .. ")") or ""
end

-- Counts distinct things (names, zones, items) once each.
local function addDistinct(set, value)
  DB.seen[set] = DB.seen[set] or {}
  if DB.seen[set][value] then return nil end
  DB.seen[set][value] = true
  local n = 0
  for _ in pairs(DB.seen[set]) do n = n + 1 end
  DB.counts[set] = n + (DB.adjust[set] or 0)  -- adjust: /bingo set by an organizer
  return DB.counts[set]
end

------------------------------------------------------------------------
-- Event window
------------------------------------------------------------------------
-- Tracking is on for the account and this character has its starting points.
local function on() return DB and DB.active and CH and CH.base end

local function scanSkills()
  local out = {}
  if GetProfessions and GetProfessionInfo then
    for _, idx in pairs({ GetProfessions() }) do
      if idx then
        local name, _, level, maxLevel, _, _, skillLine = GetProfessionInfo(idx)
        if name then out[name] = { level = level or 0, max = maxLevel or 0, line = skillLine } end
      end
    end
  elseif GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() do
      local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
      if name and not isHeader then out[name] = { level = rank or 0, max = maxRank or 0 } end
    end
  end
  return out
end

-- Lifetime honorable kills; nil when the client won't say (a secret value, as in PvP instances).
local function hkCount()
  local hk = GetPVPLifetimeStats and GetPVPLifetimeStats()
  if issecretvalue and issecretvalue(hk) then return nil end
  return hk or 0
end

-- This character's starting points, the first time it plays while tracking is on.
local function initChar(silent)
  local hk = hkCount()
  CH.base = { level = UnitLevel("player"), hk = hk or 0, skills = {} }
  -- No total yet (just logged in, or in a battleground): the first real one is the starting point.
  CH.hkUnsure = (not hk or (hk == 0 and ns.hk.settling)) or nil
  for name, s in pairs(scanSkills()) do CH.base.skills[name] = s.level end
  CH.lastHK = CH.base.hk
  -- Merchant's Favor held at the start: only what's earned from here counts.
  local favor = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(T.favor.currencyID)
  CH.lastFavor = favor and favor.quantity
  CH.levels = 0
  if not silent then
    proof("start", "Seguiment iniciat per a aquest personatge · nivell " .. CH.base.level .. " · "
      .. CH.base.hk .. " HK abans de començar")
  end
end

-- Levels gained by all characters of the account.
local function totalLevels()
  local n = 0
  for _, ch in pairs(DB.chars) do n = n + (ch.levels or 0) end
  n = n + (DB.adjust.levels or 0)  -- /bingo set by an organizer
  DB.counts.levels = n
  return n
end

local function startEvent(silent)
  if not DB.active then
    DB.active, DB.startAt = true, time()
    DB.counts.favor = DB.counts.favor or 0
  end
  initChar(silent)
  renderTracker()
end

------------------------------------------------------------------------
-- Unit cache (classification, faction, flight masters, players)
------------------------------------------------------------------------
local npcs, npcsByName, players = {}, {}, {}

local function isFlightMaster(unit)
  if not (C_TooltipInfo and C_TooltipInfo.GetUnit) then return false end
  local ok, data = pcall(C_TooltipInfo.GetUnit, unit)
  if not ok or not data or not data.lines then return false end
  for _, line in ipairs(data.lines) do
    if anyMatch(line.leftText, C.flightMasterPatterns) then return true end
  end
  return false
end

-- A boss: the game says so, or its level shows as a skull (??). Everything inside pcall: in combat
-- these can be secret values, and comparing one outside would raise an error.
local function isBossUnit(unit)
  local ok, isBoss = pcall(function()
    return (UnitIsBossMob ~= nil and UnitIsBossMob(unit) == true) or UnitLevel(unit) == -1
  end)
  return ok and isBoss == true
end

-- In combat and some instances the game hands addons "secret" values (GUIDs, names...): they can't
-- be table keys or compared. plain() turns them into nil, so the unit is just skipped.
local function plain(v)
  if v ~= nil and issecretvalue and issecretvalue(v) then return nil end
  return v
end

local function cacheUnit(unit)
  if not UnitExists(unit) then return end
  local guid = plain(UnitGUID(unit))
  if not guid then return end
  -- The rest can be secret too; a failure only means this unit isn't remembered.
  pcall(function()
  local faction = UnitFactionGroup(unit)
  local hostileFaction = faction ~= nil and faction ~= "Neutral" and faction ~= myFaction
  if UnitIsPlayer(unit) then
    local name = shortName(UnitName(unit))
    if name then
      players[name] = {
        faction = faction, enemy = hostileFaction, level = UnitLevel(unit),
        guild = GetGuildInfo(unit), myGuild = UnitIsInMyGuild and UnitIsInMyGuild(unit),
      }
    end
  elseif not npcs[guid] then
    local info = {
      npcID = npcIDFromGUID(guid),
      name = UnitName(unit),
      class = UnitClassification(unit),
      boss = isBossUnit(unit),
      enemy = hostileFaction,
      flight = hostileFaction and isFlightMaster(unit),
    }
    npcs[guid] = info
    if info.name then npcsByName[info.name] = info end
  end
  end)
end

------------------------------------------------------------------------
-- Detectors
------------------------------------------------------------------------
-- Forever (like recent retail) blocks the combat log for addons, so kills are detected two ways:
--  1. an enemy you or your group tagged dies while it's your target or has a nameplate (knows the GUID);
--  2. "X dies, you gain N experience" messages, for kills the first way didn't see.
local recentKills, lastKillByName = {}, {}

-- Instance bosses (dungeons and raids), counted once each: the game's encounter end, or the kill of
-- an enemy marked as a boss, rare or rare elite inside the instance, whichever comes first.
local recentBoss = {}  -- boss name -> GetTime() it was counted
local function inInstanceGroupContent()
  local _, instType = IsInInstance()
  return instType == "party" or instType == "raid"
end
local function countBoss(name)
  if not name then return end
  if recentBoss[name] and GetTime() - recentBoss[name] < 60 then return end
  recentBoss[name] = GetTime()
  DB.counts.bosses = (DB.counts.bosses or 0) + 1
  local n = DB.counts.bosses
  track("instance", "Bosses d'instància morts", n, T.instance.tiers)
  local hit, tierText = tierHit("bosses", n, T.instance.tiers)
  local instName = GetInstanceInfo()
  proof("instance", "Boss: " .. name .. "  ·  " .. (instName or "?") .. "  ·  " .. n .. " en total" .. tierText,
    shotIf(hit))
end

local function onKill(guid, name)
  if not on() or not name then return end
  if guid then
    if recentKills[guid] then return end
    recentKills[guid] = true
  elseif lastKillByName[name] and GetTime() - lastKillByName[name] < 3 then
    return  -- already counted from the unit itself
  end
  lastKillByName[name] = GetTime()

  local n = (guid and npcs[guid]) or (not guid and npcsByName[name])
  local npcID = (guid and npcIDFromGUID(guid)) or (n and n.npcID)
  if anyMatch(name, C.murlocPatterns) or (npcID and murlocIDs[npcID]) then
    bump("murlocs", "murlocs", 1, T.murlocs.tiers, "Murlocs morts", name)
  end

  if n and inInstanceGroupContent()
      and (n.boss or n.class == "worldboss" or n.class == "rare" or n.class == "rareelite") then
    countBoss(name)
  end

  if n then
    if n.class == "rare" or n.class == "rareelite" then
      DB.counts.rare = (DB.counts.rare or 0) + 1
      local total = DB.counts.rare
      local elite = n.class == "rareelite"
      if elite then DB.done["rare:elite"] = true end
      local hit, tierText = tierHit("rare", total, T.rare.tiers)
      track("rare", "Rares morts", total, T.rare.tiers)
      -- Screenshot at a tier, or for an elite (the last tier is "a rare elite").
      if elite then pendingTier = 3 end
      proof("rare", "Rare" .. (elite and " ELIT" or "") .. " mort: " .. name .. "  ·  " .. total .. " en total"
        .. tierText, shotIf(hit or elite))
    end
    if n.flight and n.enemy then
      -- Every kill counts, the same flight master too. These are the tile's tiers 2 and 3.
      DB.counts.fmkills = (DB.counts.fmkills or 0) + 1
      local kills = DB.counts.fmkills
      track("enemy", "Mestres de vol morts", kills, T.enemy.killTiers, 1)
      local hit, tierText = tierHit("fmkills", kills, T.enemy.killTiers, 1)
      proof("enemy", "Mestre de vol enemic mort: " .. name .. "  ·  " .. kills .. " en total" .. tierText,
        shotIf(hit))
    end
  end
end

-- 1. A watched unit (target or nameplate) is now a corpse we or our group tagged.
local function checkDeath(unit)
  if not on() or not unit or not UnitExists(unit) or UnitIsPlayer(unit) then return end
  if not UnitIsDead(unit) or UnitIsTapDenied(unit) or not UnitCanAttack("player", unit) then return end
  cacheUnit(unit)
  local name = plain(UnitName(unit))
  if name then onKill(plain(UnitGUID(unit)), name) end
end

local function onUnitHealth(unit)
  if unit == "target" or (type(unit) == "string" and (unit:find("^nameplate") or unit:find("^boss"))) then
    checkDeath(unit)
  end
end

-- 2. Experience messages; waits a moment so the unit check above goes first.
local function onXPMessage(msg)
  local m = match(MSG.xpKill, msg) or match(MSG.xpKillGroup, msg)
  if m and m[1] then
    local name = m[1]
    C_Timer.After(0.5, function() onKill(nil, name) end)
  end
end

local function onLootMessage(msg)
  if not on() then return end
  local m = match(MSG.lootSelfMulti, msg) or match(MSG.lootSelf, msg)
  if m and m[1] then
    -- Blueprints on the two recipe lists, by item ID; each one once, with a screenshot.
    local link = m[1]
    local id = itemIDFromLink(link)
    for _, list in ipairs({ "recipes1", "recipes2" }) do
      local tile = T[list]
      if id and contains(tile.itemIDs, id) then
        local n = addDistinct(list, id)
        if n then
          track(list, "Receptes de la llista", n, tile.tiers)
          local _, tierText = tierHit(list, n, tile.tiers)
          proof(list, "Recepta saquejada: " .. link .. "  ·  " .. n .. " de " .. #tile.itemIDs .. tierText)
        end
      end
    end
    return
  end
  -- Only items made with a profession window open: conjured items (Healthstones, mage food)
  -- give the same "You create" message.
  m = match(MSG.createSelfMulti, msg) or match(MSG.createSelf, msg)
  if m and m[1] and ns.tradeSkillOpen then
    local id = itemIDFromLink(m[1])
    if id then CH.crafted[id] = (CH.crafted[id] or 0) + (tonumber(m[2]) or 1) end
  end
end

-- One proof per quality: green, blue and epic are the tile's three tiers. A drop no better than
-- one already shown stays quiet, so a blue before a green is fine (blue covers green).
-- One table, not three locals: the main chunk is near Lua's 200-local limit.
local boe = { unknown = {} }  -- unknown: itemID -> { link, quality }
function boe.proof(drops, best)
  local rank = math.min(best - 1, 3)
  if #drops > 0 and rank > (DB.counts.dropRank or 0) then
    DB.counts.dropRank = rank
    pendingTier = rank
    proof("worlddrop", "BoE d'enemic: " .. table.concat(drops, ", ") .. "  (" .. C.tiers[rank] .. ")")
  end
end

-- Items the client hadn't cached when the loot window opened: GetItemInfo returns nil for them
-- (common for a BoE you've never seen), so the bind type is unknown. Ask for it and look again.
function boe.check()
  local drops, best = {}, 0
  for id, d in pairs(boe.unknown) do
    local bindType = select(14, GetItemInfo(d.link))
    if bindType ~= nil then
      boe.unknown[id] = nil
      if bindType == 2 then drops[#drops + 1] = d.link; best = math.max(best, d.quality) end
    end
  end
  boe.proof(drops, best)
end

-- Loot window: gathering nodes and BoE world drops.
local lootedSources = {}
local function onLootReady()
  if not on() then return end
  local node, drops, best, sourceType, sourceGUID = false, {}, 0, nil, nil
  local tradeClass = (Enum and Enum.ItemClass and Enum.ItemClass.Tradegoods) or 7
  for slot = 1, GetNumLootItems() do
    local guid = GetLootSourceInfo and GetLootSourceInfo(slot)
    if guid then sourceGUID = guid; sourceType = strsplit("-", guid) end
    local link = GetLootSlotLink(slot)
    if link then
      local itemID, _, _, _, _, classID, subclassID = GetItemInfoInstant(link)
      if classID == tradeClass and (subclassID == 9 or subclassID == 7) then node = true end  -- herb or ore
      local quality = select(5, GetLootSlotInfo(slot))
      if sourceType ~= "GameObject" and quality and quality >= T.worlddrop.minQuality then
        local bindType = select(14, GetItemInfo(link))
        if bindType == 2 then
          drops[#drops + 1] = link
          best = math.max(best, quality)
        elseif bindType == nil and itemID then
          boe.unknown[itemID] = { link = link, quality = quality }
          if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
        end
      end
    end
  end
  if sourceGUID then boe.proof(drops, best) end
  if next(boe.unknown) then C_Timer.After(2, boe.check) end

  if not sourceGUID or lootedSources[sourceGUID] then return end
  lootedSources[sourceGUID] = true

  -- Once per node: a vein that takes several hits counts on the first (lootedSources).
  if sourceType == "GameObject" and node then
    bump("nodes", "gather", 1, T.gather.tiers, "Nodes recollits")
  end
end

local function onEncounterEnd(_, encounterName, _, _, success)
  if not on() or success ~= 1 or not inInstanceGroupContent() then return end
  countBoss(encounterName)
end

-- Boss frames (boss1..boss5) during an encounter: remember those units as bosses.
local function onBossFrames()
  for i = 1, 5 do
    local unit = "boss" .. i
    cacheUnit(unit)
    local guid = UnitExists(unit) and plain(UnitGUID(unit))
    if guid and npcs[guid] then npcs[guid].boss = true end
  end
end

local function onQuestTurnedIn(questID)
  if not on() then return end
  local title = GetQuestTitle(questID) or ("missió " .. questID)
  bump("quests", "quests", 1, T.quests.tiers, "Missions entregades", title)
  local l = T.library
  if contains(l.questIDs, questID) or anyMatch(GetSubZoneText(), l.subzonePatterns) then
    bump("library", "library", 1, l.tiers, "Llibres lliurats", title, true)
  end
end

-- Merchant's Favor (a currency): what you've earned since the event started.
local function currencyAmount(id)
  if C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo then
    local info = C_CurrencyInfo.GetCurrencyInfo(id)
    return info and info.quantity
  end
  if GetCurrencyInfo then return select(2, GetCurrencyInfo(id)) end
end

local function onCurrencyChanged()
  if not on() then return end
  local have = currencyAmount(T.favor.currencyID)
  if not have then return end
  -- Each increase is added up, so spending some doesn't hide what you earn afterwards.
  -- No last amount yet (tracking began before this version): start counting from now.
  local last = CH.lastFavor
  CH.lastFavor = have
  if last == nil or have <= last then return end
  local gained = (DB.counts.favor or 0) + (have - last)
  DB.counts.favor = gained
  track("favor", "Favor guanyat", gained, T.favor.tiers)
  local hit, tierText = tierHit("favor", gained, T.favor.tiers)
  if hit then proof("favor", "Favor de mercader guanyat: " .. gained .. " (en tens " .. have .. ")" .. tierText) end
end

-- Honorable kills. The game only gives a lifetime total, so a kill's place is where you are when the
-- total goes up. After a battleground (or a login) the total can catch up late with kills made there:
-- while `settling`, new kills count for Honor but never for world PvP. In ns, not locals: the main
-- chunk is near Lua's 200-local limit.
ns.hk = { settling = true, wait = 10, token = 0 }
function ns.hk.inBattleground()
  local _, instType = IsInInstance()
  if instType == "pvp" or instType == "arena" then return true end
  if C_PvP and C_PvP.IsBattleground and C_PvP.IsBattleground() then return true end
  for i = 1, (GetMaxBattlefieldID and GetMaxBattlefieldID() or 0) do
    if GetBattlefieldStatus(i) == "active" then return true end
  end
  return false
end
-- Counts the kills since the last reading. False when there's no usable total yet: the last one
-- stays, since a lifetime total never goes down (0 = not loaded).
function ns.hk.read()
  local hk = hkCount()
  if not hk or hk < (CH.lastHK or 0) then return false end
  local delta = hk - (CH.lastHK or hk)
  CH.lastHK = hk
  if CH.hkUnsure then
    if hk > 0 then CH.base.hk, CH.hkUnsure = hk, nil end
    return true
  end
  if delta <= 0 then return true end
  bump("honor", "honor", delta, T.honor.tiers, "HK durant l'esdeveniment")
  if not ns.hk.settling then
    bump("wpvp", "wpvp", delta, T.wpvp.tiers, "HK fora de battlegrounds", where())
  end
  return true
end
-- Every loading screen, login included.
function ns.hk.onEnterWorld()
  ns.hk.token = ns.hk.token + 1
  if ns.hk.inBattleground() then ns.hk.settling = true; return end
  if ns.hk.settling then ns.hk.settleLater() end
end
-- Once out in the world for a while: takes in whatever was pending, then world PvP counts again.
function ns.hk.settleLater()
  local token = ns.hk.token
  C_Timer.After(ns.hk.wait, function()
    if token ~= ns.hk.token then return end  -- another loading screen since
    if ns.hk.inBattleground() or (on() and not ns.hk.read()) then ns.hk.settleLater(); return end
    if on() then CH.hkUnsure = nil end  -- still 0: a character with no kills
    ns.hk.settling = false
  end)
end

local function onHonorChanged()
  if not on() then return end
  if ns.hk.inBattleground() then ns.hk.settling = true end
  ns.hk.read()
end

-- Which bingo tile a profession counts for (nil = none: gathering, weapon skills...).
local function skillTile(name, line)
  if line and C.skillTiles[line] then return C.skillTiles[line] end
  for tileKey, names in pairs(C.skillTileNames) do
    if contains(names, name) then return tileKey end
  end
end

local lastSkill = {}  -- levels seen this session, to spot a skill-up
local function onSkillsChanged()
  if not on() then return end
  for name, s in pairs(scanSkills()) do
    local tileKey = skillTile(name, s.line)
    if tileKey then
    local base = CH.base.skills[name]
    -- Not in the starting points (learned now, or not loaded yet at login): count from its level now.
    if base == nil then CH.base.skills[name] = s.level; base = s.level end
    if lastSkill[name] and s.level > lastSkill[name] then
      track(tileKey, name, s.level, T[tileKey].milestones)
    end
    lastSkill[name] = s.level
    for i, m in ipairs(T[tileKey].milestones) do
      local mark = "skill:" .. name .. ":" .. m
      if s.level >= m and base < m and not DB.done[mark] then
        DB.done[mark] = true
        pendingTier = i
        proof(tileKey, name .. " a " .. s.level .. "  (fita " .. m .. ", tenia " .. base .. " a l'inici)")
      end
    end
    end
  end
end

local function onLevelUp(level)
  if not on() then return end
  local gained = level - (CH.base.level or level)
  CH.levels = gained
  local total = totalLevels()  -- every character of the account adds up
  track("levelup", "Nivells guanyats", total, T.levelup.tiers)
  local hit, tierText = tierHit("levelup", total, T.levelup.tiers)
  proof("levelup", "Nivell " .. level .. "  ·  +" .. gained .. " amb aquest personatge, " .. total
    .. " en total" .. tierText, shotIf(hit))
end

-- Entering Lordaeron (the ruins or the Undercity): the enemy tile's first tier.
local function onZoneChanged()
  if not on() or DB.done["enemy:lordaeron"] then return end
  local zone, sub = GetRealZoneText() or "", GetSubZoneText() or ""
  if anyMatch(zone, T.enemy.lordaeronPatterns) or anyMatch(sub, T.enemy.lordaeronPatterns) then
    DB.done["enemy:lordaeron"] = true
    pendingTier = 1
    proof("enemy", "Has entrat a Lordaeron: " .. (sub ~= "" and sub or zone) .. "  (" .. C.tiers[1] .. ")")
  end
end

-- Guild members, to tell who is from outside the guild (Catalan tile).
local guildNames = {}
local function onGuildRoster()
  if not (GetNumGuildMembers and GetGuildRosterInfo) then return end
  local names = {}
  for i = 1, GetNumGuildMembers() do
    local name = GetGuildRosterInfo(i)
    if name then names[shortName(name)] = true end
  end
  if next(names) then guildNames = names end
end

-- Does the message contain a word only Catalan uses?
local function catalanWord(text)
  -- Lowercase, punctuation to spaces, padded: whole words are then " word ".
  local t = " " .. text:lower():gsub("[%p%c]", function(c) return c == "'" and "'" or " " end) .. " "
  t = t:gsub("%s+", " ")
  for _, w in ipairs(C.catalanWords) do
    if t:find(" " .. w .. " ", 1, true) then return w end
  end
end

-- Someone outside the guild says something in Catalan (say, yell or whisper), in the open world.
local function onChatCatalan(channel)
  return function(text, sender)
    if not on() or type(text) ~= "string" or IsInInstance() then return end
    local name = shortName(sender)
    if not name or name == me or guildNames[name] then return end
    local p = players[name]
    if p and (p.myGuild or (p.guild and p.guild == GetGuildInfo("player"))) then return end
    local word = catalanWord(text)
    if not word then return end
    local n = addDistinct("catalans", name)
    if not n then return end  -- this player already counted
    track("catala", "Jugadors que parlen català", n, T.catala.tiers)
    local _, tierText = tierHit("catalans", n, T.catala.tiers)
    -- A screenshot for each one: organizers check the message and that it isn't an alt.
    proof("catala", name .. " (" .. channel .. "): «" .. text .. "»  ·  " .. n .. " diferents" .. tierText)
  end
end

-- /hug to a dead enemy-faction player (the body, before releasing).
local lastHug = 0
local function onEmote(token, unit)
  if not on() or type(token) ~= "string" or token:upper() ~= "HUG" then return end
  -- Typed /hug passes the text after the command ("" when there is none, a name for "/hug Name"),
  -- not a unit token: anything that isn't an existing unit means the current target.
  if type(unit) ~= "string" or unit == "" or not UnitExists(unit) then unit = "target" end
  if not (UnitExists(unit) and UnitIsPlayer(unit)) then return end
  local faction = UnitFactionGroup(unit)
  if not faction or faction == myFaction then return end
  if not UnitIsDead(unit) or UnitIsGhost(unit) then return end
  -- Only a hug that passed the checks blocks the next second: some clients call both emote functions.
  if GetTime() - lastHug < 1 then return end
  lastHug = GetTime()
  local name = shortName(UnitName(unit))
  local n = addDistinct("hugs", name)
  if not n then return end  -- same person again, nothing new
  track("hug", "Abraçades diferents", n, T.hug.tiers)
  local hit, tierText = tierHit("hugs", n, T.hug.tiers)
  proof("hug", "Abraçada a " .. name .. " (" .. faction .. ", mort)  ·  " .. n .. " diferents" .. tierText
    .. (inEnemyTerritory() and "  ·  en territori enemic" or ""), shotIf(hit))
end

-- An enemy-faction player waves at me.
local function onTextEmote(text, sender)
  -- Backup for the hug: your own "/hug" also comes back as a text emote ("Abrazas a X.").
  if on() and shortName(sender) == me and anyMatch(text, C.hugPatterns) then onEmote("HUG", "target"); return end
  if not on() or not anyMatch(text, C.waveToMePatterns) then return end
  local name = shortName(sender)
  local p = players[name]
  if p and p.faction == myFaction then return end
  local n = addDistinct("waves", name)
  if not n then return end  -- same person again, nothing new
  track("wave", "Salutacions diferents", n, T.wave.tiers)
  local hit, tierText = tierHit("waves", n, T.wave.tiers)
  proof("wave", name .. " t'ha saludat" .. (p and (" (" .. p.faction .. ")") or " (facció no confirmada)")
    .. "  ·  " .. n .. " diferents" .. tierText .. (inEnemyTerritory() and "  ·  en territori enemic" or ""),
    shotIf(hit))
end

-- Tavern chairs. Sitting has no event, so the addon watches what makes you sit:
--  * a right-click, or
--  * the interact key;
-- and then where you come to rest (see trySit).
local function isSeat(name) return name and anyMatch(name, C.seatPatterns) end

local function softSeatName()
  local ok, name = pcall(UnitName, "softinteract")
  if ok and isSeat(name) then return name end
end

-- Seat under the mouse: a world-object tooltip (no unit) whose first line is a seat.
local function hoveredSeatName()
  if GameTooltip:IsShown() and not GameTooltip:GetUnit() then
    local line1 = _G.GameTooltipTextLeft1 and _G.GameTooltipTextLeft1:GetText()
    if isSeat(line1) then return line1 end
  end
end

-- Seats count in Old Town; seats not on the known list must also be indoors (the tavern has no
-- subzone of its own).
local function inSeatZone() return anyMatch(GetSubZoneText(), C.seatZonePatterns) end
local function indoors() return not IsIndoors or IsIndoors() end

-- /bingo cadires: explain in chat why each sit attempt did or didn't count.
local function sitDebug(msg)
  if DB and DB.sitDebug then say("|cff88ccff[cadires]|r " .. msg) end
end

-- A seat is identified by the spot sitting puts you on (always the same point for a given seat),
-- in world yards ("y:" keys) or, without world positions, map % ("m:" keys).
-- Object IDs aren't used: while seated the interact target flickers to neighbouring seats.
local function countChair(x, y, yards, name)
  local tavern = GetSubZoneText()
  if tavern == "" then tavern = GetRealZoneText() end
  local set = "chairs:" .. tavern
  DB.seen[set] = DB.seen[set] or {}
  local prefix = yards and "y:" or "m:"
  local limit = yards and T.pub.sameSeatYards or T.pub.sameSeatDistance
  for spot in pairs(DB.seen[set]) do
    local p, sx, sy = spot:match("^(%a:)(%-?[%d.]+),(%-?[%d.]+)$")
    if p == prefix then
      local d = math.abs(sx - x) + math.abs(sy - y)
      if d < limit then
        sitDebug(("mateix seient que [%s] (a %.2f)"):format(spot, d))
        return
      end
    end
  end
  local id = prefix .. (yards and ("%.1f,%.1f") or ("%.2f,%.2f")):format(x, y)
  local n = addDistinct(set, id)
  if not n then return end
  n = n + (DB.adjust.chairs or 0)  -- /bingo set by an organizer
  -- The board shows the best tavern so far.
  if n > (DB.counts.chairs or 0) then DB.counts.chairs = n end
  track("pub", "Cadires a " .. tavern, n, T.pub.tiers)
  local hit, tierText = tierHit("chairs", n, T.pub.tiers)
  proof("pub", "Cadira " .. n .. " a " .. tavern .. ": " .. name .. " [" .. id .. "]" .. tierText, shotIf(hit))
end

local function playerPos()
  local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
  if pos then return pos.x * 100, pos.y * 100 end
end

-- In combat the client can hand addons "secret" values that can't be compared or used in maths.
local function isSecret(v) return issecretvalue and issecretvalue(v) end

local function worldPos()
  local y, x, z = UnitPosition("player")
  if isSecret(x) or isSecret(y) or isSecret(z) then return nil end
  if x then return x, y, z or 0, true end
  local mx, my = playerPos()
  if isSecret(mx) or isSecret(my) then return nil end
  if mx then return mx, my, 0, false end
end

-- Your speed, or nil when the client keeps it secret.
local function mySpeed()
  local s = GetUnitSpeed and GetUnitSpeed("player") or 0
  if isSecret(s) then return nil end
  return s
end

local function inCombat()
  return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player"))
end

local function distance(x, y, z, x2, y2, z2)
  return math.abs(x - x2) + math.abs(y - y2) + math.abs(z - z2)
end

local function knownSeat(x, y, yards)
  if not yards then return false end
  for _, seat in ipairs(T.pub.seats) do
    if math.abs(x - seat[1]) + math.abs(y - seat[2]) <= T.pub.seatTolerance then return true end
  end
  return false
end

-- After a click/key, follow where you come to rest:
--  * on a known seat's exact spot: you sat, however you got there;
--  * anywhere else: you sat if you were still when you clicked and were moved at least snapYards
--    without walking (sitting slides you onto the seat but never fires "started moving").
-- Clicks that don't seat you (too far, not a seat) just leave you where you were and expire.
local sitTry  -- { name, x, y, z, yards, moving, walked, deadline, still, lx, ly, lz }
local sitWatch = CreateFrame("Frame")
sitWatch:Hide()

local function endSit(why)
  sitTry = nil
  sitWatch:Hide()
  if why then sitDebug(why) end
end

local sinceSample = 0
sitWatch:SetScript("OnUpdate", function(_, elapsed)
  sinceSample = sinceSample + elapsed
  if sinceSample < 0.05 then return end
  local dt = sinceSample
  sinceSample = 0
  local try = sitTry
  if not try then sitWatch:Hide(); return end
  if inCombat() then endSit("en combat"); return end
  local x, y, z, yards = worldPos()
  local speed = mySpeed()
  if not x or not speed or yards ~= try.yards then endSit("posició no disponible"); return end

  if try.lx and speed == 0 and distance(x, y, z, try.lx, try.ly, try.lz) < 0.01 then
    try.still = try.still + dt
  else
    try.still = 0
  end
  try.lx, try.ly, try.lz = x, y, z

  local d = distance(x, y, z, try.x, try.y, try.z)
  local expired = GetTime() > try.deadline
  if try.still >= T.pub.settleSeconds then
    local name = try.name or softSeatName() or "seient"
    local known = knownSeat(x, y, yards)
    -- Known seat: at once if you were moved onto it. If you haven't moved you may be about to (a click
    -- on the next chair while seated, waiting for the server), so only when the time runs out.
    if known and (d >= 0.05 or expired) then
      endSit("assegut: seient conegut")
      countChair(x, y, yards, name)
      return
    end
    local need = yards and T.pub.snapYards or T.pub.snapDistance
    if not known and not try.moving and not try.walked and d >= need and indoors() then
      endSit(("assegut: mogut %.2f"):format(d))
      countChair(x, y, yards, name)
      return
    end
  end
  if expired then
    endSit(("no comptat: moguda de %.2f%s%s%s"):format(d, try.moving and ", ja et movies en clicar" or "",
      try.walked and ", has caminat" or "", indoors() and "" or ", a l'exterior"))
  end
end)

local function trySit(name, via)
  sitDebug("clic/tecla (" .. tostring(via) .. ")")
  if not on() then sitDebug("el seguiment està aturat: /bingo start"); return end
  if inCombat() then sitDebug("en combat: no es pot seure"); return end
  if not inSeatZone() then sitDebug("fora del Casco Antiguo (subzona: " .. tostring(GetSubZoneText()) .. ")"); return end
  local x, y, z, yards = worldPos()
  local speed = mySpeed()
  if not x or not speed then return end
  local deadline = GetTime() + T.pub.attemptSeconds
  -- Already being moved onto a seat by the previous click: keep that attempt going.
  local try = sitTry
  if try and not try.walked and not try.moving and try.yards == yards
      and distance(x, y, z, try.x, try.y, try.z) >= 0.05 then
    try.deadline = deadline
    try.name = name or try.name
    return
  end
  sitTry = { name = name, x = x, y = y, z = z, yards = yards, moving = speed > 0, still = 0, deadline = deadline }
  sitDebug("intent: " .. tostring(name or "sense nom de seient"))
  sitWatch:Show()
end

local function onWalk()
  if sitTry then sitTry.walked = true end
end

local function onWorldClick(button)
  if button == "RightButton" then trySit(hoveredSeatName() or softSeatName(), "clic dret") end
end

-- The interact key: read key presses without taking them (they always reach the game).
local sitKeys = CreateFrame("Frame", nil, UIParent)
local function onSitKey(_, key)
  if not on() then return end
  local combo = (IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "")
    .. (IsShiftKeyDown() and "SHIFT-" or "") .. key
  local action = GetBindingAction(combo)
  if action == "" then action = GetBindingAction(key) end
  if action:find("^INTERACT") then trySit(softSeatName(), "tecla " .. combo) end
end
-- Pass-through goes on before the handler is attached: on this client attaching it takes the
-- keyboard at once, and without pass-through every key would be swallowed.
local function watchSitKeys()
  if not GetBindingAction then return end
  if pcall(sitKeys.SetPropagateKeyboardInput, sitKeys, true) then
    sitKeys:SetScript("OnKeyDown", onSitKey)
    sitKeys:EnableKeyboard(true)
  end
end

-- Crafted blue items deposited in the guild bank. While the guild bank is open, the addon counts
-- the crafted items (made with a profession window open, see CH.crafted) in your bags; when one of
-- blue quality or better that you can use or equip leaves your bags, it was deposited.
local GetItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local IsEquippableItem = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem
local IsUsableItem = (C_Item and C_Item.IsUsableItem) or IsUsableItem

local bankOpen, bankBags = false, nil  -- bankBags: crafted item ID -> count in bags

local function craftedBlueCounts()
  local out = {}
  for id, made in pairs(CH.crafted) do
    if made > 0 then
      local _, link, quality = GetItemInfo(id)
      local usable = (IsEquippableItem and IsEquippableItem(id)) or (IsUsableItem and IsUsableItem(id))
      if quality and quality >= T.craft.minQuality and usable then
        out[id] = { count = GetItemCount(id) or 0, link = link }
      end
    end
  end
  return out
end

local function onGuildBank(open)
  if open and on() then
    bankOpen, bankBags = true, craftedBlueCounts()
  else
    bankOpen, bankBags = false, nil
  end
end

local function onBagsChanged()
  if not bankOpen or not bankBags or not on() then return end
  local now = craftedBlueCounts()
  for id, before in pairs(bankBags) do
    local after = now[id] and now[id].count or 0
    local gone = math.min(before.count - after, CH.crafted[id] or 0)
    if gone > 0 then
      CH.crafted[id] = CH.crafted[id] - gone
      bump("craft", "craft", gone, T.craft.tiers, "Objectes blaus dipositats al banc del gremi",
        (before.link or ("objecte " .. id)) .. (gone > 1 and (" x" .. gone) or ""), true)
    end
  end
  bankBags = now
end

-- Guild bank window: older clients have their own events, newer ones the interaction manager.
local function onInteractionShow(kind)
  local gb = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker
  if gb and kind == gb then onGuildBank(true) end
end
local function onInteractionHide(kind)
  local gb = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker
  if gb and kind == gb then onGuildBank(false) end
end

-- Every second: flying time and automatic start.
local function tick()
  if not DB then return end
  local now = time()
  local over = C.eventEnd and now >= C.eventEnd
  if not DB.active and C.eventStart and now >= C.eventStart and not over and not DB.stopped then startEvent() end
  -- Tracking already on (started by another character): this one joins with its own starting points.
  if DB.active and not over and not CH.base then initChar() end
  if DB.active and over then
    DB.active = false
    renderTracker()
    say("L'esdeveniment ha acabat: el seguiment s'ha aturat. Gràcies per participar!")
  end
  if not on() then return end
  if UnitOnTaxi("player") or (IsFlying and IsFlying()) then
    DB.flySeconds = (DB.flySeconds or 0) + 1
    local mins = floor(DB.flySeconds / 60)
    local lt = DB.lastTrack
    if mins ~= DB.counts.fly or not lt or lt.tile ~= "flyer" then
      DB.counts.fly = mins
      track("flyer", "Minuts volant", mins, T.flyer.minutes)
      for i, th in ipairs(T.flyer.minutes) do
        if mins >= th and not DB.done["flyer:" .. i] then
          DB.done["flyer:" .. i] = true
          pendingTier = i
          proof("flyer", "Temps volant: " .. mins .. " min  (" .. C.tiers[i] .. ")")
        end
      end
    end
  end
end

------------------------------------------------------------------------
-- Log window (/bingo log): copyable text
------------------------------------------------------------------------
local logFrame
local function showLog()
  if not logFrame then
    logFrame = CreateFrame("Frame", "AlmogaversBingoLog", UIParent, "BackdropTemplate")
    logFrame:SetSize(620, 400)
    logFrame:SetPoint("CENTER")
    logFrame:SetFrameStrata("DIALOG")
    logFrame:SetBackdrop(ov:GetBackdrop())
    logFrame:SetBackdropColor(0.08, 0.06, 0.04, 0.96)
    logFrame:SetBackdropBorderColor(0.91, 0.76, 0.42)
    logFrame:EnableMouse(true)
    logFrame:SetMovable(true)
    logFrame:RegisterForDrag("LeftButton")
    logFrame:SetScript("OnDragStart", logFrame.StartMoving)
    logFrame:SetScript("OnDragStop", logFrame.StopMovingOrSizing)
    local close = CreateFrame("Button", nil, logFrame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    local title = logFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("Almogàvers Bingo · registre (Ctrl+A, Ctrl+C per copiar)")
    local scroll = CreateFrame("ScrollFrame", nil, logFrame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -34)
    scroll:SetPoint("BOTTOMRIGHT", -32, 12)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetFontObject(ChatFontNormal)
    edit:SetWidth(560)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEscapePressed", function() logFrame:Hide() end)
    scroll:SetScrollChild(edit)
    logFrame.edit = edit
  end
  local lines = {}
  for _, e in ipairs(DB.log) do
    lines[#lines + 1] = date("%d/%m %H:%M", e.t) .. "  " .. e.tile .. ": " .. e.text .. "  [" .. e.where .. "]"
  end
  logFrame.edit:SetText(#lines > 0 and table.concat(lines, "\n") or "Encara no hi ha res.")
  logFrame:Show()
end

local function status()
  if not on() then
    say("Seguiment aturat. Escriu /bingo start quan comenci l'esdeveniment.")
    return
  end
  local c = DB.counts
  say(("Actiu des de %s · murlocs %d · missions %d · rares %d · HK %d (%d al món) · nodes %d · vol %d min"):format(
    date("%d/%m %H:%M", DB.startAt), c.murlocs or 0, c.quests or 0, c.rare or 0, c.honor or 0, c.wpvp or 0,
    c.nodes or 0, floor((DB.flySeconds or 0) / 60)))
end

------------------------------------------------------------------------
-- Board panel (minimap button or /bingo tauler): every tile with this character's numbers.
-- Team tiles (C.pooled) are summed by organizers from each member's screenshot of this panel.
------------------------------------------------------------------------
local TIER_COLORS = { "|cffcd7f32", "|cffc7ccd4", "|cffffd133" }
local TEXT = ns.BoardText or {}

-- Board text for a tile, hiding mystery tiles until their reveal time.
local function boardText(id)
  local bt = TEXT[id] or {}
  if bt.revealAt and time() < bt.revealAt then
    return { name = "Casella misteriosa", desc = "Es revelarà durant l'esdeveniment.", hidden = true }
  end
  return bt
end
local tileById = {}
for _, t in pairs(T) do if t.id then tileById[t.id] = t end end

-- /bingo demo: made-up progress spread over the tiers, for example screenshots. Keys are row keys
-- (or row ids for screenshot and profession rows); skill rows give { level, tiers reached }.
local demoMode = false
-- Made-up tile names and IDs for the demo, in board order, so its screenshots reveal nothing.
local DEMO_NAMES = {
  { "Rei dels pastissos", "pastissos" }, { "Col·leccionista de barrets", "barrets" },
  { "Guardià del far", "far" }, { "Bard de la plaça", "bard" }, { "Domador de gats", "gats" },
  { "Jardiner reial", "jardi" },
  { "Caçador de fantasmes", "fantasmes" }, { "Contrabandista de formatge", "formatge" },
  { "Explorador de coves", "coves" }, { "Mestre d'escacs", "escacs" }, { "Pintor de murals", "murals" },
  { "Ballarí de sardanes", "sardanes" }, { "Mag de fira", "fira" }, { "Corredor de fons", "fons" },
  { "Constructor de ponts", "ponts" }, { "Cuiner de calderes", "calderes" },
  { "Escriba del rei", "escriba" }, { "Astròleg novell", "astres" }, { "Lladre de galetes", "galetes" },
  { "Cantant del cor", "cor" }, { "Ferrer de campanes", "campanes" }, { "Mariner d'aigua dolça", "mariner" },
  { "Músic ambulant", "musica" }, { "Herbolari errant", "herbes" },
}
local DEMO = {
  murlocs = 180, quests = 120, instance = 2, recipes1 = 3, hugs = 1, nodes = 400,
  worlddrop = 1, favor = 230, fmkills = 1, rare = 3, fishing = { 210, 2 }, chairs = 9, roof = 1,
  honor = 60, craft = 2, cookmed = { 180, 1 }, library = 4, fly = 45, wpvp = 12, levels = 6,
  processor = { 300, 3 }, recipes2 = 5, catalans = 2, waves = 3,
}

-- value, tiers, tiers reached (nil = judge by the value)
local function rowValues(row)
  local tile = tileById[row.id] or {}
  local tiers = row.tiers or tile.tiers or tile.minutes
  if demoMode then
    local v = DEMO[row.key or row.id] or 0
    if row.kind == "skill" then return v[1], T[row.id].milestones, v[2] end
    if row.kind == "proofs" then return v, nil end
    return v, tiers
  end
  if row.kind == "proofs" then
    return DB.counts["proof:" .. row.id] or 0, nil
  elseif row.kind == "level" then
    local base = CH.base and CH.base.level
    return base and (UnitLevel("player") - base) or 0, tiers
  elseif row.kind == "skill" then
    local best, reached = 0, 0
    for name, s in pairs(scanSkills()) do
      if skillTile(name, s.line) == row.id then
        if s.level > best then best = s.level end
        for i, m in ipairs(T[row.id].milestones) do
          if DB.done["skill:" .. name .. ":" .. m] and i > reached then reached = i end
        end
      end
    end
    return best, T[row.id].milestones, reached
  end
  return DB.counts[row.key] or 0, tiers
end

local ROW_H, BOARD_W = 17, 500
local board = CreateFrame("Frame", "AlmogaversBingoBoard", UIParent, "BackdropTemplate")
board:SetSize(BOARD_W, 148 + #C.progress * ROW_H)
board:SetPoint("CENTER")
board:SetFrameStrata("DIALOG")
board:SetClampedToScreen(true)
board:SetBackdrop(BACKDROP)
board:SetBackdropColor(0.08, 0.06, 0.04, 0.95)
board:SetBackdropBorderColor(0.91, 0.76, 0.42)
board:EnableMouse(true)
board:SetMovable(true)
board:RegisterForDrag("LeftButton")
board:SetScript("OnDragStart", board.StartMoving)
board:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  savePos(self, "boardPos")
end)
board:Hide()
tinsert(UISpecialFrames, "AlmogaversBingoBoard")  -- Esc closes it

board.shield = board:CreateTexture(nil, "ARTWORK")
board.shield:SetTexture(SHIELD)
board.shield:SetSize(34, 34)
board.shield:SetPoint("TOPLEFT", 12, -10)
board.title = board:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
board.title:SetPoint("TOPLEFT", board.shield, "TOPRIGHT", 8, -2)
board.title:SetText("Almogàvers Bingo")
board.sub = board:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
board.sub:SetPoint("TOPLEFT", board.title, "BOTTOMLEFT", 0, -3)
local closeBtn = CreateFrame("Button", nil, board, "UIPanelCloseButton")
closeBtn:SetPoint("TOPRIGHT", -2, -2)

-- "Captures": the screenshots folder's path, selected, to copy. Addons can't open folders, and
-- can't see where the game is installed, so this is the usual place.
local SHOTS_PATH = "C:\\Program Files (x86)\\World of Warcraft\\_forever_\\Screenshots"
local shotsFrame
local function showShotsPath()
  if not shotsFrame then
    shotsFrame = CreateFrame("Frame", "AlmogaversBingoShots", UIParent, "BackdropTemplate")
    shotsFrame:SetSize(460, 112)
    shotsFrame:SetPoint("CENTER", 0, 120)
    shotsFrame:SetFrameStrata("FULLSCREEN_DIALOG")
    shotsFrame:SetBackdrop(BACKDROP)
    shotsFrame:SetBackdropColor(0.08, 0.06, 0.04, 0.97)
    shotsFrame:SetBackdropBorderColor(0.91, 0.76, 0.42)
    shotsFrame:EnableMouse(true)
    tinsert(UISpecialFrames, "AlmogaversBingoShots")  -- Esc closes it
    local close = CreateFrame("Button", nil, shotsFrame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    local title = shotsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("Carpeta de les captures · Ctrl+C per copiar")
    local edit = CreateFrame("EditBox", nil, shotsFrame, "InputBoxTemplate")
    edit:SetSize(424, 22)
    edit:SetPoint("TOPLEFT", 20, -36)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontNormal)
    -- Read-only: any typing puts the path back, selected.
    edit:SetScript("OnTextChanged", function(self, user)
      if user then self:SetText(SHOTS_PATH); self:HighlightText() end
    end)
    edit:SetScript("OnEscapePressed", function() shotsFrame:Hide() end)
    edit:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    shotsFrame.edit = edit
    local note = shotsFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", 16, -66)
    note:SetWidth(428)
    note:SetJustifyH("LEFT")
    note:SetText("Enganxa-la a la barra d'adreces quan pugis la captura a Discord. "
      .. "Si tens el joc en una altra carpeta, les captures són a la carpeta Screenshots de _forever_.")
  end
  shotsFrame.edit:SetText(SHOTS_PATH)
  shotsFrame:Show()
  shotsFrame.edit:SetFocus()
  shotsFrame.edit:HighlightText()
end
local shotsBtn = CreateFrame("Button", nil, board, "UIPanelButtonTemplate")
shotsBtn:SetSize(84, 20)
shotsBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)
shotsBtn:SetText("Captures")
shotsBtn:SetScript("OnClick", showShotsPath)

local COLS = { { "Tasca", 0, 265, "LEFT" }, { "Tu", 270, 60, "RIGHT" }, { "Objectiu", 345, 131, "LEFT" } }
for _, col in ipairs(COLS) do
  local h = board:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  h:SetPoint("TOPLEFT", 12 + col[2], -54)
  h:SetWidth(col[3])
  h:SetJustifyH(col[4])
  h:SetText(col[1])
end
local headRule = board:CreateTexture(nil, "ARTWORK")
headRule:SetColorTexture(0.91, 0.76, 0.42, 0.35)
headRule:SetHeight(1)
headRule:SetPoint("TOPLEFT", 12, -68)
headRule:SetPoint("TOPRIGHT", -12, -68)

-- Details of the clicked tile, to the right of the board.
local detail = CreateFrame("Frame", nil, board, "BackdropTemplate")
detail:SetWidth(280)
detail:SetPoint("TOPLEFT", board, "TOPRIGHT", 4, 0)
detail:SetBackdrop(BACKDROP)
detail:SetBackdropColor(0.08, 0.06, 0.04, 0.95)
detail:SetBackdropBorderColor(0.91, 0.76, 0.42)
detail:EnableMouse(true)
detail:Hide()
detail.title = detail:CreateFontString(nil, "OVERLAY", "GameFontNormal")
detail.title:SetPoint("TOPLEFT", 12, -12)
detail.title:SetWidth(240)
detail.title:SetJustifyH("LEFT")
detail.desc = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
detail.desc:SetPoint("TOPLEFT", detail.title, "BOTTOMLEFT", 0, -8)
detail.desc:SetWidth(256)
detail.desc:SetJustifyH("LEFT")
detail.tiers = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
detail.tiers:SetPoint("TOPLEFT", detail.desc, "BOTTOMLEFT", 0, -10)
detail.tiers:SetWidth(256)
detail.tiers:SetJustifyH("LEFT")
detail.hint = detail:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
detail.hint:SetPoint("TOPLEFT", detail.tiers, "BOTTOMLEFT", 0, -10)
detail.hint:SetWidth(256)
detail.hint:SetJustifyH("LEFT")
local detailClose = CreateFrame("Button", nil, detail, "UIPanelCloseButton")
detailClose:SetPoint("TOPRIGHT", -2, -2)
detailClose:SetScript("OnClick", function() detail:Hide(); detail.row = nil end)

local rowTierInfo  -- set below, next to the tier logic in renderBoard
local function showDetail(row)
  local bt = boardText(row.id)
  local tile = tileById[row.id] or {}
  detail.title:SetText((bt.name or row.name or tile.name or row.id) .. "  |cff777777[" .. row.id .. "]|r")
  detail.desc:SetText(bt.desc or "")
  local lines = {}
  if bt.tiers and not bt.hidden then
    local reached, pooled = rowTierInfo(row)
    lines[1] = "|cffe8c36aNivells" .. (pooled and " (suma de l'equip)" or "") .. "|r"
    for i, text in ipairs(bt.tiers) do
      local done = not pooled and reached and reached >= i
      lines[#lines + 1] = (TIER_COLORS[i] or "") .. (C.tiers[i] or ("Nivell " .. i)) .. "|r: " .. text
        .. (done and "  |cff40ff40fet|r" or "")
    end
  end
  detail.tiers:SetText(table.concat(lines, "\n"))
  detail.hint:SetText((bt.hint and not bt.hidden) and ("Pista: " .. bt.hint) or "")
  detail:SetHeight(detail.title:GetStringHeight() + detail.desc:GetStringHeight() + detail.tiers:GetStringHeight()
    + detail.hint:GetStringHeight() + 52)
  detail.row = row
  detail:Show()
end
board:HookScript("OnHide", function() detail:Hide(); detail.row = nil end)

board.rows = {}
for i, row in ipairs(C.progress) do
  local r = CreateFrame("Button", nil, board)
  r:SetSize(BOARD_W - 24, ROW_H)
  r:SetPoint("TOPLEFT", 12, -72 - (i - 1) * ROW_H)
  if i % 2 == 0 then
    local bg = r:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(1, 1, 1, 0.04)
  end
  -- Progress fill behind the text, coloured by the tier reached.
  r.fill = r:CreateTexture(nil, "BORDER")
  r.fill:SetPoint("TOPLEFT")
  r.fill:SetPoint("BOTTOMLEFT")
  r.fill:SetWidth(1)
  r.fill:Hide()
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 0.9, 0.6, 0.08)
  r:SetScript("OnClick", function(self)
    if demoMode then return end  -- made-up rows have no details
    if detail:IsShown() and detail.row == self.row then detail:Hide(); detail.row = nil
    else showDetail(self.row) end
  end)
  r.cells = {}
  for c, col in ipairs(COLS) do
    local fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", col[2], 0)
    fs:SetWidth(col[3])
    fs:SetJustifyH(col[4])
    fs:SetWordWrap(false)
    r.cells[c] = fs
  end
  r.row = row
  board.rows[i] = r
end

-- Footer buttons: screenshot, start, sound on/off, progress panel on/off.
local renderBoard  -- defined below; the buttons refresh the panel through it
local function footerButton(text, width, anchor, onClick)
  local b = CreateFrame("Button", nil, board, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  if anchor then b:SetPoint("LEFT", anchor, "RIGHT", 4, 0) else b:SetPoint("BOTTOMLEFT", 12, 10) end
  b:SetText(text)
  b:SetScript("OnClick", function(self) onClick(self); if renderBoard then renderBoard() end end)
  return b
end
local captureBtn = footerButton("Fes una captura", 116, nil, function() takeShot() end)
board.startBtn = footerButton("Comença", 116, captureBtn, function()
  if not on() then DB.stopped = nil; startEvent() end
end)
board.soundBtn = footerButton("So", 104, board.startBtn, function()
  DB.mute = not DB.mute or nil
  if not DB.mute then playStepSound() end  -- the tier sounds stay a surprise
end)
board.trackBtn = footerButton("Progrés", 120, board.soundBtn, function()
  DB.hideTracker = not DB.hideTracker or nil
  renderTracker()
end)

-- Labels follow the state; start stays off before the official start (no early progress).
local function updateFooter()
  if on() then
    board.startBtn:SetText("Bingo en marxa")
    board.startBtn:Disable()
  elseif C.eventStart and time() < C.eventStart then
    board.startBtn:SetText("Comença " .. date("%d/%m %H:%M", C.eventStart))
    board.startBtn:Disable()
  else
    board.startBtn:SetText("Comença el bingo")
    board.startBtn:Enable()
  end
  board.soundBtn:SetText(DB.mute and "So: no" or "So: sí")
  board.trackBtn:SetText(DB.hideTracker and "Progrés: amagat" or "Progrés: visible")
end

board.note = board:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
board.note:SetPoint("BOTTOMLEFT", 14, 38)
board.note:SetText("|cffe8c36a(equip)|r = se suma amb els companys: envieu cadascú la captura")
board.warn = board:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
board.warn:SetPoint("BOTTOMLEFT", 14, 52)
board.warn:SetPoint("BOTTOMRIGHT", -14, 52)
board.warn:SetJustifyH("LEFT")
board.warn:SetText("|cffff9a5aProgrés personal: no reflecteix el tauler final.|r |cffaaaaaaEls organitzadors validen les captures i sumen les de l'equip. Clica una tasca per veure-la.|r")

-- Tiers reached (from the number unless already known) and the next goal.
local function rowTier(value, tiers, reached)
  local goal
  if tiers and not reached then
    reached = 0
    for i, th in ipairs(tiers) do
      if value >= th then reached = i elseif not goal then goal = th end
    end
  elseif tiers then
    for _, th in ipairs(tiers) do if th > value then goal = th; break end end
  end
  return reached, goal
end
rowTierInfo = function(row)
  local value, tiers, reached = rowValues(row)
  reached = rowTier(value, tiers, reached)
  -- Rows whose numbers are the tile's later tiers: shift, and count tier 1 from its mark.
  local off = (row.firstTier or 1) - 1
  if reached and reached > 0 then
    reached = reached + off
  elseif off > 0 and row.firstMark and DB.done[row.firstMark] then
    reached = off
  end
  return reached, row.key and C.pooled[row.key]
end

renderBoard = function()
  if not board:IsShown() or not DB then return end
  updateFooter()
  local state = on() and ("seguiment des del " .. date("%d/%m %H:%M", DB.startAt)) or "seguiment aturat (/bingo start)"
  if demoMode then state = "|cffff9a5aEXEMPLE: dades inventades|r" end
  local tag = not demoMode and battleTag()
  local team = not demoMode and myTeam()
  board.title:SetText("Almogàvers Bingo" .. (tag and ("  |cffffffff" .. tag .. "|r") or "") .. (team and ("  " .. team) or ""))
  board.sub:SetText(me .. myRealm .. " (nv " .. UnitLevel("player") .. ")  ·  " .. date("%d/%m/%Y %H:%M")
    .. "  ·  " .. state)
  for i, r in ipairs(board.rows) do
    local row = r.row
    local tile = tileById[row.id] or {}
    local value, tiers, reached = rowValues(row)
    local pooled = row.key and C.pooled[row.key]
    local unit = (row.unit and not demoMode) and (" " .. row.unit) or ""
    local fake = demoMode and DEMO_NAMES[i]
    local goal
    reached, goal = rowTier(value, tiers, reached)
    -- Rows whose numbers are the tile's later tiers (firstTier = 2: tier 1 isn't a number,
    -- it's marked done by firstMark). dr = the tile tier reached, for names and colours.
    local off = (row.firstTier or 1) - 1
    local dr = (reached and reached > 0) and (reached + off)
      or ((off > 0 and row.firstMark and DB.done[row.firstMark]) and off or 0)
    -- Team tiles: the tiers are for the team total, so no colour from one person's number.
    local tierDone = not pooled and dr > 0
    local color = (tierDone and TIER_COLORS[dr]) or "|cffffffff"
    local bt = boardText(row.id)
    local name = bt.hidden and bt.name or (row.name or tile.name or row.id)
    local shownId = row.id
    if fake then name, shownId = fake[1], fake[2] end
    r.cells[1]:SetText(color .. name .. "|r |cff777777[" .. shownId .. "]|r"
      .. (pooled and " |cffe8c36a(equip)|r" or ""))
    -- Fill, like the progress panel's bar: progress to the next tier in that tier's colour
    -- (bronze 0→1, silver 1→2, gold 2→3); full in the last tier's colour once done.
    -- Team tiles: one person's number against team tiers, so a faint gold share of the top tier.
    local frac, rgb, alpha = 0, nil, 0.24
    if tiers and #tiers > 0 then
      if pooled then
        frac, rgb, alpha = math.min(1, value / tiers[#tiers]), { 0.91, 0.76, 0.42 }, 0.12
      elseif goal then
        frac, rgb = math.min(1, value / goal), TIER_RGB[(reached or 0) + 1 + off]
      else
        frac, rgb = 1, TIER_RGB[math.max(dr, 1)]
      end
    end
    if frac > 0 and rgb then
      r.fill:SetColorTexture(rgb[1], rgb[2], rgb[3], alpha)
      r.fill:SetWidth(math.max(1, frac * (BOARD_W - 24)))
      r.fill:Show()
    else
      r.fill:Hide()
    end
    if row.kind == "proofs" then
      r.cells[2]:SetText(value > 0 and (value .. " capt.") or "|cff777777—|r")
    else
      r.cells[2]:SetText(value .. unit)
    end
    if pooled and tiers then
      r.cells[3]:SetText("|cff999999equip: " .. table.concat(tiers, " / ") .. unit .. "|r")
    elseif goal then
      r.cells[3]:SetText(goal .. unit .. " |cff999999(" .. (C.tiers[(reached or 0) + 1 + off] or "") .. ")|r")
    elseif tiers and reached and reached >= #tiers then
      -- Last numeric tier; the ones after it (if any) are judged by organizers.
      r.cells[3]:SetText((TIER_COLORS[dr] or "") .. (C.tiers[dr] or "") .. " fet|r"
        .. (dr < #C.tiers and " |cff999999(la resta, organitzadors)|r" or ""))
    else
      local note = fake and (row.kind == "proofs" and "amb captura" or "") or row.note
      r.cells[3]:SetText(note and note ~= "" and ("|cff999999" .. note .. "|r") or "")
    end
  end
end
board:SetScript("OnShow", function() renderBoard() end)
board.elapsed = 0
board:SetScript("OnUpdate", function(self, dt)
  self.elapsed = self.elapsed + dt
  if self.elapsed >= 1 then self.elapsed = 0; renderBoard() end
end)

local function toggleBoard()
  if board:IsShown() then board:Hide() else board:Show() end
end

-- Demo values only while the panel stays open; closing it goes back to the real numbers.
board:HookScript("OnHide", function()
  if demoMode then demoMode, demoTrack = false, nil; renderTracker() end
end)
-- Each /bingo demo also puts a random made-up tile on the progress panel, at a random stage.
local DEMO_TIERS = { { 3, 9, 19 }, { 10, 50, 100 }, { 50, 150, 500 }, { 1, 3, 6 }, { 100, 500, 1000 } }
local function randomDemoTrack()
  local fake = DEMO_NAMES[math.random(#DEMO_NAMES)]
  local tiers = DEMO_TIERS[math.random(#DEMO_TIERS)]
  local value = math.random(0, tiers[3])
  demoTrack = { title = fake[1] .. "  |cffffffff[" .. fake[2] .. "]|r", label = "Progrés", value = value, tiers = tiers }
end
local function showDemoBoard()
  demoMode = true
  randomDemoTrack()
  renderTracker()
  if board:IsShown() then renderBoard() else board:Show() end
end

------------------------------------------------------------------------
-- Minimap button: left click opens the board, drag moves it around the minimap
------------------------------------------------------------------------
local mm = CreateFrame("Button", "AlmogaversBingoMinimapButton", Minimap)
mm:SetSize(31, 31)
mm:SetFrameStrata("MEDIUM")
mm:SetFrameLevel(8)
mm:RegisterForClicks("LeftButtonUp", "RightButtonUp")
mm:RegisterForDrag("LeftButton")
mm:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
local mmBg = mm:CreateTexture(nil, "BACKGROUND")
mmBg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
mmBg:SetSize(20, 20)
mmBg:SetPoint("TOPLEFT", 7, -5)
local mmIcon = mm:CreateTexture(nil, "ARTWORK")
mmIcon:SetTexture(SHIELD)
mmIcon:SetSize(18, 18)
mmIcon:SetPoint("TOPLEFT", 7, -6)
local mmBorder = mm:CreateTexture(nil, "OVERLAY")
mmBorder:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
mmBorder:SetSize(53, 53)
mmBorder:SetPoint("TOPLEFT")

local function placeMinimapButton()
  local a = math.rad((DB and DB.mmAngle) or 200)
  local r = Minimap:GetWidth() / 2 + 6
  mm:ClearAllPoints()
  mm:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end
mm:SetScript("OnDragStart", function(self)
  self:SetScript("OnUpdate", function()
    local mx, my = Minimap:GetCenter()
    local px, py = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    DB.mmAngle = math.deg(math.atan2(py / scale - my, px / scale - mx))
    placeMinimapButton()
  end)
end)
mm:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
mm:SetScript("OnClick", function(_, button)
  if button == "RightButton" then
    DB.hideTracker = not DB.hideTracker or nil
    renderTracker()
  else
    toggleBoard()
  end
end)
mm:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine("Almogàvers Bingo")
  GameTooltip:AddLine("Clic: totes les tasques i el progrés", 1, 1, 1)
  GameTooltip:AddLine("Clic dret: mostra o amaga el panell de progrés", 1, 1, 1)
  GameTooltip:AddLine("Arrossega: mou el botó", 0.7, 0.7, 0.7)
  GameTooltip:Show()
end)
mm:SetScript("OnLeave", function() GameTooltip:Hide() end)

------------------------------------------------------------------------
-- Probe (/bingo sonda): logs what the client tells addons around chairs and other
-- world objects, to find out whether "sat on a pub chair" can be detected.
-- Prints to chat and saves to DB.probe (readable from SavedVariables after /reload).
------------------------------------------------------------------------
local probeOn = false
local probeFrame = CreateFrame("Frame")
local probeHooked = false
local lastProbeLine

local function probePos()
  local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local pos = mapID and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
  local xy = pos and ("%.2f,%.2f"):format(pos.x * 100, pos.y * 100) or "?"
  return (GetSubZoneText() ~= "" and GetSubZoneText() or GetRealZoneText() or "?") .. " " .. xy
end

local function probeLog(msg)
  if not probeOn or msg == lastProbeLine then return end
  lastProbeLine = msg
  local line = date("%H:%M:%S") .. "  " .. msg .. "  @ " .. probePos()
  say("|cff88ccff[sonda]|r " .. line)
  DB.probe = DB.probe or {}
  table.insert(DB.probe, line)
  while #DB.probe > 400 do table.remove(DB.probe, 1) end
end

-- "GameObject-0-1-0-0-12345-0000ABCD" -> "GameObject 12345"
local function describeGUID(guid)
  if not guid then return "cap" end
  local kind, _, _, _, _, id = strsplit("-", guid)
  return (kind or "?") .. " " .. (id or "?") .. " (" .. guid .. ")"
end

local probeEvents = {
  PLAYER_SOFT_INTERACT_CHANGED = function(old, new)
    local ok, name = pcall(UnitName, "softinteract")
    probeLog("objectiu d'interacció: " .. describeGUID(new) .. "  nom: " .. tostring(ok and name or "error")
      .. "  (abans " .. describeGUID(old) .. ")")
  end,
  PLAYER_STOPPED_MOVING = function() probeLog("aturat") end,
  PLAYER_STARTED_MOVING = function() probeLog("en moviment") end,
  UNIT_SPELLCAST_SENT = function(unit, target, _, spellID)
    if unit == "player" then probeLog("encanteri enviat " .. tostring(spellID) .. " a " .. tostring(target)) end
  end,
  PLAYER_INTERACTION_MANAGER_FRAME_SHOW = function(kind) probeLog("finestra d'interacció " .. tostring(kind)) end,
  LOOT_OPENED = function() probeLog("botí obert: " .. describeGUID(GetLootSourceInfo and GetLootSourceInfo(1))) end,
  -- Red error text at the top of the screen ("Estás demasiado lejos", etc.).
  UI_ERROR_MESSAGE = function(errType, msg) probeLog("ERROR (" .. tostring(errType) .. "): " .. tostring(msg)) end,
  -- Every mouse click; says whether it landed on the game world.
  GLOBAL_MOUSE_UP = function(button)
    local focus
    if GetMouseFoci then focus = GetMouseFoci()[1] elseif GetMouseFocus then focus = GetMouseFocus() end
    local onWorld = (focus == nil or focus == WorldFrame)
    if not onWorld then return end
    local ok, name = pcall(UnitName, "softinteract")
    probeLog(("clic %s al món · objectiu: %s · t=%.2f"):format(tostring(button), tostring(ok and name or "?"), GetTime()))
  end,
}

-- Key presses, passed through to the game untouched: logs the interact key with the current target.
-- The handler is attached only while the probe runs: on some clients attaching it makes the
-- frame take the keyboard at once, swallowing every key unless propagation is already on.
local keyFrame = CreateFrame("Frame", nil, UIParent)
local function onProbeKey(_, key)
  if not probeOn then return end
  local combo = (IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "")
    .. (IsShiftKeyDown() and "SHIFT-" or "") .. key
  local action = GetBindingAction and (GetBindingAction(combo) ~= "" and GetBindingAction(combo) or GetBindingAction(key))
  if action and action:find("INTERACT") then
    local ok, name = pcall(UnitName, "softinteract")
    probeLog(("tecla %s (%s) · objectiu: %s · t=%.2f"):format(combo, action, tostring(ok and name or "?"), GetTime()))
  end
end

local function setKeyWatch(enable)
  if enable then
    -- Only listen once input is sure to pass through, so no key is ever swallowed.
    if pcall(keyFrame.SetPropagateKeyboardInput, keyFrame, true) then
      keyFrame:SetScript("OnKeyDown", onProbeKey)
      keyFrame:EnableKeyboard(true)
      return true
    end
    return false
  end
  keyFrame:SetScript("OnKeyDown", nil)
  keyFrame:EnableKeyboard(false)
end

local function hookProbeTooltips()
  if probeHooked then return end
  probeHooked = true
  -- Mouseover of a world object (no unit): first tooltip line is its name.
  GameTooltip:HookScript("OnShow", function(tt)
    if not probeOn or tt:GetUnit() then return end
    local line1 = _G.GameTooltipTextLeft1 and _G.GameTooltipTextLeft1:GetText()
    if line1 and line1 ~= "" then probeLog("tooltip: " .. line1) end
  end)
  -- Newer clients give the object's GUID with its tooltip.
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType
      and Enum.TooltipDataType.Object then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, function(_, data)
      if probeOn and data then probeLog("tooltip d'objecte: " .. describeGUID(data.guid) .. " id " .. tostring(data.id)) end
    end)
  end
end

probeFrame:SetScript("OnEvent", function(_, event, ...)
  local h = probeEvents[event]
  if h then pcall(h, ...) end
end)

local function toggleProbe()
  probeOn = not probeOn
  if not probeOn then
    probeFrame:UnregisterAllEvents()
    setKeyWatch(false)
    say("Sonda aturada. Fes /reload perquè es desi i avisa'm.")
    return
  end
  hookProbeTooltips()
  local keys = setKeyWatch(true)
  local b1, b2 = GetBindingKey and GetBindingKey("INTERACTTARGET")
  say("|cff88ccff[sonda]|r Tecla d'interactuar: " .. tostring(b1 or "cap") .. (b2 and (" / " .. b2) or "")
    .. "  ·  lectura de tecles: " .. (keys and "sí" or "no"))
  local missing = {}
  for ev in pairs(probeEvents) do
    if not pcall(probeFrame.RegisterEvent, probeFrame, ev) then missing[#missing + 1] = ev end
  end
  DB.probe = DB.probe or {}
  table.insert(DB.probe, "---- sonda " .. date("%d/%m %H:%M:%S"))
  say("|cff88ccff[sonda]|r activada. Events que no existeixen en aquest client: "
    .. (#missing > 0 and table.concat(missing, ", ") or "cap"))
  local ok, cv = pcall(GetCVar, "SoftTargetInteract")
  say("|cff88ccff[sonda]|r SoftTargetInteract = " .. tostring(ok and cv or "no existeix")
    .. "  ·  TooltipDataProcessor: " .. tostring(TooltipDataProcessor ~= nil))
  say("Seu en una cadira amb clic dret, una altra amb la tecla d'interactuar, i prova'n una des de lluny.")
end

------------------------------------------------------------------------
-- Slash commands
------------------------------------------------------------------------
SLASH_ALMOGAVERSBINGO1 = "/bingo"
SLASH_ALMOGAVERSBINGO2 = "/almo"
SlashCmdList.ALMOGAVERSBINGO = function(input)
  if block.reason then say("|cffff6060No pots fer servir aquest addon:|r " .. block.reason); return end
  if (input or ""):match("^%s*versio") then say("Versió " .. version.mine()); version.send(); return end
  if not DB then return end
  local cmd, rest = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "start" then
    -- Not before the official start: nobody gets a head start (it starts by itself at that time).
    if on() then say("Ja està en marxa.")
    elseif C.eventStart and time() < C.eventStart then
      say("El bingo comença el " .. date("%d/%m a les %H:%M", C.eventStart) .. ". Començarà sol a aquella hora.")
    else DB.stopped = nil; startEvent() end
  elseif cmd == "stop" then
    DB.active, DB.stopped = false, true
    renderTracker()
    say("Seguiment aturat.")
  elseif cmd == "foto" or cmd == "proof" then
    -- "/bingo foto pub cadira 3": a tile ID as first word goes on the panel.
    local first, after = rest:match("^(%S+)%s*(.-)$")
    if first and contains(C.boardIds, first:lower()) then
      proof("manual", after ~= "" and after or "Captura manual", nil, first:lower())
    else
      proof("manual", rest ~= "" and rest or "Captura manual")
    end
  elseif cmd == "log" then
    showLog()
  elseif cmd == "captures" then
    showShotsPath()
  elseif cmd == "panell" or cmd == "tracker" then
    if rest == "reset" then
      DB.trackPos, DB.proofPos, DB.boardPos, DB.mmAngle = nil, nil, nil, nil
      tr:ClearAllPoints(); tr:SetPoint("TOPRIGHT", -240, -200)
      ov:ClearAllPoints(); ov:SetPoint("TOP", 0, -40)
      board:ClearAllPoints(); board:SetPoint("CENTER")
      placeMinimapButton()
      say("Panells i botó tornats al lloc inicial.")
    else
      DB.hideTracker = not DB.hideTracker or nil
      renderTracker()
      say(DB.hideTracker and "Panell de progrés amagat." or "Panell de progrés visible (arrossega'l per moure'l).")
    end
  elseif cmd == "" or cmd == "tauler" or cmd == "board" then
    toggleBoard()  -- plain /bingo opens (or closes) the board panel
  elseif cmd == "boto" or cmd == "botó" then
    DB.hideMinimap = not DB.hideMinimap or nil
    mm:SetShown(not DB.hideMinimap)
    say(DB.hideMinimap and "Botó del minimapa amagat (/bingo boto per tornar-lo a posar)." or "Botó del minimapa visible.")
  elseif cmd == "npc" then
    -- The target's NPC ID, to check whether a creature counts as a murloc.
    local guid, name = plain(UnitGUID("target")), plain(UnitName("target"))
    local id = npcIDFromGUID(guid)
    if not id then say("Selecciona una criatura."); return end
    local murloc = anyMatch(name, C.murlocPatterns) or murlocIDs[id]
    say(("%s · ID %d · %s"):format(name or "?", id, murloc and "compta com a múrloc" or "no compta com a múrloc"))
  elseif cmd == "gremi" then
    DB.noGuildAnnounce = not DB.noGuildAnnounce or nil
    say(DB.noGuildAnnounce and "Ja no s'anuncien les tasques completades al gremi."
      or "Les tasques completades s'anuncien al gremi.")
  elseif cmd == "demo" then
    showDemoBoard()
  elseif cmd == "so" or cmd == "sound" then
    DB.mute = not DB.mute or nil
    say(DB.mute and "Sons del bingo desactivats." or "Sons del bingo activats.")
    if not DB.mute then playStepSound() end  -- the tier sounds stay a surprise
  elseif cmd == "cadires" then
    DB.sitDebug = not DB.sitDebug or nil
    say(DB.sitDebug and "Explicaré cada intent de seure al xat." or "Ja no explico els intents de seure.")
  elseif cmd == "sonda" then
    toggleProbe()
  elseif cmd == "test" then
    local _, fnName = findScreenshotFn()
    say("Funció de captura: " .. (fnName or "cap (caldrà Impr Pant)"))
    proof("selftest", "Si veus aquest panell a la captura, tot funciona.")
  elseif cmd == "set" then
    ns.admin.command(rest)
  elseif cmd == "reset" and rest == "confirmo" then
    AlmogaversBingoDB = nil
    ReloadUI()
  else
    status()
    say("Ordres: /bingo (tauler) · ajuda · start · stop · foto [id] <text> · captures · log · panell [reset] · boto · so · gremi · npc · test · reset confirmo")
  end
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------
local handlers = {
  PLAYER_TARGET_CHANGED = function() cacheUnit("target") end,
  UPDATE_MOUSEOVER_UNIT = function() cacheUnit("mouseover") end,
  NAME_PLATE_UNIT_ADDED = function(unit) cacheUnit(unit) end,
  NAME_PLATE_UNIT_REMOVED = checkDeath,
  UNIT_HEALTH = onUnitHealth,
  CHAT_MSG_COMBAT_XP_GAIN = onXPMessage,
  CHAT_MSG_LOOT = onLootMessage,
  CHAT_MSG_SAY = onChatCatalan("diu"),
  CHAT_MSG_YELL = onChatCatalan("crida"),
  CHAT_MSG_WHISPER = onChatCatalan("xiuxiueja"),
  GUILD_ROSTER_UPDATE = onGuildRoster,
  ZONE_CHANGED = onZoneChanged,
  ZONE_CHANGED_INDOORS = onZoneChanged,
  ZONE_CHANGED_NEW_AREA = onZoneChanged,
  GUILDBANKFRAME_OPENED = function() onGuildBank(true) end,
  GUILDBANKFRAME_CLOSED = function() onGuildBank(false) end,
  PLAYER_INTERACTION_MANAGER_FRAME_SHOW = onInteractionShow,
  PLAYER_INTERACTION_MANAGER_FRAME_HIDE = onInteractionHide,
  BAG_UPDATE_DELAYED = onBagsChanged,
  CURRENCY_DISPLAY_UPDATE = onCurrencyChanged,
  CHAT_MSG_TEXT_EMOTE = onTextEmote,
  GLOBAL_MOUSE_UP = onWorldClick,
  PLAYER_STARTED_MOVING = onWalk,
  LOOT_READY = onLootReady,
  GET_ITEM_INFO_RECEIVED = function(itemID) if boe.unknown[itemID] then boe.check() end end,
  ENCOUNTER_END = onEncounterEnd,
  INSTANCE_ENCOUNTER_ENGAGE_UNIT = onBossFrames,
  QUEST_TURNED_IN = onQuestTurnedIn,
  PLAYER_PVP_KILLS_CHANGED = onHonorChanged,
  PLAYER_ENTERING_WORLD = ns.hk.onEnterWorld,
  SKILL_LINES_CHANGED = onSkillsChanged,
  PLAYER_LEVEL_UP = onLevelUp,
  TRADE_SKILL_SHOW = function() ns.tradeSkillOpen = true end,
  TRADE_SKILL_CLOSE = function() ns.tradeSkillOpen = false end,
  SCREENSHOT_SUCCEEDED = function()
    if shotPending then shotPending = false; say("Captura desada a la carpeta Screenshots.") end
  end,
  SCREENSHOT_FAILED = function()
    if shotPending then shotPending = false; say("|cffff6060La captura ha fallat.|r Prem Impr Pant.") end
  end,
}

-- Block list (Config.blocked): people the organizers don't want using the addon. Entries are hashes
-- of a BattleTag or character name (scripts/block-entry.js makes them), so other players can't read
-- who is on it. A blocked player sees the reason and the addon switches itself off.
block = {}
block.hash = tagHash
function block.find()
  local list = C.blocked or {}
  local tag = battleTag()
  return (tag and list[block.hash(tag)]) or (me and list[block.hash(me)])
end
function block.apply(reason)
  if block.reason then return end
  block.reason = reason
  f:UnregisterAllEvents()
  if block.ticker then block.ticker:Cancel() end
  sitKeys:SetScript("OnKeyDown", nil)
  sitKeys:EnableKeyboard(false)
  for _, frame in ipairs({ tr, board, ov, mm }) do frame:Hide() end
  StaticPopupDialogs.ALMOGAVERS_BINGO_BLOCKED = {
    text = "Almogàvers Bingo\n\nNo pots fer servir aquest addon.\n\n%s",
    button1 = OKAY or "D'acord", timeout = 0, whileDead = true, hideOnEscape = true,
  }
  StaticPopup_Show("ALMOGAVERS_BINGO_BLOCKED", reason)
  say("|cffff6060No pots fer servir aquest addon:|r " .. reason)
end
-- Checked at login and again a little later: the BattleTag is only known once Battle.net connects.
function block.check()
  if block.reason then return true end
  local reason = block.find()
  if reason then block.apply(reason); return true end
end

-- Version check: each copy tells the guild its version (hidden addon channel). A newer version seen
-- = warn once to download it; an older one seen = answer (at most once a minute), so they learn too.
version = { prefix = "AlmoBingo", warned = false, lastReply = 0 }
function version.mine()
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  return (get and get(ADDON, "Version")) or "0"
end
-- Is a newer than b? ("1.10" > "1.9")
function version.newer(a, b)
  local pa, pb = {}, {}
  for n in a:gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
  for n in b:gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
  for i = 1, math.max(#pa, #pb) do
    local x, y = pa[i] or 0, pb[i] or 0
    if x ~= y then return x > y end
  end
  return false
end
function version.send()
  if not (IsInGuild and IsInGuild() and C_ChatInfo and C_ChatInfo.SendAddonMessage) then return end
  pcall(C_ChatInfo.SendAddonMessage, version.prefix, "V;" .. version.mine(), "GUILD")
end
function version.onMessage(prefix, text)
  if prefix ~= version.prefix or type(text) ~= "string" then return end
  local theirs = text:match("^V;(.+)$")
  if not theirs then return end
  local mine = version.mine()
  if version.newer(theirs, mine) and not version.warned then
    version.warned = true
    local msg = "Hi ha una versió nova de l'addon (" .. theirs .. "; tu tens la " .. mine
      .. "). Descarrega-la del canal del bingo a Discord."
    say("|cffff9a5a" .. msg .. "|r")
    StaticPopupDialogs.ALMOGAVERS_BINGO_UPDATE = {
      text = "Almogàvers Bingo\n\n%s", button1 = OKAY or "D'acord", timeout = 0, whileDead = true, hideOnEscape = true,
    }
    StaticPopup_Show("ALMOGAVERS_BINGO_UPDATE", msg)
  elseif version.newer(mine, theirs) and GetTime() - version.lastReply > 60 then
    version.lastReply = GetTime()
    C_Timer.After(1 + math.random() * 4, version.send)
  end
end

-- Registered here: the handlers table above is built before `version` exists.
-- /bingo set <tasca> <BattleTag o personatge> <número>: organizers correct someone's count. It goes
-- over the hidden guild channel; the copy with that BattleTag (or character) applies it and answers.
-- Only characters in Config.organizers are obeyed. Kept in ns, not locals: the main chunk is near
-- Lua's 200-local limit.
ns.admin = {}
-- Character names in this client have two words ("Urpael Shadowmane"), but some places give only
-- the first: two names match when equal, or when one is the other's first word. Realm left out.
function ns.admin.sameName(a, b)
  a, b = (shortName(a or "") or ""):lower(), (shortName(b or "") or ""):lower()
  if a == "" or b == "" then return false end
  return a == b or a:match("^%S+") == b or b:match("^%S+") == a
end
function ns.admin.isOrganizer(name)
  for _, o in ipairs(C.organizers or {}) do
    if ns.admin.sameName(o, name) then return true end
  end
  return false
end
-- Counters rebuilt from other things (distinct names, chairs, levels): set keeps an offset on top.
ns.admin.offsetKeys = { hugs = true, waves = true, catalans = true, recipes1 = true, recipes2 = true,
  chairs = true, levels = true }
function ns.admin.rowName(row)
  local tile = tileById[row.id] or {}
  return row.name or tile.name or row.id
end
-- The board row a name, counter key or tile ID points to; or nil and why.
function ns.admin.findRow(what)
  local q, byId, noCounter = what:lower(), {}, false
  for _, row in ipairs(C.progress) do
    local name = ns.admin.rowName(row):lower()
    if row.key then
      if name == q or row.key:lower() == q then return row end
      if row.id == q then byId[#byId + 1] = row end
    elseif name == q or row.id == q then
      noCounter = true
    end
  end
  if #byId == 1 then return byId[1] end
  if #byId > 1 then
    local keys = {}
    for _, r in ipairs(byId) do keys[#keys + 1] = r.key end
    return nil, "Aquesta tasca té més d'un comptador: fes servir " .. table.concat(keys, " o ") .. "."
  end
  if noCounter then return nil, "Aquesta tasca no té comptador (es compta des del joc o amb captures)." end
  return nil, "No conec la tasca \"" .. what .. "\". Fes servir el nom del tauler o l'ID (p. ex. hug)."
end
function ns.admin.command(rest)
  if not ns.admin.isOrganizer(me) then say("Només els organitzadors poden fer servir /bingo set."); return end
  local usage = "Ús: /bingo set <tasca> <BattleTag o personatge> <número>. P. ex.: /bingo set Abraçada fúnebre Nom#1234 3"
  -- Words, quotes dropped; the number is the last one. Tile and player can come in either order:
  -- the tile is whichever end of the remaining words names one (the longest that does).
  local words = {}
  for w in rest:gsub('"', " "):gmatch("%S+") do words[#words + 1] = w end  -- not ': "Bosses d'instància"
  local value = tonumber(words[#words] or "")
  if not value or #words < 3 then say(usage); return end
  local n = #words - 1
  local row, who, err
  for i = n - 1, 1, -1 do
    local r, e = ns.admin.findRow(table.concat(words, " ", 1, i))
    if r then row, who = r, table.concat(words, " ", i + 1, n); break end
    r = ns.admin.findRow(table.concat(words, " ", n - i + 1, n))
    if r then row, who = r, table.concat(words, " ", 1, n - i); break end
    if i == 1 then err = e end
  end
  if not row then say((err or "No conec aquesta tasca.") .. " " .. usage); return end
  if not (IsInGuild and IsInGuild() and C_ChatInfo and C_ChatInfo.SendAddonMessage) then
    say("Cal ser al gremi."); return
  end
  local id = tostring(math.random(100000, 999999))
  local text = ns.admin.rowName(row) .. " de " .. who .. " a " .. value
  ns.admin.pending = { id = id, text = text }
  ns.admin.echo = nil
  pcall(C_ChatInfo.SendAddonMessage, version.prefix, table.concat({ "S", id, row.key, value, who }, ";"), "GUILD")
  say("Enviat: " .. text .. ". Esperant resposta...")
  C_Timer.After(6, function()
    if ns.admin.pending and ns.admin.pending.id == id then
      ns.admin.pending = nil
      -- Our own message comes back to us on the guild channel, with our name as the others see it.
      local echo = ns.admin.echo
      say("|cffff9a5aNingú ha respost.|r " .. who .. " ha d'estar connectat, al gremi i amb l'addon 1.9 o més nou."
        .. (echo and (" (Al canal ocult surts com a \"" .. echo .. "\".)") or " (El missatge no t'ha tornat ni a tu.)"))
    end
  end)
end
function ns.admin.apply(key, value)
  if key == "fly" then
    DB.flySeconds = value * 60 + (DB.flySeconds or 0) % 60
  elseif ns.admin.offsetKeys[key] then
    DB.adjust[key] = value - ((DB.counts[key] or 0) - (DB.adjust[key] or 0))
  end
  DB.counts[key] = value
  renderTracker()
  if board:IsShown() then renderBoard() end
end
function ns.admin.onMessage(prefix, text, channel, sender)
  if prefix ~= version.prefix or type(text) ~= "string" or not DB then return end
  local kind, id, a, b, c = strsplit(";", text)
  if kind == "S" and ns.admin.pending and ns.admin.pending.id == id then ns.admin.echo = sender end
  if kind == "S" and ns.admin.isOrganizer(sender) then
    local key, value, who = a, tonumber(b), c
    if not (key and value and who) then return end
    local tag = battleTag()
    local mine = (tag and tag:lower() == who:lower()) or ns.admin.sameName(me, who)
    if not mine then return end
    local row
    for _, r in ipairs(C.progress) do if r.key == key then row = r end end
    if not row then return end
    ns.admin.apply(key, value)
    say(shortName(sender) .. " (organitzador) ha posat " .. ns.admin.rowName(row) .. " a " .. value .. ".")
    -- Answer on the guild channel: a whisper to a two-word name may not arrive. The id says whose it is.
    pcall(C_ChatInfo.SendAddonMessage, version.prefix, table.concat({ "A", id, me .. myRealm }, ";"), "GUILD")
  elseif kind == "A" and ns.admin.pending and ns.admin.pending.id == id then
    say("Fet: " .. ns.admin.pending.text .. " (" .. (a or "?") .. ").")
    ns.admin.pending = nil
  end
end
handlers.CHAT_MSG_ADDON = function(...)
  version.onMessage(...)
  ns.admin.onMessage(...)
end

f:SetScript("OnEvent", function(_, event, ...)
  if event == "PLAYER_LOGIN" then
    me = UnitName("player")
    -- Some clients return an empty realm name; try each source and keep the first that has one.
    local realm
    for _, fn in ipairs({ GetNormalizedRealmName, GetRealmName, function() return select(2, UnitFullName("player")) end }) do
      local ok, v = pcall(fn)
      if ok and type(v) == "string" and v ~= "" then realm = v; break end
    end
    myRealm = realm and ("-" .. realm) or ""
    myFaction, myGUID = UnitFactionGroup("player"), UnitGUID("player")
    if block.check() then return end
    C_Timer.After(5, block.check)
    C_Timer.After(20, block.check)
    AlmogaversBingoDB = AlmogaversBingoDB or {}
    DB = AlmogaversBingoDB
    DB.counts, DB.done, DB.seen = DB.counts or {}, DB.done or {}, DB.seen or {}
    DB.adjust = DB.adjust or {}  -- offsets from /bingo set
    DB.log, DB.chars = DB.log or {}, DB.chars or {}
    DB.chars[me .. myRealm] = DB.chars[me .. myRealm] or {}
    CH = DB.chars[me .. myRealm]
    CH.crafted = CH.crafted or {}
    initMessages()
    restorePos(tr, "trackPos")
    restorePos(ov, "proofPos")
    restorePos(board, "boardPos")
    -- Up to 1.10 herbs and ore were counted apart: add them up once. Tiers either one had reached
    -- stay marked, so they aren't announced again.
    if not DB.counts.nodes and (DB.counts.herbs or DB.counts.ore) then
      DB.counts.nodes = (DB.counts.herbs or 0) + (DB.counts.ore or 0)
      for i in ipairs(T.gather.tiers) do
        local h, o = tonumber(DB.done["herbs:" .. i]) or 0, tonumber(DB.done["ore:" .. i]) or 0
        if h > 0 or o > 0 then DB.done["nodes:" .. i] = math.max(h, o) end
      end
      if DB.lastTrack and DB.lastTrack.tile == "gather" then DB.lastTrack = nil end
    end
    -- Counts kept by older versions only as sets or seconds.
    for set, values in pairs(DB.seen) do
      local n = 0
      for _ in pairs(values) do n = n + 1 end
      DB.counts[set] = n + (DB.adjust[set] or 0)
    end
    DB.counts.fly = floor((DB.flySeconds or 0) / 60)
    if not DB.counts.dropRank and (DB.counts["proof:worlddrop"] or 0) > 0 then DB.counts.dropRank = 1 end
    DB.counts.chairs = 0
    for set, values in pairs(DB.seen) do
      if set:find("^chairs:") then
        local n = 0
        for _ in pairs(values) do n = n + 1 end
        if n > DB.counts.chairs then DB.counts.chairs = n end
      end
    end
    DB.counts.chairs = DB.counts.chairs + (DB.adjust.chairs or 0)
    placeMinimapButton()
    mm:SetShown(not DB.hideMinimap)
    watchSitKeys()
    if CH.base and CH.base.level then CH.levels = UnitLevel("player") - CH.base.level end
    totalLevels()
    if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
    C_Timer.After(3, function() pcall(onZoneChanged) end)  -- already standing in Lordaeron
    renderTracker()
    for ev in pairs(handlers) do pcall(f.RegisterEvent, f, ev) end
    if DoEmote then hooksecurefunc("DoEmote", onEmote) end
    if C_ChatInfo and C_ChatInfo.PerformEmote then hooksecurefunc(C_ChatInfo, "PerformEmote", onEmote) end
    block.ticker = C_Timer.NewTicker(1, tick)
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
      pcall(C_ChatInfo.RegisterAddonMessagePrefix, version.prefix)
    end
    C_Timer.After(10, version.send)
    say(on() and "Seguint les fites del bingo. /bingo per veure l'estat."
      or "Carregat. Escriu /bingo start quan comenci l'esdeveniment.")
    return
  end
  local h = handlers[event]
  if not h then return end
  pcall(h, ...)  -- a failing handler stays quiet and doesn't stop the others
end)
f:RegisterEvent("PLAYER_LOGIN")
