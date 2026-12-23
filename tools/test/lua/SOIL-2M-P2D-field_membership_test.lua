--!load: src/config/AuthorityDisposition.lua, src/grid/SoilFineGrid.lua, src/grid/SoilSpotGeometry.lua, tools/test/fixtures/SoilSpotCropReader.lua, src/target/SoilSpotAuthority.lua

local geom = SoilFineGrid.resolveGeometry(2048)
local registry = SoilFineGrid.newAuthorityStores(geom)
local mission = { terrainSize = 2048 }
g_currentMission, g_server, g_terrainNode = mission, {}, 1
getTerrainSize = function() return 2048 end
local owned, other = { id = 7 }, { id = 8 }
g_farmlandManager = { localMap = 11, numberOfBits = 8, localMapWidth = 1024,
    localMapHeight = 1024, farmlands = { [7] = owned, [8] = other }, farmlandMapping = { [7] = 1, [8] = 1 } }
FarmlandManager = { NO_OWNER_FARM_ID = 0, NOT_BUYABLE_FARM_ID = 255 }
local vertices = { [21] = { -1018.5, -1018.5 }, [22] = { -1011.5, -1018.5 },
    [23] = { -1011.5, -1011.5 }, [24] = { -1018.5, -1011.5 } }
local field = { farmland = owned, polygonPoints = { 21, 22, 23, 24 } }
g_fieldManager = { fields = { field } }
local worldReads = 0
getWorldTranslation = function(node)
    worldReads = worldReads + 1
    return vertices[node][1], 0, vertices[node][2]
end
getBitVectorMapSize = function() return 1024, 1024 end
getBitVectorMapNumChannels = function() return 8 end
local move, flipOnRead, reads = false, false, 0
local ownership, unreadable
getBitVectorMapPoint = function(map, x, z, first, bits)
    if map ~= 11 or first ~= 0 or bits ~= 8 then error("wrong native membership carrier") end
    if move then vertices[21][1] = -1018.25 end
    reads = reads + 1
    if unreadable == x then error("unreadable parcel raster") end
    if ownership ~= nil and x == 4 then return ownership end
    if flipOnRead and reads >= 2 then return 8 end
    return x == 5 and 8 or 7
end

local staged, withheld = SoilSpotAuthority.stageMembership(registry, 7,
    { { gx = 4, gz = 4 }, { gx = 5, gz = 4 }, { gx = 6, gz = 4 } })
T.eq("one cell passes both the field polygon and native parcel", staged and #staged, 1)
T.eq("parcel mismatch and field edge are held", withheld, 2)
local store = registry.stores.nitrogen
T.eq("known interior membership feeds the same fine registry as application", SoilFineGrid.membershipOf(store, 4, 4), 7)
T.eq("another parcel stays unknown even if the farm owns both", SoilFineGrid.membershipOf(store, 5, 4), nil)
T.eq("a partially intersecting field square stays unknown", SoilFineGrid.membershipOf(store, 6, 4), nil)

local concave = { { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 10 },
    { x = 5.25, z = 10 }, { x = 5.25, z = 5.5 }, { x = 4.75, z = 5.5 },
    { x = 4.75, z = 10 }, { x = 0, z = 10 } }
T.eq("a narrow exterior notch inside a cell refuses despite four interior corners",
    SoilSpotGeometry.squareInsideField(concave, 4, 4), false)
T.eq("the neighbouring unstopped interior cell remains available",
    SoilSpotGeometry.squareInsideField(concave, 1, 4), true)

local unmodified = SoilFineGrid.newAuthorityStores(geom)
move = true
local _, geometry = SoilSpotAuthority.stageMembership(unmodified, 7, { { gx = 4, gz = 4 } })
T.eq("a polygon drift during native sample collection holds the batch", geometry, "MIGRATION_FIELD_CHANGED")
T.eq("polygon drift never partially registers a cell", SoilFineGrid.membershipOf(unmodified.stores.nitrogen, 4, 4), nil)
T.eq("polygon drift cannot be retried on the unsafe candidate", SoilFineGrid.holdState(unmodified).held, true)
unmodified = SoilFineGrid.newAuthorityStores(geom)
move, flipOnRead, reads = false, true, 0
local _, farmland = SoilSpotAuthority.stageMembership(unmodified, 7, { { gx = 4, gz = 4 } })
T.eq("farmland that changes after the first read cannot publish", farmland, "MIGRATION_FIELD_CHANGED")
T.eq("farmland drift leaves exact membership empty", SoilFineGrid.membershipOf(unmodified.stores.nitrogen, 4, 4), nil)
flipOnRead = false
vertices[21][1] = -1018.5
local drifted = SoilFineGrid.newAuthorityStores(geom)
local first = { { gx = 4, gz = 4 } }
T.eq("first migration batch stages interior membership",
    #SoilSpotAuthority.stageMembership(drifted, 7, first), 1)
ownership = 8
local _, later = SoilSpotAuthority.stageMembership(drifted, 7, first)
T.eq("parcel drift on revisit refuses the migration candidate", later, "MIGRATION_FIELD_CHANGED")
T.eq("parcel drift latches the unpublished registry unavailable", SoilFineGrid.holdState(drifted).held, true)
T.eq("held stale membership cannot be committed", SoilFineGrid.commitBundle(drifted), nil)
ownership = nil

-- First-migration verification already walked every polygon bound in slices.
-- Its accepted-cell count and pinned membership revision let registration
-- validate the result without a synchronous whole-registry map scan.
local scanned = SoilFineGrid.newAuthorityStores(geom)
local guardedScanner = assert(SoilSpotAuthority.membershipScanner(scanned))
local guardedStart = worldReads
T.ok("independent scanner retains its pre-handout all-field geometry proof",
    guardedScanner.nextBatch() ~= nil)
T.eq("ordinary handout performs the expected polygon snapshot",
    worldReads - guardedStart, 4)
scanned = SoilFineGrid.newAuthorityStores(geom)
local scanner = assert(SoilSpotAuthority.membershipScanner(scanned))
local geometryReadsBefore = worldReads
local firstPageParcel, firstPageCells = scanner.nextBatchForMigration()
T.eq("migration page handout defers the duplicate all-field polygon snapshot",
    worldReads, geometryReadsBefore)
T.ok("deferred migration page still has cells for its immediate staged proof",
    firstPageParcel == 7 and #firstPageCells > 0)
local firstPageAccepted = assert(SoilSpotAuthority.stageMembership(
    scanned, firstPageParcel, firstPageCells, false))
local guardedPage = SoilFineGrid.newAuthorityStores(geom)
local guardedAccepted = assert(SoilSpotAuthority.stageMembership(
    guardedPage, firstPageParcel, firstPageCells, false))
T.eq("deferred page retains the ordinary path's exact accepted count",
    #firstPageAccepted, #guardedAccepted)
for i, cell in ipairs(guardedAccepted) do
    T.eq("deferred page retains exact accepted coordinates " .. i,
        firstPageAccepted[i].gx .. ":" .. firstPageAccepted[i].gz, cell.gx .. ":" .. cell.gz)
end
vertices[21][1] = -1018.25
T.eq("post-page full polygon proof catches drift before migration step can succeed",
    scanner.verify(), false)
vertices[21][1] = -1018.5
scanner = assert(SoilSpotAuthority.membershipScanner(scanned))
local function visit(verifyOnly)
    local acceptedCount = 0
    while true do
        local parcel, cells = scanner.nextBatch()
        if parcel == nil then
            T.eq("migration scanner completes its candidate pass", cells, nil)
            break
        end
        local accepted = assert(SoilSpotAuthority.stageMembership(scanned, parcel, cells, verifyOnly))
        acceptedCount = acceptedCount + #accepted
    end
    return acceptedCount
end
visit(false)
T.eq("staged membership pass resets for complete verification", scanner.reset(), true)
local verifyRevision = SoilFineGrid.membershipVersion(scanned.stores.nitrogen)
local verifiedCells = visit(true)
T.eq("sliced verification accepts exactly the staged parcel cells", verifiedCells,
    scanned.sc.ownedCount)
T.eq("count and revision proof replaces the final whole-registry scan",
    scanner.checkStaged(verifiedCells, verifyRevision), true)
T.eq("missing or malformed verification proof fails closed",
    scanner.checkStaged(verifiedCells + 1, verifyRevision), nil)
T.eq("a post-verification membership edit invalidates the proof",
    SoilFineGrid.setMembership(scanned.stores.nitrogen, 100, 100, 7), true)
T.eq("an out-of-bounds extra row cannot pass final proof",
    scanner.checkStaged(verifiedCells, verifyRevision), nil)

local transactional = SoilFineGrid.newAuthorityStores(geom)
local privateStage = SoilFineGrid.newAuthorityStores(geom)
privateStage.migration.legacyImport = true
local pageOps = {
    { kind = "membership", gx = 4, gz = 4, fieldId = 7 },
    { kind = "value", layer = "nitrogen", gx = 4, gz = 4, fieldId = 7, value = 12.5 },
    { kind = "value", layer = "phosphorus", gx = 4, gz = 4, fieldId = 7, value = 37.5 },
    { kind = "value", layer = "potassium", gx = 4, gz = 4, fieldId = 7, value = 62.5 },
}
T.eq("ordinary batch transaction accepts the reference page",
    SoilFineGrid.applyBatch(transactional, pageOps), true)
T.eq("private migration page accepts through one staged replay",
    SoilFineGrid.applyUnpublishedMigrationBatch(privateStage, pageOps), true)
local referenceBundle = SoilFineGrid.serialiseBundle(transactional)
local stagedBundle = SoilFineGrid.serialiseBundle(privateStage)
T.eq("private single-replay page produces byte-identical membership",
    stagedBundle.membership, referenceBundle.membership)
for _, layer in ipairs(transactional.layers) do
    T.eq("private single-replay page produces byte-identical " .. layer,
        stagedBundle.layers[layer], referenceBundle.layers[layer])
end
local budgetedStage = SoilFineGrid.newAuthorityStores(geom)
budgetedStage.migration.legacyImport = true
budgetedStage.agg.budget = 0
local overBudget, overBudgetWhy = SoilFineGrid.applyUnpublishedMigrationBatch(budgetedStage, {
    { kind = "membership", gx = 4, gz = 4, fieldId = 7 },
    { kind = "value", layer = "nitrogen", gx = 4, gz = 4, fieldId = 7, value = 18 },
})
T.eq("private staging keeps aggregate budget refusal", overBudget, nil)
T.eq("private staging reports the unchanged aggregate budget reason", overBudgetWhy, "BATCH_OVER_BUDGET")
T.eq("budget refusal poisons the private successor instead of permitting partial publication",
    budgetedStage.migration.legacyImportFailed, true)
T.eq("a failed private migration page cannot be committed",
    SoilFineGrid.commitBundle(budgetedStage), nil)
T.eq("ordinary committed registries cannot use the private migration writer",
    SoilFineGrid.commitBundle(privateStage), true)
T.eq("private migration writer refuses after commit",
    SoilFineGrid.applyUnpublishedMigrationBatch(privateStage, pageOps), nil)

local failed = SoilFineGrid.newAuthorityStores(geom)
T.eq("earlier batch succeeds before the reader fails",
    #SoilSpotAuthority.stageMembership(failed, 7, { { gx = 3, gz = 3 } }), 1)
unreadable = 4
local _, unreadableWhy = SoilSpotAuthority.stageMembership(failed, 7, first)
T.eq("reader exception differs from a verified foreign parcel", unreadableWhy, "MIGRATION_FARMLAND_READ")
T.eq("unreadable second batch cannot leave earlier membership promotable", SoilFineGrid.holdState(failed).held, true)
T.eq("held unreadable migration cannot be committed", SoilFineGrid.commitBundle(failed), nil)
unreadable = nil

SoilFineGrid.commitBundle(registry)
T.eq("a published generation cannot enter first-run membership migration",
    SoilSpotAuthority.stageMembership(registry, 7, { { gx = 4, gz = 4 } }), nil)
