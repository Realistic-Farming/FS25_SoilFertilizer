import { assertStage } from "./p2-stage.mjs";
// p2c-receipt-gate.mjs - the Node half of the P2-C RED-first design/test checkpoint
// (QUEUE-20261130-BRIAN-SOIL-2M-P2C-CHECKPOINT, second revision under QUEUE-20261130-BRIAN-SOIL-2M-P2C-GEORGE-GATE).
//
// The Lua half is two files. tools/test/lua/SOIL-2M-P2C-receipt_gate_test.lua says what the per-cycle application
// receipt must DO. Its real-module rows are red by the NAMED absence of SoilApplicationReceipt, and its
// reference model (built on the accepted P2-B store) and every fault model stay green, so the red is
// the module and never the bar. This half proves what Lua cannot see, and it is GREEN today so that it
// can be seen to go red:
//
//   BAR HYGIENE     (both Lua files) the file is ASCII, LF (or a CRLF checkout of it), no BOM, no NUL, parses as Lua 5.1, names no P2-A/P2-B selector
//                   path (so it cannot be pulled into either accepted composite), declares the store on
//                   its load line, and every test name it registers carries the 2M-P2C- prefix. The
//                   receipt module is on the load line if and only if the module exists, so absence is a
//                   NAMED red and not a "cannot read declared dependency" error.
//   FAULT MAP       every fault flag the reference model reads is in the FAULTS table and every FAULTS entry
//                   is read by the model; every designated row exists; every row is designated by at least
//                   one fault (the one positive control is named); the counts are pinned (100 rows, 20
//                   controls, 95 faults, 39 refusal codes = 22 reject + 9 withhold + 8 hold). A row that no
//                   fault can fail is a vacuous pass, so it cannot hide in the bar.
//   OWNERSHIP TEST  tools/test/lua/SOIL-2M-P2C-ownership_event_test.lua drives the REAL HookManager ownership
//                   subscription into the REAL SoilFertilitySystem:onFieldOwnershipChanged and reads the fine-grid
//                   permission revision. This gate proves, on the AST, that no case calls the hook, the store or the
//                   message centre itself (a case may only drive the engine model's setLandOwnership), that the store
//                   calls live only inside the single-fault HOOKS variants and the top-level controls, that the REAL
//                   pass runs with no override exactly once and the MODEL pass runs the reference hook exactly once,
//                   that every fault has a hook variant, that every case but the one positive control is designated,
//                   and that the counts are pinned (11 cases, 10 faults, 1 positive). Its ten-row stub inventory is
//                   held to the same subset rule as the bar's.
//   LAYER DOMAIN    the bar's DOMAIN table and its RAW_MIN/RAW_SPAN are compared with the real value-map layer
//                   definitions (minVal, maxVal) and the real RAW_MIN/RAW_MAX, read on the AST. The bar's text never names
//                   that module (that would pull it into the P2-A selection); this gate may.
//   STUB INVENTORY  the bar builds a ten-row stub of the inventory (six fine-authority layers plus four non-carriers).
//                   The real inventory has twenty fine-authority layers, so the stub must be a SUBSET and never a
//                   different set: each stub row (name, kind, disposition) must equal the real inventory row of the
//                   same name, read from src/config/AuthorityDisposition.lua on the AST.
//   SELECTION       the third composite selects the two P2-C files alone and is independent of P2-A and P2-B.
//                   Each composite is asked (--list-selection) what it would run.
//   NO LIVE CONSUMER  no file in the shipped tree other than the receipt module names the receipt. The scan
//                   is on the AST (luaparse), so a comment or a longer identifier cannot trip it and a
//                   constant-folded string, an escape or a member access cannot hide from it. The only
//                   wiring allowed is the exact top-level source(modDirectory .. "src/grid/
//                   SoilApplicationReceipt.lua") in src/main.lua, exactly once and after SoilFineGrid.
//                   This is the 2M-P2CDE-ACTIVATION barrier made mechanical for slice C: C may ADD the
//                   receipt and test it directly, but a gameplay consumer must not arrive before D's
//                   committed save bundle and E's MP snapshot/delta are reconciled in the same tree.
//
// Two deliberate edits are EXPECTED at P2-C production and are the point of the barrier: the P2-B gate's
// no-live-consumer scan must allow src/grid/SoilApplicationReceipt.lua to name SoilFineGrid (one allow-list
// entry, reviewed), and this gate's bar-pairing rule flips to "load line present" when the module lands.
//
// Self-controls run FIRST and are adversarial: a green run is never the gate judging nothing.
// Threat model: an ACCIDENT (a consumer wired early, a bar softened in passing, a fault that no row can
// see), not a determined adversary who can edit this file. That limit is stated, not hidden.
//
// Usage:  node tools/test/p2c-receipt-gate.mjs [--root=<dir>]
import { readFileSync, existsSync, readdirSync, statSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { dirname, join, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";
import luaparse from "luaparse";
import { verifyIntegratedConsumers } from "./p2-integrated-consumers.mjs";
import { P2B_BAR, P2C_BAR, P2C_OWNERSHIP_TEST, P2C_FILES, P2C_EXCLUDED_BARS } from "./p2-selection.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const rootArg = process.argv.find((a) => a.startsWith("--root="));
const ROOT = resolve(rootArg ? rootArg.slice("--root=".length) : join(HERE, "..", ".."));
assertStage(ROOT);

const MODULE_NAME = "SoilApplicationReceipt";
const MODULE_REL = "src/grid/SoilApplicationReceipt.lua";
const STORE_REL = "src/grid/SoilFineGrid.lua";
const CAPTURE_REL = "src/target/SoilSpotCycleCapture.lua";
const LUA_DIR = "tools/test/lua";
const BARRIER_ID = "2M-P2CDE-ACTIVATION";
const NAME_PREFIX = "2M-P2C-";
const SELECTOR_PATHS = ["src/maps/SoilValueMaps.lua", "src/config/AuthorityDisposition.lua", "SoilValueMaps.lua", "AuthorityDisposition.lua"];
const POSITIVE_ROWS = new Set(["R1-UNIFORM-PASS"]);
const PINS = { rows: 100, controls: 20, faults: 95, spec: { reject: 22, withhold: 9, hold: 8 }, stubCarriers: 6 };
const INVENTORY_REL = "src/config/AuthorityDisposition.lua";
const NON_CARRIER_NAMES = ["zoneData", "cd15", "fieldScalars", "nativeWeedMap"];
const VALUEMAP_REL = "src/maps/SoilValueMaps.lua";
const OWN_PINS = {
  cases: 11, faults: 10, positive: 1,
  controls: ["2M-P2C-OWN-C-REAL-HOOK-IS-THE-SHIPPED-FUNCTION", "2M-P2C-OWN-C-DISPATCH-REACHES-THE-HOOK", "2M-P2C-OWN-C-SUBSCRIBED-BY-THE-REAL-HOOK-MANAGER", "2M-P2C-OWN-BARRIER-2M-P2CDE-ACTIVATION-STANDS"],
};

let failures = 0;
const fail = (msg) => { failures += 1; console.log("  FAIL  " + msg); };
const pass = (msg) => console.log("  PASS  " + msg);
const check = (cond, okMsg, badMsg) => { if (cond) pass(okMsg); else fail(badMsg); };

const NL = String.fromCharCode(10);
const CR = String.fromCharCode(13);
const NUL = String.fromCharCode(0);
const BOM = String.fromCharCode(0xfeff);
const BS = String.fromCharCode(92);

// -- bar hygiene --------------------------------------------------------------------------------
function loadsOf(text) {
  const loads = [];
  for (const line of text.split(NL)) {
    const m = /^--!load:\s*(.*)$/.exec(line);
    if (m) for (const p of m[1].split(",")) if (p.trim() !== "") loads.push(p.trim());
  }
  return loads;
}

function judgeBar(rawText, moduleExists, opts) {
  const own = !!(opts && opts.ownership);
  const prefix = own ? NAME_PREFIX + "OWN-" : NAME_PREFIX;
  // a Windows checkout (autocrlf) hands over CRLF for the same LF blob, so CRLF is normalised and only a stray CR is refused
  const text = rawText.replace(/\r\n/g, "\n");
  const p = [];
  if (text.charCodeAt(0) === 0xfeff || text.startsWith("\u00ef\u00bb\u00bf")) p.push("a UTF-8 BOM is present");
  if (text.includes(NUL)) p.push("a NUL byte is present (a Lua source file must never carry a raw NUL: write the escape)");
  if (text.includes(CR)) p.push("a stray CR (not part of CRLF) is present");
  let nonAscii = 0;
  for (let i = 0; i < text.length; i++) { const c = text.charCodeAt(i); if (c > 126 || (c < 32 && c !== 10 && c !== 9 && c !== 0 && c !== 13)) nonAscii += 1; }
  if (nonAscii > 0) p.push(nonAscii + " non-ASCII or control character(s) are present");
  for (const s of SELECTOR_PATHS) {
    if (text.includes(s)) p.push("the bar names " + s + ", which would pull it into the P2-A or P2-B composite selection");
  }
  if (text.includes("DEBUGSEEN")) p.push("debug scaffolding (DEBUGSEEN) is left in the bar");
  const loads = loadsOf(text);
  if (!loads.includes(STORE_REL)) p.push("the load line does not declare " + STORE_REL);
  const loadsReceipt = loads.includes(MODULE_REL);
  if (own) {
    if (loadsReceipt) p.push("the ownership test loads " + MODULE_REL + ", which it must not (it reads the shipped hook and the accepted store only)");
    for (const need of ["src/SoilFertilitySystem.lua", "src/hooks/HookManager.lua"]) if (!loads.includes(need)) p.push("the ownership test does not load " + need + " (it must drive the REAL hook)");
  }
  if (!own && !moduleExists && loadsReceipt) p.push("the load line declares " + MODULE_REL + " but the module does not exist (absence must be a NAMED red, not an unreadable dependency)");
  if (!own && moduleExists && !loadsReceipt) p.push(MODULE_REL + " exists but the bar does not load it (the bar would test a module it never reads)");
  if (!text.includes(BARRIER_ID)) p.push("the barrier id " + BARRIER_ID + " is not named in the bar");
  const stray = [];
  for (const m of text.matchAll(/\bT\.(?:ok|eq)\(\s*"([^"]*)"/g)) if (!m[1].startsWith(prefix)) stray.push(m[1]);
  if (stray.length > 0) p.push("test name(s) without the " + prefix + " prefix: " + stray.slice(0, 3).join(", "));
  try { luaparse.parse(text, { luaVersion: "5.1", comments: false }); } catch (e) { p.push("the bar does not parse as Lua 5.1: " + String(e.message || e).slice(0, 120)); }
  return p;
}

// -- the fault map ------------------------------------------------------------------------------
function between(text, startMark, endMark) {
  const a = text.indexOf(startMark);
  if (a < 0) return null;
  const b = text.indexOf(endMark, a + startMark.length);
  return b < 0 ? null : text.slice(a, b);
}

function judgeMap(rawText, pins) {
  const text = rawText.replace(/\r\n/g, "\n");
  const p = [];
  const faultsBlock = between(text, "local FAULTS = {", NL + "}" + NL);
  const specBlock = between(text, "local SPEC = {", NL + "}" + NL);
  if (faultsBlock === null) { p.push("the FAULTS table is not found"); return { problems: p, counts: {} }; }
  if (specBlock === null) { p.push("the SPEC table is not found"); return { problems: p, counts: {} }; }
  const outside = text.replace(faultsBlock, "");
  const rowIds = [...outside.matchAll(/\brow\(\s*"((?:R\d+|D2)-[A-Z0-9-]+)"|\bopposingRow\(\s*"((?:R\d+|D2)-[A-Z0-9-]+)"/g)].map((m) => m[1] || m[2]);
  const controlIds = [...outside.matchAll(/^control\(\s*"(C-[A-Z0-9-]+)"/gm)].map((m) => m[1]);
  const faultNames = [...faultsBlock.matchAll(/^ {2}\{ "(\w+)"/gm)].map((m) => m[1]);
  const designated = [...faultsBlock.matchAll(/"((?:R\d+|D2)-[A-Z0-9-]+)"/g)].map((m) => m[1]);
  const used = new Set([...outside.matchAll(/\bfaults\.([A-Za-z_]\w*)/g)].map((m) => m[1]));
  const dupOf = (xs) => xs.filter((x, i) => xs.indexOf(x) !== i);
  const spec = { reject: 0, withhold: 0, hold: 0 };
  for (const m of specBlock.matchAll(/([A-Z_]+) = "(reject|withhold|hold)"/g)) spec[m[2]] += 1;

  if (dupOf(rowIds).length) p.push("a row id is declared twice: " + [...new Set(dupOf(rowIds))].join(", "));
  if (dupOf(controlIds).length) p.push("a control id is declared twice: " + [...new Set(dupOf(controlIds))].join(", "));
  if (dupOf(faultNames).length) p.push("a fault is listed twice in FAULTS: " + [...new Set(dupOf(faultNames))].join(", "));
  const unlisted = [...used].filter((n) => !faultNames.includes(n));
  if (unlisted.length) p.push("the model reads fault flag(s) that FAULTS never exercises: " + unlisted.join(", "));
  const unread = faultNames.filter((n) => !used.has(n));
  if (unread.length) p.push("FAULTS lists fault(s) the model never reads (the fault changes nothing): " + unread.join(", "));
  const unknownRows = [...new Set(designated.filter((id) => !rowIds.includes(id)))];
  if (unknownRows.length) p.push("FAULTS designates row(s) that do not exist: " + unknownRows.join(", "));
  const noRows = [...faultsBlock.matchAll(/^ {2}\{ "(\w+)", \{\s*\} \}/gm)].map((m) => m[1]);
  if (noRows.length) p.push("fault(s) with no designated row: " + noRows.join(", "));
  const unseen = rowIds.filter((id) => !designated.includes(id) && !POSITIVE_ROWS.has(id));
  if (unseen.length) p.push("row(s) that no fault can fail (a vacuous pass): " + unseen.join(", "));
  const badPositive = [...POSITIVE_ROWS].filter((id) => !rowIds.includes(id));
  if (badPositive.length) p.push("the named positive row(s) do not exist: " + badPositive.join(", "));
  if (rowIds.length !== pins.rows) p.push("rows: " + rowIds.length + " declared, " + pins.rows + " pinned");
  if (controlIds.length !== pins.controls) p.push("controls: " + controlIds.length + " declared, " + pins.controls + " pinned");
  if (faultNames.length !== pins.faults) p.push("faults: " + faultNames.length + " listed, " + pins.faults + " pinned");
  for (const k of ["reject", "withhold", "hold"]) {
    if (spec[k] !== pins.spec[k]) p.push("refusal codes of kind " + k + ": " + spec[k] + " declared, " + pins.spec[k] + " pinned");
  }
  return { problems: p, counts: { rows: rowIds.length, controls: controlIds.length, faults: faultNames.length, spec } };
}

// -- the ownership-event test file ----------------------------------------------------------------
const calleeName = (call) => {
  const b = call.base;
  if (!b) return null;
  if (b.type === "Identifier") return b.name;
  if (b.type === "MemberExpression" && b.identifier) return b.identifier.name;
  return null;
};
const OWN_FORBIDDEN_IN_CASE = new Set(["ORIG", "notePermissionChange", "onFieldOwnershipChanged", "onOwnerChanged", "invalidateMembership", "invalidateMembershipAll", "publish", "subscribe"]);
const OWN_STORE_MUTATORS = new Set(["notePermissionChange", "invalidateMembership", "invalidateMembershipAll"]);

function ownershipDiscipline(code) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
  catch (e) { return { error: String(e.message || e) }; }
  const r = { violations: [], driving: new Set(), realRuns: 0, referenceRuns: 0, installs: 0 };
  walk(ast, (node, stack) => {
    if (node.type !== "CallExpression") return;
    const name = calleeName(node);
    const kaseCall = stack.find((n) => n.type === "CallExpression" && n.base && n.base.type === "Identifier" && n.base.name === "kase");
    if (kaseCall) {
      const a0 = kaseCall.arguments[0];
      const id = a0 && a0.type === "StringLiteral" ? unquote(a0.raw) : "?";
      if (OWN_FORBIDDEN_IN_CASE.has(name)) r.violations.push("case " + id + " calls " + name + " itself (a case may only drive the engine model's setLandOwnership)");
      if (name === "setLandOwnership") r.driving.add(id);
      return;
    }
    if (name !== "type" && (name === "ORIG" || node.arguments.some((a) => a.type === "Identifier" && a.name === "ORIG"))) {
      const inShipped = stack.some((n) => n.type === "FunctionDeclaration" && n.identifier && n.identifier.type === "Identifier" && n.identifier.name === "shipped");
      if (!inShipped) r.violations.push("the shipped function ORIG is reached outside the blinded helper shipped(), so a hook variant would double a fix that has landed");
    }
    if (OWN_STORE_MUTATORS.has(name)) {
      const inHook = stack.some((n) => n.type === "AssignmentStatement" && n.variables.some((v) => v.type === "MemberExpression" && v.base && v.base.type === "Identifier" && v.base.name === "HOOKS"));
      const inControl = stack.length >= 2 && stack[0].type === "Chunk" && stack[1].type === "DoStatement";
      if (!inHook && !inControl) r.violations.push("the store call " + name + " appears outside a HOOKS variant and the top-level controls");
    }
    if (name === "runCase") {
      const a = node.arguments[1];
      if (a && a.type === "NilLiteral") r.realRuns += 1;
      else if (a && a.type === "MemberExpression" && a.base && a.base.name === "HOOKS" && a.identifier && a.identifier.name === "reference") r.referenceRuns += 1;
    }
    if (name === "installOwnershipHook") r.installs += 1;
  }, []);
  return r;
}

function judgeOwnership(rawText, pins) {
  const text = rawText.replace(/\r\n/g, "\n");
  const p = [];
  const faultsBlock = between(text, "local FAULTS = {", NL + "}" + NL);
  if (faultsBlock === null) { p.push("the FAULTS table is not found"); return { problems: p, counts: {} }; }
  const outside = text.replace(faultsBlock, "");
  const caseIds = [...outside.matchAll(/^kase\(\s*"(K\d+-[A-Z0-9-]+)"/gm)].map((m) => m[1]);
  const hookNames = [...outside.matchAll(/^HOOKS\.(\w+)\s*=\s*function/gm)].map((m) => m[1]);
  const faultNames = [...faultsBlock.matchAll(/^ {2}\{ "(\w+)"/gm)].map((m) => m[1]);
  const designated = [...faultsBlock.matchAll(/"(K\d+-[A-Z0-9-]+)"/g)].map((m) => m[1]);
  const posMatch = /^local POSITIVE = \{([^}]*)\}/m.exec(outside);
  const positive = posMatch ? [...posMatch[1].matchAll(/\["(K\d+-[A-Z0-9-]+)"\]\s*=\s*true/g)].map((m) => m[1]) : [];
  const dupOf = (xs) => xs.filter((x, i) => xs.indexOf(x) !== i);
  if (dupOf(caseIds).length) p.push("a case id is declared twice: " + [...new Set(dupOf(caseIds))].join(", "));
  if (dupOf(hookNames).length) p.push("a HOOKS variant is declared twice: " + [...new Set(dupOf(hookNames))].join(", "));
  if (dupOf(faultNames).length) p.push("a fault is listed twice in FAULTS: " + [...new Set(dupOf(faultNames))].join(", "));
  if (!hookNames.includes("reference")) p.push("the reference hook (HOOKS.reference) is missing");
  const noHook = faultNames.filter((n) => !hookNames.includes(n));
  if (noHook.length) p.push("FAULTS lists fault(s) with no HOOKS variant: " + noHook.join(", "));
  const noFault = hookNames.filter((n) => n !== "reference" && !faultNames.includes(n));
  if (noFault.length) p.push("HOOKS variant(s) that no FAULTS entry uses: " + noFault.join(", "));
  const unknown = [...new Set(designated.filter((id) => !caseIds.includes(id)))];
  if (unknown.length) p.push("FAULTS designates case(s) that do not exist: " + unknown.join(", "));
  const empty = [...faultsBlock.matchAll(/^ {2}\{ "(\w+)", \{\s*\} \}/gm)].map((m) => m[1]);
  if (empty.length) p.push("fault(s) with no designated case: " + empty.join(", "));
  const badPositive = positive.filter((id) => !caseIds.includes(id));
  if (badPositive.length) p.push("the named positive case(s) do not exist: " + badPositive.join(", "));
  const designatedPositive = positive.filter((id) => designated.includes(id));
  if (designatedPositive.length) p.push("the positive control is designated by a fault, so it is no longer a positive control: " + designatedPositive.join(", "));
  const unseen = caseIds.filter((id) => !designated.includes(id) && !positive.includes(id));
  if (unseen.length) p.push("case(s) that no fault can fail (a vacuous pass): " + unseen.join(", "));
  if (caseIds.length !== pins.cases) p.push("cases: " + caseIds.length + " declared, " + pins.cases + " pinned");
  if (faultNames.length !== pins.faults) p.push("faults: " + faultNames.length + " listed, " + pins.faults + " pinned");
  if (positive.length !== pins.positive) p.push("positive controls: " + positive.length + " named, " + pins.positive + " pinned");
  const d = ownershipDiscipline(text);
  if (d.error) {
    p.push("the ownership test does not parse as Lua 5.1: " + d.error.slice(0, 120));
  } else {
    for (const v of d.violations) p.push(v);
    for (const id of caseIds) if (!d.driving.has(id)) p.push("case " + id + " never drives the engine model's setLandOwnership");
    if (d.realRuns !== 1) p.push("the REAL pass must run every case with no hook override exactly once (runCase(k, nil)); found " + d.realRuns);
    if (d.referenceRuns !== 1) p.push("the MODEL pass must run the reference hook exactly once (runCase(k, HOOKS.reference)); found " + d.referenceRuns);
    if (d.installs < 1) p.push("the real HookManager:installOwnershipHook is never called, so no case reaches the shipped subscription");
  }
  for (const name of pins.controls) if (!text.includes('"' + name + '"')) p.push("the control " + name + " is missing");
  return { problems: p, counts: { cases: caseIds.length, faults: faultNames.length, positive: positive.length, hooks: hookNames.length } };
}

function definesMethod(code, owner, name) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
  catch (e) { return false; }
  let found = false;
  walk(ast, (n) => {
    if (n.type === "FunctionDeclaration" && n.identifier && n.identifier.type === "MemberExpression" && n.identifier.base && n.identifier.base.type === "Identifier"
      && n.identifier.base.name === owner && n.identifier.identifier && n.identifier.identifier.name === name) found = true;
  }, []);
  return found;
}

function realAnchors(sysText, hmText) {
  const sysOk = definesMethod(sysText, "SoilFertilitySystem", "onFieldOwnershipChanged");
  const hmOk = definesMethod(hmText, "HookManager", "installOwnershipHook");
  return { sysOk, hmOk, ok: sysOk && hmOk };
}

// -- the layer domain against the real value maps -------------------------------------------------
function parseValueMapDefs(code) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
  catch (e) { return { error: String(e.message || e) }; }
  const defs = new Map();
  const conflicts = [];
  const consts = {};
  walk(ast, (node) => {
    if (node.type === "TableConstructorExpression") {
      const f = {};
      for (const fld of node.fields) {
        if (fld.type !== "TableKeyString" || !fld.key || typeof fld.key.name !== "string") continue;
        const n = fld.key.name;
        if (n === "key" && fld.value && fld.value.type === "StringLiteral") f.key = unquote(fld.value.raw);
        if ((n === "minVal" || n === "maxVal") && fld.value && fld.value.type === "NumericLiteral") f[n] = fld.value.value;
      }
      if (f.key !== undefined && f.minVal !== undefined && f.maxVal !== undefined) {
        const had = defs.get(f.key);
        if (had !== undefined && (had.min !== f.minVal || had.max !== f.maxVal)) conflicts.push(f.key);
        defs.set(f.key, { min: f.minVal, max: f.maxVal });
      }
    } else if (node.type === "LocalStatement") {
      node.variables.forEach((v, i) => {
        const init = node.init[i];
        if ((v.name === "RAW_MIN" || v.name === "RAW_MAX") && init && init.type === "NumericLiteral") consts[v.name] = init.value;
      });
    }
  }, []);
  return { defs, conflicts, rawMin: consts.RAW_MIN, rawMax: consts.RAW_MAX };
}

function judgeDomain(rawText, vm, carrierNames) {
  const text = rawText.replace(/\r\n/g, "\n");
  const p = [];
  if (!vm || vm.error) return ["the real value maps could not be read: " + (vm ? vm.error : "no module")];
  if (vm.conflicts.length) p.push("the real value maps define a layer twice with different bounds: " + vm.conflicts.join(", "));
  if (typeof vm.rawMin !== "number" || typeof vm.rawMax !== "number") p.push("the real value maps' RAW_MIN or RAW_MAX could not be read");
  const block = between(text, "local DOMAIN = {", NL + "}" + NL);
  if (block === null) return p.concat(["the bar's DOMAIN table is not found"]);
  const mine = new Map();
  for (const m of block.matchAll(/(\w+) = \{ min = (-?[0-9.]+), max = (-?[0-9.]+) \}/g)) {
    if (mine.has(m[1])) p.push("the bar's DOMAIN lists " + m[1] + " twice");
    mine.set(m[1], { min: Number(m[2]), max: Number(m[3]) });
  }
  const raw = /^local RAW_MIN, RAW_SPAN = (\d+), (\d+)$/m.exec(text);
  if (!raw) {
    p.push("the bar's RAW_MIN, RAW_SPAN line is not found");
  } else {
    if (Number(raw[1]) !== vm.rawMin) p.push("the bar's RAW_MIN is " + raw[1] + " but the real value maps' is " + vm.rawMin);
    if (Number(raw[2]) !== vm.rawMax - vm.rawMin) p.push("the bar's raw span is " + raw[2] + " but the real value maps' is " + (vm.rawMax - vm.rawMin));
  }
  for (const n of carrierNames) if (!mine.has(n)) p.push("the stub carrier layer " + n + " has no DOMAIN entry in the bar");
  for (const [n, d] of mine) {
    if (!carrierNames.includes(n)) p.push("the bar's DOMAIN entry " + n + " is not a stub carrier layer");
    const real = vm.defs.get(n);
    if (real === undefined) { p.push("the bar's DOMAIN entry " + n + " is not a layer in the real value maps"); continue; }
    if (real.min !== d.min) p.push("the bar's DOMAIN min for " + n + " is " + d.min + " but the real value maps' is " + real.min);
    if (real.max !== d.max) p.push("the bar's DOMAIN max for " + n + " is " + d.max + " but the real value maps' is " + real.max);
  }
  return p;
}

// -- the AST scan for a live consumer of the receipt --------------------------------------------
function unquote(raw) {
  const long = /^\[(=*)\[([\s\S]*)\]\1\]$/.exec(raw);
  if (long) return long[2];
  const body = raw.slice(1, -1);
  return body.replace(/\\(\d{1,3}|x[0-9a-fA-F]{2}|z\s*|[\s\S])/g, (all, e) => {
    if (/^\d/.test(e)) return String.fromCharCode(parseInt(e, 10) & 255);
    if (e[0] === "x" && e.length === 3) return String.fromCharCode(parseInt(e.slice(1), 16));
    if (e[0] === "z") return "";
    const map = { n: "\n", t: "\t", r: "\r", a: "\x07", b: "\b", f: "\f", v: "\v" };
    return map[e] !== undefined ? map[e] : e;
  });
}

function foldString(node) {
  if (!node) return null;
  if (node.type === "StringLiteral") return unquote(node.raw);
  if (node.type === "BinaryExpression" && node.operator === "..") {
    const l = foldString(node.left);
    const r = foldString(node.right);
    return l !== null && r !== null ? l + r : null;
  }
  return null;
}

function walk(node, visit, stack) {
  if (Array.isArray(node)) { for (const n of node) walk(n, visit, stack); return; }
  if (!node || typeof node !== "object") return;
  const isNode = typeof node.type === "string";
  if (isNode) { visit(node, stack); stack.push(node); }
  for (const k of Object.keys(node)) {
    if (k === "loc" || k === "range" || k === "comments") continue;
    const v = node[k];
    if (v && typeof v === "object") walk(v, visit, stack);
  }
  if (isNode) stack.pop();
}

function wiringLiteral(call) {
  if (!call.base || call.base.type !== "Identifier" || call.base.name !== "source") return null;
  if (!call.arguments || call.arguments.length !== 1) return null;
  const a = call.arguments[0];
  if (a.type !== "BinaryExpression" || a.operator !== ".." || a.left.type !== "Identifier" || a.left.name !== "modDirectory") return null;
  return a.right.type === "StringLiteral" ? unquote(a.right.raw) : null;
}
const isTopLevelCall = (stack) => stack.length === 2 && stack[0].type === "Chunk" && stack[1].type === "CallStatement";

function scanSource(code, rel) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false, locations: true }); }
  catch (e) { return { error: String(e.message || e) }; }
  const hits = [];
  const wired = [];
  const order = [];
  const allowed = new Set();
  walk(ast, (node, stack) => {
    const line = node.loc ? node.loc.start.line : 0;
    if (node.type === "CallExpression" && rel === "src/main.lua" && isTopLevelCall(stack)) {
      const lit = wiringLiteral(node);
      if (lit !== null) {
        order.push(lit);
        if (lit === MODULE_REL) wired.push(line);
        allowed.add(node.arguments[0]);
        allowed.add(node.arguments[0].right);
      }
    }
    if (node.type === "Identifier" && node.name === MODULE_NAME) hits.push({ kind: "identifier", line });
    if (node.type === "StringLiteral" || (node.type === "BinaryExpression" && node.operator === "..")) {
      if (allowed.has(node)) return;
      const text = foldString(node);
      if (text !== null && text.includes(MODULE_NAME)) hits.push({ kind: "string", line });
    }
  }, []);
  return { hits, wired, order };
}

function scanAll(entries) {
  const consumers = [];
  const errors = [];
  let wired = 0;
  let scanned = 0;
  let mainOrder = null;
  for (const { rel, code } of entries) {
    if (rel === MODULE_REL) continue;
    scanned += 1;
    const r = scanSource(code, rel);
    if (r.error) { errors.push(rel + ": " + r.error); continue; }
    for (const h of r.hits) consumers.push(rel + ":" + h.line + " (" + h.kind + ")");
    wired += r.wired.length;
    if (rel === "src/main.lua") mainOrder = r.order;
  }
  return { consumers, errors, wired, scanned, mainOrder };
}

function captureBeforeReceipt(order) {
  if (!Array.isArray(order) || order.filter((path) => path === CAPTURE_REL).length !== 1) return false;
  const iStore = order.indexOf(STORE_REL);
  const iCapture = order.indexOf(CAPTURE_REL);
  const iReceipt = order.indexOf(MODULE_REL);
  return iStore >= 0 && iCapture > iStore && iReceipt > iCapture;
}

// -- the selection judge ------------------------------------------------------------------------
function judgeSelection(s) {
  const p = [];
  const dup = (xs) => xs.length !== new Set(xs).size;
  if (s.p2a.length === 0 || s.p2b.length === 0 || s.p2c.length === 0 || s.plain.length === 0) p.push("a selection came back empty");
  if (dup(s.p2a) || dup(s.p2b) || dup(s.p2c)) p.push("a selection lists a file twice");
  const wantP2c = [...P2C_FILES].sort();
  if (s.p2c.slice().sort().join("|") !== wantP2c.join("|")) p.push("run-p2c.mjs must select exactly [" + P2C_FILES.join(", ") + "]; it selects [" + s.p2c.join(", ") + "]");
  for (const f of P2C_FILES) {
    if (s.p2a.includes(f)) p.push("run-p2a.mjs selects " + f + " (the accepted P2-A composite would go red for a P2-C file its slice never asked for)");
    if (s.p2b.includes(f)) p.push("run-p2b.mjs selects " + f + " (the accepted P2-B composite would go red for a P2-C file its slice never asked for)");
  }
  for (const f of s.p2c) {
    if (s.p2a.includes(f) || s.p2b.includes(f)) p.push("run-p2c.mjs selects " + f + ", which an accepted composite already runs");
  }
  const dropped = s.plain.filter((f) => !s.p2c.includes(f));
  const want = [...P2C_EXCLUDED_BARS].sort();
  if (dropped.slice().sort().join("|") !== want.join("|")) {
    p.push("the plain --loads " + STORE_REL + " selection minus the P2-C selection must be exactly the three excluded bars [" + want.join(", ") + "]; it is [" + dropped.join(", ") + "]");
  }
  const extra = s.p2c.filter((f) => !s.plain.includes(f));
  if (extra.length) p.push("the P2-C selection adds files the plain selection does not: " + extra.join(", "));
  return p;
}

// -- the stub inventory against the real inventory -----------------------------------------------
function parseStubRows(rawText) {
  const text = rawText.replace(/\r\n/g, "\n");
  const block = between(text, "local STUB_ROWS = {", NL + "}" + NL);
  if (block === null) return null;
  return [...block.matchAll(/invRow\(\s*"([^"]+)"\s*,\s*"([^"]+)"\s*,\s*"([^"]+)"\s*\)/g)].map((m) => ({ name: m[1], kind: m[2], disposition: m[3] }));
}

function parseInventoryRows(code) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
  catch (e) { return { error: String(e.message || e) }; }
  const rows = [];
  walk(ast, (node) => {
    if (node.type !== "TableConstructorExpression") return;
    const f = {};
    for (const fld of node.fields) {
      if (fld.type !== "TableKeyString" || !fld.key || typeof fld.key.name !== "string") continue;
      if (!["name", "kind", "disposition"].includes(fld.key.name)) continue;
      if (fld.value && fld.value.type === "StringLiteral") f[fld.key.name] = unquote(fld.value.raw);
    }
    if (f.name !== undefined && f.kind !== undefined && f.disposition !== undefined) rows.push(f);
  }, []);
  return { rows };
}

function judgeStub(stub, inv) {
  const p = [];
  if (!Array.isArray(stub) || stub.length === 0) return ["the STUB_ROWS table is not found or is empty"];
  if (!Array.isArray(inv) || inv.length === 0) return ["the real inventory yielded no rows, so the stub cannot be compared"];
  const byName = new Map();
  for (const r of inv) {
    if (byName.has(r.name)) p.push("the real inventory lists " + r.name + " twice");
    byName.set(r.name, r);
  }
  const seen = new Set();
  for (const s of stub) {
    if (seen.has(s.name)) p.push("the stub lists " + s.name + " twice");
    seen.add(s.name);
    const real = byName.get(s.name);
    if (real === undefined) { p.push("the stub row " + s.name + " is not in the real inventory"); continue; }
    if (real.kind !== s.kind) p.push("the stub row " + s.name + " has kind " + s.kind + " but the real inventory says " + real.kind);
    if (real.disposition !== s.disposition) p.push("the stub row " + s.name + " has disposition " + s.disposition + " but the real inventory says " + real.disposition);
  }
  for (const n of NON_CARRIER_NAMES) if (!seen.has(n)) p.push("the stub lost the non-carrier row " + n);
  const cd = stub.find((s) => s.name === "cd15");
  if (cd !== undefined && !(cd.kind !== "layer" && cd.disposition === "fine-authority")) p.push("cd15 must stay a non-layer fine-authority row, because it is what proves the carrier rule tests kind as well as disposition");
  const carriers = stub.filter((s) => s.kind === "layer" && s.disposition === "fine-authority");
  if (carriers.length !== PINS.stubCarriers) p.push("the stub has " + carriers.length + " carrier layers, " + PINS.stubCarriers + " pinned");
  return p;
}

console.log("P2-C receipt gate (bar hygiene, fault map, ownership test, layer domain, stub inventory, selection, no live consumer)");
console.log("  root: " + ROOT);

// =============== self-controls (first, adversarial) ===========================================
{
  const GOOD = [
    "-- a good bar",
    "--!load: " + STORE_REL,
    "local barrier = " + JSON.stringify(BARRIER_ID),
    'T.ok("' + NAME_PREFIX + 'A", true, "")',
    "local x = 1",
    "",
  ].join(NL);
  const cases = [
    ["a good bar passes (module absent)", GOOD, false, 0, ""],
    ["a good bar passes (module present and loaded)", GOOD.replace("--!load: " + STORE_REL, "--!load: " + STORE_REL + ", " + MODULE_REL), true, 0, ""],
    ["a BOM", BOM + GOOD, false, 1, "BOM"],
    ["a raw NUL byte", GOOD + 'local k = "a' + NUL + 'b"' + NL, false, 1, "NUL"],
    ["a CRLF checkout of the same bar passes", GOOD.split(NL).join(CR + NL), false, 0, ""],
    ["a stray CR", GOOD.replace("local x = 1", "local x" + CR + " = 1"), false, 1, "stray CR"],
    ["a UTF-8 BOM read as bytes", String.fromCharCode(0xef, 0xbb, 0xbf) + GOOD, false, 1, "BOM"],
    ["a non-ASCII character", GOOD + "-- caf" + String.fromCharCode(233) + NL, false, 1, "non-ASCII"],
    ["the P2-A selector path", GOOD + "-- " + SELECTOR_PATHS[0] + NL, false, 1, SELECTOR_PATHS[0]],
    ["the P2-B selector path", GOOD + "-- " + SELECTOR_PATHS[1] + NL, false, 1, SELECTOR_PATHS[1]],
    ["a bare selector file name", GOOD + "-- see AuthorityDisposition.lua" + NL, false, 1, "AuthorityDisposition.lua"],
    ["debug scaffolding left in", GOOD + "-- DEBUGSEEN" + NL, false, 1, "DEBUGSEEN"],
    ["the store missing from the load line", GOOD.replace(STORE_REL, "src/x.lua"), false, 1, "does not declare"],
    ["the receipt declared while absent", GOOD.replace("--!load: " + STORE_REL, "--!load: " + STORE_REL + ", " + MODULE_REL), false, 1, "does not exist"],
    ["the receipt present but not loaded", GOOD, true, 1, "does not load it"],
    ["the barrier id missing", GOOD.replace(JSON.stringify(BARRIER_ID), '"x"'), false, 1, BARRIER_ID],
    ["a test name without the prefix", GOOD + 'T.ok("OTHER-B", true, "")' + NL, false, 1, "prefix"],
    ["a T.eq test name without the prefix", GOOD + 'T.eq("OTHER-C", 1, 1)' + NL, false, 1, "prefix"],
    ["an unparsable bar", GOOD + "local = = =" + NL, false, 1, "does not parse"],
    ["a Lua 5.3-only operator (integer division)", GOOD + "local q = 7 // 2" + NL, false, 1, "does not parse"],
  ];
  const bad = [];
  for (const [name, text, exists, wantCount, wantText] of cases) {
    const got = judgeBar(text, exists);
    const ok = wantCount === 0 ? got.length === 0 : got.some((x) => x.includes(wantText));
    if (!ok) bad.push(name + " -> " + JSON.stringify(got));
  }
  check(bad.length === 0,
    "self-control: the bar-hygiene judge allows a good bar (module absent, present and loaded, and as a CRLF checkout) and refuses each of the " + cases.filter((x) => x[3] === 1).length + " crafted defects",
    "self-control: the bar-hygiene judge is wrong for: " + bad.join("; "));
}

{
  const synth = (o) => {
    const rows = o.rows || ["R1-A", "R1-B", "R1-POS"];
    const faults = o.faults || [["fa", ["R1-A"]], ["fb", ["R1-B"]]];
    const used = o.used || faults.map((f) => f[0]);
    const spec = o.spec || ['A = "reject"', 'B = "withhold"', 'C = "hold"'];
    const controls = o.controls || ["C-ONE"];
    return [
      "local SPEC = {", "  " + spec.join(", "), "}", "",
      ...controls.map((c) => 'control("' + c + '", function() return true end)'),
      ...rows.map((r) => 'row("' + r + '", function(api) return true end)'),
      "local function model(faults)",
      ...used.map((u) => "  if faults." + u + " then end"),
      "end",
      "local FAULTS = {",
      ...faults.map((f) => '  { "' + f[0] + '", { ' + f[1].map((r) => '"' + r + '"').join(", ") + " } },"),
      "}", "",
      "-- THE RUNNER", "",
    ].join(NL);
  };
  const pins = { rows: 3, controls: 1, faults: 2, spec: { reject: 1, withhold: 1, hold: 1 } };
  const posBefore = [...POSITIVE_ROWS];
  POSITIVE_ROWS.clear(); POSITIVE_ROWS.add("R1-POS");
  const cases = [
    ["a consistent map passes", {}, 0, ""],
    ["a model flag FAULTS never exercises", { used: ["fa", "fb", "fz"] }, 1, "never exercises"],
    ["a FAULTS entry the model never reads", { used: ["fa"] }, 1, "never reads"],
    ["a designated row that does not exist", { faults: [["fa", ["R1-A"]], ["fb", ["R1-NOPE"]]] }, 1, "do not exist"],
    ["a row that no fault can fail", { faults: [["fa", ["R1-A"]], ["fb", ["R1-A"]]] }, 1, "no fault can fail"],
    ["a fault with no designated row", { faults: [["fa", ["R1-A"]], ["fb", []]] }, 1, "no designated row"],
    ["a fault listed twice", { faults: [["fa", ["R1-A"]], ["fa", ["R1-B"]]], used: ["fa"] }, 1, "listed twice"],
    ["a row declared twice", { rows: ["R1-A", "R1-B", "R1-POS", "R1-A"] }, 1, "declared twice"],
    ["a row count that drifted", { rows: ["R1-A", "R1-B", "R1-POS", "R2-C"], faults: [["fa", ["R1-A", "R2-C"]], ["fb", ["R1-B"]]] }, 1, "pinned"],
    ["a control count that drifted", { controls: ["C-ONE", "C-TWO"] }, 1, "controls: 2"],
    ["a fault count that drifted", { faults: [["fa", ["R1-A"]], ["fb", ["R1-B"]], ["fc", ["R1-A"]]] }, 1, "faults: 3 listed, 2 pinned"],
    ["a refusal-code kind count that drifted", { spec: ['A = "reject"', 'B = "reject"', 'C = "hold"'] }, 1, "refusal codes"],
  ];
  const bad = [];
  for (const [name, o, wantCount, wantText] of cases) {
    const got = judgeMap(synth(o), pins).problems;
    const ok = wantCount === 0 ? got.length === 0 : got.some((x) => x.includes(wantText));
    if (!ok) bad.push(name + " -> " + JSON.stringify(got));
  }
  POSITIVE_ROWS.add("R1-GONE");
  const goneRow = judgeMap(synth({}), pins).problems;
  POSITIVE_ROWS.delete("R1-GONE");
  if (!goneRow.some((x) => x.includes("named positive row"))) bad.push("a positive row that no longer exists -> " + JSON.stringify(goneRow));
  const noFaults = judgeMap("local x = 1" + NL, pins).problems;
  if (!noFaults.some((x) => x.includes("not found"))) bad.push("a file with no FAULTS table -> " + JSON.stringify(noFaults));
  const crlfMap = judgeMap(synth({}).split(NL).join(CR + NL), pins);
  if (crlfMap.problems.length !== 0 || crlfMap.counts.rows !== 3) bad.push("a CRLF checkout of a consistent map -> " + JSON.stringify(crlfMap));
  POSITIVE_ROWS.clear(); for (const r of posBefore) POSITIVE_ROWS.add(r);
  check(bad.length === 0,
    "self-control: the fault-map judge allows a consistent map and refuses each of the " + cases.length + " crafted drifts (an unread flag, an unexercised flag, a missing or duplicate row, a vacuous row, a drifted row, control, fault or code-kind count) and a missing positive row and a missing table",
    "self-control: the fault-map judge is wrong for: " + bad.join("; "));
}

{
  const CASES_POS = [
    ["a global call", "local v = SoilApplicationReceipt.open(r, q)", "identifier"],
    ["a local alias", "local AR = SoilApplicationReceipt", "identifier"],
    ["a member of another table", "local AR = g_mod.holder.SoilApplicationReceipt", "identifier"],
    ["a string index on _G", 'local AR = _G["SoilApplicationReceipt"]', "string"],
    ["a folded concatenation", 'local AR = getfenv(0)["SoilApplication" .. "Receipt"]', "string"],
    ["a decimal escape in a string", 'local AR = rawget(_G, "SoilApplicationRece' + BS + '105pt")', "string"],
    ["a long string", "local n = [[SoilApplicationReceipt]]", "string"],
    ["a source() of the module outside main.lua", 'source(modDirectory .. "' + MODULE_REL + '")', "string"],
  ];
  const CASES_NEG = [
    ["a line comment", "-- SoilApplicationReceipt is only a comment here" + NL + "local a = 1"],
    ["a block comment", "--[[ SoilApplicationReceipt" + NL + "still a comment ]]" + NL + "local a = 1"],
    ["a longer identifier and a longer member", "local SoilApplicationReceiptX = 1" + NL + "local b = Foo.SoilApplicationReceipts"],
    ["the store name", "local FG = SoilFineGrid"],
    ["a different, near string", 'local s = "SoilApplication" .. "Reciept"'],
  ];
  const bad = [];
  for (const [name, src, kind] of CASES_POS) {
    const r = scanSource(src, "src/hooks/Example.lua");
    if (r.error || !r.hits.some((h) => h.kind === kind)) bad.push(name + " (wanted " + kind + ", got " + JSON.stringify(r.hits || r.error) + ")");
  }
  check(bad.length === 0,
    "self-control: all " + CASES_POS.length + " crafted consumers of the receipt are caught, each as its own kind (identifier, alias, member, string index, folded concatenation, escape, long string, misplaced source())",
    "self-control: consumers NOT caught: " + bad.join("; "));
  const bad2 = [];
  for (const [name, src] of CASES_NEG) {
    const r = scanSource(src, "src/hooks/Example.lua");
    if (r.error || r.hits.length > 0) bad2.push(name + " -> " + JSON.stringify(r.hits || r.error));
  }
  check(bad2.length === 0,
    "self-control: all " + CASES_NEG.length + " crafted look-alikes are NOT flagged (comments, longer names, the store name, a near string)",
    "self-control: look-alikes wrongly flagged: " + bad2.join("; "));
}

{
  const W = 'source(modDirectory .. "' + MODULE_REL + '")' + NL;
  const D = (rel) => 'source(modDirectory .. "' + rel + '")' + NL;
  const inMain = scanSource(D(STORE_REL) + W, "src/main.lua");
  check(!inMain.error && inMain.hits.length === 0 && inMain.wired.length === 1 && inMain.order.join(",") === [STORE_REL, MODULE_REL].join(","),
    "self-control: the receipt load line is allowed as a top-level source(modDirectory .. path) in src/main.lua, counted once, and its load order after the store is read back",
    "self-control: the main.lua wiring rule is wrong (" + JSON.stringify(inMain) + ")");
  const ordered = scanSource(D(STORE_REL) + D(CAPTURE_REL) + W, "src/main.lua");
  const missingCapture = scanSource(D(STORE_REL) + W, "src/main.lua");
  const lateCapture = scanSource(D(STORE_REL) + W + D(CAPTURE_REL), "src/main.lua");
  const doubledCapture = scanSource(D(STORE_REL) + D(CAPTURE_REL) + D(CAPTURE_REL) + W, "src/main.lua");
  check(captureBeforeReceipt(ordered.order)
      && !captureBeforeReceipt(missingCapture.order)
      && !captureBeforeReceipt(lateCapture.order)
      && !captureBeforeReceipt(doubledCapture.order),
    "self-control: capture must source exactly once between the store and receipt; missing, late and duplicate loads fail",
    "self-control: capture-order guard failed to distinguish a missing, late or duplicate source line");
  const elsewhere = scanSource(W, "src/hooks/Example.lua");
  check(!elsewhere.error && elsewhere.hits.length > 0 && elsewhere.wired.length === 0,
    "self-control: the same wiring text in any file other than src/main.lua is a flagged consumer, never wiring",
    "self-control: wiring outside main.lua was not flagged (" + JSON.stringify(elsewhere) + ")");
  const conditional = scanSource("if g_currentMission then" + NL + "  " + W + "end" + NL, "src/main.lua");
  const inFunction = scanSource("local function load()" + NL + "  " + W + "end" + NL, "src/main.lua");
  check(!conditional.error && conditional.wired.length === 0 && conditional.hits.length > 0 && !inFunction.error && inFunction.wired.length === 0 && inFunction.hits.length > 0,
    "self-control: a source() of the receipt inside an if or a function is NOT the wiring, so it is flagged and counts as no wiring",
    "self-control: a conditional or nested source() was accepted as the wiring (" + JSON.stringify({ conditional, inFunction }) + ")");
  const doubled = scanSource(W + W, "src/main.lua");
  check(!doubled.error && doubled.wired.length === 2,
    "self-control: wiring the receipt twice is counted as two (so the exactly-once rule can refuse it)",
    "self-control: a doubled wiring was not counted as two (" + JSON.stringify(doubled) + ")");
  const synth = scanAll([
    { rel: "src/a.lua", code: "local x = 1" + NL },
    { rel: "src/b.lua", code: "local AR = SoilApplicationReceipt" + NL },
    { rel: MODULE_REL, code: "SoilApplicationReceipt = {}" + NL },
    { rel: "src/main.lua", code: D(STORE_REL) + W },
  ]);
  check(synth.consumers.length === 1 && synth.consumers[0].startsWith("src/b.lua:") && synth.scanned === 3 && synth.wired === 1 && synth.errors.length === 0 && synth.mainOrder && synth.mainOrder.join(",") === [STORE_REL, MODULE_REL].join(","),
    "self-control: the tree scan finds a consumer planted in a synthetic tree, skips only the receipt module itself, counts the main.lua wiring and its load order, and scans every other file",
    "self-control: the tree scan is wrong on a synthetic tree (" + JSON.stringify(synth) + ")");
  check(scanSource("local = = =", "src/x.lua").error !== undefined,
    "self-control: a file that does not parse is an ERROR, never an empty scan",
    "self-control: a syntax error produced an empty scan");
}

{
  const P2A_FILES = ["a1_test.lua", "a2_test.lua"];
  const P2B_FILES = ["SOIL-2M-P1-fine_grid_geometry_test.lua", "SOIL-2M-P1C-record_integrity_and_migration_test.lua", "a2_test.lua", P2B_BAR];
  const plain = [...P2C_EXCLUDED_BARS, ...P2C_FILES];
  const good = { p2a: P2A_FILES, p2b: P2B_FILES, p2c: [...P2C_FILES], plain };
  const states = [
    ["the intended independent sets", good, 0, ""],
    ["P2-C pulls an adopted Phase 1 bar in", { ...good, p2c: [...P2C_FILES, P2C_EXCLUDED_BARS[0]] }, 1, "exactly"],
    ["P2-C pulls the P2-B bar in", { ...good, p2c: [...P2C_FILES, P2B_BAR] }, 1, "already runs"],
    ["P2-C drops the ownership test", { ...good, p2c: [P2C_BAR] }, 1, "exactly"],
    ["P2-C drops the receipt bar", { ...good, p2c: [P2C_OWNERSHIP_TEST] }, 1, "exactly"],
    ["P2-C swaps the ownership test for another file of the same count", { ...good, p2c: [P2C_BAR, P2C_FILES[2], "other_test.lua"], plain: [...plain, "other_test.lua"] }, 1, "must select exactly"],
    ["P2-C selects nothing", { ...good, p2c: [] }, 1, "empty"],
    ["P2-C exclusion too wide (drops the bar itself)", { ...good, p2c: [], plain: [...P2C_EXCLUDED_BARS] }, 1, "exactly"],
    ["P2-A selects the P2-C bar", { ...good, p2a: [...P2A_FILES, P2C_BAR] }, 1, "run-p2a.mjs selects"],
    ["P2-B selects the P2-C bar", { ...good, p2b: [...P2B_FILES, P2C_BAR] }, 1, "run-p2b.mjs selects"],
    ["P2-A selects the ownership test", { ...good, p2a: [...P2A_FILES, P2C_OWNERSHIP_TEST] }, 1, "run-p2a.mjs selects"],
    ["P2-B selects the ownership test", { ...good, p2b: [...P2B_FILES, P2C_OWNERSHIP_TEST] }, 1, "run-p2b.mjs selects"],
    ["another test now reaches the store and P2-C skips it", { ...good, plain: [...plain, "other_test.lua"] }, 1, "excluded bars"],
    ["P2-C adds a file the plain selection lacks", { ...good, plain: [...P2C_EXCLUDED_BARS, P2C_BAR] }, 1, "adds files"],
  ];
  const bad = [];
  for (const [name, s, wantCount, wantText] of states) {
    const got = judgeSelection(s);
    const ok = wantCount === 0 ? got.length === 0 : got.some((x) => x.includes(wantText));
    if (!ok) bad.push(name + " -> " + JSON.stringify(got));
  }
  check(bad.length === 0,
    "self-control: the selection judge allows the intended independent sets and refuses each of the " + states.filter((x) => x[2] === 1).length + " drifted ones",
    "self-control: the selection judge is wrong for: " + bad.join("; "));
}

{
  const LUA = [
    "local rows = {",
    "  { name = \"nitrogen\", kind = \"layer\", writers = { \"a\" }, disposition = \"fine-authority\" },",
    "  { name = \"organicMatter\", kind = \"layer\", disposition = \"fine-authority\" },",
    "  { name = \"zoneData\", kind = \"zone\", disposition = \"derived-view\",",
    "    retirements = { { id = \"ZD-1\", kind = \"inline\", access = \"zoneData\" } } },",
    "  { name = \"cd15\", kind = \"record\", disposition = \"fine-authority\" },",
    "  { name = \"fieldScalars\", kind = \"scalar\", disposition = \"derived-view\" },",
    "  { name = \"nativeWeedMap\", kind = \"native-map\", disposition = \"native-authority\" },",
    "}",
  ].join(NL);
  const parsed = parseInventoryRows(LUA);
  const inv = parsed.rows || [];
  const names = inv.map((r) => r.name).join(",");
  const parseOk = !parsed.error && names === "nitrogen,organicMatter,zoneData,cd15,fieldScalars,nativeWeedMap" && inv.every((r) => typeof r.disposition === "string");
  const stubText = ["local STUB_ROWS = {", '  invRow("nitrogen", "layer", "fine-authority"), invRow("zoneData", "zone", "derived-view"),', "}", ""].join(NL);
  const stubParsed = parseStubRows(stubText);
  const stubParseOk = Array.isArray(stubParsed) && stubParsed.length === 2 && stubParsed[0].name === "nitrogen" && stubParsed[1].disposition === "derived-view" && parseStubRows(stubText.split(NL).join(CR + NL)).length === 2 && parseStubRows("local x = 1" + NL) === null;
  const P = PINS.stubCarriers;
  PINS.stubCarriers = 1;
  const good = [
    { name: "nitrogen", kind: "layer", disposition: "fine-authority" }, { name: "zoneData", kind: "zone", disposition: "derived-view" },
    { name: "cd15", kind: "record", disposition: "fine-authority" }, { name: "fieldScalars", kind: "scalar", disposition: "derived-view" },
    { name: "nativeWeedMap", kind: "native-map", disposition: "native-authority" },
  ];
  const mod = (name, patch) => good.map((r) => (r.name === name ? { ...r, ...patch } : r));
  const cases = [
    ["the stub is a subset of the real inventory and matches it", good, inv, 0, ""],
    ["a disposition that drifted", mod("nitrogen", { disposition: "derived-view" }), inv, 1, "disposition"],
    ["a kind that drifted", mod("zoneData", { kind: "layer" }), inv, 1, "kind"],
    ["a stub row the real inventory does not have", [...good, { name: "invented", kind: "layer", disposition: "fine-authority" }], inv, 1, "not in the real inventory"],
    ["a stub row listed twice", [...good, good[0]], inv, 1, "twice"],
    ["a non-carrier dropped from the stub", good.filter((r) => r.name !== "fieldScalars"), inv, 1, "lost the non-carrier"],
    ["cd15 retyped as a layer", mod("cd15", { kind: "layer" }), inv, 1, "cd15"],
    ["cd15 no longer fine-authority", mod("cd15", { disposition: "derived-view" }), inv, 1, "cd15"],
    ["a second carrier layer added", [...good, { name: "organicMatter", kind: "layer", disposition: "fine-authority" }], inv, 1, "carrier layers"],
    ["a real inventory with a duplicated row", good, [...inv, inv[0]], 1, "twice"],
    ["an empty stub", [], inv, 1, "not found or is empty"],
    ["an empty real inventory", good, [], 1, "no rows"],
  ];
  const bad = [];
  if (!parseOk) bad.push("the inventory parser read [" + names + "] (error " + parsed.error + ")");
  if (!stubParseOk) bad.push("the stub-row parser is wrong (" + JSON.stringify(stubParsed) + ")");
  for (const [name, stub, real, wantCount, wantText] of cases) {
    const got = judgeStub(stub, real);
    const ok = wantCount === 0 ? got.length === 0 : got.some((x) => x.includes(wantText));
    if (!ok) bad.push(name + " -> " + JSON.stringify(got));
  }
  PINS.stubCarriers = P;
  check(bad.length === 0,
    "self-control: the stub-inventory judge reads rows off the AST (nested tables ignored), allows a matching subset, and refuses each of the " + cases.filter((x) => x[3] === 1).length + " crafted drifts (a changed disposition or kind, an invented, duplicated or dropped row, cd15 retyped, an extra carrier, an empty side)",
    "self-control: the stub-inventory judge is wrong for: " + bad.join("; "));
}

{
  const OWN_GOOD = [
    "-- a good ownership test",
    "--!load: " + STORE_REL + ", src/SoilFertilitySystem.lua, src/hooks/HookManager.lua",
    "local barrier = " + JSON.stringify(BARRIER_ID),
    'T.ok("' + NAME_PREFIX + 'OWN-A", true, "")',
    "",
  ].join(NL);
  const cases = [
    ["a good ownership test passes (receipt module absent)", OWN_GOOD, false, 0, ""],
    ["a good ownership test passes (receipt module present and, correctly, not loaded)", OWN_GOOD, true, 0, ""],
    ["the ownership test loads the receipt module", OWN_GOOD.replace("--!load: " + STORE_REL, "--!load: " + STORE_REL + ", " + MODULE_REL), true, 1, "which it must not"],
    ["the real hook manager missing from the load line", OWN_GOOD.replace(", src/hooks/HookManager.lua", ""), false, 1, "HookManager"],
    ["the real system missing from the load line", OWN_GOOD.replace(", src/SoilFertilitySystem.lua", ""), false, 1, "SoilFertilitySystem"],
    ["a name with only the bar prefix", OWN_GOOD + 'T.ok("' + NAME_PREFIX + 'B", true, "")' + NL, false, 1, "OWN-"],
    ["the P2-A selector path", OWN_GOOD + "-- " + SELECTOR_PATHS[0] + NL, false, 1, SELECTOR_PATHS[0]],
    ["the P2-B selector path", OWN_GOOD + "-- " + SELECTOR_PATHS[1] + NL, false, 1, SELECTOR_PATHS[1]],
  ];
  const bad = [];
  for (const [name, text, exists, wantCount, wantText] of cases) {
    const got = judgeBar(text, exists, { ownership: true });
    const ok = wantCount === 0 ? got.length === 0 : got.some((x) => x.includes(wantText));
    if (!ok) bad.push(name + " -> " + JSON.stringify(got));
  }
  check(bad.length === 0,
    "self-control: the ownership-test hygiene judge allows a good file and refuses each of the " + cases.filter((x) => x[3] === 1).length + " crafted defects (the receipt module loaded, the real system or hook manager off the load line, an unprefixed name, a selector path)",
    "self-control: the ownership-test hygiene judge is wrong for: " + bad.join("; "));
}

{
  const synthOwn = (o) => {
    const cases = o.cases || ["K1-A", "K2-B", "K3-POS"];
    const hooks = o.hooks || ["reference", "fa", "fb"];
    const faults = o.faults || [["fa", ["K1-A"]], ["fb", ["K2-B"]]];
    const caseBody = o.caseBody || (() => "g_farmlandManager:setLandOwnership(9, 0)");
    const positive = o.positive || ["K3-POS"];
    const real = o.real === undefined ? "runCase(k, nil)" : o.real;
    const ref = o.ref === undefined ? "runCase(k, HOOKS.reference)" : o.ref;
    const install = o.install === undefined ? "hm:installOwnershipHook()" : o.install;
    const controls = o.controls || OWN_PINS.controls;
    return [
      "local FG = SoilFineGrid",
      "local HOOKS = {}",
      ...hooks.map((h) => "HOOKS." + h + " = function() return function(self) FG.notePermissionChange(self.r, 9) end end"),
      ...cases.map((id) => 'kase("' + id + '", function(hook) ' + caseBody(id) + " end)"),
      "local POSITIVE = { " + positive.map((id) => '["' + id + '"] = true').join(", ") + " }",
      "local FAULTS = {",
      ...faults.map((f) => '  { "' + f[0] + '", { ' + f[1].map((r) => '"' + r + '"').join(", ") + " } },"),
      "}", "",
      "for _, k in ipairs(KASES) do " + real + " end",
      "for _, k in ipairs(KASES) do " + ref + " end",
      install,
      "do local a = FG.notePermissionChange(r, 9) end",
      ...controls.map((c) => 'T.ok("' + c + '", true, "")'),
      o.extra || "",
      "",
    ].join(NL);
  };
  const pins = { cases: 3, faults: 2, positive: 1, controls: OWN_PINS.controls };
  const cs = [
    ["a consistent ownership test passes", {}, 0, ""],
    ["a store call inside a case", { caseBody: (id) => (id === "K1-A" ? "g_farmlandManager:setLandOwnership(9, 0) FG.notePermissionChange(r, 9)" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "calls notePermissionChange itself"],
    ["the shipped hook called directly from a case", { caseBody: (id) => (id === "K2-B" ? "g_farmlandManager:setLandOwnership(9, 0) sys:onFieldOwnershipChanged(9, 9, 0)" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "calls onFieldOwnershipChanged itself"],
    ["the original hook called from a case", { caseBody: (id) => (id === "K2-B" ? "g_farmlandManager:setLandOwnership(9, 0) ORIG(sys, 9, 9, 0)" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "calls ORIG itself"],
    ["a message published from a case", { caseBody: (id) => (id === "K1-A" ? "g_farmlandManager:setLandOwnership(9, 0) g_messageCenter:publish(1, 9, 0)" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "calls publish itself"],
    ["a message subscribed from a case", { caseBody: (id) => (id === "K1-A" ? "g_farmlandManager:setLandOwnership(9, 0) g_messageCenter:subscribe(1, sys, 9)" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "calls subscribe itself"],
    ["the hook manager's own delegate called from a case", { caseBody: (id) => (id === "K2-B" ? "g_farmlandManager:setLandOwnership(9, 0) hm:onOwnerChanged(9, 9, 0)" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "calls onOwnerChanged itself"],
    ["a membership invalidation of one cell range called from a case", { caseBody: (id) => (id === "K1-A" ? "g_farmlandManager:setLandOwnership(9, 0) FG.invalidateMembership(r, 9, 'geometry')" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "calls invalidateMembership itself"],
    ["a whole-mask invalidation called from a case", { caseBody: (id) => (id === "K1-A" ? "g_farmlandManager:setLandOwnership(9, 0) FG.invalidateMembershipAll(r, 'geometry')" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "calls invalidateMembershipAll itself"],
    ["a permission bump in a plain helper, outside a hook variant and the controls", { extra: "local function helper() FG.notePermissionChange(r, 9) end" }, 1, "notePermissionChange appears outside"],
    ["a membership invalidation in a plain helper, outside a hook variant and the controls", { extra: "local function helper() FG.invalidateMembership(r, 9, 'geometry') end" }, 1, "invalidateMembership appears outside"],
    ["a store call in a plain helper, outside a hook variant and the controls", { extra: "local function helper() FG.invalidateMembershipAll(r, 'geometry') end" }, 1, "outside a HOOKS variant"],
    ["a store call in a plain assignment to a name that is not HOOKS", { extra: "helper = function() FG.notePermissionChange(r, 9) end" }, 1, "notePermissionChange appears outside"],
    ["a store call in a member assignment on another table than HOOKS", { extra: "local H2 = {} H2.x = function() FG.notePermissionChange(r, 9) end" }, 1, "notePermissionChange appears outside"],
    ["a HOOKS variant declared twice", { hooks: ["reference", "fa", "fb", "fa"] }, 1, "HOOKS variant is declared twice"],
    ["a positive control that names a case which does not exist", { positive: ["K3-POS", "K9-NOPE"] }, 1, "named positive case"],
    ["a case count that drifted", { cases: ["K1-A", "K2-B", "K3-POS", "K4-X"], faults: [["fa", ["K1-A", "K4-X"]], ["fb", ["K2-B"]]] }, 1, "cases: 4 declared, 3 pinned"],
    ["a positive-control count that drifted", { cases: ["K1-A", "K2-B", "K3-POS", "K4-X"], positive: ["K3-POS", "K4-X"] }, 1, "positive controls: 2 named, 1 pinned"],
    ["a variant that calls the shipped function directly", { extra: "local function sneaky(self) ORIG(self, 9, 9, 0) end" }, 1, "outside the blinded helper"],
    ["a variant that passes the shipped function to pcall directly", { extra: "local function sneaky(self) pcall(ORIG, self, 9, 9, 0) end" }, 1, "outside the blinded helper"],
    ["the shipped function reached inside the blinded helper", { extra: "local function shipped(self) pcall(ORIG, self, 9, 9, 0) end" }, 0, ""],
    ["the shipped function only type-checked outside the helper", { extra: "local t = type(ORIG)" }, 0, ""],
    ["a case that never drives the engine model", { caseBody: (id) => (id === "K2-B" ? "local x = 1" : "g_farmlandManager:setLandOwnership(9, 0)") }, 1, "never drives"],
    ["a fault with no HOOKS variant", { hooks: ["reference", "fa"] }, 1, "no HOOKS variant"],
    ["a HOOKS variant no fault uses", { hooks: ["reference", "fa", "fb", "fc"] }, 1, "no FAULTS entry"],
    ["the reference hook missing", { hooks: ["fa", "fb"] }, 1, "reference hook"],
    ["a designated case that does not exist", { faults: [["fa", ["K1-A"]], ["fb", ["K9-NOPE"]]] }, 1, "do not exist"],
    ["a case that no fault can fail", { cases: ["K1-A", "K2-B", "K3-POS", "K4-X"] }, 1, "no fault can fail"],
    ["the positive control designated by a fault", { faults: [["fa", ["K1-A", "K3-POS"]], ["fb", ["K2-B"]]] }, 1, "positive control is designated"],
    ["a fault with no designated case", { faults: [["fa", ["K1-A"]], ["fb", []]] }, 1, "no designated case"],
    ["the REAL pass run with a hook override", { real: "runCase(k, HOOKS.reference)" }, 1, "REAL pass"],
    ["the REAL pass run twice", { extra: "for _, k in ipairs(KASES) do runCase(k, nil) end" }, 1, "REAL pass"],
    ["the MODEL pass missing", { ref: "" }, 1, "MODEL pass"],
    ["the real HookManager subscription never installed", { install: "local hm = 1" }, 1, "installOwnershipHook"],
    ["a control dropped", { controls: OWN_PINS.controls.slice(0, 2) }, 1, "the control"],
    ["a fault count that drifted", { faults: [["fa", ["K1-A"]], ["fb", ["K2-B"]], ["fc", ["K1-A"]]], hooks: ["reference", "fa", "fb", "fc"] }, 1, "pinned"],
    ["a case declared twice", { cases: ["K1-A", "K2-B", "K3-POS", "K1-A"] }, 1, "declared twice"],
    ["an unparsable file", { extra: "local = = =" }, 1, "does not parse"],
  ];
  const bad = [];
  for (const [name, o, wantCount, wantText] of cs) {
    const got = judgeOwnership(synthOwn(o), pins).problems;
    const ok = wantCount === 0 ? got.length === 0 : got.some((x) => x.includes(wantText));
    if (!ok) bad.push(name + " -> " + JSON.stringify(got));
  }
  const crlf = judgeOwnership(synthOwn({}).split(NL).join(CR + NL), pins);
  if (crlf.problems.length !== 0 || crlf.counts.cases !== 3) bad.push("a CRLF checkout of a consistent ownership test -> " + JSON.stringify(crlf));
  const none = judgeOwnership("local x = 1" + NL, pins).problems;
  if (!none.some((x) => x.includes("not found"))) bad.push("a file with no FAULTS table -> " + JSON.stringify(none));
  check(bad.length === 0,
    "self-control: the ownership judge reads cases, hooks, faults and calls off the AST, allows a consistent file (and its CRLF checkout) and refuses each of the " + cs.filter((x) => x[2] === 1).length + " crafted drifts (a case that calls the store, the hook, the hook manager's delegate, the original, publish or subscribe itself, a store call outside the hooks and controls or in an assignment that is not a HOOKS variant, the shipped function reached outside its blinded helper, a case that never drives the engine model, a fault with no hook, an unused or duplicated hook, a missing reference, a vacuous case, a designated positive control or one that names no case, a REAL pass with an override or run twice, a missing MODEL pass or installation or control, a drifted case, fault or positive count, an unparsable file) and a missing table",
    "self-control: the ownership judge is wrong for: " + bad.join("; "));
}

{
  const SYN = "function Foo:bar() end" + NL + "function Foo.baz() end" + NL + "function Other:qux() end" + NL;
  check(definesMethod(SYN, "Foo", "bar") && definesMethod(SYN, "Foo", "baz") && !definesMethod(SYN, "Foo", "qux") && !definesMethod(SYN, "Other", "bar") && !definesMethod("local = = =", "Foo", "bar"),
    "self-control: the method-definition probe finds a colon and a dot definition on the named owner only, and an unparsable file defines nothing",
    "self-control: the method-definition probe is wrong");
}

{
  const SYS = "function SoilFertilitySystem:onFieldOwnershipChanged(a) end" + NL;
  const HM = "function HookManager:installOwnershipHook() end" + NL;
  const both = realAnchors(SYS, HM), onlySys = realAnchors(SYS, ""), onlyHm = realAnchors("", HM), neither = realAnchors("", "");
  check(both.ok && !onlySys.ok && onlySys.sysOk && !onlySys.hmOk && !onlyHm.ok && !onlyHm.sysOk && onlyHm.hmOk && !neither.ok,
    "self-control: the real-anchor probe needs BOTH the system hook and the hook manager's subscription, and names which one is gone",
    "self-control: the real-anchor probe is wrong: " + JSON.stringify([both, onlySys, onlyHm, neither]));
}

{
  const REAL = [
    "local RAW_MIN      = 1", "local RAW_MAX      = 255", "local RAW_SPAN     = RAW_MAX - RAW_MIN",
    "SoilValueMaps.LAYER_DEFS = {",
    '    { key = "nitrogen", file = "n.grle", minVal = 0, maxVal = 100 },',
    '    { key = "pH", file = "p.grle", minVal = 5.0, maxVal = 7.5 },',
    '    { key = "organicMatter", file = "o.grle", minVal = 0, maxVal = 10 },',
    "}", "",
  ].join(NL);
  const vm = parseValueMapDefs(REAL);
  const barOf = (dom, raw) => ["local DOMAIN = {", dom, "}", raw === null ? "" : "local " + raw, ""].join(NL);
  const GOOD_DOM = "  nitrogen = { min = 0, max = 100 }, pH = { min = 5.0, max = 7.5 },";
  const GOOD_RAW = "RAW_MIN, RAW_SPAN = 1, 254";
  const carriers = ["nitrogen", "pH"];
  const vmConflict = parseValueMapDefs(REAL + 'local more = { key = "nitrogen", minVal = 0, maxVal = 99 }' + NL);
  const vmNoRaw = parseValueMapDefs(REAL.replace("local RAW_MAX      = 255", "local RAW_MAX      = RAW_MIN + 254"));
  const vmNoRawMin = parseValueMapDefs(REAL.replace("local RAW_MIN      = 1", "local RAW_MIN      = 0 + 1"));
  const cs = [
    ["a matching domain", barOf(GOOD_DOM, GOOD_RAW), vm, carriers, 0, ""],
    ["a CRLF checkout of a matching domain", barOf(GOOD_DOM, GOOD_RAW).split(NL).join(CR + NL), vm, carriers, 0, ""],
    ["a min that drifted", barOf(GOOD_DOM.replace("min = 5.0", "min = 4.0"), GOOD_RAW), vm, carriers, 1, "min for pH"],
    ["a max that drifted", barOf(GOOD_DOM.replace("max = 100", "max = 99"), GOOD_RAW), vm, carriers, 1, "max for nitrogen"],
    ["a layer the real value maps do not have", barOf(GOOD_DOM + " invented = { min = 0, max = 1 },", GOOD_RAW), vm, [...carriers, "invented"], 1, "not a layer in the real value maps"],
    ["a domain entry that is not a stub carrier", barOf(GOOD_DOM + " organicMatter = { min = 0, max = 10 },", GOOD_RAW), vm, carriers, 1, "not a stub carrier"],
    ["a carrier with no domain entry", barOf(GOOD_DOM, GOOD_RAW), vm, [...carriers, "organicMatter"], 1, "no DOMAIN entry"],
    ["a RAW_MIN that drifted", barOf(GOOD_DOM, "RAW_MIN, RAW_SPAN = 0, 254"), vm, carriers, 1, "RAW_MIN"],
    ["a raw span that drifted", barOf(GOOD_DOM, "RAW_MIN, RAW_SPAN = 1, 255"), vm, carriers, 1, "raw span"],
    ["no raw line", barOf(GOOD_DOM, null), vm, carriers, 1, "RAW_MIN, RAW_SPAN line"],
    ["a layer listed twice", barOf(GOOD_DOM + " pH = { min = 5.0, max = 7.5 },", GOOD_RAW), vm, carriers, 1, "twice"],
    ["a real definition that conflicts with itself", barOf(GOOD_DOM, GOOD_RAW), vmConflict, carriers, 1, "twice with different bounds"],
    ["a RAW_MAX the reader cannot read", barOf(GOOD_DOM, GOOD_RAW), vmNoRaw, carriers, 1, "RAW_MIN or RAW_MAX could not be read"],
    ["a RAW_MIN the reader cannot read", barOf(GOOD_DOM, GOOD_RAW), vmNoRawMin, carriers, 1, "RAW_MIN or RAW_MAX could not be read"],
    ["no DOMAIN table", "local x = 1" + NL, vm, carriers, 1, "not found"],
    ["an unreadable real module", barOf(GOOD_DOM, GOOD_RAW), parseValueMapDefs("local = = ="), carriers, 1, "could not be read"],
  ];
  const bad = [];
  if (vm.error || vm.rawMin !== 1 || vm.rawMax !== 255 || vm.defs.size !== 3 || vm.defs.get("pH").min !== 5 || vm.defs.get("pH").max !== 7.5) bad.push("the value-map reader read " + JSON.stringify([...(vm.defs || [])]) + " " + vm.rawMin + "/" + vm.rawMax);
  for (const [name, text, v, car, wantCount, wantText] of cs) {
    const got = judgeDomain(text, v, car);
    const ok = wantCount === 0 ? got.length === 0 : got.some((x) => x.includes(wantText));
    if (!ok) bad.push(name + " -> " + JSON.stringify(got));
  }
  check(bad.length === 0,
    "self-control: the layer-domain judge reads layer bounds and the raw constants off the AST, allows a matching table (and its CRLF checkout) and refuses each of the " + cs.filter((x) => x[4] === 1).length + " crafted drifts (a min, a max, a raw constant, an unknown or duplicate layer, a missing carrier, a missing table, an unreadable module)",
    "self-control: the layer-domain judge is wrong for: " + bad.join("; "));
}

// =============== the real tree ==================================================================
const SKIP_DIRS = new Set([".git", "node_modules"]);
function collectLua(dir, out) {
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    const rel = relative(ROOT, full).split(sep).join("/");
    if (statSync(full).isDirectory()) {
      if (SKIP_DIRS.has(name) || rel === "tools/test") continue;
      collectLua(full, out);
    } else if (name.endsWith(".lua")) {
      out.push(rel);
    }
  }
  return out;
}

const luaFiles = collectLua(ROOT, []);
const moduleExists = existsSync(join(ROOT, MODULE_REL));
const barPath = join(ROOT, LUA_DIR, P2C_BAR);
const barExists = existsSync(barPath);
check(barExists, "the P2-C bar exists: " + LUA_DIR + "/" + P2C_BAR, "the P2-C bar is missing: " + LUA_DIR + "/" + P2C_BAR);

if (barExists) {
  const barText = readFileSync(barPath, "latin1");
  const bp = judgeBar(barText, moduleExists);
  check(bp.length === 0,
    "the bar is clean: ASCII, LF (or a CRLF checkout of it), no BOM, no NUL, parses as Lua 5.1, names no P2-A/P2-B selector path, loads the store, every test name carries " + NAME_PREFIX + ", barrier " + BARRIER_ID + " named; the receipt module is " + (moduleExists ? "present and on the load line" : "absent and off the load line (absence is a named red)"),
    "the bar is not clean: " + bp.join("; "));
  const m = judgeMap(barText, PINS);
  check(m.problems.length === 0,
    "the fault map is sound: " + m.counts.rows + " rows, " + m.counts.controls + " controls, " + m.counts.faults + " faults, " + (m.counts.spec.reject + m.counts.spec.withhold + m.counts.spec.hold) + " refusal codes (" + m.counts.spec.reject + " reject, " + m.counts.spec.withhold + " withhold, " + m.counts.spec.hold + " hold); every flag the model reads is exercised, every designated row exists, every row but the named positive control can be failed by a fault",
    "the fault map is not sound: " + m.problems.join("; "));
  const stubRows = parseStubRows(barText);
  const invPath = join(ROOT, INVENTORY_REL);
  const invParsed = existsSync(invPath) ? parseInventoryRows(readFileSync(invPath, "utf8")) : { error: INVENTORY_REL + " is missing" };
  if (invParsed.error) {
    fail("the real inventory could not be read: " + invParsed.error);
  } else {
    const sp = judgeStub(stubRows, invParsed.rows);
    const realLayers = invParsed.rows.filter((r) => r.kind === "layer" && r.disposition === "fine-authority").length;
    check(sp.length === 0,
      "the stub inventory is a true subset of the real one: " + (stubRows || []).length + " stub rows each match the real row of the same name (name, kind, disposition); the stub keeps " + PINS.stubCarriers + " of the real inventory's " + realLayers + " fine-authority carrier layers and all " + NON_CARRIER_NAMES.length + " non-carriers (" + NON_CARRIER_NAMES.join(", ") + ")",
      "the stub inventory drifted from the real one: " + sp.join("; "));
  }
}

// -- the ownership-event test, the real hook anchors and the layer domain ---------------------------
{
  const invPath = join(ROOT, INVENTORY_REL);
  const invParsed = existsSync(invPath) ? parseInventoryRows(readFileSync(invPath, "utf8")) : { error: INVENTORY_REL + " is missing" };
  const ownPath = join(ROOT, LUA_DIR, P2C_OWNERSHIP_TEST);
  const ownExists = existsSync(ownPath);
  check(ownExists, "the ownership-event test exists: " + LUA_DIR + "/" + P2C_OWNERSHIP_TEST, "the ownership-event test is missing: " + LUA_DIR + "/" + P2C_OWNERSHIP_TEST);
  if (ownExists) {
    const ownText = readFileSync(ownPath, "latin1");
    const op = judgeBar(ownText, moduleExists, { ownership: true });
    check(op.length === 0,
      "the ownership test is clean: ASCII, LF (or a CRLF checkout of it), no BOM, no NUL, parses as Lua 5.1, names no P2-A/P2-B selector path, loads the store plus the REAL SoilFertilitySystem and HookManager and not the receipt module, every test name carries " + NAME_PREFIX + "OWN-, barrier " + BARRIER_ID + " named",
      "the ownership test is not clean: " + op.join("; "));
    const oj = judgeOwnership(ownText, OWN_PINS);
    check(oj.problems.length === 0,
      "the ownership map is sound: " + oj.counts.cases + " cases (" + oj.counts.positive + " positive), " + oj.counts.faults + " faults, " + oj.counts.hooks + " hook variants; no case calls the hook, the store or the message centre itself, the store calls live only in the single-fault hooks and the top-level controls, the REAL pass runs with no override once and the MODEL pass runs the reference once, every fault has a hook and every case but the positive control is designated",
      "the ownership map is not sound: " + oj.problems.join("; "));
    if (invParsed.error) {
      fail("the real inventory could not be read for the ownership test's stub: " + invParsed.error);
    } else {
      const sp = judgeStub(parseStubRows(ownText), invParsed.rows);
      check(sp.length === 0,
        "the ownership test's stub inventory is a true subset of the real one (" + (parseStubRows(ownText) || []).length + " rows, " + PINS.stubCarriers + " carrier layers)",
        "the ownership test's stub inventory drifted from the real one: " + sp.join("; "));
    }
  }
  const readOrEmpty = (rel) => (existsSync(join(ROOT, rel)) ? readFileSync(join(ROOT, rel), "utf8") : "");
  const { sysOk, hmOk, ok: anchorsOk } = realAnchors(readOrEmpty("src/SoilFertilitySystem.lua"), readOrEmpty("src/hooks/HookManager.lua"));
  check(anchorsOk,
    "the real anchors the ownership test drives exist: SoilFertilitySystem:onFieldOwnershipChanged and HookManager:installOwnershipHook",
    "a real anchor the ownership test drives is gone (system " + sysOk + ", hook manager " + hmOk + "), so its REAL rows would test nothing");
  if (barExists) {
    const barText = readFileSync(barPath, "latin1");
    const vmPath = join(ROOT, VALUEMAP_REL);
    const vm = existsSync(vmPath) ? parseValueMapDefs(readFileSync(vmPath, "utf8")) : { error: VALUEMAP_REL + " is missing" };
    const carriers = (parseStubRows(barText) || []).filter((s) => s.kind === "layer" && s.disposition === "fine-authority").map((s) => s.name);
    const dp = judgeDomain(barText, vm, carriers);
    check(dp.length === 0,
      "the bar's layer domain equals the real value maps' for all " + carriers.length + " carrier layers (min, max) and the raw constants (RAW_MIN " + vm.rawMin + ", span " + (vm.rawMax - vm.rawMin) + ")",
      "the bar's layer domain drifted from the real value maps: " + dp.join("; "));
  }
}

// -- no live consumer ---------------------------------------------------------------------------
{
  const probe = "src/maps/SoilValueMaps.lua";
  const full = join(ROOT, probe);
  let seen = 0;
  if (existsSync(full)) {
    const ast = luaparse.parse(readFileSync(full, "utf8"), { luaVersion: "5.1", comments: false });
    walk(ast, (n) => { if (n.type === "Identifier" && n.name === "SoilValueMaps") seen += 1; }, []);
  }
  check(seen > 0, "self-control: the same walker finds a known real identifier (SoilValueMaps x" + seen + " in " + probe + "), so a clean scan is not a blind one",
    "self-control: the walker found no SoilValueMaps identifier in " + probe + ", so a clean scan would prove nothing");
}

const srcFiles = luaFiles.filter((f) => f.startsWith("src/"));
check(luaFiles.includes("src/main.lua") && srcFiles.length >= 30,
  "the scan reaches the real shipped tree: " + luaFiles.length + " Lua files, " + srcFiles.length + " under src/, src/main.lua included",
  "the scan did not reach the shipped tree (" + luaFiles.length + " files, " + srcFiles.length + " under src/, main.lua " + luaFiles.includes("src/main.lua") + ")");

const realScan = scanAll(luaFiles.map((rel) => ({ rel, code: readFileSync(join(ROOT, rel), "utf8") })));
{
  const moduleInTree = luaFiles.includes(MODULE_REL) ? 1 : 0;
  check(realScan.scanned === luaFiles.length - moduleInTree,
    "the scan covered every Lua file in the tree (" + realScan.scanned + " of " + (luaFiles.length - moduleInTree) + ", the receipt module itself excluded)",
    "the scan covered " + realScan.scanned + " files but the tree has " + (luaFiles.length - moduleInTree) + " besides the receipt module");
  check(realScan.errors.length === 0, "every scanned file parses, so no file is skipped by a parse error", "files that did not parse (the scan cannot vouch for them): " + realScan.errors.join("; "));
  const integratedProblems = verifyIntegratedConsumers(ROOT, "p2c", realScan.consumers, realScan.mainOrder);
  check(integratedProblems.length === 0,
    "the complete receipt scan matches the integrated reference counts or the pre-integration zero-consumer rule",
    "integrated receipt consumer contract changed: " + integratedProblems.join("; "));
  const wantWired = moduleExists ? 1 : 0;
  check(realScan.wired === wantWired,
    "src/main.lua wires the receipt " + realScan.wired + " time(s): " + (moduleExists ? "exactly once, as the module exists" : "never, as the module does not exist"),
    "src/main.lua wires the receipt " + realScan.wired + " time(s); expected " + wantWired + " (" + (moduleExists ? "the module exists and must be wired exactly once" : "the module does not exist, so any wiring is a dangling load") + ")");
  if (moduleExists) {
    const order = realScan.mainOrder || [];
    const iStore = order.indexOf(STORE_REL);
    const iMod = order.indexOf(MODULE_REL);
    check(iStore >= 0 && iMod > iStore,
      "src/main.lua sources the receipt after the store it needs",
      "src/main.lua sources the receipt at " + iMod + " but the store at " + iStore + " (the receipt must load after the store)");
    check(existsSync(join(ROOT, CAPTURE_REL)) && captureBeforeReceipt(order),
      "src/main.lua sources capture exactly once after the store and before the receipt",
      "src/main.lua must source the existing capture exactly once between store and receipt");
  }
}

// -- selection independence ---------------------------------------------------------------------
const REAL_ROOT = resolve(HERE, "..", "..");
if (ROOT !== REAL_ROOT) {
  console.log("  SKIP  selection control: --root points at a tree copy that has no runner; it runs against the real tree only");
} else {
  const list = (args) => {
    const r = spawnSync(process.execPath, args, { encoding: "utf8" });
    if (r.status !== 0) return { error: "exit " + r.status + " " + (r.stderr || r.stdout || "").trim().slice(0, 200) };
    return { files: r.stdout.split(/\r?\n/).filter((l) => l.startsWith("FILE ")).map((l) => l.slice(5).trim()) };
  };
  const p2a = list([join(HERE, "run-p2a.mjs"), "--list-selection"]);
  const p2b = list([join(HERE, "run-p2b.mjs"), "--list-selection"]);
  const p2c = list([join(HERE, "run-p2c.mjs"), "--list-selection"]);
  const plain = list([join(HERE, "run-tests.mjs"), "--loads", STORE_REL, "--list-selection"]);
  const err = [p2a, p2b, p2c, plain].filter((x) => x.error).map((x) => x.error);
  if (err.length) {
    fail("the composites could not report their selection: " + err.join(" | "));
  } else {
    const problems = judgeSelection({ p2a: p2a.files, p2b: p2b.files, p2c: p2c.files, plain: plain.files });
    check(problems.length === 0,
    "run-p2c.mjs selects the three P2-C files alone (" + p2c.files.length + " files: " + p2c.files.join(", ") + "), independent of run-p2a.mjs (" + p2a.files.length + " files) and run-p2b.mjs (" + p2b.files.length + " files); the plain " + STORE_REL + " selection is those plus exactly the " + P2C_EXCLUDED_BARS.length + " excluded bars",
      "composite selection is not the intended independent sets: " + problems.join("; "));
  }
}

console.log(NL + "P2-C receipt gate: " + (failures === 0 ? "PASS" : "FAIL (" + failures + ")") +
  " - receipt module " + (moduleExists ? "present" : "absent") + "; the Lua half carries the named reds");
process.exit(failures === 0 ? 0 : 1);
