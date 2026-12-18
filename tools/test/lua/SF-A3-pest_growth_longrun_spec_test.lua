-- SF-A3-pest_growth_longrun_spec_test.lua: six-year runs through the real pest growth
-- functions reproduce the design simulator (acceptance G12).
--
-- The simulator is the engine-calibrated model (pestgrowth_engine.py on the base maps'
-- monthly means: spring 12.5, summer 23, autumn 16, winter -0.5 C; the engine's growth-
-- state ladder per crop). EXPECTED below is its deterministic run (no day-to-day
-- temperature spread, no rain days, one seed): per harvest the yield loss % and the
-- season peak, for single-crop and rotated fields, normal years and a bad third year
-- ("bad3"), untreated and treated (spray at P 20 in a stage with injury weight above 0,
-- at most two passes a crop), at 3 and 12 days per month.
--
-- This bench drives SoilFertilitySystem:_pestGrow, _pestGrowthHostStart, _pestSpray,
-- _grantCropProtection and _pestDamagePct with the built SoilConstants.PEST_GROWTH, one pass per game day, on the
-- same crop calendar, and the carry-over PR's real host rules between crops: _pestHostEnd
-- (a group share stays), _pestHostStart (the same group takes it in full, another group a
-- fifth into pestGeneralist; the growth state starts again) and _pestCarryDecay (half-life
-- 12 months, and a carry-over below PEST_CARRY.DROP_BELOW points is dropped). EXPECTED is
-- the simulator run with that same drop rule (EXPECTED_DROP_BELOW below); the simulator's
-- published tables have no drop. Row D pins the constant, so a change to it fails here
-- until EXPECTED is generated again with the new value.
--
-- Rows: C the built constants are the simulator's calibration; L each harvest's loss
-- within 0.1 points (or 2%); P each season peak within 1.5 points.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/DiseaseSystem.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

SoilLogger.info = function() end
local PG = SoilConstants.PEST_GROWTH

local EXPECTED = {
  { rot = "wheat", year = "normal", treat = false, dpm = 3, sprays = 0, h = { { "wheat", 0.2951, 13.537 }, { "wheat", 0.6016, 17.968 }, { "wheat", 0.7101, 19.325 }, { "wheat", 0.7439, 19.732 }, { "wheat", 0.7540, 19.853 } } },
  { rot = "wheat", year = "normal", treat = false, dpm = 12, sprays = 0, h = { { "wheat", 0.2949, 13.556 }, { "wheat", 0.6013, 17.989 }, { "wheat", 0.7097, 19.345 }, { "wheat", 0.7433, 19.752 }, { "wheat", 0.7535, 19.873 } } },
  { rot = "wheat", year = "normal", treat = true, dpm = 3, sprays = 0, h = { { "wheat", 0.2951, 13.537 }, { "wheat", 0.6016, 17.968 }, { "wheat", 0.7101, 19.325 }, { "wheat", 0.7439, 19.732 }, { "wheat", 0.7540, 19.853 } } },
  { rot = "wheat", year = "normal", treat = true, dpm = 12, sprays = 0, h = { { "wheat", 0.2949, 13.556 }, { "wheat", 0.6013, 17.989 }, { "wheat", 0.7097, 19.345 }, { "wheat", 0.7433, 19.752 }, { "wheat", 0.7535, 19.873 } } },
  { rot = "wheat", year = "bad3", treat = false, dpm = 3, sprays = 0, h = { { "wheat", 0.2951, 13.537 }, { "wheat", 1.3744, 31.580 }, { "wheat", 11.7437, 63.733 }, { "wheat", 2.6074, 31.183 }, { "wheat", 1.1742, 23.129 } } },
  { rot = "wheat", year = "bad3", treat = false, dpm = 12, sprays = 0, h = { { "wheat", 0.2949, 13.556 }, { "wheat", 1.3726, 31.609 }, { "wheat", 11.7491, 63.769 }, { "wheat", 2.6062, 31.198 }, { "wheat", 1.1739, 23.145 } } },
  { rot = "wheat", year = "bad3", treat = true, dpm = 3, sprays = 2, h = { { "wheat", 0.2951, 13.537 }, { "wheat", 0.9339, 25.086 }, { "wheat", 0.9052, 20.128 }, { "wheat", 0.5293, 17.016 }, { "wheat", 0.6866, 19.037 } } },
  { rot = "wheat", year = "bad3", treat = true, dpm = 12, sprays = 2, h = { { "wheat", 0.2949, 13.556 }, { "wheat", 0.6788, 20.734 }, { "wheat", 0.9263, 20.382 }, { "wheat", 0.5310, 17.064 }, { "wheat", 0.6868, 19.066 } } },
  { rot = "canola", year = "normal", treat = false, dpm = 3, sprays = 0, h = { { "canola", 0.5561, 14.586 }, { "canola", 0.9706, 17.516 }, { "canola", 1.0787, 18.082 }, { "canola", 1.0997, 18.190 }, { "canola", 1.1037, 18.211 } } },
  { rot = "canola", year = "normal", treat = false, dpm = 12, sprays = 0, h = { { "canola", 0.5575, 14.610 }, { "canola", 0.9735, 17.542 }, { "canola", 1.0815, 18.107 }, { "canola", 1.1025, 18.216 }, { "canola", 1.1066, 18.236 } } },
  { rot = "canola", year = "normal", treat = true, dpm = 3, sprays = 0, h = { { "canola", 0.5561, 14.586 }, { "canola", 0.9706, 17.516 }, { "canola", 1.0787, 18.082 }, { "canola", 1.0997, 18.190 }, { "canola", 1.1037, 18.211 } } },
  { rot = "canola", year = "normal", treat = true, dpm = 12, sprays = 0, h = { { "canola", 0.5575, 14.610 }, { "canola", 0.9735, 17.542 }, { "canola", 1.0815, 18.107 }, { "canola", 1.1025, 18.216 }, { "canola", 1.1066, 18.236 } } },
  { rot = "canola", year = "bad3", treat = false, dpm = 3, sprays = 0, h = { { "canola", 0.5561, 14.586 }, { "canola", 1.9162, 29.917 }, { "canola", 18.7874, 66.569 }, { "canola", 2.9984, 26.566 }, { "canola", 1.4205, 19.784 } } },
  { rot = "canola", year = "bad3", treat = false, dpm = 12, sprays = 0, h = { { "canola", 0.5575, 14.610 }, { "canola", 1.9177, 29.947 }, { "canola", 18.8009, 66.614 }, { "canola", 2.9996, 26.586 }, { "canola", 1.4229, 19.806 } } },
  { rot = "canola", year = "bad3", treat = true, dpm = 3, sprays = 3, h = { { "canola", 0.5561, 14.586 }, { "canola", 1.4199, 21.301 }, { "canola", 5.0929, 22.405 }, { "canola", 0.8566, 16.902 }, { "canola", 1.0559, 17.964 } } },
  { rot = "canola", year = "bad3", treat = true, dpm = 12, sprays = 3, h = { { "canola", 0.5575, 14.610 }, { "canola", 1.3738, 20.349 }, { "canola", 4.8084, 20.561 }, { "canola", 0.8783, 17.031 }, { "canola", 1.0626, 18.009 } } },
  { rot = "maize", year = "normal", treat = false, dpm = 3, sprays = 0, h = { { "maize", 0.0000, 2.419 }, { "maize", 0.0000, 7.246 }, { "maize", 0.3098, 15.800 }, { "maize", 2.3092, 28.178 }, { "maize", 6.0464, 41.698 }, { "maize", 10.1149, 52.599 } } },
  { rot = "maize", year = "normal", treat = false, dpm = 12, sprays = 0, h = { { "maize", 0.0000, 2.421 }, { "maize", 0.0000, 7.254 }, { "maize", 0.3103, 15.814 }, { "maize", 2.3081, 28.195 }, { "maize", 6.0426, 41.713 }, { "maize", 10.1076, 52.608 } } },
  { rot = "maize", year = "normal", treat = true, dpm = 3, sprays = 2, h = { { "maize", 0.0000, 2.419 }, { "maize", 0.0000, 7.246 }, { "maize", 0.3098, 15.800 }, { "maize", 0.9248, 20.009 }, { "maize", 0.9601, 20.171 }, { "maize", 0.5792, 18.261 } } },
  { rot = "maize", year = "normal", treat = true, dpm = 12, sprays = 2, h = { { "maize", 0.0000, 2.421 }, { "maize", 0.0000, 7.254 }, { "maize", 0.3103, 15.814 }, { "maize", 0.9233, 20.023 }, { "maize", 0.9588, 20.180 }, { "maize", 0.5785, 18.268 } } },
  { rot = "maize", year = "bad3", treat = false, dpm = 3, sprays = 0, h = { { "maize", 0.0000, 2.419 }, { "maize", 0.0000, 7.246 }, { "maize", 2.5056, 32.202 }, { "maize", 7.3140, 45.287 }, { "maize", 11.1117, 55.010 }, { "maize", 13.6645, 60.766 } } },
  { rot = "maize", year = "bad3", treat = false, dpm = 12, sprays = 0, h = { { "maize", 0.0000, 2.421 }, { "maize", 0.0000, 7.254 }, { "maize", 2.5046, 32.227 }, { "maize", 7.3114, 45.307 }, { "maize", 11.1051, 55.021 }, { "maize", 13.6544, 60.770 } } },
  { rot = "maize", year = "bad3", treat = true, dpm = 3, sprays = 3, h = { { "maize", 0.0000, 2.419 }, { "maize", 0.0000, 7.246 }, { "maize", 0.9378, 21.375 }, { "maize", 1.0417, 21.729 }, { "maize", 0.9486, 20.908 }, { "maize", 1.7421, 22.968 } } },
  { rot = "maize", year = "bad3", treat = true, dpm = 12, sprays = 3, h = { { "maize", 0.0000, 2.421 }, { "maize", 0.0000, 7.254 }, { "maize", 0.8502, 20.223 }, { "maize", 0.8860, 20.333 }, { "maize", 0.9137, 20.695 }, { "maize", 1.2298, 20.432 } } },
  { rot = "soybean", year = "normal", treat = false, dpm = 3, sprays = 0, h = { { "soybean", 0.0000, 13.718 }, { "soybean", 0.0000, 15.519 }, { "soybean", 0.0000, 15.750 }, { "soybean", 0.0000, 15.779 }, { "soybean", 0.0000, 15.783 }, { "soybean", 0.0000, 15.784 } } },
  { rot = "soybean", year = "normal", treat = false, dpm = 12, sprays = 0, h = { { "soybean", 0.0000, 13.742 }, { "soybean", 0.0000, 15.545 }, { "soybean", 0.0000, 15.776 }, { "soybean", 0.0000, 15.805 }, { "soybean", 0.0000, 15.809 }, { "soybean", 0.0000, 15.809 } } },
  { rot = "soybean", year = "normal", treat = true, dpm = 3, sprays = 0, h = { { "soybean", 0.0000, 13.718 }, { "soybean", 0.0000, 15.519 }, { "soybean", 0.0000, 15.750 }, { "soybean", 0.0000, 15.779 }, { "soybean", 0.0000, 15.783 }, { "soybean", 0.0000, 15.784 } } },
  { rot = "soybean", year = "normal", treat = true, dpm = 12, sprays = 0, h = { { "soybean", 0.0000, 13.742 }, { "soybean", 0.0000, 15.545 }, { "soybean", 0.0000, 15.776 }, { "soybean", 0.0000, 15.805 }, { "soybean", 0.0000, 15.809 }, { "soybean", 0.0000, 15.809 } } },
  { rot = "soybean", year = "bad3", treat = false, dpm = 3, sprays = 0, h = { { "soybean", 0.0000, 13.718 }, { "soybean", 0.0000, 15.519 }, { "soybean", 20.2699, 67.461 }, { "soybean", 0.0765, 21.921 }, { "soybean", 0.0000, 16.561 }, { "soybean", 0.0000, 15.883 } } },
  { rot = "soybean", year = "bad3", treat = false, dpm = 12, sprays = 0, h = { { "soybean", 0.0000, 13.742 }, { "soybean", 0.0000, 15.545 }, { "soybean", 20.2634, 67.503 }, { "soybean", 0.0763, 21.945 }, { "soybean", 0.0000, 16.586 }, { "soybean", 0.0000, 15.909 } } },
  { rot = "soybean", year = "bad3", treat = true, dpm = 3, sprays = 1, h = { { "soybean", 0.0000, 13.718 }, { "soybean", 0.0000, 15.519 }, { "soybean", 0.5341, 28.540 }, { "soybean", 0.0000, 15.679 }, { "soybean", 0.0000, 15.770 }, { "soybean", 0.0000, 15.782 } } },
  { rot = "soybean", year = "bad3", treat = true, dpm = 12, sprays = 1, h = { { "soybean", 0.0000, 13.742 }, { "soybean", 0.0000, 15.545 }, { "soybean", 0.0318, 21.736 }, { "soybean", 0.0000, 16.176 }, { "soybean", 0.0000, 15.856 }, { "soybean", 0.0000, 15.815 } } },
  { rot = "potato", year = "normal", treat = false, dpm = 3, sprays = 0, h = { { "potato", 0.0000, 1.785 }, { "potato", 0.0000, 7.778 }, { "potato", 1.6307, 22.955 }, { "potato", 7.4806, 45.291 }, { "potato", 13.7259, 61.242 }, { "potato", 17.6657, 67.724 } } },
  { rot = "potato", year = "normal", treat = false, dpm = 12, sprays = 0, h = { { "potato", 0.0000, 1.790 }, { "potato", 0.0000, 7.796 }, { "potato", 1.6316, 22.994 }, { "potato", 7.4751, 45.333 }, { "potato", 13.7115, 61.270 }, { "potato", 17.6477, 67.742 } } },
  { rot = "potato", year = "normal", treat = true, dpm = 3, sprays = 2, h = { { "potato", 0.0000, 1.785 }, { "potato", 0.0000, 7.778 }, { "potato", 1.1483, 22.955 }, { "potato", 0.3019, 14.739 }, { "potato", 1.6307, 26.068 }, { "potato", 0.7456, 18.019 } } },
  { rot = "potato", year = "normal", treat = true, dpm = 12, sprays = 2, h = { { "potato", 0.0000, 1.790 }, { "potato", 0.0000, 7.796 }, { "potato", 0.8871, 21.137 }, { "potato", 0.2457, 14.236 }, { "potato", 0.9427, 21.563 }, { "potato", 0.8768, 18.860 } } },
  { rot = "potato", year = "bad3", treat = false, dpm = 3, sprays = 0, h = { { "potato", 0.0000, 1.785 }, { "potato", 0.0000, 7.778 }, { "potato", 3.7171, 32.749 }, { "potato", 10.6684, 54.155 }, { "potato", 15.9371, 65.156 }, { "potato", 18.5812, 68.974 } } },
  { rot = "potato", year = "bad3", treat = false, dpm = 12, sprays = 0, h = { { "potato", 0.0000, 1.790 }, { "potato", 0.0000, 7.796 }, { "potato", 3.7172, 32.800 }, { "potato", 10.6598, 54.195 }, { "potato", 15.9219, 65.180 }, { "potato", 18.5622, 68.990 } } },
  { rot = "potato", year = "bad3", treat = true, dpm = 3, sprays = 3, h = { { "potato", 0.0000, 1.785 }, { "potato", 0.0000, 7.778 }, { "potato", 1.1794, 23.657 }, { "potato", 0.7547, 18.077 }, { "potato", 0.9760, 21.750 }, { "potato", 1.0954, 22.588 } } },
  { rot = "potato", year = "bad3", treat = true, dpm = 12, sprays = 3, h = { { "potato", 0.0000, 1.790 }, { "potato", 0.0000, 7.796 }, { "potato", 0.9045, 21.702 }, { "potato", 0.8740, 18.843 }, { "potato", 0.8164, 20.607 }, { "potato", 0.9696, 21.750 } } },
  { rot = "maize_soybean", year = "normal", treat = false, dpm = 3, sprays = 0, h = { { "maize", 0.0000, 2.419 }, { "soybean", 0.0000, 13.721 }, { "maize", 0.0000, 4.882 }, { "soybean", 0.0000, 13.724 }, { "maize", 0.0000, 7.290 }, { "soybean", 0.0000, 13.727 } } },
  { rot = "maize_soybean", year = "normal", treat = false, dpm = 12, sprays = 0, h = { { "maize", 0.0000, 2.421 }, { "soybean", 0.0000, 13.745 }, { "maize", 0.0000, 4.888 }, { "soybean", 0.0000, 13.748 }, { "maize", 0.0000, 7.297 }, { "soybean", 0.0000, 13.751 } } },
  { rot = "maize_soybean", year = "normal", treat = true, dpm = 3, sprays = 0, h = { { "maize", 0.0000, 2.419 }, { "soybean", 0.0000, 13.721 }, { "maize", 0.0000, 4.882 }, { "soybean", 0.0000, 13.724 }, { "maize", 0.0000, 7.290 }, { "soybean", 0.0000, 13.727 } } },
  { rot = "maize_soybean", year = "normal", treat = true, dpm = 12, sprays = 0, h = { { "maize", 0.0000, 2.421 }, { "soybean", 0.0000, 13.745 }, { "maize", 0.0000, 4.888 }, { "soybean", 0.0000, 13.748 }, { "maize", 0.0000, 7.297 }, { "soybean", 0.0000, 13.751 } } },
  { rot = "maize_soybean", year = "bad3", treat = false, dpm = 3, sprays = 0, h = { { "maize", 0.0000, 2.419 }, { "soybean", 0.0000, 13.721 }, { "maize", 1.0455, 23.654 }, { "soybean", 0.0000, 13.746 }, { "maize", 1.2585, 22.810 }, { "soybean", 0.0000, 13.745 } } },
  { rot = "maize_soybean", year = "bad3", treat = false, dpm = 12, sprays = 0, h = { { "maize", 0.0000, 2.421 }, { "soybean", 0.0000, 13.745 }, { "maize", 1.0456, 23.675 }, { "soybean", 0.0000, 13.770 }, { "maize", 1.2582, 22.826 }, { "soybean", 0.0000, 13.769 } } },
  { rot = "maize_soybean", year = "bad3", treat = true, dpm = 3, sprays = 1, h = { { "maize", 0.0000, 2.419 }, { "soybean", 0.0000, 13.721 }, { "maize", 0.8164, 20.856 }, { "soybean", 0.0000, 13.729 }, { "maize", 0.0115, 11.497 }, { "soybean", 0.0000, 13.732 } } },
  { rot = "maize_soybean", year = "bad3", treat = true, dpm = 12, sprays = 1, h = { { "maize", 0.0000, 2.421 }, { "soybean", 0.0000, 13.745 }, { "maize", 0.6585, 20.074 }, { "soybean", 0.0000, 13.753 }, { "maize", 0.0179, 11.704 }, { "soybean", 0.0000, 13.756 } } },
  { rot = "canola_wheat_barley", year = "normal", treat = false, dpm = 3, sprays = 0, h = { { "canola", 0.5561, 14.586 }, { "wheat", 0.2951, 13.537 }, { "barley", 0.3200, 11.531 }, { "canola", 0.5561, 14.586 }, { "wheat", 0.2951, 13.537 } } },
  { rot = "canola_wheat_barley", year = "normal", treat = false, dpm = 12, sprays = 0, h = { { "canola", 0.5575, 14.610 }, { "wheat", 0.2949, 13.556 }, { "barley", 0.3201, 11.545 }, { "canola", 0.5575, 14.610 }, { "wheat", 0.2949, 13.556 } } },
  { rot = "canola_wheat_barley", year = "normal", treat = true, dpm = 3, sprays = 0, h = { { "canola", 0.5561, 14.586 }, { "wheat", 0.2951, 13.537 }, { "barley", 0.3200, 11.531 }, { "canola", 0.5561, 14.586 }, { "wheat", 0.2951, 13.537 } } },
  { rot = "canola_wheat_barley", year = "normal", treat = true, dpm = 12, sprays = 0, h = { { "canola", 0.5575, 14.610 }, { "wheat", 0.2949, 13.556 }, { "barley", 0.3201, 11.545 }, { "canola", 0.5575, 14.610 }, { "wheat", 0.2949, 13.556 } } },
  { rot = "canola_wheat_barley", year = "bad3", treat = false, dpm = 3, sprays = 0, h = { { "canola", 0.5561, 14.586 }, { "wheat", 1.0539, 27.882 }, { "barley", 10.3439, 51.086 }, { "canola", 0.5561, 14.586 }, { "wheat", 0.8643, 21.136 } } },
  { rot = "canola_wheat_barley", year = "bad3", treat = false, dpm = 12, sprays = 0, h = { { "canola", 0.5575, 14.610 }, { "wheat", 1.0523, 27.910 }, { "barley", 10.3502, 51.125 }, { "canola", 0.5575, 14.610 }, { "wheat", 0.8636, 21.155 } } },
  { rot = "canola_wheat_barley", year = "bad3", treat = true, dpm = 3, sprays = 2, h = { { "canola", 0.5561, 14.586 }, { "wheat", 0.6791, 21.802 }, { "barley", 0.7880, 20.130 }, { "canola", 0.5561, 14.586 }, { "wheat", 0.2951, 13.537 } } },
  { rot = "canola_wheat_barley", year = "bad3", treat = true, dpm = 12, sprays = 2, h = { { "canola", 0.5575, 14.610 }, { "wheat", 0.6016, 20.428 }, { "barley", 0.7871, 20.157 }, { "canola", 0.5575, 14.610 }, { "wheat", 0.2949, 13.556 } } },
}

local EXPECTED_DROP_BELOW = 0.05
T.eq("D the carry-over drop rule EXPECTED was computed with", SoilConstants.PEST_CARRY.DROP_BELOW, EXPECTED_DROP_BELOW)

-- C: the built constants are the simulator's CAL_ENGINE and STAGES.
do
  local CAL = { cereal = { 0.864, 0.48, 1.4 }, brassica = { 0.88, 0.625, 1.6 }, pulse = { 1.575, 0.56, 7.3 },
                maize = { 0.7, 0.375, 3.0 }, potato = { 1.5, 0.16, 5.0 } }
  for g, v in pairs(CAL) do
    local p = PG.GROUPS[g]
    T.ok("C." .. g .. " R, I and k are the engine calibration", p.R == v[1] and p.I == v[2] and p.k == v[3])
  end
  local ST = {
    cereal   = { { 0.45, 1.0, 1.0, 0 }, { 0.70, 0.4, 0.3, 0 }, { 1.0, 1.0, 0.8, 0 }, { 9, 0.0, 0.0, 3.0 } },
    maize    = { { 0.35, 0.5, 0.3, 0 }, { 0.65, 1.0, 1.0, 0 }, { 1.0, 0.6, 0.4, 0 }, { 9, 0.3, 0.0, 0 } },
    pulse    = { { 0.50, 0.4, 0.3, 0 }, { 1.0, 1.0, 1.0, 0 }, { 9, 0.0, 0.2, 3.0 } },
    brassica = { { 0.40, 1.0, 1.5, 0 }, { 0.50, 0.3, 0.5, 0 }, { 0.70, 1.0, 1.0, 0 }, { 1.0, 0.6, 0.5, 0 }, { 9, 0.0, 0.0, 3.0 } },
    potato   = { { 0.40, 0.5, 0.3, 0 }, { 1.0, 1.0, 1.0, 0 }, { 9, 0.3, 0.3, 1.0 } },
  }
  for g, st in pairs(ST) do
    local same = #PG.GROUPS[g].stages == #st
    for i, b in ipairs(st) do
      local c = PG.GROUPS[g].stages[i]
      for j = 1, 4 do if not c or c[j] ~= b[j] then same = false end end
    end
    T.ok("C." .. g .. " the stage bands are the engine's", same)
  end
end

-- The engine's growth-state ladder per crop (pestgrowth_engine.py LADDER).
local LADDER = {
  wheat   = { plant = { 7, 8 }, seq = { [7] = { 1,2,3,3,3,3,4,5,6,7,8 }, [8] = { 1,2,2,2,2,3,4,5,6,7,8 } }, mh = 8 },
  barley  = { plant = { 7, 8 }, seq = { [7] = { 1,2,3,3,3,3,4,6,7,8 },   [8] = { 1,2,2,2,2,3,4,6,7,8 } },   mh = 8 },
  canola  = { plant = { 6, 7 }, seq = { [6] = { 1,2,3,4,4,4,4,5,6,7,8,9 }, [7] = { 1,2,3,3,3,3,4,5,6,7,8,9 } }, mh = 9 },
  maize   = { plant = { 2, 3 }, seq = { [2] = { 1,2,3,4,5,6,7 }, [3] = { 1,2,3,4,5,6,7 } }, mh = 7 },
  soybean = { plant = { 2, 3 }, seq = { [2] = { 1,2,3,4,5,6,7 }, [3] = { 1,2,3,4,5,6,7 } }, mh = 7 },
  potato  = { plant = { 1, 2 }, seq = { [1] = { 1,2,3,4,5,6 }, [2] = { 1,2,3,4,5,6 } }, mh = 6 },
}
local ROT = { wheat = { "wheat" }, canola = { "canola" }, maize = { "maize" }, soybean = { "soybean" },
              potato = { "potato" }, maize_soybean = { "maize", "soybean" },
              canola_wheat_barley = { "canola", "wheat", "barley" } }
local TMEAN = { 12.5, 12.5, 12.5, 23, 23, 23, 16, 16, 16, -0.5, -0.5, -0.5 }   -- index 1 = March (period 1)

local function contains(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end

--- Host tag, crop, state and minHarvest per month index (0-based), as the simulator's timeline.
local function timeline(rot, years)
  local months = years * 12
  local cap = months + 36
  local host, crop, st, mh = {}, {}, {}, {}
  local m, cyc = 0, 0
  for _ = 0, years do
    for _, c in ipairs(rot) do
      local L = LADDER[c]
      local tag = c .. "#" .. cyc; cyc = cyc + 1
      local t = m
      while not contains(L.plant, (t % 12) + 1) do t = t + 1 end
      local seq = L.seq[(t % 12) + 1]
      local k0 = (t < cap and host[t] ~= nil) and 1 or 0
      local broke = false
      for k = 0, #seq - 1 do
        local s = seq[k + 1]
        if k >= k0 then
          if t + k < cap then host[t + k] = tag; crop[t + k] = c; st[t + k] = s; mh[t + k] = L.mh end
        end
        if k >= k0 and s >= L.mh then m = t + k + 1; broke = true; break end
      end
      if not broke then m = t + #seq end
      if m >= months then return host, crop, st, mh, months end
    end
  end
  return host, crop, st, mh, months
end

local function run(case)
  g_currentMission = { environment = { currentDay = 1, daysPerPeriod = case.dpm, currentSeason = 1, currentPeriod = 1 },
                       missionInfo = {}, time = 0 }
  local sys = setmetatable({ fieldData = {}, settings = Settings.new({}), herbicideAppliedDay = {},
    insecticideAppliedDay = {}, fungicideAppliedDay = {} }, { __index = SoilFertilitySystem })
  sys.getEffectiveRainScale = function() return 0 end
  local f = sys:getOrCreateField(1, true)
  f.pestPressure, f.pestGeneralist = 0, 0
  local host, crop, st, mh, months = timeline(ROT[case.rot], 6)
  local out = {}
  local prevTag, prevCrop, sprays, pk = nil, nil, 0, 0
  local day = 1
  for mi = 0, months - 1 do
    local tag, c = host[mi], crop[mi]
    local bad = case.year == "bad3" and math.floor(mi / 12) == 2
    local band = bad and 2 or 1
    sys.pestYearBands = { cereal = band, maize = band, pulse = band, brassica = band, potato = band }
    if prevTag ~= nil and prevTag ~= tag then                    -- host end
      out[#out + 1] = { prevCrop, sys:_pestDamagePct(f), pk }
      sys:_pestHostEnd(f, prevCrop)
      f.hostLive, f.hostCrop = false, nil
    end
    if tag ~= nil and prevTag ~= tag then                         -- host start
      f.hostLive, f.hostCrop = true, c
      sys:_pestGrowthHostStart(f, c)   -- as the daily pass: the new season state, then the carry rules
      sys:_pestHostStart(f, c)
      sprays, pk = 0, 0
    end
    for _ = 1, case.dpm do
      day = day + 1
      g_currentMission.environment.currentDay = day
      if tag ~= nil then
        f.hostGrowthState, f.hostMinHarvestState = st[mi], mh[mi]
        local u = sys:_pestStageU(f, c)
        local _, w = SoilFertilitySystem.pestStage(u, PG.GROUPS[sys:_pestModelGroup(c)])
        if case.treat and f.pestPressure >= 20 and w > 0 and (f.insecticideMonthsLeft or 0) <= 0 and sprays < 2 then
          sys:_pestSpray(f, 1, 1)
          f.sessionCoverageFraction = 1
          sys:_grantCropProtection(1, f, "insecticide")
          sprays = sprays + 1
        end
        sys._pestBatchTemp = TMEAN[(mi % 12) + 1]
        sys:_pestGrow(f, c, 1 / case.dpm, u)
        pk = math.max(pk, f.pestPressure)
      end
      sys:_pestCarryDecay(f, 1 / case.dpm)
    end
    prevTag, prevCrop = tag, c
  end
  return out
end

for _, case in ipairs(EXPECTED) do
  local name = string.format("%s %s %s %dd", case.rot, case.year, case.treat and "treated" or "untreated", case.dpm)
  local got = run(case)
  local n = math.min(#got, #case.h)
  T.ok("L " .. name .. ": the same harvests (" .. #got .. " of " .. #case.h .. ")", n >= #case.h - 1 and n >= 1)
  for i = 1, n do
    local e, g = case.h[i], got[i]
    local tol = math.max(0.1, 0.02 * e[2])
    T.ok(string.format("L %s h%d %s loss %.3f vs sim %.3f", name, i, e[1], g[2], e[2]),
         g[1] == e[1] and math.abs(g[2] - e[2]) <= tol)
    T.ok(string.format("P %s h%d peak %.2f vs sim %.2f", name, i, g[3], e[3]), math.abs(g[3] - e[3]) <= 1.5)
  end
end

T.summary()
