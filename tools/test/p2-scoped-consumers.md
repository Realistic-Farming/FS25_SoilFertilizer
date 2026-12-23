# C/D/E review inventory

The scoped manifest applies only to the C/D/E integration branch. The full
manifest remains the contract for the complete green tree. Both gates still
scan every Lua file, reject parse errors, compare exact path/kind/counts, and
check the required load order. The foundation/store stages still require zero
consumers before integration. This inventory grants no gameplay authority.

Compared with the complete 1ac5e173 inventory:

* P2-B retains MissionOwner, FineGridSave, main, ViewOwner and MapOverlay
  unchanged. These supply startup, migration, committed-save and view access.
* SoilSpotAuthority retains the native parcel/field membership scanner and
  staged/verified membership operations. Its identifier count drops 15 to 6
  and membershipVersion 7 to 3 because the planner, controller, paint and
  gameplay authorization entry points are not shipped on this slice.
* The semantic crop probe, its diagnostic entry point, SpotCropReader,
  SpotPlanner and SpotStockMineralRig are absent. They belong to the separate
  spot workflow, not migration or the read-only view.
* P2-C retains NativePainter, main and IncidentJournal at their full counts.
  SpotController's two references are absent because no gameplay controller
  is loaded. Capture, journal, native route evidence and receipt remain loaded
  in dependency order for the dormant receipt contract.

The focused permit and membership tests use the green planner/crop reader as
test-only fixtures where they characterize later consumers. They are not
loaded by the game. The career round-trip exercises the actual Soil save,
registration, scalar bridge and cold restore with engine adapters modeled.
The map owner test exercises the real view owner and overlay. The separate
legacy-load test covers the elected load, initial roster and save refusals.

Run the inventory controls with `node tools/test/p2-scoped-consumer-controls.mjs`.
The controls reject an extra caller, a missing caller, a duplicate reference,
missing/duplicate wiring and incorrect journal/receipt order for both gates.
