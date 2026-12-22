-- MAINT-runner_chunk_scope_test.lua
--
-- The runner joins prelude, the declared src files and the test into one Lua program.
-- Lua allows 200 active locals in one function, so a test that declares many files died
-- with "too many local variables (limit is 200)" before it ran (six files on development
-- 47c9e471). The engine loads every src file as its own chunk, so the runner now wraps
-- each declared file in its own do/end block. This bar declares the file list of
-- SG3-3-operation_echo_spec_test.lua (27 files, past the limit when joined bare) and
-- checks the two halves of the contract:
--   1. the program loads at all (this file reaching T.summary() is that proof);
--   2. a top-level local of a src file does NOT leak to the files after it or to the
--      test, exactly as in the engine, while a global it defines still does.
--!load: tools/test/lua/RSF-F208-s3-engine_model.lua, tools/test/lua/RSF-F211-s6b-baler_model.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/PolygonClip.lua, src/utils/SoilUtils.lua, src/MaterialDown.lua, src/MaterialWetness.lua, src/HayBet.lua, src/YardLadder.lua, src/integrations/MaterialDownCodec.lua, src/integrations/SoilMaterialDownBridge.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/ground/GroundConditionCells.lua, src/ground/GroundConditionCoordinator.lua, src/ground/GroundConditionAdmission.lua, src/ground/GroundNativeObserver.lua, src/ground/GroundMovementProjector.lua, src/ground/GroundMovementCarrier.lua, src/ground/BalerCollection.lua, src/ground/ForageWagonCollection.lua, src/SoilFertilityManager.lua

T.ok("chunk scope: a top-level local of Logger.lua does not leak (PREFIX)", PREFIX == nil)
T.ok("chunk scope: a top-level local of Logger.lua does not leak (historyOldest)", historyOldest == nil)
T.ok("chunk scope: a top-level local of HayBet.lua does not leak (HayBet_mt)", HayBet_mt == nil)
T.ok("chunk scope: a global of a src file still reaches the test (SoilLogger)", SoilLogger ~= nil)
T.ok("chunk scope: a global of a later src file still reaches the test (HayBet)", HayBet ~= nil)
