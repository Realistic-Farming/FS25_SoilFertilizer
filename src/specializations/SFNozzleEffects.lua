-- SFNozzleEffects - per-nozzle See & Spray specialization for SF mod sprayers.
-- Clones sprayerNozzleEffect.i3d once per nozzle, animates with shader parameters,
-- and individually suppresses nozzles when no enabled See & Spray sensor exceeds
-- its threshold 1m ahead. Mirrors PF's ExtendedSprayerEffects pattern.
-- No PF dependency - ever.

SFNozzleEffects = SFNozzleEffects or {}
-- Derive the spec table name from the actual mod environment so the spec keeps
-- working regardless of the mod folder/zip name (REFINED rename safety).
SFNozzleEffects.SPEC_TABLE_NAME = "spec_" .. ((SoilFertilizerModName or g_currentModName) or "FS25_SoilFertilizer_Refined") .. ".sfNozzleEffects"

-- Fade direction vectors (mirrors PF ESE constants)
SFNozzleEffects.FADE_DIR_OFF   = {0,  0}
SFNozzleEffects.FADE_DIR_START = {0,  1}
SFNozzleEffects.FADE_DIR_STOP  = {0, -1}

local STATE_OFF         = 0
local STATE_ON          = 1
local STATE_TURNING_ON  = 2
local STATE_TURNING_OFF = 3

local CELL_SIZE = 10   -- matches SoilConstants.ZONE.CELL_SIZE
local FADE_TIME = 250  -- ms, matches PF effectFadeTime

-- Class-level shared state - one i3d template serves all vehicle instances.
SFNozzleEffects._templateNode = nil
SFNozzleEffects._i3dReady     = false

-- Called from main.lua after module load, before any vehicles instantiate.
function SFNozzleEffects.init(modDir)

    local path = modDir .. "shared/sprayerNozzleEffect.i3d"
    g_i3DManager:loadI3DFileAsync(path, true, true, SFNozzleEffects._onI3DLoaded, nil, {})

    -- Install the global injector so See & Spray is buyable on EVERY sprayer.
    -- Same pattern as Variable Tire Pressure: hook
    -- TypeManager.validateTypes and add this spec to every vehicle type that already
    -- has the base "sprayer" spec. The spec itself is unchanged - it already supports
    -- base sprayers (see the Condor path in onUpdate) and no-ops when See & Spray is
    -- not purchased (getSprayerUsage returns vanilla behaviour for hasAny == false).
    if TypeManager and type(TypeManager.validateTypes) == "function" then
        TypeManager.validateTypes = Utils.prependedFunction(
            TypeManager.validateTypes, SFNozzleEffects.registerGlobally)
    end

    -- Injecting the spec is not enough - the Yes/No *purchase* configuration must also be
    -- present on every sprayer store item, or there's nothing to buy. Base-game sprayer
    -- XMLs never declare <sfSeeSpray>, so synthesize it for them at store-load time.
    SFNozzleEffects.installConfigInjector()
end

-- Price of the combined See & Spray upgrade (single purchase enables weed+pest+disease).
SFNozzleEffects.SEE_SPRAY_PRICE = 2500

-- Make the combined See & Spray Yes/No configuration buyable on EVERY sprayer, not only
-- vehicles whose XML declares it. Mirrors PF SprayerNodeData's getConfigurationsFromXML
-- override exactly (synthesize a 2-item VehicleConfigurationItem set) - no PF dependency.
function SFNozzleEffects.installConfigInjector()
    if SFNozzleEffects._didInstallConfigInjector then return end
    if ConfigurationUtil == nil or type(ConfigurationUtil.getConfigurationsFromXML) ~= "function" then
        SoilLogger.warning("[SFNozzleEffects] ConfigurationUtil.getConfigurationsFromXML unavailable - See & Spray shop config disabled")
        return
    end
    SFNozzleEffects._didInstallConfigInjector = true

    -- Capture the original explicitly (Utils.overwrittenFunction is a no-op stub in the
    -- debug source; a manual closure has unambiguous, controlled call semantics).
    local origGetConfigs = ConfigurationUtil.getConfigurationsFromXML
    ConfigurationUtil.getConfigurationsFromXML = function(manager, xmlFile, key, baseDir, customEnvironment, isMod, storeItem)
        local configurations, defaultConfigurationIds =
            origGetConfigs(manager, xmlFile, key, baseDir, customEnvironment, isMod, storeItem)

        -- Vehicles only (placeables use a different manager), the config type must be
        -- registered, the item must be a sprayer, and the XML must not already declare it.
        if SFNozzleEffects._seeSprayConfigRegistered
            and manager == g_vehicleConfigurationManager
            and xmlFile ~= nil and key ~= nil
            and xmlFile:hasProperty(key .. ".sprayer") then

            configurations         = configurations or {}
            defaultConfigurationIds = defaultConfigurationIds or {}

            if configurations["sfSeeSpray"] == nil then
                local items = {}

                local no = VehicleConfigurationItem.new("sfSeeSpray")
                no.isDefault     = true
                no.name          = g_i18n:getText("configuration_valueNo")
                no.index         = 1
                no.saveId        = "1"
                no.price         = 0
                no.isYesNoOption = true
                table.insert(items, no)

                local yes = VehicleConfigurationItem.new("sfSeeSpray")
                yes.name          = g_i18n:getText("configuration_valueYes")
                yes.index         = 2
                yes.saveId        = "2"
                yes.price         = SFNozzleEffects.SEE_SPRAY_PRICE
                yes.isYesNoOption = true
                table.insert(items, yes)

                defaultConfigurationIds["sfSeeSpray"] = ConfigurationUtil.getDefaultConfigIdFromItems(items)
                configurations["sfSeeSpray"] = items
            end
        end

        return configurations, defaultConfigurationIds
    end

    SoilLogger.info("[SFNozzleEffects] See & Spray shop config injector installed")
end

-- Inject SFNozzleEffects into all sprayer vehicle types (global See & Spray).
-- Guarded so it only runs once even though validateTypes can fire multiple times.
function SFNozzleEffects.registerGlobally()
    if SFNozzleEffects._didRegisterGlobally then return end
    SFNozzleEffects._didRegisterGlobally = true

    local shortName = "sfNozzleEffects"
    local fullName  = ((SoilFertilizerModName or g_currentModName) or "FS25_SoilFertilizer") .. "." .. shortName

    -- The spec is normally registered via modDesc <specialization>; register it here as
    -- a fallback only if that did not happen (never double-register - that errors).
    if g_specializationManager and
       g_specializationManager:getSpecializationByName(fullName) == nil then
        local filename = Utils.getFilename(
            "src/specializations/SFNozzleEffects.lua", (SoilFertilizerModDirectory or g_currentModDirectory))
        g_specializationManager:addSpecialization(fullName, "SFNozzleEffects", filename, nil)
    end

    if not (g_vehicleTypeManager and g_vehicleTypeManager.types) then return end

    local added = 0
    for typeName, vehicleType in pairs(g_vehicleTypeManager.types) do
        if vehicleType and vehicleType.specializationsByName then
            local hasSprayer = vehicleType.specializationsByName["sprayer"] ~= nil
            -- Internals may key by either the full or short name - check both.
            local hasAlready = (vehicleType.specializationsByName[fullName] ~= nil)
                or (vehicleType.specializationsByName[shortName] ~= nil)
            if hasSprayer and not hasAlready then
                g_vehicleTypeManager:addSpecialization(typeName, fullName)
                added = added + 1
            end
        end
    end
    SoilLogger.info("[SFNozzleEffects] See & Spray injected into %d sprayer vehicle type(s)", added)
end

function SFNozzleEffects._onI3DLoaded(_, i3dNode, failedReason, args)
    if i3dNode ~= nil and i3dNode ~= 0 then
        SFNozzleEffects._templateNode = getChildAt(i3dNode, 0)
        unlink(SFNozzleEffects._templateNode)
        delete(i3dNode)
        SFNozzleEffects._i3dReady = true
        SoilLogger.info("[SFNozzleEffects] Effect i3d loaded - shader plane template ready")
    else
        SoilLogger.warning("[SFNozzleEffects] sprayerNozzleEffect.i3d failed to load (reason=%s) - shader effects disabled, fluid scaling still active", tostring(failedReason))
    end
end

-- ── Helper: clone effect nodes onto all nozzles (called once template is ready) ─

local function sfSetupEffectNodes(vehicle)
    local spec = vehicle[SFNozzleEffects.SPEC_TABLE_NAME]
    if not spec or not SFNozzleEffects._templateNode then return end

    local material = g_materialManager and g_materialManager:getMaterial(FillType.LIQUIDFERTILIZER, "sprayer", 1)

    for _, effectData in ipairs(spec.sprayerEffects) do
        local ok, effectNode = pcall(clone, SFNozzleEffects._templateNode, false, false, false)
        if ok and effectNode and effectNode ~= 0 then
            if material then setMaterial(effectNode, material, 0) end

            -- Initialise shader params - nozzle starts fully OFF
            effectData.fadeCur = {1, -1}
            setShaderParameter(effectNode, "fadeProgress", effectData.fadeCur[1], effectData.fadeCur[2], 0, 0, false)
            setShaderParameter(effectNode, "offsetUV",     math.random(), math.random(), 0, 0, false)
            setShaderParameter(effectNode, "isPulsating",  0, nil, nil, nil, false)
            setShaderParameter(effectNode, "blinkMulti",   1, 1, 100, math.random() * 100, false)

            -- Attach to nozzle anchor (probeNode is the physical nozzle transform node)
            link(effectData.probeNode, effectNode)

            effectData.effectNode = effectNode
            effectData.state      = STATE_OFF
            effectData.fadeDir    = SFNozzleEffects.FADE_DIR_OFF
        end
    end

    SoilLogger.info("[SFNozzleEffects] %d effect nodes linked on %s",
        spec.numCustomEffects, tostring(vehicle.configFileName))
end

-- ── Specialization registration ───────────────────────────────────────────────

function SFNozzleEffects.initSpecialization()
    local schema = Vehicle.xmlSchema
    schema:setXMLSpecializationType("SFNozzleEffects")

    schema:register(XMLValueType.INT,          "vehicle.sprayer.nozzles(?)#foldingConfigurationIndex", "Folding config index for this nozzle group", 1)
    schema:register(XMLValueType.NODE_INDEX,   "vehicle.sprayer.nozzles(?).nozzle(?)#node",            "Nozzle anchor node")
    schema:register(XMLValueType.VECTOR_TRANS, "vehicle.sprayer.nozzles(?).nozzle(?)#translation",     "Translation offset from anchor node")
    schema:register(XMLValueType.VECTOR_ROT,   "vehicle.sprayer.nozzles(?).nozzle(?)#rotation",        "Rotation offset from anchor node")

    schema:setXMLSpecializationType()

    -- Register See & Spray as a single combined Yes/No shop configuration.
    -- One purchase enables weed + pest + disease spot-spraying together.
    -- (Previously three separate configs; consolidated to one per #678 follow-up.)
    -- Mirrors PF WeedSpotSpray.initSpecialization() pattern.
    if g_vehicleConfigurationManager then
        g_vehicleConfigurationManager:addConfigurationType(
            "sfSeeSpray",
            g_i18n:getText("sf_config_seeSpray"),
            "sfSeeSpray",
            VehicleConfigurationItem
        )
        -- Gate the shop-config injector: only synthesize items for a registered type.
        SFNozzleEffects._seeSprayConfigRegistered = true
    end
end

function SFNozzleEffects.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(Sprayer, specializations)
end

function SFNozzleEffects.registerFunctions(vehicleType)
    -- NOTE: these names are intentionally sf-prefixed and unique. Another sprayer-effects
    -- specialization in the wild registers updateExtendedSprayerNozzleEffectsState /
    -- updateExtendedSprayerNozzleEffectState / getNumExtendedSprayerNozzleEffectsActive
    -- with a DIFFERENT signature (its ...EffectsState takes an extra useFullSection arg).
    -- Sharing those names lets one spec overwrite the other, so the 5-arg caller would hit
    -- our 4-arg function and pass a boolean into lastSpeed (the SFNozzleEffects:419
    -- "compare boolean < number" crash, issue #636). Never reuse those names here.
    SpecializationUtil.registerFunction(vehicleType, "sfGetNumNozzleEffectsActive",  SFNozzleEffects.sfGetNumNozzleEffectsActive)
    SpecializationUtil.registerFunction(vehicleType, "sfUpdateNozzleEffectsState",   SFNozzleEffects.sfUpdateNozzleEffectsState)
    SpecializationUtil.registerFunction(vehicleType, "sfUpdateNozzleEffectState",    SFNozzleEffects.sfUpdateNozzleEffectState)
end

function SFNozzleEffects.registerOverwrittenFunctions(vehicleType)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "getSprayerUsage",      SFNozzleEffects.getSprayerUsage)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "getAreEffectsVisible", SFNozzleEffects.getAreEffectsVisible)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "getIsWorkAreaActive",  SFNozzleEffects.getIsWorkAreaActive)
end

function SFNozzleEffects.registerEventListeners(vehicleType)
    SpecializationUtil.registerEventListener(vehicleType, "onPreLoad",  SFNozzleEffects)
    SpecializationUtil.registerEventListener(vehicleType, "onLoad",     SFNozzleEffects)
    SpecializationUtil.registerEventListener(vehicleType, "onPostLoad", SFNozzleEffects)
    SpecializationUtil.registerEventListener(vehicleType, "onUpdate",   SFNozzleEffects)
    SpecializationUtil.registerEventListener(vehicleType, "onDelete",   SFNozzleEffects)
end

-- ── onPreLoad - read vehicle purchase configurations ─────────────────────────

function SFNozzleEffects:onPreLoad(savegame)
    local spec = self[SFNozzleEffects.SPEC_TABLE_NAME]
    -- Combined config: configurations["sfSeeSpray"] = 1 → No, 2 → Yes (FS25 Yes/No convention).
    -- One purchase enables all three targets.
    local combined = (self.configurations["sfSeeSpray"] or 1) > 1
    -- Backward compatibility: vehicles bought before the consolidation stored three
    -- separate per-target configs. Honour those so existing saves keep working.
    local oldWeed    = (self.configurations["sfSeeSprayWeed"]    or 1) > 1
    local oldPest    = (self.configurations["sfSeeSprayPest"]    or 1) > 1
    local oldDisease = (self.configurations["sfSeeSprayDisease"] or 1) > 1
    spec.seeSprayWeed    = combined or oldWeed
    spec.seeSprayPest    = combined or oldPest
    spec.seeSprayDisease = combined or oldDisease
    SoilLogger.debug("[SFNozzleEffects] onPreLoad: seeSprayWeed=%s seeSprayPest=%s seeSprayDisease=%s",
        tostring(spec.seeSprayWeed), tostring(spec.seeSprayPest), tostring(spec.seeSprayDisease))
end

-- ── onLoad - read nozzle nodes from XML ──────────────────────────────────────

function SFNozzleEffects:onLoad(savegame)
    local spec = self[SFNozzleEffects.SPEC_TABLE_NAME]

    spec.sprayerEffects          = {}
    spec.sprayerEffectsBySection = {}
    spec.hasCustomEffects        = false
    spec.numCustomEffects        = 0
    spec.pwmEnabled              = false
    spec.effectFadeTime          = FADE_TIME
    spec.effectsDirty            = false
    spec._effectsPending         = false

    spec._sfFieldId    = nil
    spec._sfFieldTimer = 0

    spec._groundTypeMapId   = nil
    spec._groundTypeFirstCh = 0
    spec._groundTypeNumCh   = 0

    spec.pendingNozzles = {}
    SoilLogger.debug("[SFNozzleEffects] onLoad: %s", tostring(self.configFileName))

    local groupCount = 0
    self.xmlFile:iterate("vehicle.sprayer.nozzles", function(_, nozzlesKey)
        groupCount = groupCount + 1
        local foldingIdx    = self.xmlFile:getValue(nozzlesKey .. "#foldingConfigurationIndex", 1)
        local activeFolding = self.configurations["folding"]
        local isActive = (foldingIdx == activeFolding) or (activeFolding == nil and foldingIdx == 1)
        SoilLogger.debug("[SFNozzleEffects]   nozzle group %d: foldingIdx=%s activeFolding=%s isActive=%s",
            groupCount, tostring(foldingIdx), tostring(activeFolding), tostring(isActive))
        if isActive then
            self.xmlFile:iterate(nozzlesKey .. ".nozzle", function(_, key)
                local node = self.xmlFile:getValue(key .. "#node", nil, self.components, self.i3dMappings)
                if node ~= nil then
                    spec.pendingNozzles[#spec.pendingNozzles + 1] = node
                end
            end)
        end
    end)
    SoilLogger.debug("[SFNozzleEffects] onLoad done: %d groups, %d nozzles pending",
        groupCount, #spec.pendingNozzles)
end

-- ── onPostLoad - section mapping then effect node setup ───────────────────────

function SFNozzleEffects:onPostLoad(savegame)
    local spec     = self[SFNozzleEffects.SPEC_TABLE_NAME]
    local spec_vww = self.spec_variableWorkWidth

    if spec_vww == nil or spec_vww.sections == nil or #spec_vww.sections == 0 then
        spec.pendingNozzles = nil
        return
    end

    -- Real index of the centre VWW section. Nozzles remap the centre to sentinel
    -- sectionIndex 0 (so it skips the section.isActive gate), but deposition gating needs
    -- the centre's TRUE section index so getIsWorkAreaActive can suppress it too when See &
    -- Spray finds no target - otherwise the centre leaks product while the boom holds.
    spec.centerSectionIndex = nil
    for _, section in ipairs(spec_vww.sections) do
        if section.isCenter then spec.centerSectionIndex = section.index; break end
    end

    local minWidth = 1
    if spec_vww.sectionNodes and #spec_vww.sectionNodes > 0 then
        local sn     = spec_vww.sectionNodes[1]
        local startX = sn.startTransX or (sn.startTrans and sn.startTrans[1]) or 1
        minWidth     = math.abs(startX)
    end

    for _, nozzleNode in ipairs(spec.pendingNozzles) do
        local ok, xOffset = pcall(function()
            local x, _, _ = localToLocal(nozzleNode, self:getParentComponent(nozzleNode), 0, 0, 0)
            return x
        end)
        if not ok then xOffset = 0 end

        local sectionIndex = 0
        if xOffset > minWidth and spec_vww.sectionsLeft then
            for _, section in ipairs(spec_vww.sectionsLeft) do
                if xOffset <= section.widthAbs then
                    sectionIndex = section.index
                    break
                end
            end
        elseif xOffset < -minWidth and spec_vww.sectionsRight then
            for _, section in ipairs(spec_vww.sectionsRight) do
                if xOffset >= section.widthAbs then
                    sectionIndex = section.index
                    break
                end
            end
        end

        local effectData = {
            effectNode   = nil,               -- populated by sfSetupEffectNodes once i3d ready
            probeNode    = nozzleNode,         -- physical anchor - used for localToWorld probing
            fadeCur      = {1, -1},            -- shader fade progress: {1,-1} = fully off
            fadeDir      = SFNozzleEffects.FADE_DIR_OFF,
            state        = STATE_OFF,
            sectionIndex = sectionIndex,
            isActive     = false,
        }

        spec.sprayerEffects[#spec.sprayerEffects + 1] = effectData

        if spec.sprayerEffectsBySection[sectionIndex] == nil then
            spec.sprayerEffectsBySection[sectionIndex] = {}
        end
        spec.sprayerEffectsBySection[sectionIndex][#spec.sprayerEffectsBySection[sectionIndex] + 1] = effectData
    end

    spec.pendingNozzles   = nil

    -- ── Virtual-nozzle fallback (no <sprayer.nozzles> in the vehicle XML) ─────────
    -- See & Spray is now injected onto every sprayer, but only the removed JD rigs ever
    -- declared <sprayer.nozzles>. Base-game sprayers declare none, so the loop above
    -- produces zero effects and the whole per-nozzle engine (field-boundary passes +
    -- per-cell threshold) never runs - See & Spray degrades to a crude whole-tank gate.
    -- Restore per-section behaviour by synthesising one virtual nozzle per VWW section,
    -- probing at the section's outer-edge node (the point that crosses the headland first).
    --
    -- Gated on See & Spray being purchased: without it we must NOT flip hasCustomEffects
    -- true, or getAreEffectsVisible would suppress vanilla spray visuals on every stock
    -- sprayer in the game and getSprayerUsage would start alpha-scaling them. Only the
    -- sprayers the player actually upgraded get the custom engine.
    local hasAnySeeSpray = spec.seeSprayWeed or spec.seeSprayPest or spec.seeSprayDisease
    if hasAnySeeSpray and #spec.sprayerEffects == 0 then
        for _, section in ipairs(spec_vww.sections) do
            -- Non-centre sections probe at maxWidthNode (their outer edge). Centre sections
            -- have no reliable maxWidthNode and their isActive flag is never maintained by
            -- updateSectionStates, so probe at the vehicle root and map to sectionIndex 0
            -- (the convention that skips the section.isActive gate - a centre nozzle is
            -- always on, exactly like the XML-nozzle path above).
            local probeNode = (not section.isCenter and section.maxWidthNode) or self.rootNode
            if probeNode ~= nil and probeNode ~= 0 then
                local sectionIndex = section.isCenter and 0 or (section.index or 0)
                local effectData = {
                    effectNode   = nil,
                    probeNode    = probeNode,
                    fadeCur      = {1, -1},
                    fadeDir      = SFNozzleEffects.FADE_DIR_OFF,
                    state        = STATE_OFF,
                    sectionIndex = sectionIndex,
                    isActive     = false,
                    isSynthetic  = true,          -- derived from VWW geometry, not XML
                }

                spec.sprayerEffects[#spec.sprayerEffects + 1] = effectData

                if spec.sprayerEffectsBySection[sectionIndex] == nil then
                    spec.sprayerEffectsBySection[sectionIndex] = {}
                end
                local bucket = spec.sprayerEffectsBySection[sectionIndex]
                bucket[#bucket + 1] = effectData
            end
        end

        SoilLogger.debug("[SFNozzleEffects] synthesized %d virtual nozzle(s) from %d VWW section(s) for %s",
            #spec.sprayerEffects, #spec_vww.sections, tostring(self.configFileName))
    end

    -- Cache ground-type density map channels for the field boundary check.
    -- Must extract only the GROUND_TYPE channel; reading the full terrainDetailId
    -- packs in angle/spray bits that can be non-zero even on headland grass.
    if g_currentMission and g_currentMission.fieldGroundSystem then
        local mapId, firstCh, numCh = g_currentMission.fieldGroundSystem:getDensityMapData(FieldDensityMap.GROUND_TYPE)
        spec._groundTypeMapId   = mapId
        spec._groundTypeFirstCh = firstCh
        spec._groundTypeNumCh   = numCh
    end

    spec.numCustomEffects = #spec.sprayerEffects
    spec.hasCustomEffects = spec.numCustomEffects > 0

    -- Real effect nodes = XML nozzles that clone a shader plane. Synthetic virtual
    -- nozzles (injected base-game sprayers with no <sprayer.nozzles>) have effectNode = nil
    -- and draw nothing, so getAreEffectsVisible must NOT suppress the vanilla spray for
    -- them - doing so leaves nothing on screen (the e0e3b18 too-light regression).
    spec.hasRealEffects = false
    for _, ed in ipairs(spec.sprayerEffects) do
        if not ed.isSynthetic then
            spec.hasRealEffects = true
            break
        end
    end

    if spec.hasCustomEffects then
        if SFNozzleEffects._i3dReady then
            sfSetupEffectNodes(self)
        else
            spec._effectsPending = true   -- retry in onUpdate once i3d has landed
        end
    end
end

-- ── onDelete - release all cloned effect nodes ────────────────────────────────

function SFNozzleEffects:onDelete()
    local spec = self[SFNozzleEffects.SPEC_TABLE_NAME]
    if not spec then return end
    for _, effectData in ipairs(spec.sprayerEffects or {}) do
        if effectData.effectNode then
            delete(effectData.effectNode)
            effectData.effectNode = nil
        end
    end
end

-- ── onUpdate - field ID cache, nozzle state, shader fade animation ────────────

function SFNozzleEffects:onUpdate(dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)
    local spec = self[SFNozzleEffects.SPEC_TABLE_NAME]
    if not spec.hasCustomEffects then
        -- Non-custom-nozzle vehicles (e.g. Condor) still need the field ID cache when
        -- See & Spray is purchased so that getSprayerUsage can gate consumption
        -- when there is no target pressure.
        local hasAny = spec.seeSprayWeed or spec.seeSprayPest or spec.seeSprayDisease
        if hasAny then
            spec._sfFieldTimer = spec._sfFieldTimer + dt
            if spec._sfFieldTimer >= 1000 then
                spec._sfFieldTimer = 0
                local sfm = g_SoilFertilityManager
                if sfm and sfm.soilSystem then
                    local pok, rx, _, rz = pcall(getWorldTranslation, self.rootNode)
                    if pok and rx then
                        local fieldId = nil
                        local fok, f = pcall(function() return g_fieldManager:getFieldAtWorldPosition(rx, rz) end)
                        if fok and f and f.farmland then
                            fieldId = f.farmland.id
                        elseif g_farmlandManager then
                            local lok, fl = pcall(function() return g_farmlandManager:getFarmlandAtWorldPosition(rx, rz) end)
                            if lok and fl and fl.id and fl.id > 0 then fieldId = fl.id end
                        end
                        spec._sfFieldId = fieldId
                    end
                end
            end
        end
        return
    end

    -- Deferred effect node setup: i3d may not have been ready at onPostLoad time.
    if spec._effectsPending then
        if SFNozzleEffects._i3dReady then
            sfSetupEffectNodes(self)
            spec._effectsPending = false
        else
            return  -- still waiting; fluid scaling still inactive but no crash
        end
    end

    -- Refresh field ID cache once per second from vehicle root position.
    spec._sfFieldTimer = spec._sfFieldTimer + dt
    if spec._sfFieldTimer >= 1000 then
        spec._sfFieldTimer = 0
        local sfm = g_SoilFertilityManager
        if sfm and sfm.soilSystem then
            local pok, rx, _, rz = pcall(getWorldTranslation, self.rootNode)
            if pok and rx then
                local fieldId = nil
                local fok, f = pcall(function() return g_fieldManager:getFieldAtWorldPosition(rx, rz) end)
                if fok and f and f.farmland then
                    fieldId = f.farmland.id
                elseif g_farmlandManager then
                    local lok, fl = pcall(function() return g_farmlandManager:getFarmlandAtWorldPosition(rx, rz) end)
                    if lok and fl and fl.id and fl.id > 0 then fieldId = fl.id end
                end
                spec._sfFieldId = fieldId
            end
        end
    end

    -- Update per-nozzle active state (also triggers fade direction transitions).
    local isTurnedOn = self:getIsTurnedOn()
    local lastSpeed  = tonumber(self.getLastSpeed and self:getLastSpeed()) or 0
    self:sfUpdateNozzleEffectsState(spec.sprayerEffects, dt, isTurnedOn, lastSpeed)

    -- Aggregate the per-nozzle See & Spray decision into a per-section flag so
    -- getIsWorkAreaActive can gate the ACTUAL ground deposition per section (not just the
    -- fluid usage). A section is suppressed when it has nozzles and none are active (no
    -- target confirmed / crossed the field boundary). The centre nozzle (sentinel
    -- sectionIndex 0) is tracked separately as centerActive so its See & Spray decision
    -- gates the centre work area too, instead of the centre always leaking product.
    local sectionActive = {}
    local centerActive  = nil
    local anyActive     = false
    for _, ed in ipairs(spec.sprayerEffects) do
        local idx = ed.sectionIndex
        if ed.isActive then anyActive = true end
        if idx ~= nil and idx ~= 0 then
            if sectionActive[idx] == nil then sectionActive[idx] = false end
            if ed.isActive then sectionActive[idx] = true end
        elseif idx == 0 then
            if centerActive == nil then centerActive = false end
            if ed.isActive then centerActive = true end
        end
    end
    spec.sectionActive = sectionActive
    spec.centerActive  = centerActive
    -- #1154 follow-up (a): whether any nozzle at all is open, for an undivided boom (getIsWorkAreaActive).
    spec.anyNozzleActive = anyActive
    -- #1154 follow-up (b): tell the player in the cab when See & Spray itself has closed the whole boom.
    SFNozzleEffects.sfCheckWholeBoomClosed(self, spec)

    -- Animate shader fade transitions for any nozzle with an effect node.
    for _, effectData in ipairs(spec.sprayerEffects) do
        local effectNode = effectData.effectNode
        if effectNode then
            local state = effectData.state
            if state == STATE_TURNING_ON or state == STATE_TURNING_OFF then
                local fadeCur = effectData.fadeCur
                local fadeDir = effectData.fadeDir
                fadeCur[1] = math.max(-1, math.min(1, fadeCur[1] + fadeDir[1] * (dt / FADE_TIME)))
                fadeCur[2] = math.max(-1, math.min(1, fadeCur[2] + fadeDir[2] * (dt / FADE_TIME)))
                setShaderParameter(effectNode, "fadeProgress", fadeCur[1], fadeCur[2], 0, 0, false)

                if state == STATE_TURNING_OFF and fadeCur[2] <= -1 then
                    effectData.state   = STATE_OFF
                    effectData.fadeDir = SFNozzleEffects.FADE_DIR_OFF
                elseif state == STATE_TURNING_ON and fadeCur[2] >= 1 then
                    effectData.state   = STATE_ON
                    effectData.fadeDir = SFNozzleEffects.FADE_DIR_OFF
                end
            end
        end
    end
end

--- #1154 follow-up (b): a message when See & Spray has closed
--- the whole boom by its own judgement (every nozzle closed as "full" or "notarget"; a nozzle
--- closed for any other reason keeps it from counting), so a player knows why nothing is going
--- down. Once per closing (the boom must reopen before it can say it again), not more often than
--- SS_MESSAGE_GAP_MS, and only on the machine whose player is in the vehicle: onUpdate runs on
--- every machine, and in 1.25.1 its arguments are not input flags (Vehicle.lua raises it with
--- dt, mapBoundingSize, wx, wy), so the engine's own getIsActiveForInput(true, true) decides.
--- Through the soil system's showNotification, which respects the notifications setting.
SFNozzleEffects.SS_MESSAGE_GAP_MS = 30000
function SFNozzleEffects.sfCheckWholeBoomClosed(vehicle, spec)
    local effects = spec.sprayerEffects
    local closedBySS = effects ~= nil and #effects > 0
    local reason = nil
    if closedBySS then
        for _, ed in ipairs(effects) do
            if ed.isActive or ed.ssClosed == nil then closedBySS = false; break end
            if ed.ssClosed == "full" or reason == nil then reason = ed.ssClosed end
        end
    end
    if not closedBySS then spec._ssWholeClosed = false; return end
    if spec._ssWholeClosed then return end
    spec._ssWholeClosed = true
    local now = g_time or 0
    -- #1174: the decision appeared nowhere in log.txt, so a report could not say whether See & Spray
    -- had closed the boom or why. One line per closing (the boom must reopen to log again) and not
    -- more often than SS_MESSAGE_GAP_MS, so a boom that flaps across patchy weeds cannot fill the
    -- log. On every machine, whether or not a message is shown. The weed reading is the first nozzle's.
    if spec._ssLogAt == nil or now - spec._ssLogAt >= SFNozzleEffects.SS_MESSAGE_GAP_MS then
        spec._ssLogAt = now
        local weedRead = effects[1] and effects[1].ssWeedRead or "n/a"
        SoilLogger.info("See & Spray closed every nozzle on vehicle %s: %s (weed reading: %s)",
            tostring(vehicle.id), tostring(reason), tostring(weedRead))
    end
    if spec._ssMessageAt ~= nil and now - spec._ssMessageAt < SFNozzleEffects.SS_MESSAGE_GAP_MS then return end
    if type(vehicle.getIsActiveForInput) ~= "function" or not vehicle:getIsActiveForInput(true, true) then return end
    local ss = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if ss == nil or type(ss.showNotification) ~= "function" or g_i18n == nil then return end
    spec._ssMessageAt = now
    local key = (reason == "full") and "sf_ss_closed_full" or "sf_ss_closed_notarget"
    ss:showNotification(g_i18n:getText("sf_see_spray_panel_title"), g_i18n:getText(key))
end

-- ── Nozzle state functions ────────────────────────────────────────────────────

--- [SF-73 truthful UI (b)] Whether product is actually going down on this pass, for the
--- spray VISUAL only. The engine's own test, read through its own definition
--- (Sprayer:getAreEffectsVisible, Sprayer.lua:466-468: lastSprayTime + 100 > g_time, and
--- lastSprayTime is set only when processSprayerArea paints, :335), so a pass the engine did
--- not paint (an SF-73 refused cycle, an overlap-gate refusal) shows no spray. A client runs
--- its own processSprayerArea while SF-73's enforcement is server-only, so a client also goes
--- off on a received, current target result that plans nothing (a refusal or a zero plan).
---@return boolean
function SFNozzleEffects.isApplying(vehicle)
    if type(vehicle) ~= "table" or vehicle.spec_sprayer == nil then return true end
    if Sprayer ~= nil and type(Sprayer.getAreEffectsVisible) == "function" then
        local ok, painted = pcall(Sprayer.getAreEffectsVisible, vehicle)
        if ok and painted ~= true then return false end
    end
    if g_server == nil then
        local ss = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
        if ss ~= nil and type(ss.getApplicationTargetResult) == "function" then
            local r = ss:getApplicationTargetResult(vehicle)
            -- a held cycle (between two pixel rows) plans nothing and still sprays
            if r ~= nil and r.active == true and (tonumber(r.plannedLitres) or 0) <= 0
                and not (TargetNutrientCore ~= nil and TargetNutrientCore.isHold(r)) then
                return false
            end
        end
    end
    return true
end

-- Batch update: sets isActive on each effectData (the See & Spray decision the section
-- gate and the usage scale read) and fires the fade transitions from isShown, which is
-- isActive AND the engine actually applying (SF-73 truthful UI (b)). The two are kept apart
-- on purpose: the section gate must not wait for paint, since paint needs the section open.
function SFNozzleEffects:sfUpdateNozzleEffectsState(sprayerEffects, dt, isTurnedOn, lastSpeed)
    local applying = SFNozzleEffects.isApplying(self)
    for _, effectData in ipairs(sprayerEffects) do
        local isActive, _ = self:sfUpdateNozzleEffectState(effectData, dt, isTurnedOn, lastSpeed)
        effectData.isActive = isActive

        local isShown = isActive and applying
        if isShown ~= (effectData.isShown == true) then
            effectData.isShown = isShown

            if effectData.effectNode then
                if isShown then
                    if effectData.state == STATE_OFF or effectData.state == STATE_TURNING_OFF then
                        effectData.state   = STATE_TURNING_ON
                        effectData.fadeDir = SFNozzleEffects.FADE_DIR_START
                    end
                else
                    if effectData.state == STATE_ON or effectData.state == STATE_TURNING_ON then
                        effectData.state   = STATE_TURNING_OFF
                        effectData.fadeDir = SFNozzleEffects.FADE_DIR_STOP
                    end
                end
            end
        end
    end
end

--- #1154: where pass 3 reads the ground for a nozzle standing at (probeX, probeZ).
--- Pass 3 judges the ground the boom is about to cover. Read on the boom line it read the
--- strip this pass had just credited: each tick's dose goes into every value-map pixel
--- whose centre the boom has passed (_nutrientPassStrip), so within a second every probe
--- read full, every nozzle closed, and a sprayer whose one undivided work area follows the
--- centre nozzle stopped for good while the credit kept the strip under it full.
--- It now reads the first value-map pixel whose centre lies ahead of the nozzle, along the
--- vehicle's heading (the engine's forward, localDirectionToWorld(rootNode, 0, 0, 1)), by at
--- least PASS3_CENTRE_MARGIN of a pixel: a pixel the pass cannot have credited yet, and
--- the nearest one, so the decision leads the boom by about one pixel and no more. The
--- returned point is that pixel's centre, so a caller testing which farmland it is on tests
--- the ground actually read. With no value-map grid the point is PASS3_LOOKAHEAD_MIN
--- metres ahead (pass 3 then reads field averages, which no point changes). The nozzle's
--- own node is not used for the direction: it is the vehicle's i3d node and may be rotated.
--- Returns nil when there is no heading, so the caller makes no decision rather than fall
--- back to the credited strip.
SFNozzleEffects.PASS3_CENTRE_MARGIN = 0.25
SFNozzleEffects.PASS3_LOOKAHEAD_MIN = 1.0
function SFNozzleEffects.pass3ReadPoint(vehicle, probeX, probeZ, valueMaps)
    local root = vehicle and vehicle.rootNode
    if root == nil or type(localDirectionToWorld) ~= "function" then return nil end
    local ok, dx, _, dz = pcall(localDirectionToWorld, root, 0, 0, 1)
    if not ok or type(dx) ~= "number" or type(dz) ~= "number" then return nil end
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 1e-6 then return nil end
    local hx, hz = dx / len, dz / len
    local grain, terrain = nil, nil
    if valueMaps ~= nil and type(valueMaps.getGrainMetres) == "function" then
        grain, terrain = valueMaps:getGrainMetres(), valueMaps.terrainSize
    end
    if type(grain) ~= "number" or grain <= 0 or type(terrain) ~= "number" or terrain <= 0 then
        local d = SFNozzleEffects.PASS3_LOOKAHEAD_MIN
        return probeX + hx * d, probeZ + hz * d
    end
    local half = terrain * 0.5
    local function centreOf(v) return (math.floor((v + half) / grain) + 0.5) * grain - half end
    local margin = grain * SFNozzleEffects.PASS3_CENTRE_MARGIN
    local d = grain * 0.5
    for _ = 1, 4 do
        local cx, cz = centreOf(probeX + hx * d), centreOf(probeZ + hz * d)
        if (cx - probeX) * hx + (cz - probeZ) * hz >= margin then return cx, cz end
        d = d + grain * 0.5
    end
    return centreOf(probeX + hx * d), centreOf(probeZ + hz * d)
end

--- [#1192] Whether soybean or pea stands at this world point, through the one point read
--- the section hooks use (HookManager.nExemptAtWorld; main.lua loads HookManager after this
--- file, so it is looked up at call time). False when that read is not there.
---@return boolean
function SFNozzleEffects.nExemptAt(x, z)
    if HookManager == nil or type(HookManager.nExemptAtWorld) ~= "function" then return false end
    return HookManager.nExemptAtWorld(x, z) == true
end

--- #1174: the engine's own weed state at a world point, or nil when it cannot be read. It is the
--- call FieldState:update makes (FieldState.lua:107), without the rest of that update's reads,
--- because this runs for every nozzle every frame. A map with no weed layer answers 0 everywhere
--- (WeedSystem:getWeedStateAtWorldPos), which would read as "no weeds" and close every nozzle for
--- good, so it is checked first: no layer, no reading, and Soil's own pressure decides.
---@return number|nil
function SFNozzleEffects.readEngineWeedState(x, z)
    local weedSystem = g_currentMission and g_currentMission.weedSystem
    if weedSystem == nil or type(x) ~= "number" or type(z) ~= "number" then return nil end
    local okLayer, hasLayer = pcall(weedSystem.getMapHasWeed, weedSystem)
    if not okLayer or hasLayer ~= true then return nil end
    local okState, state = pcall(weedSystem.getWeedStateAtWorldPos, weedSystem, x, z)
    if not okState or type(state) ~= "number" or state < 0 then return nil end
    return state
end

-- Per-nozzle decision: returns (isActive, amountScale).
-- Checks in order: sprayer state → section active → field boundary → See & Spray threshold.
function SFNozzleEffects:sfUpdateNozzleEffectState(effectData, dt, isTurnedOn, lastSpeed)
    local spec = self[SFNozzleEffects.SPEC_TABLE_NAME]
    -- #1154 follow-up (b): why See & Spray closed this nozzle, when it was its own judgement:
    -- "full" (pass 3, the ground ahead already has enough) or "notarget" (the chemical check).
    -- Any other closing (switched off, too slow, a section or field boundary) leaves it nil.
    effectData.ssClosed = nil
    -- #1174: where the weed reading behind a HERBICIDE decision came from this pass: "engine" (the
    -- engine's weed map) or "pressure" (Soil's own, when the map cannot be read). nil otherwise.
    effectData.ssWeedRead = nil

    if not isTurnedOn                                      then return false, 1 end
    if (tonumber(lastSpeed) or 0) < 0.25                  then return false, 1 end
    if self.movingDirection and self.movingDirection < 0   then return false, 1 end

    local spec_vww = self.spec_variableWorkWidth
    if spec_vww and spec_vww.sections and effectData.sectionIndex ~= 0 then
        local section = spec_vww.sections[effectData.sectionIndex]
        if section and not section.isActive then return false, 1 end
    end

    -- Passes 1-3 and See & Spray threshold checks only apply when at least one See & Spray
    -- feature is purchased.  Without it every active VWW section sprays normally, matching
    -- vanilla behaviour (all nozzles on regardless of field-boundary or nutrient state).
    local hasAny = spec.seeSprayWeed or spec.seeSprayPest or spec.seeSprayDisease
    if not hasAny then return isTurnedOn, 1 end

    -- Resolve fill type once - shared by Pass 3 nutrient check and See & Spray below.
    local sprayerSpec = self.spec_sprayer
    local wap = sprayerSpec and sprayerSpec.workAreaParameters
    local fillTypeIndex = wap and wap.sprayFillType
    local ft
    if fillTypeIndex and fillTypeIndex ~= 0 then
        ft = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
    end

    if not ft then return isTurnedOn, 1 end

    -- Classify the fill type. Used below for the See & Spray threshold checks (chemicals
    -- only). The field-boundary passes 1+2 now run for ALL fills (see below), so a
    -- fertiliser section that leaves the field / crosses the boundary is suppressed too.
    local ssCfg     = SoilConstants.SEE_AND_SPRAY
    local isPest    = spec.seeSprayPest    and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES[ft.name]
    local isDisease = spec.seeSprayDisease and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES[ft.name]
    local isWeed    = spec.seeSprayWeed    and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES[ft.name]

    -- Probe nozzle world position once - reused for all passes below.
    local probeX, probeZ
    if effectData.probeNode then
        local ok, nx, _, nz = pcall(getWorldTranslation, effectData.probeNode)
        if ok and nx then probeX, probeZ = nx, nz end
    end

    -- Farmland ID resolved from the nozzle probe position (filled by Pass 2).
    -- Used for the threshold check so the tractor body being on the headland or a road
    -- does not suppress nozzles that are still over the crop (spec._sfFieldId is cached
    -- from the vehicle root and can be nil during headland turns).
    local nozzleFarmId = nil

    if probeX then
        -- Passes 1+2: field-boundary checks. Applied to ALL fills (chemicals AND
        -- fertiliser): a section that goes off-field or crosses onto an adjacent parcel
        -- stops depositing, so per-section suppression at the field boundary works for
        -- fertiliser too, not only See & Spray chemicals.
        do
            -- Pass 1: GROUND_TYPE channel - off-field (grass / road) → suppress.
            if spec._groundTypeMapId then
                local rawBits = getDensityAtWorldPos(spec._groundTypeMapId, probeX, 0, probeZ)
                local groundTypeValue = bit32.band(
                    bit32.rshift(rawBits, spec._groundTypeFirstCh),
                    2 ^ spec._groundTypeNumCh - 1)
                if groundTypeValue == 0 then return false, 1 end
            end

            -- Pass 2: farmland ID - crossing onto an adjacent parcel → suppress.
            -- Save the validated farmland ID so the threshold check can use the nozzle
            -- probe position instead of the vehicle-root cache (spec._sfFieldId).
            if g_farmlandManager then
                local nFarmId = g_farmlandManager:getFarmlandIdAtWorldPosition(probeX, probeZ)
                local vFarmId = spec._sfFieldId
                if nFarmId == 0 or (vFarmId and vFarmId > 0 and nFarmId ~= vFarmId) then
                    return false, 1
                end
                if nFarmId > 0 then nozzleFarmId = nFarmId end
            end
        end

        -- Pass 3: nutrient adequacy - suppress visual when this cell already has enough
        -- of every nutrient the current fill type contributes.  Fertilisers only (never
        -- triggers for herbicide / insecticide / fungicide which have no FERTILIZER_PROFILE).
        local sfm3 = g_SoilFertilityManager
        local prof  = SoilConstants.FERTILIZER_PROFILES and SoilConstants.FERTILIZER_PROFILES[ft.name]
        if sfm3 and sfm3.soilSystem and prof then
            local fieldId3 = nozzleFarmId or spec._sfFieldId
            local fd3 = fieldId3 and sfm3.soilSystem.fieldData[fieldId3]
            -- #1154: read ahead of the boom (pass3ReadPoint). When there is no heading, or
            -- the point ahead is off this nozzle's farmland (the end of the field, where it
            -- would read a neighbour's ground), pass 3 makes no decision and the nozzle
            -- sprays, as it does without See & Spray.
            local readX, readZ = SFNozzleEffects.pass3ReadPoint(self, probeX, probeZ, sfm3.soilSystem.valueMaps)
            if readX ~= nil and nozzleFarmId ~= nil and g_farmlandManager ~= nil then
                local aheadFarm = g_farmlandManager:getFarmlandIdAtWorldPosition(readX, readZ)
                if aheadFarm ~= nozzleFarmId then readX = nil end
            end
            if fd3 and readX ~= nil then
                -- REFINED: per-pixel nutrient reads from the value maps at the probe
                -- position, falling back to field averages for unwritten pixels.
                local soilSys3 = sfm3.soilSystem
                local vm3 = (soilSys3.vmAvailable and soilSys3:vmAvailable()) and soilSys3.valueMaps or nil
                local function vmRead(key)
                    if vm3 then return vm3:readValueAtWorld(key, readX, readZ) end
                    return nil
                end
                local cellN  = vmRead("nitrogen")      or fd3.nitrogen      or 0
                local cellP  = vmRead("phosphorus")    or fd3.phosphorus    or 0
                local cellK  = vmRead("potassium")     or fd3.potassium     or 0
                local cellPH = vmRead("pH")            or fd3.pH            or SoilConstants.NUTRIENT_LIMITS.PH_OPTIMAL
                local cellOM = vmRead("organicMatter") or fd3.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter
                local tgt     = SoilConstants.SPRAYER_RATE.AUTO_RATE_TARGETS
                local adequate, anyCriteria = true, false
                if (prof.P  or 0) > 0 then adequate = adequate and (cellP  >= tgt.P );  anyCriteria = true end
                if (prof.K  or 0) > 0 then adequate = adequate and (cellK  >= tgt.K );  anyCriteria = true end
                if (prof.pH or 0) > 0 then adequate = adequate and (cellPH >= tgt.pH);  anyCriteria = true end
                local omProd = SoilConstants.SPRAYER_RATE.OM_PRIMARY_PRODUCTS
                if omProd and omProd[ft.name] then adequate = adequate and (cellOM >= tgt.OM); anyCriteria = true end
                -- [#1192] N counts as adequate where soybean or pea stands at the read point
                -- (HookManager.nExemptAtWorld). N is judged last, so the point is read only
                -- when N is short and every other criterion of the product is already met.
                if (prof.N  or 0) > 0 then
                    adequate = adequate and (cellN >= tgt.N or SFNozzleEffects.nExemptAt(readX, readZ))
                    anyCriteria = true
                end
                if anyCriteria and adequate then effectData.ssClosed = "full"; return false, 1 end
            end
        end
    end

    -- Not a targeted See & Spray chemical - spray normally (fertilisers reach here).
    if not isPest and not isDisease and not isWeed then return isTurnedOn, 1 end

    -- See & Spray threshold checks (per-cell using probeNode 1m ahead).
    -- Fail-closed: suppress the nozzle until a target is positively confirmed.
    local sfm = g_SoilFertilityManager
    if not sfm then return false, 1 end

    -- Prefer the farmland ID resolved from the nozzle probe position (Pass 2).
    -- Fall back to the vehicle-root cache only when the probe position was unavailable.
    local fieldId = nozzleFarmId or spec._sfFieldId
    if not fieldId then return false, 1 end

    local fd = sfm.soilSystem and sfm.soilSystem.fieldData[fieldId]
    if not fd then return false, 1 end

    if not effectData.probeNode then return false, 1 end
    local pok, px, _, pz = pcall(localToWorld, effectData.probeNode, 0, 0, 1)
    if not pok then return false, 1 end

    local cellKey = tostring(math.floor(px / CELL_SIZE) * 10000 + math.floor(pz / CELL_SIZE))
    local cell    = fd.zoneData and fd.zoneData[cellKey]

    -- REFINED: per-pixel pressure reads from the value maps at the probe
    -- position (PF-grade granularity - catches strips the 10 m cells missed).
    -- Falls back to the legacy zone cell, then the field average.
    local soilSysSS = sfm.soilSystem
    local vmSS = (soilSysSS.vmAvailable and soilSysSS:vmAvailable()) and soilSysSS.valueMaps or nil
    local function vmPressure(key)
        if vmSS then return vmSS:readValueAtWorld(key, px, pz) end
        return nil
    end

    local pestVal    = vmPressure("pestPressure")    or (cell and cell.pestPressure)    or (fd.pestPressure    or 0)
    local diseaseVal = vmPressure("diseasePressure") or (cell and cell.diseasePressure) or (fd.diseasePressure or 0)
    local weedVal    = vmPressure("weedPressure")    or (cell and cell.weedPressure)    or (fd.weedPressure    or 0)

    if isPest    and pestVal    >= ssCfg.PEST_THRESHOLD    then return true, 1 end
    if isDisease and diseaseVal >= ssCfg.DISEASE_THRESHOLD then return true, 1 end
    if isWeed then
        -- #1174: the engine's weed map is the ground truth, as it is for the credit hook
        -- (HookManager.installSeeAndSprayHook): a state of 0, or 7 and up, is no target; anything
        -- else is. Soil's own pressure, which a new field starts at 0 and only the daily batch fills
        -- from that map, decides only when the map cannot be read.
        local engineState = SFNozzleEffects.readEngineWeedState(px, pz)
        if engineState ~= nil then
            effectData.ssWeedRead = "engine"
            if engineState > 0 and engineState < ssCfg.WEED_STATE_WITHERED_FROM then return true, 1 end
        else
            effectData.ssWeedRead = "pressure"
            if weedVal >= ssCfg.WEED_THRESHOLD
                and not (fd.herbicideDaysLeft and fd.herbicideDaysLeft > 0) then return true, 1 end
        end
    end

    effectData.ssClosed = "notarget"
    return false, 1
end

-- ── Overwritten functions ─────────────────────────────────────────────────────

-- Field-level See & Spray check for non-custom-nozzle vehicles (hasCustomEffects=false).
-- Returns true → spray normally; false → suppress (no target pressure in this field).
-- Fail-closed for See & Spray chemicals: suppress until a target is positively confirmed.
-- Non-See&Spray fill types (fertilisers) are classified first and always return true.
local function sfCheckFieldSeeSpraysTarget(spec, ft)
    if not ft then return true end
    local ssCfg     = SoilConstants.SEE_AND_SPRAY
    local isPest    = spec.seeSprayPest    and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES[ft.name]
    local isDisease = spec.seeSprayDisease and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES[ft.name]
    local isWeed    = spec.seeSprayWeed    and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES[ft.name]
    -- Not a See & Spray chemical (e.g. fertiliser) → always spray regardless of field state.
    if not isPest and not isDisease and not isWeed then return true end
    -- It IS a See & Spray chemical - require a positive confirmation before allowing fluid.
    local sfm = g_SoilFertilityManager
    if not sfm then return false end
    local fieldId = spec._sfFieldId
    if not fieldId then return false end
    local fd = sfm.soilSystem and sfm.soilSystem.fieldData[fieldId]
    if not fd then return false end
    if isPest    and (fd.pestPressure    or 0) >= ssCfg.PEST_THRESHOLD    then return true end
    if isDisease and (fd.diseasePressure or 0) >= ssCfg.DISEASE_THRESHOLD then return true end
    if isWeed    and (fd.weedPressure    or 0) >= ssCfg.WEED_THRESHOLD
        and not (fd.herbicideDaysLeft and fd.herbicideDaysLeft > 0)       then return true end
    return false
end

-- Suppress vanilla spray particle effects - our shader planes handle the visual.
-- Non-custom vehicles always delegate to vanilla; usage gating is in getSprayerUsage.
function SFNozzleEffects:getAreEffectsVisible(superFunc)
    local spec = self[SFNozzleEffects.SPEC_TABLE_NAME]
    -- Only suppress the vanilla spray particles when we have REAL effect nodes (shader
    -- planes) to draw in their place. Synthetic virtual nozzles (injected base-game
    -- sprayers) have no effect node, so suppressing vanilla would leave nothing visible
    -- (the e0e3b18 regression that made spray look nearly invisible).
    if spec.hasCustomEffects and spec.hasRealEffects then return false end
    return superFunc(self)
end

-- Gate the ACTUAL per-section ground deposition. VariableWorkWidth's own
-- getIsWorkAreaActive already returns false for a section the game turned off
-- (section.isActive, driven by boom width / GPS / manual control); we AND our See & Spray
-- decision on top, so a section with no target - or one that crossed the field boundary -
-- stops depositing product, not just consuming less fluid. See & Spray only ever
-- SUPPRESSES (it never widens past what the game already allows), so this composes safely
-- regardless of overwrite order. Active only when See & Spray is purchased on a
-- custom-nozzle sprayer; stock sprayers and non-See&Spray fills fall straight through.
function SFNozzleEffects:getIsWorkAreaActive(superFunc, workArea)
    if not superFunc(self, workArea) then return false end

    local spec = self[SFNozzleEffects.SPEC_TABLE_NAME]
    if not spec or not spec.hasCustomEffects then return true end

    -- Gate deposition for every fill once See & Spray is purchased: chemicals stop on a
    -- no-target cell, fertiliser stops off-field / past the boundary and on a cell that
    -- already has adequate levels of the nutrients it provides (Pass 3 variable rate).
    local hasAny = spec.seeSprayWeed or spec.seeSprayPest or spec.seeSprayDisease
    if not hasAny then return true end

    local idx = workArea.sectionIndex
    if idx ~= nil and spec.sectionActive ~= nil and spec.sectionActive[idx] ~= nil then
        -- A tracked outer boom section: honour its aggregated See & Spray decision.
        if spec.sectionActive[idx] == false then return false end
        return true
    end
    -- The centre spray area (its real section index, or an undivided / no-section work
    -- area): honour the centre nozzle's See & Spray decision so the centre stops depositing
    -- on a no-target cell instead of leaking product while the outer boom holds. Safe
    -- default (spray) when there is no centre nozzle to consult (centerActive == nil).
    if spec.centerActive == false and (idx == nil or idx == spec.centerSectionIndex) then
        -- #1154 follow-up (a): an undivided work area (no
        -- sectionIndex) is the whole boom, so for a fertilizer the centre nozzle alone does
        -- not decide it. The boom stays open while any nozzle still reads ground that needs
        -- the product, and closes only when every nozzle reads it as full. The usage already
        -- scales to the open share of nozzles (getSprayerUsage). Chemicals, and a real centre
        -- section on a sectioned boom, keep the centre nozzle's decision.
        if idx == nil and spec.anyNozzleActive == true and SFNozzleEffects.isFertilizerFill(self) then
            return true
        end
        return false
    end
    return true
end

--- #1154 follow-up (a): is the product in the sprayer a fertilizer (it has a FERTILIZER_PROFILE)
--- and not one of the crop-protection products See & Spray targets (some carry a profile too)?
function SFNozzleEffects.isFertilizerFill(vehicle)
    local wap = vehicle and vehicle.spec_sprayer and vehicle.spec_sprayer.workAreaParameters
    local idx = wap and wap.sprayFillType
    if idx == nil or idx == 0 or g_fillTypeManager == nil then return false end
    local ft = g_fillTypeManager:getFillTypeByIndex(idx)
    if ft == nil or ft.name == nil then return false end
    local C = SoilConstants
    if not (C.FERTILIZER_PROFILES and C.FERTILIZER_PROFILES[ft.name]) then return false end
    if C.PEST_PRESSURE and C.PEST_PRESSURE.INSECTICIDE_TYPES and C.PEST_PRESSURE.INSECTICIDE_TYPES[ft.name] then return false end
    if C.DISEASE_PRESSURE and C.DISEASE_PRESSURE.FUNGICIDE_TYPES and C.DISEASE_PRESSURE.FUNGICIDE_TYPES[ft.name] then return false end
    if C.WEED_PRESSURE and C.WEED_PRESSURE.HERBICIDE_TYPES and C.WEED_PRESSURE.HERBICIDE_TYPES[ft.name] then return false end
    return true
end

-- Returns (numActive, fraction) of nozzles currently active.
function SFNozzleEffects:sfGetNumNozzleEffectsActive()
    local spec = self[SFNozzleEffects.SPEC_TABLE_NAME]
    if not spec or not spec.hasCustomEffects or spec.numCustomEffects == 0 then
        return 1, 1
    end
    local numActive = 0
    for _, ed in ipairs(spec.sprayerEffects) do
        if ed.isActive then numActive = numActive + 1 end
    end
    return numActive, numActive / spec.numCustomEffects
end

-- Scale spray fluid consumption by the fraction of active nozzles.
-- Non-custom-nozzle vehicles with See & Spray purchased drop to zero when no target.
-- This handles FLUID USAGE only; the actual per-section ground deposition is gated
-- separately in getIsWorkAreaActive (which reads the same per-section decision).
function SFNozzleEffects:getSprayerUsage(superFunc, fillType, dt)
    local usage = superFunc(self, fillType, dt)
    local spec  = self[SFNozzleEffects.SPEC_TABLE_NAME]
    local hasAny = spec.seeSprayWeed or spec.seeSprayPest or spec.seeSprayDisease
    if spec.hasCustomEffects and hasAny then
        local numActive, alpha = self:sfGetNumNozzleEffectsActive()
        usage = usage * alpha
        if (self.getIsAIActive ~= nil and self:getIsAIActive()) and usage == 0 then
            usage = 0.0001
        end
    elseif not spec.hasCustomEffects and hasAny then
        local sprayerSpec = self.spec_sprayer
        local wap = sprayerSpec and sprayerSpec.workAreaParameters
        local fillTypeIndex = wap and wap.sprayFillType
        local ft = (fillTypeIndex and fillTypeIndex ~= 0)
            and g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
        if not sfCheckFieldSeeSpraysTarget(spec, ft) then
            usage = 0
            if (self.getIsAIActive ~= nil and self:getIsAIActive()) then usage = 0.0001 end
        end
    end
    return usage
end
