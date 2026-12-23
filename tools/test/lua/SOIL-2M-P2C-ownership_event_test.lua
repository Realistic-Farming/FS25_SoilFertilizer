-- SOIL-2M-P2C-ownership_event_test.lua: 2 m Phase 2, slice C - the REAL ownership event must reach the
-- fine-grid permission revision (QUEUE-20261130-BRIAN-SOIL-2M-P2C-GEORGE-GATE, George's correction 3).
-- This is a source gate; a green result does not activate the C/D/E consumer.
--
-- THE GAP, READ FROM THE SHIPPED SOURCE (src/SoilFertilitySystem.lua, onFieldOwnershipChanged):
--   * A SALE (farmId nil or 0) returns after _removeFromActiveSet and clearFieldFromLayers, before the
--     cache invalidation the acquisition path runs, and it calls nothing on the fine-grid store.
--   * An ACQUISITION invalidates the field's cached polygon and the parcel-union cache, and calls nothing
--     on the fine-grid store either.
--   * The NPC-managed release returns even earlier.
-- Nothing in the shipped tree calls SoilFineGrid.notePermissionChange or any membership revision, so a
-- receipt that decided under one owner would still be accepted after a sale or a purchase: the permission
-- revision its token binds could never move. Parcel ownership is NOT field membership, so the fix is a
-- PERMISSION revision on every live ownership change and never a membership drop (a drop would erase the
-- whole mask for every field, because the registry has one sidecar).
--
-- THE CONTRACT THIS FILE FIXES (the seam name is one of the open decisions for review)
--   A live ownership change reaches the system's SoilFineGrid registry, `system.fineGridRegistry` (nil on a
--   client and before slice C), through SoilFineGrid.notePermissionChange(registry, farmlandId):
--     K1 a sale, K2 a purchase, K3 an NPC-managed release, K4 a farm to farm transfer each move the
--        permission revision; K11 EVERY change moves it, not only the first; K8 the registry is read at
--        call time, so a registry replaced by a reload is the one that moves.
--     K10 the change moves NO membership version, generation or stored value: ownership is not membership.
--     K5 with no registry nothing raises and the existing behaviour is untouched; K6 and K7 the existing
--        active-set, layer-clear and record behaviour is untouched; K9 a load (loadFromSavegame true) is
--        skipped by the hook and moves nothing.
--
-- HOW THE RED IS BUILT (never the model's direct call)
--   * The world is the SF-1031 world: the real SoilFertilitySystem:scanFields built the records, a model of
--     the engine's FarmlandManager:setLandOwnership publishes through a model of the engine's MessageCenter
--     to the subscription the REAL HookManager:installOwnershipHook made, and that reaches the REAL
--     SoilFertilitySystem:onFieldOwnershipChanged. Nothing here calls the hook or the store by hand.
--   * REAL rows run the shipped function unmodified: K1 K2 K3 K4 K8 K11 are RED today, K5 K6 K7 K9 K10
--     (the behaviour that must not change) are GREEN today.
--   * MODEL rows run a reference hook (the shipped function, preceded by the one registry call) and are
--     all GREEN, so the contract is satisfiable and the store call it needs exists.
--   * FAULT rows run single-fault hooks. Each must fail EXACTLY the cases it names (no more, no fewer),
--     and the one positive control (a load) is the only case no fault can reach, because the hook manager
--     skips a load before the system is called.
--
-- The 2M-P2CDE-ACTIVATION barrier stands: no consumer is wired. This file reads the shipped hook and the
-- accepted store only. Measurement regime: fengari (Lua 5.3 in JavaScript), no engine, no multiplayer
-- transport; the engine's own FarmlandStateEvent routing is read in the design, not run here.
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua, src/NpcSoilBridge.lua, src/hooks/HookManager.lua, src/grid/SoilFineGrid.lua

local FG = SoilFineGrid

local saved = {
  mc = g_messageCenter, mt = MessageType, flm = g_farmlandManager, fm = g_fieldManager,
  sfm = g_SoilFertilityManager, server = g_server, mdi = g_currentMission.missionDynamicInfo,
  npc = g_currentMission.npcFavorSystem, logErr = SoilLogger.error, inv = AuthorityDisposition,
}

MessageType = MessageType or {}
MessageType.FARMLAND_OWNER_CHANGED = MessageType.FARMLAND_OWNER_CHANGED or "FARMLAND_OWNER_CHANGED"
local OWNER_CHANGED = MessageType.FARMLAND_OWNER_CHANGED

-- ---------------------------------------------------------------------------------------------
-- The stub inventory: the SAME global the store's registry reads. A SUBSET of the real inventory,
-- the predicate copied; the Node gate compares each row to the real inventory row of the same name.
-- ---------------------------------------------------------------------------------------------
local function invRow(name, kind, disposition) return { name = name, kind = kind, disposition = disposition } end
local STUB_ROWS = {
  invRow("nitrogen", "layer", "fine-authority"), invRow("phosphorus", "layer", "fine-authority"),
  invRow("potassium", "layer", "fine-authority"), invRow("pH", "layer", "fine-authority"),
  invRow("pestPressure", "layer", "fine-authority"), invRow("diseasePressure", "layer", "fine-authority"),
  invRow("zoneData", "zone", "derived-view"), invRow("cd15", "record", "fine-authority"),
  invRow("fieldScalars", "scalar", "derived-view"), invRow("nativeWeedMap", "native-map", "native-authority"),
}
AuthorityDisposition = {
  rows = STUB_ROWS,
  getsFineGridStore = function(row)
    return type(row) == "table" and row.kind == "layer" and row.disposition == "fine-authority"
  end,
}

-- ---------------------------------------------------------------------------------------------
-- Engine model: MessageCenter (MessageCenter.lua, FS25 decompile), as in SF-1031. A targeted
-- subscriber is called as callback(target, ...).
-- ---------------------------------------------------------------------------------------------
local function newMessageCenter()
  local mc = { subscribers = {} }
  function mc:subscribe(messageType, callback, callbackTarget, argument, isOneShot)
    if messageType == nil or callback == nil then return end
    local subscribers = self.subscribers[messageType]
    if subscribers == nil then
      subscribers = {}
      self.subscribers[messageType] = subscribers
    end
    table.insert(subscribers, {
      callback = callback, callbackTarget = callbackTarget,
      argument = argument, isOneShot = isOneShot == true,
    })
  end
  function mc:unsubscribeAll(callbackTarget)
    for k, subscribers in pairs(self.subscribers) do
      for i = #subscribers, 1, -1 do
        if subscribers[i].callbackTarget == callbackTarget then table.remove(subscribers, i) end
      end
      if #subscribers == 0 then self.subscribers[k] = nil end
    end
  end
  function mc:publish(messageType, ...)
    local subscribers = self.subscribers[messageType]
    if subscribers == nil then return end
    local i = 1
    while true do
      local info = subscribers[i]
      if info == nil then break end
      if info.callbackTarget == nil then
        if info.argument == nil then info.callback(...) else info.callback(info.argument, ...) end
      elseif info.argument == nil then
        info.callback(info.callbackTarget, ...)
      else
        info.callback(info.callbackTarget, info.argument, ...)
      end
      if info.isOneShot then table.remove(subscribers, i) else i = i + 1 end
    end
  end
  return mc
end

-- Engine model: FarmlandManager (economy/FarmlandManager.lua, FS25 decompile), as in SF-1031.
local NO_OWNER = 0
local NOT_BUYABLE = 255
local function newFarmlandManager(ids)
  local flm = { farmlands = {}, farmlandMapping = {} }
  for _, id in ipairs(ids) do flm.farmlands[id] = { id = id, areaInHa = 2.0 } end
  function flm:getFarmlandById(id) return self.farmlands[id] end
  function flm:getIsValidFarmlandId(id)
    if id == nil or id == 0 or id < 0 then return false end
    return self:getFarmlandById(id) ~= nil
  end
  function flm:getFarmlandOwner(id)
    if id == nil or self.farmlandMapping[id] == nil then return NO_OWNER end
    return self.farmlandMapping[id]
  end
  function flm:setLandOwnership(farmlandId, farmId, loadFromSavegame)
    if not self:getIsValidFarmlandId(farmlandId) then return false end
    if farmId == nil or farmId < NO_OWNER or farmId == NOT_BUYABLE then return false end
    local farmland = self:getFarmlandById(farmlandId)
    if farmland == nil then return false end
    if loadFromSavegame == nil then loadFromSavegame = false end
    self.farmlandMapping[farmlandId] = farmId
    g_messageCenter:publish(MessageType.FARMLAND_OWNER_CHANGED, farmlandId, farmId, loadFromSavegame)
    return true
  end
  return flm
end

-- ---------------------------------------------------------------------------------------------
-- The world: the SF-1031 world (records from the real scanFields, ownership from the savegame) plus
-- a REAL fine-grid registry on the system's seam.
-- ---------------------------------------------------------------------------------------------
local GEOM = FG.resolveGeometry(2048)

local function newRegistry()
  local reg, why = FG.newAuthorityStores(GEOM, STUB_ROWS)
  if reg == nil then error("fixture: no registry (" .. tostring(why) .. ")") end
  return reg
end

local function newSystem()
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings = { enabled = true }
  s.fieldData = {}
  s.genesisActive = false
  s.genesisSeed = 0
  s.fieldsScanPending = false
  s.scanRetryTimer = 0
  s.scanRetryAttempts = 0
  s.activeFieldIds = {}
  s._activeFieldList = {}
  s._activeListDirty = false
  s.cleared = {}
  s.layerSystem = {
    available = true,
    readFieldFromLayers = function() return true end,
    writeFieldToLayers = function() end,
    clearFieldFromLayers = function(_, fieldId) s.cleared[#s.cleared + 1] = fieldId end,
  }
  return s
end

-- farmlands 7, 8 and 9; 9 is owned by farm 1 in the savegame. o.hook is a factory for a hook variant
-- (nil runs the shipped function); o.registry == false builds a system with no registry (a client).
local function newWorld(o)
  o = o or {}
  local w = { errors = {} }
  SoilLogger.error = function(fmt, ...) w.errors[#w.errors + 1] = string.format(fmt, ...) end
  g_messageCenter = newMessageCenter()
  g_farmlandManager = newFarmlandManager({ 7, 8, 9 })
  g_fieldManager = { fields = {} }
  for _, id in ipairs({ 7, 8, 9 }) do
    g_fieldManager.fields[#g_fieldManager.fields + 1] = { farmland = g_farmlandManager.farmlands[id], areaHa = 2.0 }
  end
  g_currentMission.npcFavorSystem = nil
  local sys = newSystem()
  g_SoilFertilityManager = { settings = { enabled = true }, soilSystem = sys }
  g_farmlandManager:setLandOwnership(9, 1, true)
  g_server = {}
  g_currentMission.missionDynamicInfo = { isMultiplayer = false }
  sys:scanFields()
  if o.registry ~= false then
    w.reg = newRegistry()
    sys.fineGridRegistry = w.reg
  end
  if o.hook ~= nil then sys.onFieldOwnershipChanged = o.hook() end
  local hm = HookManager.new()
  w.installed = hm:installOwnershipHook()
  w.sys, w.hm = sys, hm
  return w
end

local function isActive(sys, id) return sys.activeFieldIds[id] == true end
local function perm(w) return FG.permissionRevision(w.reg) end

-- ---------------------------------------------------------------------------------------------
-- The hook variants. ORIG is the shipped function, captured before any instance override. A variant
-- is a FACTORY (one fresh closure per world), and it shadows the method on the instance only.
-- A variant never calls ORIG directly: shipped() runs it with the registry seam blinded, so a variant
-- is exactly ONE fault, and stays so after the production fix has landed (the fix must tolerate an
-- absent registry, which K5 pins).
-- ---------------------------------------------------------------------------------------------
local ORIG = SoilFertilitySystem.onFieldOwnershipChanged
local HOOKS = {}

local function shipped(self, fieldId, farmlandId, farmId)
  local seam = self.fineGridRegistry
  self.fineGridRegistry = nil
  local ok, err = pcall(ORIG, self, fieldId, farmlandId, farmId)
  self.fineGridRegistry = seam
  if not ok then error(err, 0) end
end

HOOKS.reference = function()
  return function(self, fieldId, farmlandId, farmId)
    if self.fineGridRegistry ~= nil then FG.notePermissionChange(self.fineGridRegistry, farmlandId) end
    return shipped(self, fieldId, farmlandId, farmId)
  end
end
HOOKS.noBump = function()
  return function(self, fieldId, farmlandId, farmId) return shipped(self, fieldId, farmlandId, farmId) end
end
HOOKS.saleSkipped = function()
  return function(self, fieldId, farmlandId, farmId)
    if self.fineGridRegistry ~= nil and farmId ~= nil and farmId ~= 0 then FG.notePermissionChange(self.fineGridRegistry, farmlandId) end
    return shipped(self, fieldId, farmlandId, farmId)
  end
end
HOOKS.acquisitionSkipped = function()
  return function(self, fieldId, farmlandId, farmId)
    if self.fineGridRegistry ~= nil and (farmId == nil or farmId == 0) then FG.notePermissionChange(self.fineGridRegistry, farmlandId) end
    return shipped(self, fieldId, farmlandId, farmId)
  end
end
HOOKS.npcSkipped = function()
  return function(self, fieldId, farmlandId, farmId)
    if self.fineGridRegistry ~= nil and NpcSoilBridge:isNPCManaged(fieldId) ~= true then FG.notePermissionChange(self.fineGridRegistry, farmlandId) end
    return shipped(self, fieldId, farmlandId, farmId)
  end
end
HOOKS.farmIdAsFarmland = function()
  return function(self, fieldId, farmlandId, farmId)
    if self.fineGridRegistry ~= nil then FG.notePermissionChange(self.fineGridRegistry, farmId) end
    return shipped(self, fieldId, farmlandId, farmId)
  end
end
HOOKS.unguarded = function()
  return function(self, fieldId, farmlandId, farmId)
    assert(FG.notePermissionChange(self.fineGridRegistry, farmlandId))
    return shipped(self, fieldId, farmlandId, farmId)
  end
end
HOOKS.clobbersOriginal = function()
  return function(self, fieldId, farmlandId, farmId)
    if self.fineGridRegistry ~= nil then FG.notePermissionChange(self.fineGridRegistry, farmlandId) end
  end
end
HOOKS.invalidatesMembership = function()
  return function(self, fieldId, farmlandId, farmId)
    if self.fineGridRegistry ~= nil then
      FG.notePermissionChange(self.fineGridRegistry, farmlandId)
      FG.invalidateMembershipAll(self.fineGridRegistry, "geometry")
    end
    return shipped(self, fieldId, farmlandId, farmId)
  end
end
HOOKS.capturedRegistry = function()
  local bound
  return function(self, fieldId, farmlandId, farmId)
    if bound == nil then bound = self.fineGridRegistry end
    if bound ~= nil then FG.notePermissionChange(bound, farmlandId) end
    return shipped(self, fieldId, farmlandId, farmId)
  end
end
HOOKS.bumpOnce = function()
  local done = false
  return function(self, fieldId, farmlandId, farmId)
    if not done and self.fineGridRegistry ~= nil then
      done = true
      FG.notePermissionChange(self.fineGridRegistry, farmlandId)
    end
    return shipped(self, fieldId, farmlandId, farmId)
  end
end

-- ---------------------------------------------------------------------------------------------
-- The cases. A case builds its own world, drives the engine model, and returns ok, why.
-- ---------------------------------------------------------------------------------------------
local KASES = {}
local function kase(id, fn) KASES[#KASES + 1] = { id = id, fn = fn } end

local function moved(w, before, what)
  if #w.errors > 0 then return false, "the hook raised: " .. w.errors[1] end
  local after = perm(w)
  if after > before then return true end
  return false, what .. " left the permission revision at " .. tostring(after) .. " (was " .. tostring(before) .. ")"
end

kase("K1-SALE", function(hook)
  local w = newWorld({ hook = hook })
  local before = perm(w)
  g_farmlandManager:setLandOwnership(9, NO_OWNER)
  return moved(w, before, "a sale")
end)

kase("K2-BUY", function(hook)
  local w = newWorld({ hook = hook })
  local before = perm(w)
  g_farmlandManager:setLandOwnership(7, 1)
  return moved(w, before, "a purchase")
end)

kase("K3-NPC-SALE", function(hook)
  local w = newWorld({ hook = hook })
  g_currentMission.npcFavorSystem = { isNPCManaged = function(_, id) return id == 9, (id == 9) and 3 or nil end }
  local before = perm(w)
  g_farmlandManager:setLandOwnership(9, NO_OWNER)
  local stillActive = isActive(w.sys, 9)
  g_currentMission.npcFavorSystem = nil
  if not stillActive then return false, "fixture: the NPC-managed field left the active set, so the early return was not the one reached" end
  return moved(w, before, "an NPC-managed release")
end)

kase("K4-TRANSFER", function(hook)
  local w = newWorld({ hook = hook })
  local before = perm(w)
  g_farmlandManager:setLandOwnership(9, 2)
  return moved(w, before, "a farm to farm transfer")
end)

kase("K5-NO-REGISTRY", function(hook)
  local w = newWorld({ hook = hook, registry = false })
  local record7 = w.sys.fieldData[7]
  g_farmlandManager:setLandOwnership(7, 1)
  g_farmlandManager:setLandOwnership(9, NO_OWNER)
  if #w.errors > 0 then return false, "the hook raised with no registry: " .. w.errors[1] end
  if not isActive(w.sys, 7) then return false, "a purchase no longer joins the active set when there is no registry" end
  if isActive(w.sys, 9) then return false, "a sale no longer leaves the active set when there is no registry" end
  if w.sys.fieldData[7] ~= record7 then return false, "the record was replaced" end
  return true
end)

kase("K6-SALE-BEHAVIOUR", function(hook)
  local w = newWorld({ hook = hook })
  local record9 = w.sys.fieldData[9]
  local n9 = record9.nitrogen
  g_farmlandManager:setLandOwnership(9, NO_OWNER)
  if #w.errors > 0 then return false, "the hook raised: " .. w.errors[1] end
  if isActive(w.sys, 9) then return false, "the sold field is still in the active set" end
  if table.concat(w.sys.cleared, ",") ~= "9" then return false, "its layer colours were not cleared (" .. table.concat(w.sys.cleared, ",") .. ")" end
  if w.sys.fieldData[9] ~= record9 or record9.nitrogen ~= n9 then return false, "its soil data was not kept" end
  return true
end)

kase("K7-BUY-BEHAVIOUR", function(hook)
  local w = newWorld({ hook = hook })
  local record7 = w.sys.fieldData[7]
  w.sys._activeListDirty = false
  g_farmlandManager:setLandOwnership(7, 1)
  if #w.errors > 0 then return false, "the hook raised: " .. w.errors[1] end
  if not isActive(w.sys, 7) then return false, "the bought field did not join the active set" end
  if w.sys._activeListDirty ~= true then return false, "the batch list was not marked for rebuild" end
  if w.sys.fieldData[7] ~= record7 then return false, "the record was replaced" end
  return true
end)

kase("K8-REGISTRY-REPLACED", function(hook)
  local w = newWorld({ hook = hook })
  g_farmlandManager:setLandOwnership(9, NO_OWNER)
  local replaced = newRegistry()
  w.sys.fineGridRegistry = replaced
  w.reg = replaced
  local before = perm(w)
  g_farmlandManager:setLandOwnership(7, 1)
  return moved(w, before, "a purchase after the registry was replaced")
end)

kase("K9-LOAD-NO-REVISION", function(hook)
  local w = newWorld({ hook = hook })
  local before = perm(w)
  g_farmlandManager:setLandOwnership(7, 1, true)
  if #w.errors > 0 then return false, "the hook raised: " .. w.errors[1] end
  if perm(w) ~= before then return false, "a load moved the permission revision (" .. tostring(before) .. " to " .. tostring(perm(w)) .. ")" end
  if isActive(w.sys, 7) then return false, "a load joined the active set" end
  return true
end)

kase("K10-NOT-MEMBERSHIP", function(hook)
  local w = newWorld({ hook = hook })
  local s = w.reg.stores.nitrogen
  if not FG.setMembership(s, 100, 200, 9) then return false, "fixture: setMembership refused" end
  if not FG.set(s, 100, 200, 55, 9) then return false, "fixture: set refused" end
  local mv, mg = FG.membershipVersion(w.reg.sc), FG.membershipGeneration(w.reg.sc)
  g_farmlandManager:setLandOwnership(9, NO_OWNER)
  g_farmlandManager:setLandOwnership(7, 1)
  g_farmlandManager:setLandOwnership(9, 2)
  if #w.errors > 0 then return false, "the hook raised: " .. w.errors[1] end
  if FG.membershipVersion(w.reg.sc) ~= mv or FG.membershipGeneration(w.reg.sc) ~= mg then
    return false, "an ownership change moved the membership version or generation (" .. tostring(mv) .. "/" .. tostring(mg) .. " to " .. tostring(FG.membershipVersion(w.reg.sc)) .. "/" .. tostring(FG.membershipGeneration(w.reg.sc)) .. ")"
  end
  if FG.membershipOf(s, 100, 200) ~= 9 then return false, "the cell lost its field" end
  if FG.get(s, 100, 200) ~= 55 then return false, "the cell lost its value" end
  return true
end)

kase("K11-EACH-CHANGE-MOVES", function(hook)
  local w = newWorld({ hook = hook })
  local p0 = perm(w)
  g_farmlandManager:setLandOwnership(7, 1)
  local p1 = perm(w)
  g_farmlandManager:setLandOwnership(9, NO_OWNER)
  local p2 = perm(w)
  if #w.errors > 0 then return false, "the hook raised: " .. w.errors[1] end
  if not (p1 > p0) then return false, "the first change did not move it" end
  if not (p2 > p1) then return false, "the second change did not move it (" .. tostring(p1) .. " then " .. tostring(p2) .. ")" end
  return true
end)

local POSITIVE = { ["K9-LOAD-NO-REVISION"] = true }

local FAULTS = {
  { "noBump", { "K1-SALE", "K2-BUY", "K3-NPC-SALE", "K4-TRANSFER", "K8-REGISTRY-REPLACED", "K11-EACH-CHANGE-MOVES" } },
  { "saleSkipped", { "K1-SALE", "K3-NPC-SALE", "K11-EACH-CHANGE-MOVES" } },
  { "acquisitionSkipped", { "K2-BUY", "K4-TRANSFER", "K8-REGISTRY-REPLACED", "K11-EACH-CHANGE-MOVES" } },
  { "npcSkipped", { "K3-NPC-SALE" } },
  { "farmIdAsFarmland", { "K1-SALE", "K3-NPC-SALE", "K11-EACH-CHANGE-MOVES" } },
  { "unguarded", { "K5-NO-REGISTRY" } },
  { "clobbersOriginal", { "K5-NO-REGISTRY", "K6-SALE-BEHAVIOUR", "K7-BUY-BEHAVIOUR" } },
  { "invalidatesMembership", { "K10-NOT-MEMBERSHIP" } },
  { "capturedRegistry", { "K8-REGISTRY-REPLACED" } },
  { "bumpOnce", { "K8-REGISTRY-REPLACED", "K11-EACH-CHANGE-MOVES" } },
}

-- ---------------------------------------------------------------------------------------------
-- THE RUNNER
-- ---------------------------------------------------------------------------------------------
local function runCase(k, hook)
  local ok, a, b = pcall(k.fn, hook)
  if not ok then return { ok = false, crashed = true, why = "raised: " .. tostring(a) } end
  return { ok = a == true, crashed = false, why = b }
end

local function failedSet(hook)
  local set, crashed = {}, {}
  for _, k in ipairs(KASES) do
    local r = runCase(k, hook)
    if r.crashed then crashed[#crashed + 1] = k.id .. " " .. r.why
    elseif not r.ok then set[k.id] = true end
  end
  return set, crashed
end

local function listOf(set)
  local out = {}
  for _, k in ipairs(KASES) do if set[k.id] then out[#out + 1] = k.id end end
  return table.concat(out, ",")
end

-- C: controls that pass now
do
  local w = newWorld({})
  T.ok("2M-P2C-OWN-C-REAL-HOOK-IS-THE-SHIPPED-FUNCTION",
    type(ORIG) == "function" and rawget(w.sys, "onFieldOwnershipChanged") == nil
      and getmetatable(w.sys).__index.onFieldOwnershipChanged == ORIG,
    "the real pass must run the shipped onFieldOwnershipChanged with no instance override")
  local calls
  local probe = function()
    return function(self, fieldId, farmlandId, farmId)
      calls = (calls or "") .. tostring(fieldId) .. ":" .. tostring(farmlandId) .. ":" .. tostring(farmId) .. ";"
      return shipped(self, fieldId, farmlandId, farmId)
    end
  end
  local w2 = newWorld({ hook = probe })
  g_farmlandManager:setLandOwnership(9, NO_OWNER)
  T.eq("2M-P2C-OWN-C-DISPATCH-REACHES-THE-HOOK", calls, "9:9:0;")
  local subs = g_messageCenter.subscribers[OWNER_CHANGED] or {}
  T.ok("2M-P2C-OWN-C-SUBSCRIBED-BY-THE-REAL-HOOK-MANAGER", w2.installed == true and #subs == 1 and subs[1].callbackTarget == w2.hm,
    "the single subscription must be the real HookManager's, with the manager as its target")
  local w3 = newWorld({})
  T.ok("2M-P2C-OWN-C-REGISTRY-IS-REAL", FG.permissionRevision(w3.reg) == 0 and FG.notePermissionChange(w3.reg, 9) == true and FG.permissionRevision(w3.reg) == 1,
    "a fresh registry reads revision 0 and notePermissionChange moves it by exactly one")
  local nilR, whyR = FG.notePermissionChange(w3.reg, 0)
  T.ok("2M-P2C-OWN-C-A-FARM-ID-OF-ZERO-IS-REFUSED", nilR == nil and whyR == "FARMLAND_ID" and FG.permissionRevision(w3.reg) == 1,
    "notePermissionChange refuses farmland id 0, so a hook that passes the farm id on a sale moves nothing")
  T.ok("2M-P2C-OWN-C-STUB-IS-THE-CARRIER-SUBSET", #w3.reg.layers == 6 and w3.reg.layers[1] == "diseasePressure",
    "the registry built from the stub holds the six carrier layers")
end

-- REAL: the shipped function, unmodified
for _, k in ipairs(KASES) do
  local r = runCase(k, nil)
  T.ok("2M-P2C-OWN-REAL-" .. k.id, r.ok, r.why)
end

-- MODEL: the reference hook passes every case
for _, k in ipairs(KASES) do
  local r = runCase(k, HOOKS.reference)
  T.ok("2M-P2C-OWN-MODEL-" .. k.id, r.ok, r.why)
end

-- FAULT: each single-fault hook fails exactly the cases it names
local coveredBy = {}
for _, f in ipairs(FAULTS) do
  local name, designated = f[1], f[2]
  local want = {}
  for _, id in ipairs(designated) do want[id] = true; coveredBy[id] = true end
  local factory = HOOKS[name]
  if factory == nil then
    T.ok("2M-P2C-OWN-FAULT-" .. name, false, "no hook variant named " .. name)
  else
    local got, crashed = failedSet(factory)
    T.ok("2M-P2C-OWN-FAULT-" .. name, #crashed == 0 and listOf(got) == listOf(want),
      #crashed > 0 and ("a case crashed: " .. crashed[1]) or ("failed [" .. listOf(got) .. "] but names [" .. listOf(want) .. "]"))
  end
end

do
  local unreached = {}
  for _, k in ipairs(KASES) do
    if not POSITIVE[k.id] and not coveredBy[k.id] then unreached[#unreached + 1] = k.id end
  end
  T.ok("2M-P2C-OWN-EVERY-CASE-IS-FAILED-BY-A-FAULT", #unreached == 0,
    "cases no fault can fail (a vacuous pass): " .. table.concat(unreached, ","))
end

-- A non-nil live registry that refuses or throws cannot leave its old
-- permission revision available to the later receipt/controller. These are
-- source fault controls; the receipt implementation is still behind C/D/E.
do
  local original = FG.notePermissionChange
  for _, mode in ipairs({ "REFUSE", "THROW" }) do
    local w = newWorld({})
    local oldRevision = FG.permissionRevision(w.reg)
    if mode == "REFUSE" then
      FG.notePermissionChange = function() return nil, "INJECTED" end
    else
      FG.notePermissionChange = function() error("injected permission failure") end
    end
    local ok = pcall(function() g_farmlandManager:setLandOwnership(9, NO_OWNER) end)
    FG.notePermissionChange = original
    local state = FG.holdState(w.reg)
    T.ok("2M-P2C-OWN-FAULT-REGISTRY-" .. mode .. "-STICKY-HOLD",
      ok and w.reg.perm == oldRevision and state ~= nil and state.held == true
        and state.permission == true and FG.permissionRevision(w.reg) == nil,
      "a failed real ownership event must hide its stale permission revision behind a visible hold")
    local noted, why = FG.notePermissionChange(w.reg, 9)
    T.ok("2M-P2C-OWN-FAULT-REGISTRY-" .. mode .. "-NO-REUSE",
      noted == nil and why == "PERMISSION_HELD" and w.reg.perm == oldRevision,
      "later events must not silently clear the held stale authority")
    local replacement = newRegistry()
    T.ok("2M-P2C-OWN-FAULT-REGISTRY-" .. mode .. "-REPLACEMENT-IS-DISTINCT",
      replacement ~= w.reg and FG.permissionRevision(replacement) == 0
        and FG.holdState(replacement).held == false,
      "a new registry has a distinct runtime authority; old transient receipts must not replay")
  end
  FG.notePermissionChange = original
end

do
  local w = newWorld({})
  g_server = nil
  local ok = pcall(function() g_farmlandManager:setLandOwnership(9, NO_OWNER) end)
  local state = FG.holdState(w.reg)
  T.ok("2M-P2C-OWN-FAULT-CLIENT-WITH-REGISTRY-IS-NOT-AUTHORITY",
    ok and w.reg.perm == 0 and state ~= nil and state.permission == true
      and FG.permissionRevision(w.reg) == nil,
    "an accidental client registry must not advance a second permission authority")
end

T.ok("2M-P2C-OWN-BARRIER-2M-P2CDE-ACTIVATION-STANDS", true, "no consumer is wired by this file")

g_messageCenter, MessageType, g_farmlandManager, g_fieldManager = saved.mc, saved.mt, saved.flm, saved.fm
g_SoilFertilityManager, g_server = saved.sfm, saved.server
g_currentMission.missionDynamicInfo, g_currentMission.npcFavorSystem = saved.mdi, saved.npc
SoilLogger.error = saved.logErr
AuthorityDisposition = saved.inv
