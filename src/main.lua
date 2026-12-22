-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Entry Point
-- =========================================================
-- Loads all modules in dependency order, hooks FS25 mission
-- lifecycle events, and registers console commands.
-- =========================================================
-- Author: TisonK
-- =========================================================
-- COPYRIGHT NOTICE:
-- All rights reserved. Unauthorized redistribution, copying,
-- or claiming this code as your own is strictly prohibited.
-- =========================================================

-- Hot-reload latch (FuelCosts reference): g_currentModDirectory and
-- g_currentModName are nil on a live re-source, so they are latched into
-- module globals on first load, with a g_modsDirectory loose-folder fallback.
SoilFertilizerModDirectory = SoilFertilizerModDirectory
    or g_currentModDirectory
    or (g_modsDirectory ~= nil and (g_modsDirectory .. "FS25_SoilFertilizer/") or nil)
SoilFertilizerModName = SoilFertilizerModName or g_currentModName or "FS25_SoilFertilizer"
local modDirectory = SoilFertilizerModDirectory
local modName = SoilFertilizerModName

-- Menu icon global (resolved by XML imageFilename="g_SFIconMenu" via GuiOverlay hook below)
g_SFIconMenu = Utils.getFilename("textures/ui/menuIcon.dds", (SoilFertilizerModDirectory or g_currentModDirectory))

-- Resolve g_SFIconMenu in XML imageFilename attributes (EmployeeManager/MDM pattern)
local SF_ICON_GLOBALS = { g_SFIconMenu = true }
local function sfResolveFilename(self, superFunc)
    local filename = superFunc(self)
    if SF_ICON_GLOBALS[filename] then
        return _G[filename]
    end
    return filename
end
GuiOverlay.resolveFilename = Utils.overwrittenFunction(GuiOverlay.resolveFilename, sfResolveFilename)

-- =========================================================
-- FILL TYPE INDEX WIDTH FLOOR (absorbs FillType Extender)
-- =========================================================
-- Raise the engine's fill-type index width to 10 (a cap of 1023 fill types) so
-- players on large maps do not need FillType Extender alongside this mod.
--
-- TWO CLAIMS THAT LOOK ALIKE AND ARE NOT THE SAME CLAIM. Only the second one
-- justifies this block, and they were conflated for most of an evening.
--   1. "Our fill type warnings are caused by the 255 cap, and FTE prevents them."
--      FALSE. Those warnings fired with FTE loaded AND with FTE disabled, about 27
--      seconds before gameplay started. They were the deferred-init defect, fixed
--      in #970. This block does not touch them.
--   2. "Some large maps genuinely exceed 255 fill types." TRUE, and it is the
--      whole reason for this block. Known cases: Null Creek, Witcombe, No Creek.
--      Measured case: a tester's River Bend session carried at least 513
--      registered fill types, read from the live engine registry.
--
-- WHY 10 AND NOT FILLTYPE EXTENDER'S 9, deliberately. A 9-bit floor caps at 511,
-- and the one heavy modset we have actually measured is at 513 or more, so 9 would
-- not load it. Matching FTE's number would have shipped the shape of the
-- capability without reaching the cases that motivated it. A player dropping FTE
-- still sees no regression, because 10 is strictly above 9 and this never lowers.
-- At 10 we match Realistic Livestock exactly.
--
-- THE GUARD IS MANDATORY, NOT STYLISTIC. Realistic Livestock raises this same
-- constant to 10 at its own file load, and other mods in the ecosystem go higher.
-- An unconditional assignment would LOWER the width whenever such a mod sourced
-- first, silently truncating a width another mod had already established, and the
-- symptom would be a multiplayer desync on someone else's server rather than
-- anything visible here. Only ever raise.
--
-- TOP-LEVEL FILE SCOPE IS REQUIRED, not a load callback. Verified against the
-- decompiled tree: extraSourceFiles are sourced at mods.lua:933-937, a mod's own
-- fill types are only QUEUED at mods.lua:1070-1073 (addModWithFillTypes is
-- table.insert into modsToLoad, FillTypeManager.lua:76-78) and are registered
-- later from loadModFillTypes, called as an async task at mission00.lua:261. The
-- cap is recomputed from this constant on EVERY addFillType call
-- (FillTypeManager.lua:203-204, `2 ^ FillTypeManager.SEND_NUM_BITS - 1`) rather
-- than cached, so a raise at source time is seen by every registration. The same
-- raise inside a callback would land after registration and do nothing.
--
-- WHAT THIS DOES AND DOES NOT DO FOR BALES. Of the 81 engine sites reading this
-- constant, exactly two use the SIGNED variant: Baler.lua:672 streamReadIntN and
-- :712 streamWriteIntN. Signed N bits covers -2^(N-1)..2^(N-1)-1, so at the
-- default 8 a bale whose fill type index exceeds 127 already wraps today. Raising
-- does NOT "cover the whole index space", because the cap is derived from the same
-- constant and moves with it: at 10 the ceiling becomes 1023 while the signed
-- field reaches 511, so the wrap lands at 512..1023. No value of this constant
-- fixes it, since a signed field cannot cover an unsigned index space derived from
-- that same field; raising only moves which indices wrap.
--
-- Stated plainly rather than buried: the measured 513-fill-type setup sits inside
-- that wrapped range. That figure is a TESTER REPORT, cited line by line in
-- src/utils/SoilFillTypeWidth.lua rather than measured on a dev machine. It also
-- sits inside that range TODAY, because Realistic Livestock already raises this
-- constant to 10 on that machine, so nothing gets worse for anyone from this
-- change.
-- introduce or can repair here. Bale.lua's own sites (:81, :114, :150, :174) are
-- unsigned, so standalone bales are unaffected.
-- Read from the decompiled source, NOT observed in game by anyone.
--
-- Sourced and called here, before every other module, so the raise is in force for
-- the whole of this mod's load and for every later fill type registration.
source(modDirectory .. "src/utils/SoilFillTypeWidth.lua")
-- Exactly one line prints when the width is readable: "raised to" when this mod
-- did the raising, "already ... floor satisfied" when another mod got there first
-- (Realistic Livestock, ProductionStorageControl). A log alone then shows the
-- floor is in force. Plain print, not SoilLogger: Logger.lua is sourced below.
local sfWidthRaised, sfWidthNow = SoilFillTypeWidth.applyFloor()
local sfWidthLine = SoilFillTypeWidth.loadLine(sfWidthRaised, sfWidthNow)
if sfWidthLine ~= nil then
    print(sfWidthLine)
end

-- Source all required files (order matters: dependencies first)
-- 1. Utilities and config (no dependencies)
source(modDirectory .. "src/utils/Logger.lua")
source(modDirectory .. "src/utils/SoilL10n.lua")
source(modDirectory .. "src/utils/SoilContextInput.lua")
source(modDirectory .. "src/utils/AsyncRetryHandler.lua")
source(modDirectory .. "src/utils/SoilUtils.lua")
source(modDirectory .. "src/config/Constants.lua")
-- CD-12: must load immediately after Constants -- it reads PHYSICAL_FUNGICIDE_ORDER and
-- writes the 28 derived blend registrations back into SoilConstants, so every later
-- module (HookManager's spray lists, the fungicide path) sees a complete picture.
source(modDirectory .. "src/config/SoilBlends.lua")
source(modDirectory .. "src/utils/DurationScaling.lua")
-- [#1192] The one read of "soybean or pea": the yield rule, the field flag and the machines read it.
-- After Constants (it reads SoilConstants.N_EXEMPT_CROPS at call time), before every user.
source(modDirectory .. "src/NExempt.lua")
source(modDirectory .. "src/config/SoilCropTuning.lua")
source(modDirectory .. "src/config/SettingsSchema.lua")
source(modDirectory .. "src/integrations/OptionScalingResolver.lua")
source(modDirectory .. "src/DiseaseSystem.lua")
source(modDirectory .. "src/SoilCompactionModel.lua")
-- SF-55 TRAFFIC ON WET GROUND: the pure arithmetic behind the trafficDrag layer
-- (wetness blend, bounded accrual, cell/day dedupe key, standing-crop test, the
-- read-time composition contract). Loaded beside the compaction model it serves.
source(modDirectory .. "src/TrafficDrag.lua")

-- 2. Specializations (must load before core systems so vehicleType registration fires)
source(modDirectory .. "src/specializations/SFNozzleEffects.lua")
SFNozzleEffects.init(modDirectory)

-- 3. Core systems
source(modDirectory .. "src/hooks/HookManager.lua")
source(modDirectory .. "src/hooks/GroundTipGate.lua")
-- SP01-187: the legacy ground type injection main.lua's loadedMission calls when
-- the capacity load did not prepare the ground; bounded by the map's channels.
source(modDirectory .. "src/hooks/SoilLegacyGroundTypes.lua")
-- SG-6 (Soil half): the capacity-load join StockGuard's preflight resolves as
-- getfenv(0)["FS25_SoilFertilizer"].SoilCapacityIntegration. Sourced right after
-- the tip gate it drives.
source(modDirectory .. "src/hooks/SoilCapacityIntegration.lua")
source(modDirectory .. "src/ui/SoilLayerSystem.lua")
source(modDirectory .. "src/maps/SoilBundledMaps.lua")
source(modDirectory .. "src/maps/SoilValueMaps.lua")
source(modDirectory .. "src/SprayerRateManager.lua")
source(modDirectory .. "src/SoilSensorManager.lua")
-- FieldSentry backend gate (#651): must load before SoilFertilitySystem so its
-- daily loop can consult FieldSentry_API. Backend only - no UI, no equation changes.
source(modDirectory .. "src/FieldSentry.lua")
source(modDirectory .. "src/MaterialDown.lua")
-- [RSF-F211] Pure planar geometry the standing reader clips field polygons with.
source(modDirectory .. "src/utils/PolygonClip.lua")
source(modDirectory .. "src/MaterialWetness.lua")
-- [RSF-F208] Ground condition relocation. Loaded after both condition owners
-- because arming asserts against their layer keys and their armed state.
source(modDirectory .. "src/ground/GroundConditionCells.lua")
source(modDirectory .. "src/ground/GroundConditionCoordinator.lua")
source(modDirectory .. "src/ground/GroundConditionAdmission.lua")
-- [GCC 6] The native save boundary Soil owns when StockGuard does not, and the ground-
-- condition participant that pairs the condition layers with the height image.
source(modDirectory .. "src/ground/SoilNativeSave.lua")
source(modDirectory .. "src/ground/GroundConditionSave.lua")
-- [RSF-F208 section 3] The native-cell observer and the Soil-alone movement carriers
-- (the Tedder in this slice). HookManager's tedder wrapper calls into them.
source(modDirectory .. "src/ground/GroundNativeObserver.lua")
-- [SG2-4 S3] The one projector both observers share; before the carrier, which reads
-- its constants at source time.
source(modDirectory .. "src/ground/GroundMovementProjector.lua")
source(modDirectory .. "src/ground/GroundMovementCarrier.lua")
-- [SG2-4c-3] Soil's `soil.groundCondition` property for StockGuard. After the coordinator
-- and the carrier, whose combine and off-ground ageing it reuses.
source(modDirectory .. "src/ground/GroundConditionProperty.lua")
-- Organic Origin Property: Soil's `harvestOrganicOriginV1` producer for StockGuard
-- SG-1 (MD-16's organic premium). Independent of the ground-condition family; only
-- needs the hook manager, already loaded above.
source(modDirectory .. "src/OrganicOriginProperty.lua")
-- [RSF-F211 part 2a] The Baler collection: the pickup frame's producer, the chamber and
-- overflow accounts, the bale binding. After the carrier, whose handler it extends.
source(modDirectory .. "src/ground/BalerCollection.lua")
source(modDirectory .. "src/ground/ForageWagonCollection.lua")
source(modDirectory .. "src/HayBet.lua")
source(modDirectory .. "src/YardLadder.lua")
-- SF-26 SPATIAL SCOUTING: the walked mask. Loaded with the other per-layer
-- subsystems; armed by SoilFertilitySystem after the value maps initialize.
source(modDirectory .. "src/SpatialScouting.lua")
-- SF-38 THE HANDFUL READ: the frozen payload contract the Read the Dirt panel
-- renders. Pure assembly; the kneel (SF-37) calls it after its reveal write.
source(modDirectory .. "src/HandfulRead.lua")
-- SF-19 VARIABLE PEST AND DISEASE PRESSURE: spatial outbreak origin + spread.
-- Loaded before SoilFertilitySystem, which calls SpatialPressures:run from the
-- daily pass.
source(modDirectory .. "src/SpatialPressures.lua")
-- SF-23 SPATIAL NUTRIENTS: the last un-flattening of soil chemistry. Banded
-- leach / pH / harvest depletion across the field's moisture bands, on top of
-- the untouched field-level model. Loaded before SoilFertilitySystem, which
-- calls SpatialNutrients from the leach and harvest paths. Consumes SCS
-- positional moisture and the field-level soil type (absent = uniform today).
source(modDirectory .. "src/SpatialNutrients.lua")
-- SF-21 NEIGHBOUR CROSSING: what arrives at a field's edge depends on what is
-- actually across it. Upgrades the SF-19 edge mechanism (the reserved slot) with
-- the crossing pre-pass, the pest arc weight recomposition, and the
-- conducive-gated disease boundary seeding. Loaded before SoilFertilitySystem,
-- which runs the daily crossing pass ahead of the mutation batches.
source(modDirectory .. "src/NeighbourCrossing.lua")
-- SF-27 NPC SOIL: NPC-managed farmland joins the daily soil simulation like
-- owned land, with attribution. The bridge widens SF's phase-2 gate (owned OR
-- NPC-managed), reads NPCFavor's designation surface, and fails closed on
-- attribution. Loaded before SoilFertilitySystem, which consults it at the
-- membership and charge sites. Neutral when NPCFavor is absent.
source(modDirectory .. "src/NpcSoilBridge.lua")
-- FARM OF RECORD (suite theme 3a): which farm is responsible for a parcel, including the
-- farm working a contract on unowned land. Read-only; loaded before SoilFertilitySystem.
source(modDirectory .. "src/FarmOfRecord.lua")
-- POSITIONAL HARVEST CAPTURE: the load remembers where it grew. The tally
-- accumulates area-weighted contamination on the harvesting vehicle from the
-- harvest hook. Independently buildable and inert (the handoff rides the
-- feed-provenance build). Loaded before HookManager, which calls it per cutter.
source(modDirectory .. "src/PositionalCapture.lua")
-- SF-18 ESTABLISHMENT FAILURE (the keystone): seed that drowns during the
-- establishment window is physically absent crop. Loaded before
-- SoilFertilitySystem, which owns the sowing chain and the daily pass that
-- drive it. Consumes SCS positional moisture (absent = inert).
source(modDirectory .. "src/EstablishmentFailure.lua")
source(modDirectory .. "src/CompostManager.lua")
source(modDirectory .. "src/ViabilityMask.lua")
-- SF-53 GROWTH CREDIT: the reward half of the SF-2M family, a peer of
-- ViabilityMask (same class idiom). Consumes SF-52's getter and lattice at
-- runtime; publishes nothing. Inert while the mask is
-- disabled.
source(modDirectory .. "src/GrowthCredit.lua")
-- SF-78 GROWTH BLOCK: the hold half of the SF-2M family. Capture at
-- START_GROWTH_PERIOD, restore at the drained FINISHED delivery through the
-- family write machine. No Time Guard registration; the engine's own bracket
-- is the clock. Inert while the mask is
-- disabled.
source(modDirectory .. "src/GrowthBlock.lua")
-- SF-14 ZONE YIELD: the payout half of the SF-2M family. Per-cell
-- yieldEfficiency capture at growth time (riding the family's shared read,
-- Time Guard simulation cadence) and the area-weighted harvest read that
-- supersedes the SF-16 scalar freeze on the spatial path. Inert while the
-- mask is disabled.
source(modDirectory .. "src/ZoneYield.lua")
-- SF-77 TOPOGRAPHY CACHE: the load-time terrain grid (height, slope, sink,
-- distance-to-water) consumed by SF-76 (field genesis) and SCS-042 (runoff).
-- Neutral until a consumer wires in; its own StateLedger + NetworkSync
-- registration sits beside the soil bridges.
source(modDirectory .. "src/TopographyCache.lua")
-- [SF-73] target-accurate N/P/K: the pure core, the footprint witness and the
-- controller, loaded before the soil system that constructs the controller.
source(modDirectory .. "src/target/TargetNutrientCore.lua")
source(modDirectory .. "src/target/TargetFootprint.lua")
source(modDirectory .. "src/target/TargetApplication.lua")
source(modDirectory .. "src/FrozenGround.lua")          -- #1177: pauses leaching on frozen ground
source(modDirectory .. "src/SoilFertilitySystem.lua")
source(modDirectory .. "src/FieldConditions.lua")        -- #1252: getFieldConditions(x, z), one read of the ground state
-- #1210: the shared host step (host read, host start and end, the carry month clock and
-- the tillage worked shares). Hangs methods on SoilFertilitySystem, so it loads after it.
source(modDirectory .. "src/carry/HostStep.lua")
-- #1210: the disease carry-over records (inoculum between crops).
source(modDirectory .. "src/carry/DiseaseCarry.lua")
-- SF-79 POSITIONAL PH: the chemical-soil authority is the pH value map; the field
-- number is a report derived from its written pixels. Hangs the private writer
-- (`_applyPHFootprint`) and report/cache routines on SoilFertilitySystem, so it
-- loads after it. No new grid, product, rate curve or clock; release LOCKED.
source(modDirectory .. "src/PositionalPH.lua")
-- Harvest contract underwrite (#741 / SF-29): tops base-game harvest contracts up to the
-- vanilla-expected completion at delivery, so degraded neighbour fields can complete. Reads
-- SoilFertilitySystem:computeYieldModifier at runtime; installed as a class hook by HookManager.
source(modDirectory .. "src/HarvestContractUnderwrite.lua")
source(modDirectory .. "src/OrganicCertification.lua")
-- #1197: the planned crop of a farmland (P and K part). Needs TargetNutrientCore and OrganicCertification at run time only.
source(modDirectory .. "src/PlannedCrop.lua")
source(modDirectory .. "src/ResistanceBands.lua")
-- CD-10: after ResistanceBands, whose ceilingForMode it uses for the threshold arithmetic.
source(modDirectory .. "src/HybridStrains.lua")
-- RSF-F190: the dog's barn half asks this SoilFertilizer-owned reader for one
-- resolved active-sickness answer per barn, the way its crop half asks
-- getFieldInfo. Read-only bridge into the livestock provider; publishes nothing.
source(modDirectory .. "src/LivestockWarningReader.lua")
-- CD-13: dog early-warning. Passive, farm-wide crop disease alert when a doghouse
-- is placed. Reads soilSystem:getFieldInfo; no write path. FarmTablet reads the
-- published g_currentMission.dogEarlyWarning handle.
source(modDirectory .. "src/DogEarlyWarning.lua")
-- CD-15 native cell probe (chore, read-only logging behind the sfCd15Probe
-- console command; no gameplay effect; remove this line and the file to retire).
source(modDirectory .. "src/probe/CD15NativeCellProbe.lua")
-- CD-15 local disease, step 1a: the sparse grid, the logical day and the server model
-- beside the field model. Server only; nothing reads it until the later steps.
source(modDirectory .. "src/disease/CD15Grid.lua")
source(modDirectory .. "src/disease/CD15Day.lua")
source(modDirectory .. "src/disease/CD15Model.lua")
-- Step 1b: the save participant on Soil's native save boundary (server only).
source(modDirectory .. "src/disease/CD15Save.lua")
-- Step 1c: candidate discovery and admission; production has no supported native profile, so
-- every witness answers UNKNOWN_OCCURRENCE and nothing is admitted (server only).
source(modDirectory .. "src/disease/CD15Admission.lua")
-- Dormant 2 m store. The inventory is data only; no gameplay consumer is installed.
source(modDirectory .. "src/config/AuthorityDisposition.lua")
source(modDirectory .. "src/grid/SoilFineGrid.lua")
source(modDirectory .. "src/grid/SoilFineGridSave.lua")
source(modDirectory .. "src/grid/SoilFineGridMissionOwner.lua")
source(modDirectory .. "src/network/SoilFineGridViewSync.lua")
source(modDirectory .. "src/target/SoilSpotCycleCapture.lua")
source(modDirectory .. "src/target/SoilSpotIncidentJournal.lua")
source(modDirectory .. "src/grid/SoilApplicationReceipt.lua")
source(modDirectory .. "src/grid/SoilSpotGeometry.lua")
source(modDirectory .. "src/grid/SoilSpotNativePainter.lua")
source(modDirectory .. "src/target/SoilSpotAuthority.lua")
SoilSpotIncidentJournal.bindProofConsumer(SoilApplicationReceipt.consumeDurableProof)

-- 3. Settings
source(modDirectory .. "src/settings/SettingsManager.lua")
source(modDirectory .. "src/settings/Settings.lua")
source(modDirectory .. "src/settings/SoilSettingsGUI.lua")

-- 4. UI + Manager (Manager must come after Settings so its new() dependencies are defined)
source(modDirectory .. "src/utils/UIHelper.lua")
source(modDirectory .. "src/settings/SoilSettingsUI.lua")
source(modDirectory .. "src/ui/SoilHUD.lua")
source(modDirectory .. "src/ui/SoilVariableRatePanel.lua")
source(modDirectory .. "src/ui/SoilSmartSensorPanel.lua")
source(modDirectory .. "src/ui/SoilSprayerInfoPanel.lua")
source(modDirectory .. "src/ui/SoilHarvesterPanel.lua")
source(modDirectory .. "src/ui/SoilMapOverlay.lua")
source(modDirectory .. "src/ui/SoilMinimapLayer.lua")
source(modDirectory .. "src/hooks/SoilMapHooks.lua")
source(modDirectory .. "src/ui/SoilPDAScreen.lua")
-- RF Esc greenfield (NO-HOST Option B): shared door + Soil module joiner.
-- Legacy SoilPDAScreen Esc tab stands down when menuRealisticFarming is live.
source(modDirectory .. "src/ui/RfEscModules.lua")
source(modDirectory .. "src/ui/SoilTreatmentRates.lua")
source(modDirectory .. "src/ui/RfPdaSoilMerge.lua")
source(modDirectory .. "src/ui/RfPdaSoilPanel.lua")
source(modDirectory .. "src/ui/RfPdaMenuPage.lua")
source(modDirectory .. "src/ui/RfEscBootstrap.lua")
-- DEV: Esc UIDebugger hot-reload (F6 / rfEscReloadGui). Cross-mod singleton install.
source(modDirectory .. "src/ui/RfEscUiDebugger.lua")
source(modDirectory .. "src/ui/RfSoilEscJoiner.lua")
source(modDirectory .. "src/ui/RotationPlannerData.lua")
source(modDirectory .. "src/ui/SoilFieldDetailDialog.lua")
source(modDirectory .. "src/ui/RotationPlannerDialog.lua")
source(modDirectory .. "src/ui/SoilTreatmentDialog.lua")
source(modDirectory .. "src/ui/SoilScoutDialog.lua")
-- SF-39 THE HANDFUL PANEL: the reading surface for the kneel. Renders the
-- frozen SF-38 payload; loaded like any other dialog, gated at the input
-- callback by read_the_dirt so a locked family never opens it.
source(modDirectory .. "src/ui/SoilHandfulDialog.lua")
source(modDirectory .. "src/ui/SoilVersionDialog.lua")
source(modDirectory .. "src/ui/SoilHelpDialog.lua")
source(modDirectory .. "src/ui/SoilGuideDialog.lua")
source(modDirectory .. "src/ui/SoilOverlayHelpDialog.lua")
source(modDirectory .. "src/ui/SoilTuningPanel.lua")
source(modDirectory .. "src/ui/SoilCropTuningPanel.lua")
source(modDirectory .. "src/ui/SoilSettingsPanel.lua")
source(modDirectory .. "src/save/SoilScalarSnapshot.lua")
source(modDirectory .. "src/SoilFertilityManager.lua")

-- 5. Network
source(modDirectory .. "src/network/NetworkEvents.lua")
source(modDirectory .. "src/network/SoilFineGridViewOwner.lua")
source(modDirectory .. "src/network/SoilSaveFeedback.lua")

-- 6. Integrations
source(modDirectory .. "src/integrations/SectionControlIntegration.lua")
source(modDirectory .. "src/integrations/PrecisionFarmingBridge.lua")
source(modDirectory .. "src/integrations/SoilSettingsHubBridge.lua")
source(modDirectory .. "src/integrations/SoilStateLedgerBridge.lua")
source(modDirectory .. "src/integrations/MaterialDownCodec.lua")   -- [RSF-F215] before the bridge that writes with it
source(modDirectory .. "src/integrations/SoilMaterialDownBridge.lua")
source(modDirectory .. "src/integrations/SoilScoutingBridge.lua")
source(modDirectory .. "src/integrations/SoilMasterHUDBridge.lua")
source(modDirectory .. "src/integrations/SoilNetworkSyncBridge.lua")
source(modDirectory .. "src/integrations/PnhDistanceTextureBridge.lua")
if not PnhDistanceTextureBridge.install() then
    SoilLogger.warning("PNH far-distance alias hook unavailable during mod load")
end
if not PnhDistanceTextureBridge.installMissionRearm(modName) then
    SoilLogger.warning("PNH far-distance alias mission rearm unavailable during mod load")
end
-- SF-77 TOPOGRAPHY CACHE's own bridges (StateLedger persistence of the static
-- water-dist table + NetworkSync delivery). No-ops when those mods are absent.
source(modDirectory .. "src/integrations/SoilTopographyBridge.lua")

-- Register our custom density map height types with the DMHM mod file list.
-- DensityMapHeightManager:loadMapData iterates modDensityHeightMapTypeFilenames and
-- calls loadDensityMapHeightTypes for each, which registers C++ height types.  This
-- must happen before loadMapData runs (i.e. at module load time, not in a hook).
-- When C++ handles the registration, physical pile height and tipping work correctly
-- without any Lua injection.  The Lua injection in loadedMission() remains as a
-- fallback and is a no-op if C++ already populated fillTypeIndexToHeightType.
do
    local dmhm = g_densityMapHeightManager
    if dmhm ~= nil then
        if dmhm.modDensityHeightMapTypeFilenames == nil then
            dmhm.modDensityHeightMapTypeFilenames = {}
        end
        local xmlPath = Utils.getFilename("xml/densityMapHeightTypes.xml", modDirectory)
        table.insert(dmhm.modDensityHeightMapTypeFilenames, xmlPath)
        SoilLogger.info("[HEIGHT] Registered xml/densityMapHeightTypes.xml with DMHM mod file list")
    else
        SoilLogger.warning("[HEIGHT] g_densityMapHeightManager not available at load time - height types will rely on Lua fallback")
    end
end

-- Register helpline icon atlas as early as possible (at module load time).
-- g_overlayManager exists from game startup, so this works before any mission loads.
-- The loadedMission hook below retries if the manager wasn't available yet.
local _helplineAtlasRegistered = false
if g_overlayManager then
    g_overlayManager:addTextureConfigFile(
        modDirectory .. "images/helplineSoilFertilizer.xml",
        "helplineSoilFertilizer"
    )
    _helplineAtlasRegistered = true
    SoilLogger.info("Helpline icon atlas registered (early)")
else
    SoilLogger.warning("g_overlayManager not available at load time - will retry in loadedMission")
end

-- Globals
local sfm = nil
local dogWarning = nil

-- Declared before unload() so it captures these as upvalues (not globals).
-- Previously these lived below unload(), so unload() resolved them as globals
-- and the InputHelpDisplay.draw restore never ran.
local _sprayerF1HookInstalled = false
local _inputHelpDisplayOrigDraw = nil
-- getCanTipToGround is wrapped once per process and switched per mission; the
-- install flag, the runtime flag and the wrapper live in GroundTipGate (RSF-F227).

-- Helper: check if mod is initialized
local function isEnabled()
    return sfm ~= nil
end

-- Called when mission starts (player enters world, all fields populated)
local function missionStarted(mission)
    if sfm then
        sfm:onMissionStarted()
    end
    -- [GCC 6] StockGuard may have published its boundary after Soil's install: Soil then
    -- joins it and releases its own (GCC :112).
    if SoilNativeSave ~= nil and SoilNativeSave.current ~= nil then
        pcall(SoilNativeSave.current.reconsider, SoilNativeSave.current)
    end
    -- The fine-grid map is read-only. Prepare its server-owned registry through
    -- the elected native save boundary while MPLoadingScreen is still visible:
    -- its onClickOk calls Mission00:onStartMission before hiding the screen and
    -- unpausing the world. Missing authority stays held instead of spilling a
    -- full-grid migration scan into gameplay frames.
    if sfm ~= nil and SoilFineGridMissionOwner ~= nil then
        local prepare = SoilFineGridMissionOwner.prepareBeforeGameplay
            or SoilFineGridMissionOwner.start
        local ok, started, state = pcall(prepare, mission, sfm)
        if not ok then
            SoilLogger.warning("[SoilFineGrid] Map owner startup failed (%s)", tostring(started))
        elseif not started and state ~= "STARTUP_SCOPE_UNAVAILABLE" then
            local held = SoilFineGridMissionOwner.takeTerminalHold(mission)
            local reason = held ~= nil and held.reason or state
            SoilLogger.info("[SoilFineGrid] Map owner waiting/held (%s; %s)", tostring(state), tostring(reason))
        end
    end
end

--- [GCC 6] The native save boundary for this mission (GroundConditionSave.installForMission).
local function installNativeSave(mission)
    if GroundConditionSave ~= nil then GroundConditionSave.installForMission(mission) end
end

-- Called after mission loaded
local function loadedMission(mission, node)
    if mission.cancelLoading then return end
    if sfm == nil then
        SoilLogger.error("loadedMission: sfm is nil - SoilFertilityManager.new() failed during load(), mod will not function")
        return
    end
    sfm:onMissionLoaded()

    -- [GCC 6] Here, before onMissionStarted: the install reads the loaded save's verdict
    -- before the store decides, and seeds the attempt ids.
    local okSave, errSave = pcall(installNativeSave, mission)
    if not okSave then SoilLogger.warning("[NativeSave] install failed: %s", tostring(errSave)) end
    -- [CD-15 1b] The local disease save participant, on the same boundary (server only):
    -- it holds the model until the restore decides.
    if CD15Save ~= nil then
        local okCd, errCd = pcall(CD15Save.installForMission, mission)
        if not okCd then SoilLogger.warning("[CD15] save install failed: %s", tostring(errCd)) end
    end

    -- CD-13: dog early-warning (passive crop disease alert when a doghouse is placed).
    if DogEarlyWarning ~= nil and sfm.soilSystem ~= nil then
        dogWarning = DogEarlyWarning.new(sfm.soilSystem)
        mission.dogEarlyWarning = dogWarning
    end

    -- FarmTablet System Settings app: mirror our settings into SettingsHub so the
    -- tablet can list them. No-ops when SettingsHub is not installed.
    if SoilSettingsHubBridge then
        SoilSettingsHubBridge.register(sfm)
    end

    -- FS25_StateLedger: when present it becomes the load source of truth for soil
    -- data (soilData.xml stays a safety copy). No-ops when StateLedger is absent.
    -- Registered here so the ledger's deserialize has fired before onMissionStarted
    -- runs loadSoilData.
    if SoilStateLedgerBridge then
        SoilStateLedgerBridge.register(sfm)
    end

    -- [SF-43] MATERIAL DOWN's own two bridges. Registered here, alongside the ledger
    -- above, so the sidecar's deserialize has fired before anything reads a
    -- watermark, and so Time Guard has published its g_currentMission handle.
    -- Both no-op when their mod is absent; the system stays inert rather than
    -- minting a private clock or a second copy of the state.
    if SoilMaterialDownBridge then
        local md = sfm and sfm.soilSystem and sfm.soilSystem.materialDown
        if md then
            -- [RSF-F215] The career marker and the new-career flag first: the deliveries
            -- that follow are held until the load is decided against them.
            SoilMaterialDownBridge.beginLoad(md)
            SoilMaterialDownBridge.registerLedger(md)
            SoilMaterialDownBridge.loadFallback(md)
            SoilMaterialDownBridge.registerAccruals(md)
        end
        -- [SF-49] The condition half registers into the slot the sibling reserved.
        local mw = sfm and sfm.soilSystem and sfm.soilSystem.materialWetness
        if mw then
            SoilMaterialDownBridge.registerWaterLedger(mw)
            SoilMaterialDownBridge.loadWaterFallback(mw)
            SoilMaterialDownBridge.registerConditionAccrual(mw)
        end
        -- [SF-44] THE HAY BET: settle pass member, priority 10 (before age tick).
        local hayBet = sfm and sfm.soilSystem and sfm.soilSystem.hayBet
        if hayBet then
            SoilMaterialDownBridge.registerHayMember(hayBet)
        end
        -- [SF-46] THE YARD LADDER: bale condition ladder pass, priority 40.
        local yardLadder = sfm and sfm.soilSystem and sfm.soilSystem.yardLadder
        if yardLadder then
            SoilMaterialDownBridge.registerLadderPass(yardLadder)
        end
    end

    -- [SF-26] SPATIAL SCOUTING's own bridges. Registered here alongside the
    -- MaterialDown bridges so the ledger sidecar's deserialize has fired before
    -- anything reads the mask, and so Time Guard has published its handle. All
    -- three no-op when their mod is absent; the mask then lives in the
    -- STANDALONE FALLBACK (session-transient, client-local).
    if SoilScoutingBridge then
        local scouting = sfm and sfm.soilSystem and sfm.soilSystem.spatialScouting
        if scouting then
            SoilScoutingBridge.registerLedger(scouting)
            SoilScoutingBridge.loadFallback(scouting)
            SoilScoutingBridge.registerAccruals(scouting)
            -- [SF-22] The walked mask no longer rides NetworkSync (it cannot scope
            -- delivery to one farm). Its own host-owned event route handles sharing:
            -- the pure-client subscriber is registered in the client full-sync block.
        end
    end

    -- FS25_MasterHUD: when present it drives our whole HUD draw stack through its
    -- single suspend-aware draw loop (our own FSBaseMission.draw hook stands down).
    -- No-ops when MasterHUD is absent.
    if SoilMasterHUDBridge then
        SoilMasterHUDBridge.register(sfm)
    end

    -- FS25_NetworkSync: when present, ongoing per-field soil deltas fold into its
    -- 1Hz whole-field-map batch (one registered module) instead of per-field
    -- SoilFieldUpdateEvent broadcasts. SF's own event classes and chunked join
    -- sync stay live as the fallback. No-ops when NetworkSync is absent.
    if SoilNetworkSyncBridge then
        SoilNetworkSyncBridge.register(sfm)
    end

    -- SF-77 TOPOGRAPHY CACHE's own bridges: StateLedger persists the static
    -- water-dist table, NetworkSync delivers it to clients. No-ops when absent.
    if SoilTopographyBridge then
        SoilTopographyBridge.register(sfm)
    end

    -- TIP ON GROUND FIX: directly inject our solid fill types into the
    -- DensityMapHeightManager Lua tables so they can be tipped to the ground.
    --
    -- Root cause: loadDensityMapHeightTypes() is a C++ native that uses a C++
    -- fill type registry populated only during DensityMapHeightManager.loadMapData
    -- (before mod fill types are available). Calling it later always returns
    -- "invalid fill type 'nil'" for all our types.
    --
    -- Solution: populate the Lua tables directly at loadMission00Finished time,
    -- using the FERTILIZER entry as the structural template. Field values confirmed
    -- from debug pass 2 (2026-05-13): allowsSmoothing, canBeTipped, collisionBaseOffset,
    -- collisionScale, fillToGroundScale, fillTypeIndex, fillTypeName, index,
    -- maxCollisionOffset, maxSurfaceAngle, minCollisionOffset.
    -- SG-6: while this exact mission is joined to StockGuard's capacity load,
    -- the whole legacy fallback below (late Lua insertion, the
    -- constructTerrainFillLayers rebuild and the tip-hook activation) is
    -- skipped in every phase. StockGuard called prepareGroundTypes before
    -- native initialization, so the engine registered every row itself; a
    -- failed prepare or fill load does not release this fence, and the tip
    -- wrapper stays in pure delegation.
    if SoilCapacityIntegration ~= nil and SoilCapacityIntegration.isJoined(mission) then
        SoilLogger.info("[TIP FIX] joined StockGuard capacity load; legacy ground fallback skipped")
    else
        local dmhm = g_densityMapHeightManager
        local ftm  = g_fillTypeManager
        if dmhm and ftm and dmhm.heightTypes and dmhm.fillTypeIndexToHeightType then
            -- SP01-187: the injection lives in SoilLegacyGroundTypes, bounded by the
            -- map's height-type channels the way the engine bounds its own types.
            local registered = SoilLegacyGroundTypes.inject(dmhm, ftm)
            if registered ~= nil then
                -- Verify at least one registration worked by checking getMinValidLiterValue.
                local testIdx = ftm:getFillTypeIndexByName("UREA")
                local ok, val = pcall(function() return dmhm:getMinValidLiterValue(testIdx) end)
                SoilLogger.info(string.format(
                    "[TIP FIX] Injected %d solid fill types into DMHM (shallow-copy). " ..
                    "getMinValidLiterValue(UREA)=%s (>0 = success)",
                    registered, tostring(ok and val or "ERROR")
                ))

                -- If C++ registered our types via modDensityHeightMapTypeFilenames (the
                -- preferred path), registered == 0 here and nothing else is needed.
                -- If Lua injection ran as fallback, rebuild the GPU texture array so
                -- the newly injected types get valid textureArrayIndex slots.
                if registered > 0 and g_terrainNode then
                    local ctfl_ok, ctfl_err = pcall(function()
                        ftm:constructTerrainFillLayers(dmhm.heightTypes, g_terrainNode)
                    end)
                    if ctfl_ok then
                        SoilLogger.info("[TIP FIX] constructTerrainFillLayers rebuilt (Lua fallback path)")
                    else
                        SoilLogger.warning("[TIP FIX] constructTerrainFillLayers failed: " .. tostring(ctfl_err))
                    end
                end

                -- Belt-and-suspenders: also wrap getCanTipToGround at Lua level so the
                -- discharge eligibility check sees our injected height types even if C++
                -- has not read our table. The wrapper answers exactly what the engine body
                -- answers (manager validity, then the type's own canBeTipped), and it is
                -- installed ONCE per process: loadedMission re-runs on every savegame load,
                -- and re-wrapping would chain wrappers. The manager is resolved live on
                -- every call, nothing about it is captured. What makes the guard correct
                -- across missions is the runtime flag: enabled here, only when the Lua
                -- injection ran, and disabled again in unload (RSF-F227).
                if registered > 0 then
                    if GroundTipGate.install() then
                        SoilLogger.info("[TIP FIX] DensityMapHeightUtil.getCanTipToGround wrapped")
                    end
                    GroundTipGate.enable()
                end
            else
                SoilLogger.warning("[TIP FIX] FERTILIZER template not found in DMHM - tip injection skipped")
            end
        else
            SoilLogger.warning("[TIP FIX] g_densityMapHeightManager not available at loadedMission - tip injection skipped")
        end
    end

    -- Fallback: register atlas if it was skipped at load time (g_overlayManager was nil then).
    if not _helplineAtlasRegistered then
        if g_overlayManager then
            g_overlayManager:addTextureConfigFile(
                modDirectory .. "images/helplineSoilFertilizer.xml",
                "helplineSoilFertilizer"
            )
            _helplineAtlasRegistered = true
            SoilLogger.info("Helpline icon atlas registered (fallback at loadedMission)")
        else
            SoilLogger.warning("g_overlayManager still nil at loadedMission - helpline icons will be missing")
        end
    end

    -- $modDir is not resolved in the fillTypes.xml loading context, so we patch
    -- the HUD icon filenames AND overlay handles directly via Lua.
    --
    -- WHY BOTH FIELDS:
    --   ft.hudOverlayFilename  – the path string stored on the fill type object.
    --   ft.hudOverlay          – the pre-loaded overlay handle that FS25's native
    --                            fill-level HUD (bottom-right) actually renders from.
    --
    -- FS25 creates ft.hudOverlay at mission load from the <image hud="..."/> entry
    -- in fillTypes.xml.  All our solid types share the same fallback path
    -- ($dataS/menu/hud/fillTypes/hud_fill_fertilizer.png), so every solid type
    -- displayed the same generic icon regardless of which product was loaded.
    -- Patching only hudOverlayFilename had no visible effect on the native HUD.
    --
    -- Fix: after updating the filename, also replace the overlay handle via
    -- createImageOverlay() (the same API used by SoilHUD.lua for its own overlays).
    -- The old handle is freed with delete() to avoid GPU resource leaks.
    if g_fillTypeManager then
        local hudDir = modDirectory .. "textures/hud/fillTypes/"
        local icons = {
            -- Liquid nitrogen sources
            UAN32          = "hud_fill_UAN32.dds",
            UAN28          = "hud_fill_UAN28.dds",
            ANHYDROUS      = "hud_fill_anhydrous.dds",
            STARTER        = "hud_fill_Starter.dds",
            -- Solid granular sources
            UREA           = "hud_fill_UREA.dds",
            AN             = "hud_fill_AN.dds",
            AMS            = "hud_fill_AMS.dds",
            MAP            = "hud_fill_map.dds",
            DAP            = "hud_fill_dap.dds",
            POTASH         = "hud_fill_potash.dds",
            -- Liquid variants (reuse solid counterpart icon)
            LIQUID_UREA    = "hud_fill_UREA.dds",
            LIQUID_AMS     = "hud_fill_AMS.dds",
            LIQUID_MAP     = "hud_fill_map.dds",
            LIQUID_DAP     = "hud_fill_dap.dds",
            LIQUID_POTASH  = "hud_fill_potash.dds",
            -- Crop protection
            INSECTICIDE    = "hud_fill_insecticide.dds",
            FUNGICIDE      = "hud_fill_fungicide.dds",
            -- Organic / soil amendments
            GYPSUM         = "hud_fill_gypsum.dds",
            COMPOST        = "hud_fill_compost.dds",
            BIOSOLIDS      = "hud_fill_biosolids.dds",
            CHICKEN_MANURE = "hud_fill_chickenlitter.dds",
            PELLETIZED_MANURE = "hud_fill_pelletizedmanure.dds",
            LIQUIDLIME     = "hud_fill_liquidlime.dds",
        }
        local patched = 0
        local failed  = 0
        for name, file in pairs(icons) do
            local ft = g_fillTypeManager:getFillTypeByName(name)
            if ft then
                local path = hudDir .. file
                -- Update the filename string (read by some third-party mod integrations)
                ft.hudOverlayFilename = path
                -- Replace the overlay handle so the native FS25 fill-level HUD
                -- renders the correct icon instead of the generic fallback.
                if createImageOverlay ~= nil then
                    if ft.hudOverlay ~= nil then
                        delete(ft.hudOverlay)
                    end
                    ft.hudOverlay = createImageOverlay(path)
                    patched = patched + 1
                else
                    failed = failed + 1
                end
            end
        end
        if failed > 0 then
            SoilLogger.warning("HUD icon patch: createImageOverlay unavailable - %d icons not updated (filename only)", failed)
        else
            SoilLogger.info("Custom HUD icons patched for %d mod fill types (overlay + filename)", patched)
        end
    end

    -- Multiplayer client: request full state from server.
    -- SoilRequestFullSyncEvent asks the server for all settings + field data.
    -- The retry handler (AsyncRetryHandler) makes up to 3 attempts with delay
    -- in case the server-side soil system hasn't finished initializing yet.
    if g_client ~= nil and g_server == nil then
        -- [SF-22] Pure client: arm the farm-switch subscriber BEFORE the first
        -- full-sync request, so a switch that lands during the join handshake is
        -- still classified (drop old farm, pull the new farm's private mask).
        local scouting = sfm and sfm.soilSystem and sfm.soilSystem.spatialScouting
        if scouting and SoilScoutingBridge and SoilScoutingBridge.registerFarmTransitionSubscriber then
            SoilScoutingBridge.registerFarmTransitionSubscriber(scouting)
        end
        if SoilNetworkEvents_RequestFullSync then
            SoilNetworkEvents_RequestFullSync()
        end
    end
end

-- Load handler
local function load(mission)
    local isDedicatedServer = mission:getIsServer() and not mission:getIsClient()
    local disableGUI = isDedicatedServer or not mission:getIsClient()

    if disableGUI then
        SoilLogger.info("Server/console-only mode - GUI disabled")
    end

    if sfm == nil then
        SoilLogger.info("Initializing...")

        -- Log multiplayer status
        if mission.missionDynamicInfo and mission.missionDynamicInfo.isMultiplayer then
            if mission:getIsServer() then
                SoilLogger.info("Running as MULTIPLAYER SERVER")
            else
                SoilLogger.info("Running as MULTIPLAYER CLIENT")
            end
        else
            SoilLogger.info("Running in SINGLEPLAYER mode")
        end

        sfm = SoilFertilityManager.new(mission, modDirectory, modName, disableGUI)
        if sfm == nil then
            SoilLogger.error("CRITICAL: SoilFertilityManager.new() returned nil - check that all source files loaded correctly and that Settings/SettingsManager are available")
            return
        end
        getfenv(0)["g_SoilFertilityManager"] = sfm
        -- Cross-mod bridge: g_currentMission is a shared C++ object visible to all mods.
        -- getfenv(0) is per-mod scoped in FS25. Use mission property for reliable cross-mod detection.
        mission.soilFertilityManager = sfm
        -- [MAINTENANCE row 244] Soil's constants ride the manager for consumers in other mods'
        -- environments: SoilConstants is a global of this mod's environment only, so FarmTablet's
        -- Soil app (SoilNutrientApp.lua:22-35, which probes mgr.SoilConstants first) never saw the
        -- PPM_DISPLAY scale and painted N, P and K at factor 1.
        sfm.SoilConstants = SoilConstants
        -- BUILD 19:23 (George CLOSED DESIGN 19:12): the Soil list-row merge module rides the same
        -- mission bridge for Crop Stress and Farm Tablet (getfenv(0) does not cross mods); they
        -- call buildGroups / readGroups on it and Soil alone drives the outline walks.
        if RfPdaSoilMerge ~= nil then
            mission.RfPdaSoilMerge = RfPdaSoilMerge
        end
        -- [SF organic-compost] The managed compost process. Standalone manager,
        -- server-authoritative; owns production only (SF owns the OM effect).
        if CompostManager ~= nil then
            g_CompostManager = CompostManager.new()
            -- Cross-mod handle on the mission (getfenv(0) is per-mod scoped; the
            -- FarmTablet organic app reads g_currentMission.compostManager).
            mission.compostManager = g_CompostManager
            local ledger = (mission.stateLedger ~= nil) and mission.stateLedger or g_stateLedger
            if ledger ~= nil and ledger.registerModule ~= nil then
                -- registerModule returns false when it refuses the module: then the own file keeps it.
                local okReg, registered = pcall(function()
                    return ledger:registerModule(CompostManager.LEDGER_BATCHES, {
                        serialize   = function() return g_CompostManager:serialize() end,
                        deserialize = function(data) g_CompostManager:deserialize(data) end,
                    })
                end)
                CompostManager.ledgerActive = okReg and registered == true
            else
                CompostManager.ledgerActive = false
            end
            -- No StateLedger: the batches live in their own file in the savegame folder.
            g_CompostManager:loadFallback()
        end
        -- #83 Cross-mod bridge for the FarmTablet FieldSentry app (read status + request toggles).
        if FieldSentry_API and FieldSentry_API.attachBridge then
            FieldSentry_API.attachBridge(mission)
        end
        -- [SF-27] NPC soil bridge: publishes the phase-2 capability marker and the
        -- designation / attribution surfaces NPCFavor probes (the handshake).
        if NpcSoilBridge and NpcSoilBridge.attach then
            NpcSoilBridge:attach(mission)
        end

        -- Cross-mod harvest bus: lets the ecosystem diseased-food / feed model read a
        -- field's disease severity + harvested liters AT harvest, before the harvest
        -- clears the crop's disease state. Subscribe/unsubscribe route to the live
        -- SoilFertilitySystem; the payload shape is defined in _emitHarvest.
        if sfm.soilSystem then
            mission.soilHarvestBus = {
                subscribe   = function(name, fn) return sfm.soilSystem:subscribeHarvest(name, fn) end,
                unsubscribe = function(name)     return sfm.soilSystem:unsubscribeHarvest(name) end,
            }
        end

        SoilLogger.info("Initialized in %s mode", disableGUI and "server/console" or "full")
    end
end

-- Unload handler. Prepended to FSBaseMission.delete, so the argument is the
-- mission being deleted (menu.lua deletes it before clearing g_currentMission).
local function unload(mission)
    if SoilFineGridMissionOwner ~= nil then
        local removed, reason = SoilFineGridMissionOwner.close(mission)
        if not removed then SoilLogger.warning("[SoilFineGrid] Map owner teardown held (%s)", tostring(reason)) end
    end
    if PnhDistanceTextureBridge then PnhDistanceTextureBridge.disable() end
    -- RSF-F227: switch the ground-tip wrapper to pure delegation before anything
    -- else, so the next mission never inherits this one's gates. Unconditional and
    -- outside the sfm block: it must run even when the manager is already gone.
    if GroundTipGate then GroundTipGate.disable() end
    -- [GCC 6] Release Soil's native save boundary (its wrappers unlink or pass through)
    -- and the participant, before the manager goes.
    if SoilNativeSave ~= nil and SoilNativeSave.current ~= nil then pcall(SoilNativeSave.current.close, SoilNativeSave.current, "MISSION_END") end
    if GroundConditionSave ~= nil and GroundConditionSave.current ~= nil then pcall(GroundConditionSave.current.close, GroundConditionSave.current) end
    if CD15Save ~= nil and CD15Save.current ~= nil then pcall(CD15Save.current.close, CD15Save.current) end
    -- SG-6: clear the joined-mission binding for exactly the mission being
    -- deleted (the legacy override stays disabled); StockGuard's own teardown
    -- may repeat this safely. The prepend's own argument is the exact object;
    -- g_currentMission is only the fallback for a call without one.
    if SoilCapacityIntegration ~= nil then
        SoilCapacityIntegration.endCapacityLoad(mission ~= nil and mission or g_currentMission)
    end
    -- [SF-22] Drop the pure-client farm-switch subscriber and any in-flight FULL
    -- buffer so a session reload never accumulates a stale subscription. Safe to
    -- call unconditionally: it no-ops when nothing was registered.
    if SoilScoutingBridge and SoilScoutingBridge.unregisterFarmTransitionSubscriber then
        SoilScoutingBridge.unregisterFarmTransitionSubscriber()
    end
    -- RSF-F190: the dog releases its own farm-change subscriber and every barn binding
    -- before its reference goes (its target is its own, never SoilScoutingBridge's).
    if dogWarning ~= nil and dogWarning.delete ~= nil then pcall(dogWarning.delete, dogWarning) end
    if sfm ~= nil then
        sfm:delete()
        sfm = nil
        dogWarning = nil
        getfenv(0)["g_SoilFertilityManager"] = nil
        if g_currentMission then
            g_currentMission.soilFertilityManager = nil
            g_currentMission.RfPdaSoilMerge = nil     -- BUILD 19:23: drop the merge bridge with it
            g_currentMission.fieldSentry = nil   -- #83 drop the cross-mod bridge
            g_currentMission.soilHarvestBus = nil -- drop the harvest-event bridge
            g_currentMission.dogEarlyWarning = nil
        end
    end
    -- Restore InputHelpDisplay.draw if we hooked it, so a session reload doesn't accumulate appends.
    if _inputHelpDisplayOrigDraw and InputHelpDisplay then
        InputHelpDisplay.draw = _inputHelpDisplayOrigDraw
    end
    _inputHelpDisplayOrigDraw = nil
    _sprayerF1HookInstalled = false
end


-- Hook save/load events
local function hookSaveLoadEvents()
    -- Hook mission save via FSCareerMissionInfo:saveToXMLFile().
    --
    -- FS25 1.17+ save flow:
    --   FSBaseMission:saveSavegame()
    --     → g_savegameController:saveSavegame()
    --       → saveWriteSavegameStart() (C++)
    --         → SavegameController:onSaveStartComplete(errorCode, savegameDirectory)
    --           → missionInfo:setSavegameDirectory(savegameDirectory)   ← sets tempsavegame path
    --           → missionInfo:saveToXMLFile()                           ← THIS is what we hook
    --
    -- The old Mission00.saveToXMLFile hook was a ghost - that method does not exist on
    -- Mission00 and was never called by FS25 1.17, so soilData.xml was never written.
    --
    -- At the time our appended function fires, missionInfo.savegameDirectory already
    -- points to the tempsavegame staging directory.  FS25 copies ALL files from
    -- tempsavegame to the real savegame directory after save tasks complete, so
    -- soilData.xml written here will land in the correct savegame folder on disk.
    if FSCareerMissionInfo and FSCareerMissionInfo.saveToXMLFile then
        FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(
            FSCareerMissionInfo.saveToXMLFile,
            SoilSaveFeedback.careerSaveCallback
        )
        SoilLogger.info("Save hook installed on FSCareerMissionInfo:saveToXMLFile")
        -- [RSF-F215] One save invocation in front of the native save and every appended
        -- hook (Soil's above, StateLedger's in whichever order the mods loaded), so the
        -- MaterialDown envelope is frozen once and shared by both writers.
        if SoilMaterialDownBridge ~= nil then SoilMaterialDownBridge.installSaveInvocation() end
    else
        SoilLogger.warning("FSCareerMissionInfo.saveToXMLFile not found - soil data will NOT be saved")
    end

    -- Load is handled in SoilFertilityManager:onMissionStarted() after soilSystem:initialize().
    -- This guarantees missionInfo.savegameDirectory is set (it is nil at constructor time
    -- for new careers) before we attempt to read soilData.xml.
end

-- Hook into FS25 mission events
-- appendedFunction (not prepended) ensures Mission00.load has fully run and the
-- mission object is completely set up before our load() accesses it.
Mission00.load = Utils.appendedFunction(Mission00.load, load)
Mission00.loadMission00Finished = Utils.appendedFunction(Mission00.loadMission00Finished, loadedMission)

-- ---------------------------------------------------------
-- Realistic Farming Control Center: publish runnable delegates.
--
-- Feature actions only. The in-vehicle rate and sensor actions (SF_RATE_UP,
-- SF_RATE_DOWN, SF_TOGGLE_AUTO, SF_VARIABLE_RATE, SF_MINIMAP_ZOOM) act on the
-- machine the player is currently driving and mean nothing from a dialog, and
-- SF_HUD_DRAG belongs to the suite HUD keys that MasterHUD owns and keeps its
-- directory row and live key readout, just no button. SF_TOGGLE_HUD now grows a
-- hide/show button below: the physical key stays gated to MasterHUD, but a per-mod
-- hide is reachable from the Control Center so a player can disable just this HUD.
--
-- SF_HANDFUL is wired even though it is gated on crouching, because
-- onHandfulInput raises its own blinking warning explaining why when a gate
-- blocks it. The player gets an answer either way, never silence.
-- ---------------------------------------------------------
local function registerControlCenterActions()
    local registry = g_currentMission ~= nil and g_currentMission.rfActionRegistry or nil
    if registry == nil then return end

    local function run(method)
        return function()
            local mgr = g_SoilFertilityManager
            if mgr ~= nil and mgr[method] ~= nil then
                mgr[method](mgr)
            end
        end
    end

    registry.registerAction({
        action = "SF_TREATMENT", button = "Open", order = 1,
        closeFirst = true, run = run("onTreatmentInput"),
    })

    registry.registerAction({
        action = "SF_SCOUT", button = "Open", order = 2,
        closeFirst = true, run = run("onScoutInput"),
    })

    registry.registerAction({
        action = "SF_HANDFUL", button = "Inspect", order = 3,
        closeFirst = true, run = run("onHandfulInput"),
    })

    registry.registerAction({
        action = "SF_OPEN_SETTINGS", button = "Open", order = 4,
        closeFirst = true, run = run("onOpenSettingsInput"),
    })

    -- Per-mod HUD hide/show. Toggles soilHUD.visible directly (not onToggleHUDInput,
    -- which stands down under MasterHUD); SoilHUD:draw honours .visible under both
    -- the MasterHUD bridge and the standalone hook. Live "Hide"/"Show" caption.
    registry.registerAction({
        action = "SF_TOGGLE_HUD", order = 5,
        button = function()
            local hud = g_SoilFertilityManager ~= nil and g_SoilFertilityManager.soilHUD or nil
            return (hud ~= nil and hud.visible) and "Hide" or "Show"
        end,
        run = function()
            local hud = g_SoilFertilityManager ~= nil and g_SoilFertilityManager.soilHUD or nil
            -- An uninitialized monitor (initialize raised at load) cannot be shown.
            if hud ~= nil and hud.initialized and hud.toggleVisibility ~= nil then
                hud:toggleVisibility()
                return hud.visible and "Soil HUD shown" or "Soil HUD hidden"
            end
        end,
    })
end

Mission00.loadMission00Finished = Utils.appendedFunction(
    Mission00.loadMission00Finished, registerControlCenterActions)
Mission00.onStartMission = Utils.appendedFunction(Mission00.onStartMission, missionStarted)
-- Prepend so our cleanup runs before FS25 tears down g_inputBinding/HUD (fixes black screen with AGS)
FSBaseMission.delete = Utils.prependedFunction(FSBaseMission.delete, unload)

FSBaseMission.update = Utils.appendedFunction(FSBaseMission.update, function(mission, dt)
        if sfm then
            sfm:update(dt)
            if SoilFineGridMissionOwner ~= nil then
                local started, state = SoilFineGridMissionOwner.update(mission, dt)
                if started == false then
                    local held = SoilFineGridMissionOwner.takeTerminalHold(mission)
                    if held ~= nil then
                        SoilLogger.warning("[SoilFineGrid] Map owner held (%s; %s)",
                            tostring(state), tostring(held.reason))
                    end
                end
            end
            -- BUILD 18:37 (George CLOSED DESIGN 18:25): the Soil list-row outline walks, one field
            -- per frame, only while a list build has queued something (RfPdaSoilMerge.update).
            if RfPdaSoilMerge ~= nil and type(RfPdaSoilMerge.update) == "function" then
                pcall(RfPdaSoilMerge.update, dt, sfm.soilSystem)
            end
            if dogWarning ~= nil then dogWarning:update(dt) end
            -- [SF organic-compost] Day-tracking fallback when Time Guard is absent.
            if g_CompostManager ~= nil then
                g_CompostManager:updateDayFallback()
            end
            -- [SF-44] Drain the tedder's correction queue at end of frame
        local hayBet = sfm.soilSystem and sfm.soilSystem.hayBet
        if hayBet then
            hayBet:onUpdate()
        end
        if sfm.sprayerInfoPanel then
            sfm.sprayerInfoPanel:update(dt)
        end
        if sfm.harvesterPanel then
            sfm.harvesterPanel:update(dt)
        end
    end
    -- Cache F1 geometry whenever InputHelpDisplay draws (for auto-anchor positioning)
    if not _sprayerF1HookInstalled and InputHelpDisplay and InputHelpDisplay.draw then
        _inputHelpDisplayOrigDraw = InputHelpDisplay.draw
        InputHelpDisplay.draw = Utils.appendedFunction(InputHelpDisplay.draw, function(displaySelf)
            local m = g_SoilFertilityManager
            if m and m.sprayerInfoPanel then
                m.sprayerInfoPanel:cacheF1Geometry(displaySelf)
            end
        end)
        _sprayerF1HookInstalled = true
    end
end)

-- Hook draw for HUD, settings panel, and minimap overlay.
-- When FS25_MasterHUD is installed it owns our draw (its single suspend-aware loop
-- calls SoilMasterHUDBridge.drawStack), so this hook stands down to avoid double
-- drawing. When MasterHUD is absent this hook runs the exact same stack. The body
-- lives in SoilMasterHUDBridge.drawStack so the two paths can never diverge.
FSBaseMission.draw = Utils.appendedFunction(FSBaseMission.draw, function(mission)
    if not mission.isRunning then return end
    if SoilMasterHUDBridge and SoilMasterHUDBridge.active then return end
    if SoilMasterHUDBridge then
        SoilMasterHUDBridge.drawStack()
    end
end)

-- Install save/load hooks
hookSaveLoadEvents()

-- =========================================================
-- DEDICATED SERVER FIX: Force fillType registration
-- FS25 dedicated servers sometimes ignore <fillTypes> in modDesc.xml for script mods.
-- We must manually inject our fillTypes.xml into FillTypeManager before it loads mod filltypes.
-- =========================================================
if FillTypeManager and type(FillTypeManager.loadModFillTypes) == "function" then
    local function injectSFModFillTypes(fillTypeManager)
        if fillTypeManager.modsToLoad then
            local alreadyAdded = false
            for _, data in ipairs(fillTypeManager.modsToLoad) do
                if data[2] == modDirectory then
                    alreadyAdded = true
                    break
                end
            end
            if not alreadyAdded then
                SoilLogger.info("Dedi Server Fix: Forcing fillTypes.xml into modsToLoad queue")
                table.insert(fillTypeManager.modsToLoad, {modDirectory .. "fillTypes.xml", modDirectory, modName})
            end
        end
    end
    FillTypeManager.loadModFillTypes = Utils.prependedFunction(FillTypeManager.loadModFillTypes, injectSFModFillTypes)
end

-- TIP ON GROUND FIX: registration moved into loadedMission() below.
--
-- Root cause (documented after three failed hook attempts):
--   DensityMapHeightManager.loadMapData runs before fill types are available.
--   FillTypeManager.loadMapData appended hook also fires too early - the engine
--   processes <fillTypes> from modDesc.xml in a separate pass AFTER loadMapData
--   returns, so our fill types are nil at every earlier hook point.
--   The only guaranteed-safe window is Mission00.loadMission00Finished, where
--   g_fillTypeManager already resolves our fill type names (confirmed by HUD icon
--   patching working in the same callback).

-- Route mouse events to SoilHUD (for drag/resize edit mode).
-- Edit mode is entered via the SF_HUD_DRAG input action (player-assigned key) - not via RMB.
-- RMB only exits edit mode (and only when this mod is already in edit mode).
-- This guarantees RMB is never consumed during normal play, preserving
-- CoursePlay, AutoDrive, and other mods that rely on RMB.
local soilMouseHandler = {}
function soilMouseHandler:mouseEvent(posX, posY, isDown, isUp, button, eventUsed)
    -- BUILD 20:40 (FcMouseHandler pattern): resolve the manager live per event.
    -- The captured upvalue goes stale if this chunk is ever re-sourced; the
    -- module-scope sfm stays the fallback for early events before the global.
    local sfm = g_SoilFertilityManager
        or (g_currentMission ~= nil and g_currentMission.soilFertilityManager or nil)
        or sfm
    -- Tuning panel eats input when open (checked before settings panel - both can't be open simultaneously)
    if sfm and sfm.tuningPanel and sfm.tuningPanel:isOpen() then
        local consumed = sfm.tuningPanel:onMouseEvent(posX, posY, isDown, isUp, button, eventUsed)
        eventUsed = consumed or eventUsed
        return eventUsed
    end
    -- Crop tuning panel eats input when open (same exclusivity as the tuning panel)
    if sfm and sfm.cropTuningPanel and sfm.cropTuningPanel:isOpen() then
        local consumed = sfm.cropTuningPanel:onMouseEvent(posX, posY, isDown, isUp, button, eventUsed)
        eventUsed = consumed or eventUsed
        return eventUsed
    end
    -- Settings panel eats input first when open
    if sfm and sfm.settingsPanel and sfm.settingsPanel:isOpen() then
        local consumed = sfm.settingsPanel:onMouseEvent(posX, posY, isDown, isUp, button, eventUsed)
        eventUsed = consumed or eventUsed
        return eventUsed
    end
    if sfm and sfm.soilHUD then
        local consumed = sfm.soilHUD:onMouseEvent(posX, posY, isDown, isUp, button, eventUsed)
        eventUsed = consumed or eventUsed
    end
    if sfm and sfm.sprayerInfoPanel then
        local consumed = sfm.sprayerInfoPanel:onMouseEvent(posX, posY, isDown, isUp, button, eventUsed)
        eventUsed = consumed or eventUsed
    end
    if sfm and sfm.harvesterPanel then
        local consumed = sfm.harvesterPanel:onMouseEvent(posX, posY, isDown, isUp, button, eventUsed)
        eventUsed = consumed or eventUsed
    end
    return eventUsed
end
addModEventListener(soilMouseHandler)

-- [SF organic-compost] Console commands for the managed compost process.
if addConsoleCommand ~= nil then
    addConsoleCommand("sfFieldConditions", "Ground state at a point: sfFieldConditions [x z]", "consoleFieldConditions", nil)
    addConsoleCommand("sfCompostStatus", "Show compost batches", "consoleCompostStatus", nil)
    addConsoleCommand("sfCompostStart", "Start a batch: sfCompostStart <manureLitres> [biosolidsLitres]", "consoleCompostStart", nil)
    addConsoleCommand("sfCompostCollect", "Collect a ready batch: sfCompostCollect <batchId>", "consoleCompostCollect", nil)
end

function consoleCompostStatus()
    if g_CompostManager == nil then return "compost manager not initialised" end
    return g_CompostManager:consoleStatus()
end

function consoleCompostStart(manure, biosolids)
    if g_CompostManager == nil then return "compost manager not initialised" end
    if g_currentMission == nil or not g_currentMission:getIsServer() then return "server only" end
    local farmId = 0
    if g_currentMission.player ~= nil and g_currentMission.player.getOwnerFarmId ~= nil then
        farmId = g_currentMission.player:getOwnerFarmId()
    end
    if not farmId or farmId == 0 then return "no farm" end
    local feedstocks = {}
    if tonumber(manure) and tonumber(manure) > 0 then feedstocks.MANURE = tonumber(manure) end
    if tonumber(biosolids) and tonumber(biosolids) > 0 then feedstocks.BIOSOLIDS = tonumber(biosolids) end
    local id, why = g_CompostManager:startBatch(farmId, feedstocks)
    if id then return string.format("batch %d started (farm %d)", id, farmId) end
    return "start failed: " .. tostring(why)
end

function consoleCompostCollect(batchId)
    if g_CompostManager == nil then return "compost manager not initialised" end
    local n, why = g_CompostManager:collectBatch(tonumber(batchId))
    if n ~= nil then
        return string.format("collected %d L compost", n)
    end
    return "collect failed: " .. tostring(why or "unknown")
end

-- Console commands
function soilfertility()
    if g_SoilFertilityManager and g_SoilFertilityManager.settingsGUI then
        return g_SoilFertilityManager.settingsGUI:consoleCommandHelp()
    else
        print("=== Soil & Fertilizer Mod Commands ===")
        print("Type these commands in console (~):")
        print("SoilShowSettings - Show current settings")
        print("soilStatus - Show current mod status")
        print("SoilEnable/Disable - Enable/disable mod")
        print("SoilSetDifficulty 1|2|3 - Set difficulty")
        print("SoilSetFertility true|false - Toggle fertility system")
        print("SoilSetNutrients true|false - Toggle nutrient cycles")
        print("SoilSetFertilizerCosts true|false - Toggle fertilizer costs")
        print("SoilSetNotifications true|false - Toggle notifications")
        print("SoilSetSeasonalEffects true|false - Toggle seasonal effects")
        print("SoilSetRainEffects true|false - Toggle rain effects")
        print("SoilSetPlowingBonus true|false - Toggle plowing bonus")
        print("SoilResetSettings - Reset to defaults")
        print("SoilFieldInfo <fieldId> - Show field soil info")
        print("SoilSaveData - Force save soil data")
        print("SoilRerollFields - Re-roll starting soil for all fields (new regional variation)")
        print("SoilRerollUnownedFields - Re-roll starting soil for fields no farm owns (keeps every farm's)")
        print("")
        print("NOTE: In multiplayer, only server admins can change settings")
        print("================================")
        return "Soil & Fertilizer Mod commands listed above"
    end
end

-- soilStatus prints the report; soilStatusText (below) builds it and is what the
-- engine console command soilStatus returns (SoilSettingsGUI:consoleCommandStatus).
function soilStatus()
    print(soilStatusText() or "Soil & Fertilizer Mod not initialized")
end

-- The status report as text, or nil when the mod is not initialised. Read-only.
function soilStatusText()
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local s = g_SoilFertilityManager.settings
        local isMultiplayer = g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer
        local isServer = g_server ~= nil
        local isClient = g_client ~= nil

        local pfBridge = g_SoilFertilityManager.pfBridge
        local pfStatus = (pfBridge and pfBridge.isActive) and "ACTIVE - SF disabled" or "not detected"
        -- #1177: map-wide frozen-ground state, with the streak towards the next change.
        local fgState = g_SoilFertilityManager.soilSystem and g_SoilFertilityManager.soilSystem.frozenGround
        local groundStatus = fgState ~= nil and fgState:statusText(isServer) or "unknown"
        return string.format(
            "=== Soil & Fertilizer Status ===\n" ..
            "Mode: %s\n" ..
            "Role: %s\n" ..
            "Enabled: %s\n" ..
            "Precision Farming: %s\n" ..
            "Fertility System: %s\n" ..
            "Nutrient Cycles: %s\n" ..
            "Fertilizer Costs: %s\n" ..
            "Difficulty: %s\n" ..
            "Notifications: %s\n" ..
            "Seasonal Effects: %s\n" ..
            "Rain Effects: %s\n" ..
            "Ground: %s\n" ..
            "Plowing Bonus: %s\n" ..
            "================================",
            isMultiplayer and "Multiplayer" or "Singleplayer",
            isServer and "Server" or (isClient and "Client" or "Unknown"),
            tostring(s.enabled),
            pfStatus,
            tostring(s.fertilitySystem),
            tostring(s.nutrientCycles),
            tostring(s.fertilizerCosts),
            s:getDifficultyName(),
            tostring(s.showNotifications),
            tostring(s.seasonalEffects),
            tostring(s.rainEffects),
            groundStatus,
            tostring(s.plowingBonus)
        )
    end
    return nil
end

-- Debug: dump the controlled vehicle's (or its attached implement's) sprayer spec to
-- diagnose visual effect and swath-width problems. Console command: sfSprayerDebug.
function SoilSprayerDebug()
    local vehicle = SoilUtils.getLocalPlayerVehicle()
    if not vehicle then
        print("[SoilSprayerDebug] No controlled vehicle")
        return
    end
    -- The vehicle itself when it sprays, else the first attached implement that does.
    local target = nil
    local function findSprayer(obj, depth)
        if target ~= nil or obj == nil or depth > 4 then return end
        if obj.spec_sprayer then target = obj return end
        local aj = obj.spec_attacherJoints
        for _, impl in ipairs(aj and aj.attachedImplements or {}) do
            findSprayer(impl and impl.object, depth + 1)
        end
    end
    findSprayer(vehicle, 0)
    if target == nil then
        print("[SoilSprayerDebug] Vehicle has no spec_sprayer")
        return
    end
    vehicle = target
    local spec = vehicle.spec_sprayer

    local fm = g_fillTypeManager
    local fillUnitIdx = vehicle:getSprayerFillUnitIndex()
    local fillType    = vehicle:getFillUnitFillType(fillUnitIdx)
    local fillFT      = fm and fm:getFillTypeByIndex(fillType)
    local effectsVis  = vehicle:getAreEffectsVisible()
    local wap         = spec.workAreaParameters

    print(string.format("[SoilSprayerDebug] Vehicle: %s", tostring(vehicle.configFileName or "?")))
    print(string.format("  fillUnit=%d  fillType=%s(%s)  effectsVisible=%s",
        fillUnitIdx, tostring(fillType), tostring(fillFT and fillFT.name), tostring(effectsVis)))
    print(string.format("  wap.sprayType=%s  wap.sprayFillType=%s  wap.isActive=%s  wap.lastSprayTime=%s",
        tostring(wap and wap.sprayType), tostring(wap and wap.sprayFillType),
        tostring(wap and wap.isActive), tostring(wap and wap.lastSprayTime)))

    print(string.format("  spec.effects count=%d", spec.effects and #spec.effects or 0))
    print(string.format("  spec.sprayTypes count=%d", spec.sprayTypes and #spec.sprayTypes or 0))

    local function ftName(idx)
        local ft = fm and fm:getFillTypeByIndex(idx)
        return tostring(ft and ft.name or idx)
    end
    -- A spray type lists its fill types as an array of fill type names (the engine shape,
    -- Sprayer.lua), an array of indices, or a set keyed by index.
    local function ftNamesOf(list)
        if type(list) ~= "table" then return "nil" end
        local names = {}
        for k, val in pairs(list) do
            if type(k) == "number" and val == true then names[#names + 1] = ftName(k)
            elseif type(val) == "number" then names[#names + 1] = ftName(val)
            elseif type(val) == "string" then names[#names + 1] = val end
        end
        table.sort(names)
        return table.concat(names, ",")
    end
    for i, st in ipairs(spec.sprayTypes or {}) do
        print(string.format("  sprayType[%d]: fillTypes=[%s]  effects=%d  animNodes=%d  usageScale.workingWidth=%s",
            i, ftNamesOf(st.fillTypes),
            st.effects and #st.effects or 0,
            st.animationNodes and #st.animationNodes or 0,
            tostring(st.usageScale and st.usageScale.workingWidth)))
    end

    local activeSprayType = vehicle:getActiveSprayType()
    print(string.format("  getActiveSprayType() = %s", activeSprayType and "FOUND" or "nil"))
    print(string.format("  activeSprayType.index=%s  fillTypes=[%s]  currentFillType=%s",
        tostring(activeSprayType and activeSprayType.index),
        activeSprayType and ftNamesOf(activeSprayType.fillTypes) or "nil",
        ftName(fillType)))
    print(string.format("  _soilEffectsActive=%s  _soilManagedFillType=%s",
        tostring(spec._soilEffectsActive), tostring(spec._soilManagedFillType)))

    -- Swath width: what the engine says per work area, and what Soil uses for its footprint.
    local workAreas = vehicle.spec_workArea and vehicle.spec_workArea.workAreas or {}
    for i, wa in ipairs(workAreas) do
        local w = "n/a"
        if type(vehicle.getWorkAreaWidth) == "function" then
            local okW, v = pcall(vehicle.getWorkAreaWidth, vehicle, i)
            w = okW and tostring(v) or "error"
        end
        print(string.format("  workArea[%d]: getWorkAreaWidth=%s  sprayType=%s", i, w, tostring(wa.sprayType)))
    end
    local ss = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    local hm = ss and ss.hookManager
    if hm == nil then
        print("  Soil swath width: hook manager not available")
        return
    end
    local okN, nodes = pcall(hm._collectBoomNodes, hm, vehicle)
    nodes = okN and nodes or {}
    local okW, implWW = pcall(hm._implWorkingWidth, hm, vehicle)
    local okS, stWW = pcall(hm._sprayTypeWorkingWidth, hm, vehicle)
    local path = (#nodes >= 2) and "boom nodes" or "fallback (working width)"
    print(string.format("  Soil swath width: path=%s  boomNodes=%d  sprayTypeWorkingWidth=%s  implWorkingWidth=%s",
        path, #nodes, tostring(okS and stWW or nil), tostring(okW and implWW or nil)))
    local okL, line = pcall(hm.getBoomLineEndpoints, hm, vehicle, 0, 0)
    if okL and type(line) == "table" then
        print(string.format("  Soil footprint span=%.2f m", math.sqrt((line.bx - line.ax) ^ 2 + (line.bz - line.az) ^ 2)))
    else
        print("  Soil footprint span=none")
    end
end

-- Console command: the engine console only runs registered commands, so the global
-- function above could not be typed. A table target, as the other Soil console commands
-- use; output goes to the console and the log.
SoilSprayerDebugConsole = {}
function SoilSprayerDebugConsole:consoleSprayerDebug()
    SoilSprayerDebug()
    return "sfSprayerDebug: see output above"
end
if addConsoleCommand ~= nil then
    addConsoleCommand("sfSprayerDebug", "Dump the sprayer and swath width of the vehicle you drive", "consoleSprayerDebug", SoilSprayerDebugConsole)
end

-- Expose global console functions
getfenv(0)["soilfertility"] = soilfertility
getfenv(0)["soilStatus"] = soilStatus
getfenv(0)["soilStatusText"] = soilStatusText
getfenv(0)["SoilSprayerDebug"] = SoilSprayerDebug
getfenv(0)["soilEnable"] = function()
    if g_SoilFertilityManager and g_SoilFertilityManager.settingsGUI then
        return g_SoilFertilityManager.settingsGUI:consoleCommandSoilEnable()
    end
    return "Soil & Fertilizer Mod not initialized"
end
getfenv(0)["soilDisable"] = function()
    if g_SoilFertilityManager and g_SoilFertilityManager.settingsGUI then
        return g_SoilFertilityManager.settingsGUI:consoleCommandSoilDisable()
    end
    return "Soil & Fertilizer Mod not initialized"
end

print("========================================")
print("  FS25 Soil & Fertilizer Mod LOADED     ")
print("  Realistic soil management system      ")
print("  Type 'soilfertility' for commands     ")

print("========================================")



-- =========================================================
-- [SF-66] LIVE KEYBIND HINTS (BUILD 19:58)
-- =========================================================
-- Every on-screen surface that used to print a hard-coded default chord now
-- runs its resolved text through here, so a player who rebound (or never
-- bound) an action reads their OWN key instead of the shipped default.
--
-- Why a walker and not a gsub of known chords: the modifier is LOCALISED
-- (Shift / Umschalt / Maj / Maiusc / Skift / Vaihto ...) across 26 files, and
-- any enumerated vocabulary goes stale the first time a translator picks a
-- different word. Instead we anchor on the invariant part - "+<KEY>" - and walk
-- LEFT over letters to capture whatever this language calls the modifier.
--
-- Two guards keep that from eating real text, and both matter in a soil mod:
--   * the captured word must be at least 3 letters, so the "N+K" and "P+K" that
--     appear in nutrient copy are never touched (every real modifier name -
--     Alt, Maj, Shift, Skift, Umschalt - clears 3);
--   * it must start with a capital, which is true of every modifier name the
--     game prints and false of ordinary prose.
-- The trade is deliberate: a missed rewrite leaves today's stale hint, while a
-- wrong rewrite corrupts a sentence, so the guards fail toward doing nothing.
SoilLiveHint = SoilLiveHint or {}

-- Stale default KEY per action, as actually printed by the shipped strings.
-- A chord label can be TWO words. Only these qualifiers are ever consumed before a
-- modifier: the word before a modifier is usually a sentence verb ("Press Alt+M"),
-- and eating that would destroy the sentence. Harvested from the 280 chord
-- instances already present in this suite's own human-authored translations, where
-- the only two-word modifier phrase is "Right Shift", left in English in all 26.
SoilLiveHint.QUALIFIER_WORDS = {
    Right = true, Left = true, RIGHT = true, LEFT = true,
}

SoilLiveHint.ACTION_KEYS = {
    SF_HUD_DRAG        = "H",
    SF_VARIABLE_RATE   = "7",
    SF_SCOUT           = "K",
    SF_TREATMENT       = "T",
    SF_TOGGLE_AUTO     = "L",
    SF_CYCLE_MAP_LAYER = "M",
    SF_OPEN_SETTINGS   = "O",
    SF_HANDFUL         = "G",
}

--- Live chord for an action. Order per the packet: the suite's live binding,
--- then the proven engine overlay call, then an honest "unassigned" - never a
--- fabricated default, which is what put a confident wrong key on screen.
---@param actionName string
---@return string|nil chord, nil when the action is not loaded at all
function SoilLiveHint.chord(actionName)
    if actionName == nil then return nil end
    if RfLiveBinding ~= nil and RfLiveBinding.getChord ~= nil then
        local c = RfLiveBinding.getChord(actionName)
        if c then return c end
    end
    if g_inputDisplayManager ~= nil and InputAction ~= nil and InputAction[actionName] ~= nil then
        local ok, help = pcall(function()
            return g_inputDisplayManager:getControllerSymbolOverlays(InputAction[actionName], "", "", false)
        end)
        if ok and help and help.keys and #help.keys > 0 then
            local parts = {}
            for _, k in ipairs(help.keys) do parts[#parts + 1] = tostring(k) end
            return table.concat(parts, "+")
        end
    end
    if InputAction ~= nil and InputAction[actionName] == nil then
        -- Action not in this session at all: leave the text alone rather than
        -- claim it is unassigned.
        return nil
    end
    if RfLiveBinding ~= nil and RfLiveBinding.UNASSIGNED ~= nil then
        return RfLiveBinding.UNASSIGNED
    end
    return "unassigned"
end

--- The live chord AND why, for a caller that must not print an imperative
--- unless a real key exists. chord() above cannot say whether "unassigned" came
--- from an unbound action or from a missing helper, and a hint that reads
--- "unassigned to close" is the same defect as naming a factory key.
---@param actionName string
---@return string|nil chord
---@return string kind  one of "live", "unassigned", "absent"
function SoilLiveHint.chordKind(actionName)
    local c = SoilLiveHint.chord(actionName)
    if c == nil then return nil, "absent" end
    local unassigned = (RfLiveBinding ~= nil and RfLiveBinding.UNASSIGNED) or "unassigned"
    if c == unassigned or c == "unassigned" then return c, "unassigned" end
    return c, "live"
end

--- Replace "<localised modifier>+<KEY>" with `chord`, wherever it appears.
---@param text string
---@param keyLetter string  the single stale key character, e.g. "H"
---@param chord string
---@return string
function SoilLiveHint.swapChord(text, keyLetter, chord)
    if type(text) ~= "string" or type(keyLetter) ~= "string" or keyLetter == "" then return text end
    if type(chord) ~= "string" or chord == "" then return text end
    local needle = "+" .. keyLetter
    local out, i = {}, 1
    while true do
        local sPos, ePos = string.find(text, needle, i, true)
        if sPos == nil then break end
        -- Right edge: the key must end the token, not run into another word.
        local after = (ePos < #text) and string.sub(text, ePos + 1, ePos + 1) or ""
        local rightOk = (after == "") or (string.match(after, "%w") == nil)
        -- Walk left over the localised modifier word.
        local wStart = sPos
        while wStart > 1 and string.match(string.sub(text, wStart - 1, wStart - 1), "%a") ~= nil do
            wStart = wStart - 1
        end
        if wStart < i then wStart = i end
        local word = string.sub(text, wStart, sPos - 1)
        local wordOk = (#word >= 3) and (string.match(string.sub(word, 1, 1), "%u") ~= nil)
        -- Two-word labels: extend left over a QUALIFIER ("Right Shift+M"), never over
        -- an arbitrary word. Walking back one word only is what turned
        -- "Right Shift+M" into "Right <chord>" and left the qualifier on screen.
        if rightOk and wordOk then
            local qEnd = wStart - 1
            if qEnd >= 1 and string.sub(text, qEnd, qEnd) == " " then
                local qStart = qEnd
                while qStart > 1
                    and string.match(string.sub(text, qStart - 1, qStart - 1), "%a") ~= nil do
                    qStart = qStart - 1
                end
                local qword = string.sub(text, qStart, qEnd - 1)
                if SoilLiveHint.QUALIFIER_WORDS[qword] and qStart >= i then
                    local qBefore = (qStart > 1)
                        and string.sub(text, qStart - 1, qStart - 1) or ""
                    if (qBefore == "") or (string.match(qBefore, "%a") == nil) then
                        wStart = qStart
                    end
                end
            end
        end
        -- Left edge: nothing lettered may butt against the chord label.
        local before = (wStart > 1) and string.sub(text, wStart - 1, wStart - 1) or ""
        local leftOk = (before == "") or (string.match(before, "%a") == nil)
        if rightOk and wordOk and leftOk then
            out[#out + 1] = string.sub(text, i, wStart - 1)
            out[#out + 1] = chord
        else
            out[#out + 1] = string.sub(text, i, ePos)
        end
        i = ePos + 1
    end
    out[#out + 1] = string.sub(text, i)
    return table.concat(out)
end

--- Rewrite every stale Soil chord in one string to its live binding.
--- Cheap enough for a draw call: eight plain finds, each a no-op unless that
--- exact token is present.
---@param text string
---@param actions table|nil  optional list of action names; defaults to all
---@return string
function SoilLiveHint.rewrite(text, actions)
    if type(text) ~= "string" or text == "" then return text end
    if string.find(text, "+", 1, true) == nil then return text end

    -- A live chord is itself of the form "<modifier>+<KEY>", so writing one
    -- straight into the text puts a fresh target in front of the passes that
    -- have not run yet: bind HUD drag to Right Shift+K and the scout pass would
    -- find the "+K" this pass just inserted and overwrite it with scout's key.
    -- So each pass writes a sentinel containing no "+", and the real chords go
    -- in once at the end, after all scanning is finished.
    local marks = {}
    local function place(name)
        local key = SoilLiveHint.ACTION_KEYS[name]
        if key == nil then return end
        local c = SoilLiveHint.chord(name)
        if c == nil then return end
        marks[#marks + 1] = c
        text = SoilLiveHint.swapChord(text, key, string.char(1) .. tostring(#marks) .. string.char(1))
    end

    if actions ~= nil then
        for _, name in ipairs(actions) do place(name) end
    else
        for name in pairs(SoilLiveHint.ACTION_KEYS) do place(name) end
    end

    for idx = 1, #marks do
        local token = string.char(1) .. tostring(idx) .. string.char(1)
        local at = string.find(text, token, 1, true)
        while at ~= nil do
            text = string.sub(text, 1, at - 1) .. marks[idx] .. string.sub(text, at + #token)
            at = string.find(text, token, 1, true)
        end
    end
    return text
end
