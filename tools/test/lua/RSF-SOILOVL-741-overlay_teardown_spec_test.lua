-- RSF-SOILOVL-741-overlay_teardown_spec_test.lua
--
-- The warning: "DensityMapVisualizationOverlay is being reset, because a
-- DensityMap it refers to was deleted." on a normal quit
-- (log-after.txt:5619, between SoilMapOverlay: deleted at 5616 and
-- [SoilFertilizer] Shutting down at 5620).
--
-- The cause is an RF-owned lifecycle gap. Both UI modules create native
-- visualization overlays and bind them to the soil system's BitVectorMaps, and
-- both used to drop their Lua references without resetting or deleting the
-- native objects. SoilFertilityManager:delete() calls both UI deletes and only
-- then deletes soilSystem, so when the backing maps went the engine found the
-- orphaned overlays still pointing at them.
--
-- THE ENGINE'S OWN ORDER, from the base game's MapOverlayGenerator:delete
-- (extract scripts/gui/base/MapOverlayGenerator.lua:33-38): reset first, which
-- detaches the density maps, then delete the handle. This file pins that order.
--
-- WHAT IS NOT CLAIMED. These are fake native handles. Nothing here shows the
-- native warning has gone; only a real quit log can. The packet is explicit that
-- not every historical instance is attributable to Soil, and this file makes no
-- claim about any instance it did not create.
--
--!load: src/utils/Logger.lua, src/ui/SoilMapOverlay.lua, src/ui/SoilMinimapLayer.lua

-- ── fake natives, recording the exact call order per handle ──
local NATIVE
local function freshNative()
  NATIVE = { created = {}, order = {}, resets = {}, deletes = {}, nextId = 0,
             failFrom = nil }
  createDensityMapVisualizationOverlay = function(name, _rx, _ry)
    NATIVE.nextId = NATIVE.nextId + 1
    if NATIVE.failFrom ~= nil and NATIVE.nextId >= NATIVE.failFrom then
      return nil
    end
    local h = { id = NATIVE.nextId, name = name }
    NATIVE.created[#NATIVE.created + 1] = h
    return h
  end
  resetDensityMapVisualizationOverlay = function(h)
    NATIVE.order[#NATIVE.order + 1] = "reset:" .. tostring(h and h.id)
    NATIVE.resets[h] = (NATIVE.resets[h] or 0) + 1
  end
  delete = function(h)
    NATIVE.order[#NATIVE.order + 1] = "delete:" .. tostring(h and h.id)
    NATIVE.deletes[h] = (NATIVE.deletes[h] or 0) + 1
  end
  createImageOverlay = function(_p) NATIVE.nextId = NATIVE.nextId + 1
    return { id = NATIVE.nextId, name = "dot" } end
end

-- nil-safe counters: an unrepaired build records nothing, and a raw nil
-- concatenation would abort the file before the later assertions ever ran -
-- which would hide most of the negative control behind one Lua error.
local function cnt(map, h) return (map[h] or 0) end

local function countOf(tbl)
  local n = 0
  for _ in pairs(tbl) do n = n + 1 end
  return n
end

-- reset must come before delete for the SAME handle, every time
local function resetPrecedesDelete()
  local seenDelete = {}
  for _, step in ipairs(NATIVE.order) do
    local kind, id = step:match("^(%a+):(.+)$")
    if kind == "delete" then
      seenDelete[id] = true
    elseif kind == "reset" and seenDelete[id] then
      return false, id
    end
  end
  return true
end

-- ══ SoilMapOverlay: the two PDA heatmap overlays ═══════════
freshNative()
local mo = setmetatable({}, { __index = SoilMapOverlay })
mo.samplePoints = {}
mo._pdaOverlays = {}
mo._pdaOverlays[1] = createDensityMapVisualizationOverlay("SF_PDAHeatmapA", 8, 8)
mo._pdaOverlays[2] = createDensityMapVisualizationOverlay("SF_PDAHeatmapB", 8, 8)
mo._pdaDMVAvailable = true
-- a build is in flight on overlay B when the quit lands, which is the state the
-- repair has to unwind before anything is freed
mo._pdaBuildInFlight = true
mo._pdaBuildHandle   = mo._pdaOverlays[2]
local a, b = mo._pdaOverlays[1], mo._pdaOverlays[2]

mo:delete()

T.eq("PDA: both overlays were reset", (NATIVE.resets[a] or 0) + (NATIVE.resets[b] or 0), 2)
T.eq("PDA: both overlays were deleted", (NATIVE.deletes[a] or 0) + (NATIVE.deletes[b] or 0), 2)
T.eq("PDA: each was reset exactly once",
     cnt(NATIVE.resets, a) .. "/" .. cnt(NATIVE.resets, b), "1/1")
T.eq("PDA: each was deleted exactly once",
     cnt(NATIVE.deletes, a) .. "/" .. cnt(NATIVE.deletes, b), "1/1")
T.ok("PDA: reset precedes delete for every handle", resetPrecedesDelete())
T.eq("PDA: the in-flight build is cancelled", tostring(mo._pdaBuildInFlight), "false")
T.eq("PDA: and its handle is released", tostring(mo._pdaBuildHandle), "nil")
T.eq("PDA: no overlay reference is left behind", countOf(mo._pdaOverlays), 0)

-- repeated delete must be a no-op, not a second free
local before = #NATIVE.order
mo:delete()
mo:delete()
T.eq("PDA: deleting again frees nothing a second time", #NATIVE.order, before)

-- fresh reinitialize after a delete must build new handles
mo.installMinimapZoomHooks = function() end
g_dedicatedServer = nil
mo:initialize()
T.ok("PDA: a fresh initialize creates two new overlays",
     mo._pdaOverlays[1] ~= nil and mo._pdaOverlays[2] ~= nil)
T.ok("PDA: and they are not the handles that were freed",
     mo._pdaOverlays[1] ~= a and mo._pdaOverlays[2] ~= b)
local a2, b2 = mo._pdaOverlays[1], mo._pdaOverlays[2]
mo:delete()
T.eq("PDA: the second generation is reset and deleted too",
     (NATIVE.resets[a2] or 0) + (NATIVE.deletes[a2] or 0) +
     (NATIVE.resets[b2] or 0) + (NATIVE.deletes[b2] or 0), 4)

-- partial creation failure: only the handle that exists may be freed
freshNative()
local mo2 = setmetatable({}, { __index = SoilMapOverlay })
mo2.samplePoints = {}
mo2._pdaOverlays = {}
mo2._pdaOverlays[1] = createDensityMapVisualizationOverlay("SF_PDAHeatmapA", 8, 8)
NATIVE.failFrom = 2
mo2._pdaOverlays[2] = createDensityMapVisualizationOverlay("SF_PDAHeatmapB", 8, 8)
T.eq("PDA: the second overlay genuinely failed to create",
     tostring(mo2._pdaOverlays[2]), "nil")
mo2:delete()
T.eq("PDA: exactly one handle existed, so exactly one reset happened",
     countOf(NATIVE.resets), 1)
T.eq("PDA: and exactly one delete", countOf(NATIVE.deletes), 1)

-- ══ SoilMinimapLayer: one overlay per GRLE layer, SPARSE ═══
freshNative()
local ml = setmetatable({}, { __index = SoilMinimapLayer })
ml._overlays = {}
ml._initialized = true
ml._buildInFlight = true
ml._resX, ml._resY = 8, 8
-- deliberately non-contiguous layer indices: _overlays is keyed by layer index,
-- so an ipairs walk would stop at the first gap and silently leak the rest
for _, idx in ipairs({ 1, 3, 7 }) do
  ml._overlays[idx] = ml:_getOrCreateOverlay(idx) or nil
end
T.eq("minimap: three sparse overlays exist", countOf(ml._overlays), 3)
local h1 = ml._overlays[1] and ml._overlays[1].ov
local h3 = ml._overlays[3] and ml._overlays[3].ov
local h7 = ml._overlays[7] and ml._overlays[7].ov
ml._dotOverlay = createImageOverlay("dataS/menu/base/graph_pixel.dds")
local dot = ml._dotOverlay

ml:delete()

T.eq("minimap: every sparse overlay was reset once",
     cnt(NATIVE.resets, h1) .. cnt(NATIVE.resets, h3) .. cnt(NATIVE.resets, h7),
     "111")
T.eq("minimap: and deleted once",
     cnt(NATIVE.deletes, h1) .. cnt(NATIVE.deletes, h3) .. cnt(NATIVE.deletes, h7),
     "111")
T.ok("minimap: reset precedes delete for every handle", resetPrecedesDelete())
T.eq("minimap: the layer-7 handle past the gap was not skipped",
     cnt(NATIVE.deletes, h7), 1)
T.eq("minimap: no overlay entry survives", countOf(ml._overlays), 0)
T.eq("minimap: the build flag is cleared", tostring(ml._buildInFlight), "false")
T.eq("minimap: initialized is cleared", tostring(ml._initialized), "false")

-- the plain dot overlay keeps its own, already-correct lifecycle: deleted, but
-- never reset, because it is an image overlay and not a visualization overlay
T.eq("minimap: the dot overlay is still deleted", cnt(NATIVE.deletes, dot), 1)
T.eq("minimap: and is never reset, it is not a visualization overlay",
     NATIVE.resets[dot], nil)
T.eq("minimap: the dot reference is released", tostring(ml._dotOverlay), "nil")

local before2 = #NATIVE.order
ml:delete()
ml:delete()
T.eq("minimap: repeated delete frees nothing again", #NATIVE.order, before2)

-- a fresh layer builds new handles after teardown
local e1 = ml:_getOrCreateOverlay(2)
T.ok("minimap: a new overlay can still be created after teardown", e1 ~= nil)
T.ok("minimap: and it is a new handle", e1.ov ~= h1 and e1.ov ~= h3 and e1.ov ~= h7)

-- an entry whose handle failed to create must not break teardown
freshNative()
local ml2 = setmetatable({}, { __index = SoilMinimapLayer })
ml2._overlays = {}
ml2._resX, ml2._resY = 8, 8
ml2._overlays[4] = ml2:_getOrCreateOverlay(4)
NATIVE.failFrom = 2
T.eq("minimap: a failed creation returns nil rather than an entry",
     tostring(ml2:_getOrCreateOverlay(5)), "nil")
ml2._overlays[6] = { ov = nil, configured = false, inFlight = false }
ml2:delete()
T.eq("minimap: only the real handle was freed", countOf(NATIVE.deletes), 1)
T.eq("minimap: and it was reset first", countOf(NATIVE.resets), 1)
T.ok("minimap: an entry with no handle is survived, not crashed on",
     countOf(ml2._overlays) == 0)

-- ── the engine-absent guard ─────────────────────────────────
-- A build where the reset function does not exist must still release handles
-- rather than erroring, and must not pretend it reset anything.
freshNative()
local savedReset = resetDensityMapVisualizationOverlay
resetDensityMapVisualizationOverlay = nil
local ml3 = setmetatable({}, { __index = SoilMinimapLayer })
ml3._overlays = {}
ml3._resX, ml3._resY = 8, 8
ml3._overlays[1] = ml3:_getOrCreateOverlay(1)
local h = ml3._overlays[1].ov
ml3:delete()
T.eq("minimap: with no reset function the handle is still deleted",
     cnt(NATIVE.deletes, h), 1)
T.eq("minimap: and nothing claimed to reset it", countOf(NATIVE.resets), 0)
resetDensityMapVisualizationOverlay = savedReset
