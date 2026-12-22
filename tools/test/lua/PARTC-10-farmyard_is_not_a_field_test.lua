-- PARTC-10 (guide shoot R1): the Soil Monitor must not call the farmyard a field.
--
-- Archie stood in the farmyard and the Monitor reported "Field 1 - Fallow" with nutrient
-- values; the RF table listed "Field 1, 2.9 ha" with pH "-". The yard is a farmland, not a
-- field. detectCurrentFieldId asks getFieldAtWorldPosition first (tier 1, nil in a yard) and
-- then fell back to the FARMLAND under the player and accepted whatever came back, so every
-- purchasable parcel with no crop ground on it resolved as a field.
--
-- detectCurrentFieldId is the real shipped function, driven through its own position lookup
-- (g_localPlayer.rootNode and getWorldTranslation) and both engine managers.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/ui/SoilHUD.lua

function getWorldTranslation() return 10, 0, 20 end

-- Engine field objects carry their farmland; a farmland object carries only its id.
local function field(farmlandId) return { farmland = { id = farmlandId } } end

-- tier1 = what getFieldAtWorldPosition returns here; farmlandId = what the farmland lookup returns.
local function setWorld(opts)
    g_localPlayer = { rootNode = 1 }
    g_currentMission = nil
    g_fieldManager = nil
    if not opts.noFieldManager then
        g_fieldManager = {
            fields = opts.fields,
            getFieldAtWorldPosition = function() return opts.tier1 end,
        }
    end
    g_farmlandManager = {
        getFarmlandAtWorldPosition = function()
            if opts.farmlandId == nil then return nil end
            return { id = opts.farmlandId }
        end,
    }
end

local function detect(opts)
    setWorld(opts)
    local hud = setmetatable({}, { __index = SoilHUD })
    local ok, id, x, z = pcall(hud.detectCurrentFieldId, hud)
    return ok, id, x, z
end

-- Farmlands 2, 3 and 5 carry fields; farmlands 1 (yard) and 4 (woodland) do not.
local FIELDS = { field(2), field(3), field(5) }

-- ── GROUP A: the yard is not a field ──────────────────────────────────────────
do
    local ok, id, x, z = detect({ fields = FIELDS, tier1 = nil, farmlandId = 1 })
    T.ok("PARTC-10 A0 [reached: the real detect runs and reads a position] " .. tostring(id),
        ok and x == 10 and z == 20)
    T.eq("PARTC-10 A1: standing in the yard (farmland 1, no field) gives no field", id, nil)

    local _, _, wood = detect({ fields = FIELDS, tier1 = nil, farmlandId = 4 })
    T.eq("PARTC-10 A2 [position still returned for the caller]", wood, 10)
    local _, woodId = detect({ fields = FIELDS, tier1 = nil, farmlandId = 4 })
    T.eq("PARTC-10 A3: woodland (a farmland with no field) gives no field", woodId, nil)
end

-- ── GROUP B: real fields still resolve ────────────────────────────────────────
do
    local _, viaField = detect({ fields = FIELDS, tier1 = field(2), farmlandId = 2 })
    T.eq("PARTC-10 B1: tier 1, standing on field ground, gives that farmland id", viaField, 2)

    local _, headland = detect({ fields = FIELDS, tier1 = nil, farmlandId = 3 })
    T.eq("PARTC-10 B2: tier 2, off the crop ground but on a farmland that has a field, still resolves",
        headland, 3)

    -- Two fields on one farmland: it has a field, so it resolves.
    local _, twin = detect({ fields = { field(7), field(7) }, tier1 = nil, farmlandId = 7 })
    T.eq("PARTC-10 B3: a farmland carrying two fields resolves", twin, 7)

    -- Tier 1 does not depend on the field set at all.
    local _, t1only = detect({ fields = {}, tier1 = field(9), farmlandId = nil })
    T.eq("PARTC-10 B4: tier 1 resolves even with an empty field table", t1only, 9)
end

-- ── GROUP C: unknown and malformed inputs ─────────────────────────────────────
do
    local _, id0 = detect({ fields = FIELDS, tier1 = nil, farmlandId = 0 })
    T.eq("PARTC-10 C1: farmland id 0 is not a field", id0, nil)

    local _, none = detect({ fields = FIELDS, tier1 = nil, farmlandId = nil })
    T.eq("PARTC-10 C2: no farmland under the player gives no field", none, nil)

    local _, early = detect({ fields = nil, tier1 = nil, farmlandId = 2 })
    T.eq("PARTC-10 C3: FieldManager not ready (no field table): claims nothing", early, nil)

    local ok, odd = detect({ fields = { "junk", 42, { farmland = {} }, {}, field(2) }, tier1 = nil, farmlandId = 2 })
    T.ok("PARTC-10 C4 [reached: junk entries in the field table do not raise]", ok)
    T.eq("PARTC-10 C5: junk entries are skipped and the real field still resolves", odd, 2)

    local _, junkOnly = detect({ fields = { "junk", { farmland = {} }, {} }, tier1 = nil, farmlandId = 2 })
    T.eq("PARTC-10 C6: with only junk entries, the farmland has no field", junkOnly, nil)

    -- Farmland id 0 means "no farmland" in the engine; a stray field filed under 0 must not make it real.
    local _, zero = detect({ fields = { field(0) }, tier1 = nil, farmlandId = 0 })
    T.eq("PARTC-10 C7: farmland id 0 is never a field, even if a field is filed under 0", zero, nil)

    -- No FieldManager at all: tier 1 is skipped, tier 2 must not raise and must claim nothing.
    local okNoFm, noFm = detect({ noFieldManager = true, tier1 = nil, farmlandId = 2 })
    T.ok("PARTC-10 C8 [reached: no FieldManager does not raise]", okNoFm)
    T.eq("PARTC-10 C9: with no FieldManager the farmland is not claimed as a field", noFm, nil)
end

-- ── GROUP D: the cache follows the field table ────────────────────────────────
do
    local fields = { field(2) }
    local _, before = detect({ fields = fields, tier1 = nil, farmlandId = 6 })
    T.eq("PARTC-10 D1: farmland 6 has no field yet", before, nil)

    fields[#fields + 1] = field(6)
    local _, grown = detect({ fields = fields, tier1 = nil, farmlandId = 6 })
    T.eq("PARTC-10 D2: a field added later (count changed) is seen, not a stale answer", grown, 6)

    -- A different table with the SAME count (another map or save): must not reuse the old set.
    local other = { field(8), field(9) }
    local _, a = detect({ fields = other, tier1 = nil, farmlandId = 8 })
    T.eq("PARTC-10 D3: a replaced table of equal size is rebuilt, farmland 8 resolves", a, 8)
    local twin = { field(11), field(12) }
    local _, stale = detect({ fields = twin, tier1 = nil, farmlandId = 8 })
    T.eq("PARTC-10 D4: and the old table farmlands no longer resolve", stale, nil)
end

-- ── GROUP E: the predicate itself ─────────────────────────────────────────────
do
    setWorld({ fields = FIELDS })
    T.eq("PARTC-10 E1: farmlandHasField true for a farmland with a field", SoilHUD.farmlandHasField(2), true)
    T.eq("PARTC-10 E2: false for a farmland without one", SoilHUD.farmlandHasField(1), false)
    T.eq("PARTC-10 E3: false for nil", SoilHUD.farmlandHasField(nil), false)
end
