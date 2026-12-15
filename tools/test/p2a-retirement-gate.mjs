import { assertStage } from "./p2-stage.mjs";
// p2a-retirement-gate.mjs - the Node half of the P2-A retirement proof, SECOND CORRECTION.
//
// George's NODE-BINDING ruling (RESULT-20261128-GEORGE-SOIL-2M-P2A-764E876D-CORRECTED-GATE)
// retired the first version's text extraction: a regex over raw source can miss runtime rows
// (single-quoted, computed, looped), mistake comments and string literals for code, and had no
// identity binding between what Node read and what Lua runs. This version closes each hole with
// the two mechanisms the harness already ships:
//
//   RUNTIME ENUMERATION  the inventory is EXECUTED in fengari, the same Lua VM the test runner
//                        uses, and the retirement set is read out of the LIVE rows table. A row
//                        the runtime sees is a row this gate sees, however it was quoted or
//                        built. Every retirement carries a unique stable id; duplicates, and any
//                        runtime id this gate did not verify, are refused by name.
//   AST VERIFICATION     scope files are parsed with luaparse (the runner's own dependency) and
//                        liveness means a REAL member/index access node for the declared name
//                        INSIDE the declared file.lua:entryPoint function body. Comments and
//                        string literals never form access nodes, so a fake old path in either
//                        cannot pass; braces inside them cannot confuse anything, because
//                        nothing here walks braces.
//
//   phase "at-cutover"   the declared access must still be found (>= 1 node): the old path is
//                        live and protected, and the absence proof is queued by cutoverGate id.
//   phase "done"         zero access nodes: the cutover removed the path.
//
// Method retirements get source identity too: their declared ref (file.lua:entryPoint, which the
// Lua auditor requires to be one of the owning row's writers/readers) must name a function that
// REALLY EXISTS in that file, proven on the AST, so holder.retired cannot point at an unrelated
// loaded member while citing a fictional source home.
//
// Self-controls run FIRST and are adversarial per the brief: mixed quoting, a computed runtime
// row, a commented-out fake row, a string-literal fake access, braces inside strings and
// comments, a duplicate id, a runtime/verified mismatch, and a missing entry point. A green run
// can never be the gate judging nothing.
//
// Exit 0 only when every self-control held and every runtime retirement verified in its phase.
// RED today: src/config/AuthorityDisposition.lua does not exist.
import { readFileSync, existsSync } from "node:fs";
import { dirname, join, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";
import fengari from "fengari";
import luaparse from "luaparse";

const { lua, lauxlib, lualib, to_luastring } = fengari;
const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
assertStage(ROOT);
const INVENTORY_REL = "src/config/AuthorityDisposition.lua";

// CONTAINMENT, independent of splitScope's textual component rule: resolve the candidate and
// require the RESULT to be ROOT itself or a path under ROOT + separator. Two layers, because a
// textual rule can be bypassed by a form nobody anticipated (an absolute path, a symlink-shaped
// alias, enough parents to climb out) while resolution cannot: whatever the spelling, the file
// this gate opens must live inside the repository.
const ROOT_RESOLVED = resolve(ROOT);
function resolveWithin(relPath) {
  const full = resolve(ROOT_RESOLVED, relPath);
  if (full !== ROOT_RESOLVED && !full.startsWith(ROOT_RESOLVED + sep)) return null;
  return full;
}

let failures = 0;
const fail = (msg) => { failures += 1; console.log("  FAIL  " + msg); };
const pass = (msg) => console.log("  PASS  " + msg);

// ── run a Lua program in a fresh state, stdout captured (the runner's own pattern) ────────────
function runLua(program) {
  let out = "";
  const orig = process.stdout.write.bind(process.stdout);
  process.stdout.write = (s) => { out += s; return true; };
  let rc, errMsg = "";
  try {
    const L = lauxlib.luaL_newstate();
    lualib.luaL_openlibs(L);
    rc = lauxlib.luaL_dostring(L, to_luastring(program));
    if (rc !== lua.LUA_OK) errMsg = lua.lua_tojsstring(L, -1);
  } finally {
    process.stdout.write = orig;
  }
  return { rc, out, errMsg };
}

// ── enumerate the RUNTIME retirement set by executing the inventory ───────────────────────────
const EPILOGUE = `
local inv = AuthorityDisposition
if type(inv) ~= "table" or type(inv.rows) ~= "table" then
  print("##ENUM_ERROR no AuthorityDisposition.rows after executing the inventory")
else
  local function f(v) return (tostring(v == nil and "" or v)):gsub("[%c\\t]", " ") end
  -- the ROWS array itself must be DENSE 1..n: ipairs would silently truncate a sparse
  -- top-level inventory, hiding every row behind the hole from this enumeration
  local rkeys, rhigh = 0, 0
  for k in pairs(inv.rows) do
    if type(k) ~= "number" or k ~= math.floor(k) or k < 1 then rkeys = -1 break end
    rkeys = rkeys + 1
    if k > rhigh then rhigh = k end
  end
  if rkeys < 0 or rhigh ~= rkeys then
    print("##ROWS_SPARSE")
  end
  for _, row in ipairs(inv.rows) do
    if type(row) == "table" then
      print("##ROW\\t" .. table.concat({ f(row.name), f(row.kind),
        f(row.mpVisibility), f(row.streamedAggregate) }, "\\t"))
      for _, side in ipairs({ "writers", "readers", "adapters" }) do
        if type(row[side]) == "table" then
          -- DENSE 1..n and all strings, refused BEFORE the ipairs walk: a hole hides every
          -- later entry from enumeration, and a non-string entry is a source-schema break that
          -- would reach the AST checks as a nil path
          local keys, highest, badType = 0, 0, false
          for k, v in pairs(row[side]) do
            if type(k) ~= "number" or k ~= math.floor(k) or k < 1 then keys = -1 break end
            keys = keys + 1
            if k > highest then highest = k end
            if type(v) ~= "string" then badType = true end
          end
          if keys < 0 or highest ~= keys then
            print("##FLOW_SPARSE\\t" .. f(row.name) .. "\\t" .. side)
          end
          if badType then
            print("##FLOW_BADTYPE\\t" .. f(row.name) .. "\\t" .. side)
          end
          for _, r in ipairs(row[side]) do
            print("##FLOW\\t" .. table.concat({ f(row.name), f(row.kind), side, f(r) }, "\\t"))
          end
        end
      end
    end
  end
  local n = 0
  for _, row in ipairs(inv.rows) do
    if type(row) == "table" and type(row.retirements) == "table" then
      -- DENSE 1..n or refused: ipairs stops at a hole, and a hole would hide every later
      -- retirement from this enumeration exactly as it hides them from the Lua audit
      local keys, highest = 0, 0
      for k in pairs(row.retirements) do
        if type(k) ~= "number" or k ~= math.floor(k) or k < 1 then keys = -1 break end
        keys = keys + 1
        if k > highest then highest = k end
      end
      if keys < 0 or highest ~= keys then
        print("##ENUM_SPARSE\\t" .. f(row.name))
      end
      local refs = {}
      for _, side in ipairs({ "writers", "readers" }) do
        if type(row[side]) == "table" then
          for _, r in ipairs(row[side]) do refs[#refs + 1] = f(r) end
        end
      end
      local flow = table.concat(refs, ";")
      for _, ev in ipairs(row.retirements) do
        n = n + 1
        if type(ev) == "table" then
          print("##RET\\t" .. table.concat({ f(ev.id), f(row.name), f(ev.kind), f(ev.phase),
            f(ev.cutoverGate), f(ev.access), f(ev.scope), f(ev.holder), f(ev.retired),
            f(ev.live), f(ev.ref), flow }, "\\t"))
        else
          print("##RET_DECORATIVE\\t" .. f(row.name))
        end
      end
    end
  end
  print("##ENUM_DONE\\t" .. n)
end
`;

function enumerateRuntime(inventorySource, label) {
  const { rc, out, errMsg } = runLua(inventorySource + "\n" + EPILOGUE);
  if (rc !== 0) return { error: label + ": the inventory does not execute: " + errMsg };
  if (out.includes("##ENUM_ERROR")) return { error: label + ": executing the inventory produced no rows table" };
  if (!out.includes("##ENUM_DONE")) return { error: label + ": enumeration never completed" };
  const entries = [...out.matchAll(/^##RET\t(.*)$/gm)].map((m) => {
    const [id, row, kind, phase, cutoverGate, access, scope, holder, retired, live, ref, flow] =
      m[1].split("\t");
    return { id, row, kind, phase, cutoverGate, access, scope, holder, retired, live, ref,
             refs: (flow || "").split(";").filter(Boolean) };
  });
  const decorative = [...out.matchAll(/^##RET_DECORATIVE\t(.*)$/gm)].map((m) => m[1]);
  const sparse = [...out.matchAll(/^##ENUM_SPARSE\t(.*)$/gm)].map((m) => m[1]);
  const rowsSparse = /^##ROWS_SPARSE$/m.test(out);
  const rows = [...out.matchAll(/^##ROW\t(.*)$/gm)].map((m) => {
    const [name, kind, mpVisibility, streamedAggregate] = m[1].split("\t");
    return { name, kind, mpVisibility, streamedAggregate };
  });
  const flows = [...out.matchAll(/^##FLOW\t(.*)$/gm)].map((m) => {
    const [row, kind, side, ref] = m[1].split("\t");
    return { row, kind, side, ref };
  });
  const flowSparse = [...out.matchAll(/^##FLOW_SPARSE\t(.*)$/gm)].map((m) => m[1].split("\t"));
  const flowBadType = [...out.matchAll(/^##FLOW_BADTYPE\t(.*)$/gm)].map((m) => m[1].split("\t"));
  return { entries, decorative, sparse, rowsSparse, flows, rows, flowSparse, flowBadType };
}

// ── AST helpers ───────────────────────────────────────────────────────────────────────────────
function walk(node, visit) {
  if (!node || typeof node !== "object") return;
  if (Array.isArray(node)) { for (const n of node) walk(n, visit); return; }
  if (node.type) visit(node);
  for (const key of Object.keys(node)) {
    if (key === "type" || key === "loc" || key === "range") continue;
    walk(node[key], visit);
  }
}

function functionName(idNode) {
  if (!idNode) return null;
  if (idNode.type === "Identifier") return idNode.name;
  if (idNode.type === "MemberExpression") {
    const base = functionName(idNode.base);
    return base === null ? null : base + idNode.indexer + idNode.identifier.name;
  }
  return null;
}

// Count real member/index accesses of `access` inside the function named `entryPoint` in `code`.
// Returns { count } or { error }.
function countAccessIn(code, entryPoint, access, label) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
  catch (e) { return { error: label + ": scope file does not parse as Lua 5.1: " + e.message }; }
  let fn = null;
  walk(ast, (n) => {
    if (fn) return;
    if (n.type === "FunctionDeclaration" && functionName(n.identifier) === entryPoint) fn = n;
  });
  if (!fn) return { error: label + ": entry point " + entryPoint + " is not a function in the scope file (setup or a stale reference, never retirement state)" };
  let count = 0;
  walk(fn.body, (n) => {
    if (n.type === "MemberExpression" && n.identifier && n.identifier.name === access) count += 1;
    if (n.type === "IndexExpression" && n.index && n.index.type === "StringLiteral") {
      const v = n.index.value !== undefined && n.index.value !== null
        ? n.index.value : String(n.index.raw || "").replace(/^['"]|['"]$/g, "");
      if (v === access) count += 1;
    }
  });
  return { count };
}

// Explicit schema: the FILE is everything up to the first ".lua", the ENTRY is what follows the
// colon after it, and the entry may itself contain "." or ":" (file.lua:Holder:method parses as
// file "file.lua", entry "Holder:method"). The file must be a normalized repo-relative path:
// forward slashes only, no leading slash, no drive letter, no backslash.
function splitScope(scope) {
  const m = /^([A-Za-z0-9_][A-Za-z0-9_\-\/.]*?\.lua):(.+)$/.exec(scope);
  if (!m) return null;
  if (m[1].startsWith("/") || /^[A-Za-z]:/.test(scope)) return null;
  if (m[1].split("/").some((c) => c === "" || c === "." || c === "..")) return null;
  return { file: m[1], entry: m[2] };
}

// Verify one runtime entry against real or supplied source. Returns null when it holds.
function verifyEntry(entry, readScope, label) {
  if (!entry.id) return label + ": retirement carries no id";
  if (entry.kind === "inline") {
    if (!entry.access || !entry.scope) return label + ": inline retirement names no access and scope";
    const s = splitScope(entry.scope);
    if (!s) return label + ": scope " + JSON.stringify(entry.scope) + " is not a normalized repo-relative file.lua:entryPoint";
    if (!(entry.refs || []).includes(entry.scope))
      return label + ": scope " + entry.scope + " is not among the owning row's declared writers or readers";
    const code = readScope(s.file);
    if (code === null) return label + ": scope file " + s.file + " does not exist";
    const r = countAccessIn(code, s.entry, entry.access, label);
    if (r.error) return r.error;
    if (entry.phase === "at-cutover") {
      if (!entry.cutoverGate) return label + ": at-cutover retirement is queued for no cutover gate";
      if (r.count === 0) return label + ": no real access node for " + entry.access + " inside " +
        entry.scope + ", so the old path is already absent before the D+E cutover (retired early " +
        "without the barrier) or the declaration is decorative";
      return null;
    }
    if (entry.phase === "done") {
      return r.count === 0 ? null
        : label + ": " + r.count + " live access node(s) for " + entry.access + " inside " +
          entry.scope + "; the path is not retired";
    }
    return label + ": phase " + JSON.stringify(entry.phase) + " is not in the vocabulary";
  }
  if (entry.kind === "method") {
    if (!entry.ref) return label + ": method retirement names no source ref";
    const s = splitScope(entry.ref);
    if (!s) return label + ": ref " + JSON.stringify(entry.ref) + " is not a normalized repo-relative file.lua:entryPoint";
    if (!(entry.refs || []).includes(entry.ref))
      return label + ": ref " + entry.ref + " is not among the owning row's declared writers or readers";
    // the ref must IDENTIFY holder.retired itself, not merely some function that exists: under
    // the explicit schema its entry point is the retired function's own definition name
    const wanted = [entry.holder + "." + entry.retired, entry.holder + ":" + entry.retired];
    if (!wanted.includes(s.entry))
      return label + ": ref entry " + s.entry + " does not identify " + entry.holder + "." + entry.retired;
    const code = readScope(s.file);
    if (code === null) return label + ": ref file " + s.file + " does not exist";
    const probe = countAccessIn(code, s.entry, "__p2a_no_such_access__", label);
    if (probe.error) return probe.error;   // entry point missing or unparseable, named inside
    return null;  // runtime callable state is the Lua bar's half; source identity proven here
  }
  return label + ": kind " + JSON.stringify(entry.kind) + " is not in the vocabulary";
}

// ── native-map SEMANTICS ──────────────────────────────────────────────────────────────────────
// George's 6d592eb0 ruling: existence is not semantics. A row of kind native-map may only cite a
// mod-side writer whose function really CALLS an engine density-map write primitive, and a reader
// whose function really calls a read primitive. Everything else is configuration: spray-type
// registration and effect refresh set up ground types and visuals, they do not write SPRAY_LEVEL,
// and the engine's own Sprayer:processSprayerArea owns that write.
// Matched on the FINAL identifier of the call, so weedSystem.getX and weedSystem:getX are alike.
// BOUND TO THE OWNING ROW, per George's 2728f5cd ruling. A global tail set let a real WEED
// reader satisfy the FRUIT row and vice versa: both refs exist, both call an engine primitive,
// and the proof could not tell which map they touch. Each row now proves its OWN map.
const MAP_PRIMITIVES = {
  nativeWeedMap:  { write: ["removeWeedArea", "addWeedArea", "setWeedState"],
                    read:  ["getWeedStateAtWorldPos"] },
  nativeFruitMap: { write: ["setFruitTypeIndexAtWorldPos", "cutFruitArea"],
                    read:  ["getFruitTypeIndexAtWorldPos"] },
  nativeSprayMap: { write: ["updateSprayArea"],
                    read:  ["getSprayLevelAtWorldPos", "getSprayTypeAtWorldPos"] },
  nativeLimeMap:  { write: ["updateLimeArea"],
                    read:  ["getLimeLevelAtWorldPos"] },
};
// Any map's write primitive disqualifies a ref from being a mere adapter.
const ALL_WRITE_PRIMITIVES = new Set(
  Object.values(MAP_PRIMITIVES).flatMap((m) => m.write));

// ── adapter proofs: AST RELATIONSHIPS, not symbol presence ───────────────────────────────────
// George's 975ac764 ruling. A symbol anywhere in a body proves nothing: HookManager's
// buildCustomNamePopulation really does call SoilBlends.appendNames, on a list of product names,
// while configuring nothing about the spray map. So each adapter is proved by the OPERATION it
// performs, keyed by owning row AND exact ref, and an adapter with no registered proof FAILS
// CLOSED rather than falling back to a looser test.
const strVal = (n) => (n && n.type === "StringLiteral"
  ? (n.value !== undefined && n.value !== null ? n.value
     : String(n.raw || "").replace(/^['"]|['"]$/g, ""))
  : null);
// a:b(...) or a.b(...) with the given receiver and method
function isCallOf(n, receiver, method) {
  if (!n || n.type !== "CallExpression") return false;
  const b = n.base;
  if (!b || b.type !== "MemberExpression" || !b.identifier) return false;
  if (b.identifier.name !== method) return false;
  if (receiver === null) return true;
  return b.base && b.base.type === "Identifier" && b.base.name === receiver;
}
// the member path of an assignment target, e.g. Sprayer.onStartWorkAreaProcessing
function memberPath(n) {
  if (!n) return null;
  if (n.type === "Identifier") return n.name;
  if (n.type === "MemberExpression" && n.identifier) {
    const b = memberPath(n.base);
    return b === null ? null : b + n.indexer + n.identifier.name;
  }
  return null;
}
// every local declaration in a subtree: name -> its init node
function localsOf(node) {
  const m = new Map();
  walk(node, (n) => {
    if (n.type !== "LocalStatement") return;
    (n.variables || []).forEach((v, i) => {
      if (v.type === "Identifier") m.set(v.name, (n.init || [])[i] || null);
    });
  });
  return m;
}
function mentionsIdentifier(node, name) {
  let found = false;
  walk(node, (n) => { if (n.type === "Identifier" && n.name === name) found = true; });
  return found;
}

// Each proof takes the adapter's own function node and returns null, or the named reason.
const ADAPTER_PROOFS = {
  // 1. the spray-type REGISTRATION: a real g_sprayTypeManager:addSprayType(...) call
  "nativeSprayMap|src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes": (fn) => {
    let ok = false;
    walk(fn.body, (n) => { if (isCallOf(n, "g_sprayTypeManager", "addSprayType")) ok = true; });
    return ok ? null : "performs no g_sprayTypeManager:addSprayType(...) call, so it registers no spray type";
  },

  // 2. the DENSITY-MAP REMAP: Sprayer.onStartWorkAreaProcessing must be ASSIGNED
  // Utils.appendedFunction(...), and inside that callback the remap lookup must flow into
  // wap.sprayType. Three linked facts, not three symbols.
  "nativeSprayMap|src/hooks/HookManager.lua:HookManager:installDensityMapSprayHook": (fn) => {
    let appended = null;
    walk(fn.body, (n) => {
      if (appended || n.type !== "AssignmentStatement") return;
      const target = (n.variables || [])[0];
      if (memberPath(target) !== "Sprayer.onStartWorkAreaProcessing") return;
      const init = (n.init || [])[0];
      if (isCallOf(init, "Utils", "appendedFunction")) appended = init;
    });
    if (!appended) {
      return "does not assign Sprayer.onStartWorkAreaProcessing = Utils.appendedFunction(...), " +
        "so nothing is appended to the engine's work-area entry point";
    }
    const callbacks = (appended.arguments || []).filter(
      (a) => a.type === "FunctionDeclaration" && a.identifier === null);
    if (!callbacks.length) return "appends no callback function to Sprayer.onStartWorkAreaProcessing";
    for (const cb of callbacks) {
      // wap.sprayType = <name>
      let assignedFrom = null;
      walk(cb.body, (n) => {
        if (assignedFrom || n.type !== "AssignmentStatement") return;
        if (memberPath((n.variables || [])[0]) !== "wap.sprayType") return;
        const src = (n.init || [])[0];
        if (src && src.type === "Identifier") assignedFrom = src.name;
      });
      if (!assignedFrom) continue;
      // and that name must come FROM the remap lookup, which is the data flow
      const init = localsOf(cb.body).get(assignedFrom);
      if (init && init.type === "IndexExpression" && init.base
          && init.base.type === "Identifier" && init.base.name === "remap") {
        return null;
      }
      return "assigns wap.sprayType from " + assignedFrom +
        ", but that value is not sourced from the remap lookup, so no custom index is remapped";
    }
    return "its appended callback never assigns wap.sprayType, so it remaps nothing";
  },

  // 3. the LIME GROUND TYPE: the LIQUIDLIME branch must assign the LIME-derived ground type to
  // groundType, and groundType must reach addSprayType's FOURTH argument. Co-presence of the
  // LIME literal and sprayGroundType proves no such chain.
  "nativeLimeMap|src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes": (fn) => {
    const locals = localsOf(fn.body);
    let assignedName = null;
    walk(fn.body, (n) => {
      if (assignedName || n.type !== "IfStatement") return;
      for (const clause of n.clauses || []) {
        const c = clause.condition;
        if (!c || c.type !== "BinaryExpression" || c.operator !== "==") continue;
        const sides = [c.left, c.right];
        const names = sides.map((s) => (s && s.type === "Identifier" ? s.name : null));
        const lits = sides.map(strVal);
        if (!names.includes("name") || !lits.includes("LIQUIDLIME")) continue;
        walk(clause.body, (m) => {
          if (assignedName || m.type !== "AssignmentStatement") return;
          if (memberPath((m.variables || [])[0]) !== "groundType") return;
          const src = (m.init || [])[0];
          if (src && src.type === "Identifier") assignedName = src.name;
        });
      }
    });
    if (!assignedName) {
      return "has no LIQUIDLIME branch assigning a ground type to groundType, so nothing selects " +
        "the lime ground state";
    }
    // the assigned local must itself be LIME-derived: it references a spray type fetched by the
    // name "LIME", not merely something called lime-ish
    const groundInit = locals.get(assignedName);
    let limeDerived = false;
    if (groundInit) {
      for (const [lname, linit] of locals) {
        if (!mentionsIdentifier(groundInit, lname)) continue;
        let fromLime = false;
        walk(linit, (n) => {
          if (isCallOf(n, null, "getSprayTypeByName")
              && (n.arguments || []).some((a) => strVal(a) === "LIME")) fromLime = true;
        });
        if (fromLime) limeDerived = true;
      }
    }
    if (!limeDerived) {
      return "assigns groundType from " + assignedName + ", which is not derived from a spray " +
        "type fetched by the name LIME, so the lime ground state is not what gets selected";
    }
    // and groundType must reach addSprayType's FOURTH argument (self is implicit in a:b(...))
    let reaches = false;
    walk(fn.body, (n) => {
      if (!isCallOf(n, null, "addSprayType")) return;
      const a4 = (n.arguments || [])[3];
      if (a4 && a4.type === "Identifier" && a4.name === "groundType") reaches = true;
    });
    return reaches ? null
      : "never passes groundType as addSprayType's fourth argument, so the selected ground type " +
        "never reaches the registration";
  },
};
// A hold must CLASSIFY itself, so "UNRESOLVED: see the design doc" can never stand in for a
// writer. Either the path is owned outside this repo, or a named slice owes it.
const HOLD_SHAPE = /^UNRESOLVED: HOLD, (EXTERNAL NATIVE (WRITER|READER)|OWED BY P2-[A-F])\b.+/;

// Every symbol a function body mentions: call tails, member and identifier names, and string
// literal values. Adapter evidence needs identifiers and literals, not only calls.
function bodySymbols(code, entryPoint, label) {
  const r = callTails(code, entryPoint, label);
  if (r.error) return r;
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
  catch (e) { return { error: label + ": file does not parse as Lua 5.1: " + e.message }; }
  let fn = null;
  walk(ast, (n) => {
    if (fn) return;
    if (n.type === "FunctionDeclaration" && functionName(n.identifier) === entryPoint) fn = n;
  });
  if (!fn) return { error: label + ": " + entryPoint + " is not a function in that file" };
  const syms = new Set(r.tails);
  walk(fn.body, (n) => {
    if (n.type === "Identifier" && n.name) syms.add(n.name);
    if (n.type === "MemberExpression" && n.identifier) syms.add(n.identifier.name);
    if (n.type === "StringLiteral") {
      const v = n.value !== undefined && n.value !== null
        ? n.value : String(n.raw || "").replace(/^['"]|['"]$/g, "");
      if (v) syms.add(v);
    }
  });
  return { syms, tails: r.tails };
}

// The declared function's own AST node, for the relationship proofs.
function functionNodeIn(code, entryPoint, label) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
  catch (e) { return { error: label + ": file does not parse as Lua 5.1: " + e.message }; }
  let fn = null;
  walk(ast, (n) => {
    if (fn) return;
    if (n.type === "FunctionDeclaration" && functionName(n.identifier) === entryPoint) fn = n;
  });
  return fn ? { fn } : { error: label + ": " + entryPoint + " is not a function in that file" };
}

function callTails(code, entryPoint, label) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
  catch (e) { return { error: label + ": file does not parse as Lua 5.1: " + e.message }; }
  let fn = null;
  walk(ast, (n) => {
    if (fn) return;
    if (n.type === "FunctionDeclaration" && functionName(n.identifier) === entryPoint) fn = n;
  });
  if (!fn) return { error: label + ": " + entryPoint + " is not a function in that file" };
  const tails = new Set();
  const note = (nm) => { if (nm) tails.add(String(nm).split(/[.:]/).pop()); };
  walk(fn.body, (n) => {
    if (n.type === "CallExpression" || n.type === "MethodCallExpression") {
      note(functionName(n.base));
      // pcall(FSDensityMapUtil.getFruitTypeIndexAtWorldPos, x, z): the primitive is an ARGUMENT,
      // never a callee, so a reader that guards its engine call would otherwise look inert
      for (const a of n.arguments || []) note(functionName(a));
    }
  });
  return { tails };
}

// Returns null when the flow entry holds, else the named refusal.
function verifyNativeFlow(flow, readScope) {
  const label = flow.row + "." + flow.side + " " + JSON.stringify(flow.ref);
  if (flow.ref.startsWith("UNRESOLVED")) {
    return HOLD_SHAPE.test(flow.ref) ? null
      : label + ": a hold must classify itself as EXTERNAL NATIVE WRITER/READER or OWED BY P2-x, with a reason";
  }
  const s = splitScope(flow.ref);
  if (!s) return label + ": not a normalized repo-relative file.lua:entryPoint";
  const code = readScope(s.file);
  if (code === null) return label + ": file does not exist";
  const r = bodySymbols(code, s.entry, label);
  if (r.error) return r.error;
  const prim = MAP_PRIMITIVES[flow.row];
  if (!prim) {
    return label + ": no engine primitives are declared for map row " + flow.row +
      ", so this gate cannot prove which map it touches; add them before citing a mod-side path";
  }
  if (flow.side === "adapters") {
    // an adapter CONFIGURES the native path; the moment it writes, it is a writer, not an adapter
    for (const t of r.tails) {
      if (ALL_WRITE_PRIMITIVES.has(t)) {
        return label + ": declared an adapter but it calls the engine write primitive " + t;
      }
    }
    // and it must really configure THIS map's path, proved by AST RELATIONSHIP
    const proof = ADAPTER_PROOFS[flow.row + "|" + flow.ref];
    if (!proof) {
      return label + ": no adapter proof is registered for this row and ref, so the claim cannot " +
        "be checked; register the operation that would prove it rather than widening the rule";
    }
    const fnNode = functionNodeIn(code, s.entry, label);
    if (fnNode.error) return fnNode.error;
    const why = proof(fnNode.fn);
    return why === null ? null
      : label + ": shows no configuration of " + flow.row + "'s application path, it " + why;
  }
  const wanted = flow.side === "writers" ? prim.write : prim.read;
  for (const t of r.tails) if (wanted.includes(t)) return null;
  return label + ": calls no " + flow.row + " " + (flow.side === "writers" ? "write" : "read") +
    " primitive (" + wanted.join(", ") + "), so it does not touch THIS map; " +
    "a primitive for another native map proves nothing here";
}

// An adapter proof only runs for a ref the row LISTS. Nothing else stops a row from repeating one
// registered ref and dropping the other, so each native row that has adapters also declares the
// set it must carry, and no flow entry may appear twice on one side of one row.
const REQUIRED_ADAPTERS = {
  nativeSprayMap: [
    "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes",
    "src/hooks/HookManager.lua:HookManager:installDensityMapSprayHook",
  ],
  nativeLimeMap: [
    "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes",
  ],
};

function flowSetProblems(flows, rowNames) {
  const problems = [];
  const seen = new Set();
  for (const fl of flows) {
    const key = fl.row + "|" + fl.side + "|" + fl.ref;
    if (seen.has(key)) {
      problems.push(fl.row + "." + fl.side + " lists " + JSON.stringify(fl.ref) +
        " twice (duplicate entry); a repeated ref cannot stand in for one that is missing");
    }
    seen.add(key);
  }
  for (const [row, refs] of Object.entries(REQUIRED_ADAPTERS)) {
    if (!rowNames.includes(row)) {
      problems.push("row " + row + " is absent, but it must declare required adapters");
      continue;
    }
    for (const ref of refs) {
      if (!flows.some((fl) => fl.row === row && fl.side === "adapters" && fl.ref === ref)) {
        problems.push(row + " must declare required adapter " + JSON.stringify(ref) +
          "; its operation proof exists, but a row that stops listing it is no longer checked for it");
      }
    }
  }
  return problems;
}

// ── what actually crosses the wire ───────────────────────────────────────────────────────────
// The network sources this gate reads to decide whether a member is streamed. Declared here
// rather than in the inventory so a row cannot choose a file that happens to suit it.
const NETWORK_SOURCES = ["src/network/NetworkEvents.lua",
  "src/integrations/SoilNetworkSyncBridge.lua"];

// Every member name that appears as an argument to a streamWrite*/streamRead* call, or as a
// synced key entry, across those sources. A member in this set crosses the wire; one absent from
// it does not, and a row claiming otherwise is refused.
function streamedMembers(readScope) {
  const members = new Set();
  const missing = [];
  for (const rel of NETWORK_SOURCES) {
    const code = readScope(rel);
    if (code === null) { missing.push(rel); continue; }
    let ast;
    try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false }); }
    catch (e) { missing.push(rel + " (does not parse: " + e.message + ")"); continue; }
    walk(ast, (n) => {
      if (n.type !== "CallExpression" && n.type !== "MethodCallExpression") return;
      const nm = functionName(n.base) || "";
      const tail = nm.split(/[.:]/).pop();
      if (!/^stream(Write|Read)/.test(tail)) return;
      for (const a of n.arguments || []) {
        // streamWriteFloat32(streamId, field.coverageFraction or 0)
        walk(a, (x) => {
          if (x.type === "MemberExpression" && x.identifier) members.add(x.identifier.name);
          if (x.type === "IndexExpression" && x.index && x.index.type === "StringLiteral") {
            const v = x.index.value !== undefined && x.index.value !== null
              ? x.index.value : String(x.index.raw || "").replace(/^['"]|['"]$/g, "");
            if (v) members.add(v);
          }
        });
      }
    });
    // the sync bridge declares its synced fields as { key = "coverageFraction", ... } rows
    walk(ast, (n) => {
      if (n.type !== "TableKeyString" || !n.key || n.key.name !== "key") return;
      if (n.value && n.value.type === "StringLiteral") {
        const v = n.value.value !== undefined && n.value.value !== null
          ? n.value.value : String(n.value.raw || "").replace(/^['"]|['"]$/g, "");
        if (v) members.add(v);
      }
    });
  }
  return { members, missing };
}

// Verify one row's streamed-aggregate claim. Returns a list of named refusals.
function verifyStreamClaim(row, accesses, streamed) {
  const problems = [];
  const label = row.name + " streamedAggregate " + JSON.stringify(row.streamedAggregate || "");
  if (!streamed.members.has(row.streamedAggregate)) {
    problems.push(label + ": that member is never written to a stream in " +
      NETWORK_SOURCES.join(" or ") + ", so the client aggregate claim is false");
  }
  // the row's own cell-keyed records must NOT cross the wire, which is WHY it is server-only
  const crossing = accesses.filter((a) => streamed.members.has(a));
  if (crossing.length) {
    problems.push(row.name + ": its cell-keyed record " + crossing.join(", ") +
      " IS streamed, so the server-only-at-this-grain claim is false");
  } else if (row.mpVisibility !== "server-only") {
    problems.push(row.name + ": its records " + (accesses.join(", ") || "(none declared)") +
      " never cross the wire, so mpVisibility must be server-only, not " +
      JSON.stringify(row.mpVisibility));
  }
  return problems;
}

// Reconcile the runtime id set with the verified id set: missing, extra and duplicate by name.
function reconcile(runtimeIds, verifiedIds) {
  const problems = [];
  const seen = new Set();
  for (const id of runtimeIds) {
    if (seen.has(id)) problems.push("duplicate retirement id " + JSON.stringify(id) + " in the runtime inventory");
    seen.add(id);
  }
  for (const id of seen) if (!verifiedIds.has(id)) problems.push("runtime retirement " + JSON.stringify(id) + " was never verified");
  for (const id of verifiedIds) if (!seen.has(id)) problems.push("verified id " + JSON.stringify(id) + " does not exist in the runtime inventory");
  return problems;
}

console.log("P2-A retirement gate (runtime-enumerated, AST-verified)");

// ── adversarial self-controls first ───────────────────────────────────────────────────────────
{
  const crafted = [
    'AuthorityDisposition = { rows = {} }',
    'local r = { name = "zoneData", retirements = {} }',
    'r.retirements[1] = { id = "Z1", kind = "inline", access = "zoneData",',
    '  scope = "sample.lua:readOld", phase = "at-cutover", cutoverGate = "2M-P2CDE-R1" }',
    "r.retirements[2] = { id = 'Z2', kind = 'inline', access = 'zoneData',",
    "  scope = 'sample.lua:readOld', phase = 'done' }",
    '-- r.retirements[9] = { id = "GHOST", kind = "inline", access = "x", scope = "y:z", phase = "done" }',
    'for i = 3, 3 do r.retirements[i] = { id = "Z" .. i, kind = "method",',
    '  holder = "H", retired = "old", live = "new", ref = "sample.lua:readOld",',
    '  phase = "at-cutover", cutoverGate = "2M-P2CDE-R1" } end',
    'AuthorityDisposition.rows[1] = r',
  ].join("\n");
  const e = enumerateRuntime(crafted, "sc-enum");
  if (e.error) fail("self-control: crafted inventory did not enumerate: " + e.error);
  else {
    const ids = e.entries.map((x) => x.id).join(",");
    if (e.entries.length === 3 && ids === "Z1,Z2,Z3")
      pass("self-control: runtime enumeration sees double-quoted, single-quoted and computed rows alike (Z1,Z2,Z3)");
    else fail("self-control: expected runtime ids Z1,Z2,Z3, got " + ids);
    if (!ids.includes("GHOST")) pass("self-control: a commented-out fake row is NOT enumerated");
    else fail("self-control: a commented-out row leaked into the runtime set");
  }

  const sample = [
    'local COMMENT_TRAP = "field.zoneData[1] in a string is not an access"',
    '-- field.zoneData[2] in a comment is not an access either, nor is this brace {',
    'local function unrelated(field) return field.zoneData["inside the wrong function"] end',
    'function readOld(field)',
    '  local s = "braces { } and field.zoneData[3] stay strings"',
    '  return field.zoneData[1] + field["zoneData"][2]',
    'end',
    'H = {}',
    'function H.old(field) return field.zoneData[9] end',
  ].join("\n");
  const readSample = (f) => (f === "sample.lua" ? sample : null);

  const live = { id: "A", kind: "inline", access: "zoneData", scope: "sample.lua:readOld",
    refs: ["sample.lua:readOld"], phase: "at-cutover", cutoverGate: "g" };
  if (verifyEntry(live, readSample, "sc-live") === null)
    pass("self-control: two real access nodes inside the declared entry point verify at-cutover");
  else fail("self-control: a live at-cutover access failed to verify: " + verifyEntry(live, readSample, "sc-live"));

  const doneButLive = { ...live, id: "B", phase: "done" };
  const r1 = verifyEntry(doneButLive, readSample, "sc-done-live");
  if (r1 && r1.includes("not retired")) pass("self-control: done-with-live-access is refused by name");
  else fail("self-control: done-with-live-access was not refused (" + r1 + ")");

  const fakeOnly = { id: "C", kind: "inline", access: "neverAccessed", scope: "sample.lua:readOld",
    refs: ["sample.lua:readOld"], phase: "at-cutover", cutoverGate: "g" };
  const r2 = verifyEntry(fakeOnly, readSample, "sc-fake");
  if (r2 && r2.includes("before the D+E cutover")) pass("self-control: an access found nowhere (string and comment fakes do not count, braces inside them change nothing) is refused as premature or decorative");
  else fail("self-control: a decorative access was not refused (" + r2 + ")");

  // the string-literal and comment fakes, plus the wrong-function access, must contribute ZERO:
  // readOld holds exactly two real nodes, so a count of two IS the proof the fakes were ignored
  const c = countAccessIn(sample, "readOld", "zoneData", "sc-count");
  if (!c.error && c.count === 2) pass("self-control: exactly the two real nodes count; the string fake, comment fake and wrong-function access are all excluded");
  else fail("self-control: expected exactly 2 real access nodes in readOld, got " + (c.error || c.count));

  const r3 = verifyEntry({ ...live, id: "D", scope: "sample.lua:noSuchEntry",
    refs: ["sample.lua:noSuchEntry"] }, readSample, "sc-entry");
  if (r3 && r3.includes("not a function in the scope file")) pass("self-control: a missing entry point is refused as setup, by name");
  else fail("self-control: a missing entry point was not refused (" + r3 + ")");

  const methodOk = { id: "E", kind: "method", holder: "H", retired: "old", live: "new",
    ref: "sample.lua:H.old", refs: ["sample.lua:H.old"], phase: "at-cutover", cutoverGate: "g" };
  if (verifyEntry(methodOk, readSample, "sc-method") === null)
    pass("self-control: a method ref identifying holder.retired's own real definition verifies source identity");
  else fail("self-control: a valid method ref failed: " + verifyEntry(methodOk, readSample, "sc-method"));

  const rp = reconcile(["X", "X", "Y"], new Set(["X"]));
  const hasDup = rp.some((p) => p.includes("duplicate retirement id"));
  const hasMissing = rp.some((p) => p.includes("was never verified"));
  if (hasDup && hasMissing) pass("self-control: reconciliation refuses a duplicate id and an unverified runtime id by name");
  else fail("self-control: reconciliation missed a duplicate or an unverified id: " + rp.join(" | "));
  const rp2 = reconcile(["X"], new Set(["X", "Z"]));
  if (rp2.some((p) => p.includes("does not exist in the runtime inventory")))
    pass("self-control: a verified id with no runtime counterpart is refused by name");
  else fail("self-control: an extra verified id was not refused");

  // George's 16A1 controls: a sparse retirements list, a wrong-row scope, a real-but-wrong ref,
  // and the explicit Holder:method schema with path normalization.
  const sparseCrafted = [
    'AuthorityDisposition = { rows = {} }',
    'local r = { name = "zoneData", retirements = {} }',
    'r.retirements[1] = { id = "S1", kind = "inline", access = "zoneData", scope = "sample.lua:readOld", phase = "done" }',
    'r.retirements[3] = { id = "HIDDEN", kind = "inline", access = "zoneData", scope = "sample.lua:readOld", phase = "done" }',
    'AuthorityDisposition.rows[1] = r',
  ].join("\n");
  const se = enumerateRuntime(sparseCrafted, "sc-sparse");
  if (!se.error && (se.sparse || []).includes("zoneData") && !se.entries.some((x) => x.id === "HIDDEN"))
    pass("self-control: a hole in a retirements list is refused as SPARSE, and the retirement behind the hole was indeed hidden");
  else fail("self-control: a sparse retirements list was not refused (" + (se.error || JSON.stringify(se.sparse)) + ")");

  const r4 = verifyEntry({ ...live, id: "F", refs: ["other.lua:somewhereElse"] }, readSample, "sc-wrong-row");
  if (r4 && r4.includes("not among the owning row's declared writers or readers"))
    pass("self-control: an inline scope outside its OWN row's writers/readers is refused by name");
  else fail("self-control: a wrong-row scope was not refused (" + r4 + ")");

  const realButWrong = { id: "G", kind: "method", holder: "H", retired: "old", live: "new",
    ref: "sample.lua:readOld", refs: ["sample.lua:readOld"], phase: "at-cutover", cutoverGate: "g" };
  const r5 = verifyEntry(realButWrong, readSample, "sc-mismatch");
  if (r5 && r5.includes("does not identify H.old"))
    pass("self-control: a ref naming a REAL function that is not holder.retired is refused by name");
  else fail("self-control: a mismatched real-function ref was not refused (" + r5 + ")");

  const rowsSparseCrafted = [
    'AuthorityDisposition = { rows = {} }',
    'AuthorityDisposition.rows[1] = { name = "zoneData", retirements = { { id = "V1", kind = "inline", access = "zoneData", scope = "sample.lua:readOld", phase = "done" } } }',
    'AuthorityDisposition.rows[3] = { name = "hiddenRow", retirements = { { id = "HIDDENROW", kind = "inline", access = "x", scope = "sample.lua:readOld", phase = "done" } } }',
  ].join("\n");
  const re = enumerateRuntime(rowsSparseCrafted, "sc-rows-sparse");
  if (!re.error && re.rowsSparse && !re.entries.some((x) => x.id === "HIDDENROW"))
    pass("self-control: a hole in the TOP-LEVEL rows array is refused as SPARSE independently of the Lua audit, and the row behind it was indeed hidden");
  else fail("self-control: a sparse rows array was not refused (" + (re.error || ("rowsSparse=" + re.rowsSparse)) + ")");

  if (splitScope("src/../outside.lua:f") === null && splitScope("src/./x.lua:f") === null
      && splitScope("a//b.lua:f") === null)
    pass("self-control: dot-dot, dot and empty path components are each refused, so a ref can never traverse outside the repo");
  else fail("self-control: a traversal path component was accepted");

  // CONTAINMENT is a SECOND, independent layer: these paths bypass splitScope entirely, so the
  // control proves resolution itself refuses them rather than relying on the textual rule
  const escapes = ["../outside.lua", "../../../../etc/passwd", "src/../../sibling/x.lua",
    "src/maps/../../../escape.lua"];
  const refusedEscapes = escapes.filter((p) => resolveWithin(p) === null);
  if (refusedEscapes.length === escapes.length)
    pass("self-control: containment refuses a single-parent escape and a MULTI-PARENT escape (including one that climbs out through a real subdirectory), independently of the textual component rule");
  else fail("self-control: a path escaping ROOT resolved as contained: " +
    escapes.filter((p) => resolveWithin(p) !== null).join(", "));

  // an INTERNAL ALIAS: a spelling that climbs and returns, resolving back INSIDE ROOT. The
  // component rule refuses the spelling; containment must still judge it contained, so the two
  // layers are proven distinct rather than one masking the other
  const alias = "src/maps/../maps/SoilValueMaps.lua";
  const aliasResolved = resolveWithin(alias);
  if (aliasResolved !== null && aliasResolved === resolve(ROOT_RESOLVED, "src/maps/SoilValueMaps.lua")
      && splitScope(alias + ":f") === null)
    pass("self-control: an internal alias that climbs and returns resolves to the SAME contained file (so containment alone would admit it) while the component rule refuses its spelling; the two layers are independent");
  else fail("self-control: the internal alias case did not separate containment from the component rule (" +
    aliasResolved + ")");

  if (resolveWithin("src/maps/SoilValueMaps.lua") !== null)
    pass("self-control: a genuinely repo-relative path is still readable, so containment is not refusing everything");
  else fail("self-control: containment refused a legitimate in-repo path");

  // George's 6d592eb0 semantic controls. These use the ACTUAL refs that were wrong in the first
  // green inventory, so the gate is proven to catch exactly the mistake that was made.
  const realScope = (f) => {
    const p = resolveWithin(f);
    return (p && existsSync(p)) ? readFileSync(p, "utf8") : null;
  };
  const semControls = [
    ["nativeSprayMap", "writers", "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes", false,
     "a spray-type REGISTRATION cited as a native writer"],
    ["nativeSprayMap", "writers", "src/hooks/HookManager.lua:HookManager:refreshAllSprayerEffects", false,
     "an effects REFRESH cited as a native writer"],
    ["nativeSprayMap", "readers", "src/hooks/HookManager.lua:HookManager:installOverlapPreventionHook", false,
     "a session-coverage reader cited as a native spray readback"],
    ["nativeFruitMap", "readers", "src/GrowthBlock.lua:GrowthBlock:_decodeKey", false,
     "a key DECODER cited as a native fruit reader"],
    ["nativeWeedMap", "writers", "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyWeedMapState", true,
     "the real weed write, through the engine field update task"],
    ["nativeWeedMap", "writers", "src/EstablishmentFailure.lua:EstablishmentFailure:_clearWeeds", true,
     "the real weed clear, through removeWeedArea"],
    ["nativeWeedMap", "readers", "src/specializations/SFNozzleEffects.lua:SFNozzleEffects.readEngineWeedState", true,
     "the real weed readback"],
    ["nativeFruitMap", "readers", "src/GrowthBlock.lua:GrowthBlock:_readCellState", true,
     "the real fruit readback, guarded behind pcall"],
    ["nativeSprayMap", "adapters", "src/hooks/HookManager.lua:HookManager:installDensityMapSprayHook", true,
     "the spray hook as an ADAPTER, which it is: it remaps indices and writes no density map"],
  ];
  let semOk = 0;
  for (const [row, side, ref, shouldHold, what] of semControls) {
    const why = verifyNativeFlow({ row, kind: "native-map", side, ref }, realScope);
    if (shouldHold === (why === null)) semOk += 1;
    else fail("self-control: " + what + " was judged wrongly (" + (why || "accepted") + ")");
  }
  if (semOk === semControls.length)
    pass("self-control: all " + semOk + " native SEMANTIC cases judged right, including the four" +
      " false refs from the first green inventory and the adapter that must not count as a writer");

  if (verifyNativeFlow({ row: "sc", kind: "native-map", side: "writers",
        ref: "UNRESOLVED: see the design doc" }, realScope) !== null
   && verifyNativeFlow({ row: "sc", kind: "native-map", side: "writers",
        ref: "UNRESOLVED: HOLD, EXTERNAL NATIVE WRITER - the engine owns it" }, realScope) === null)
    pass("self-control: a vague hold is refused and a CLASSIFIED hold is accepted, so UNRESOLVED cannot stand in for a writer");
  else fail("self-control: hold classification was not enforced");

  // George's 2728f5cd MAP-BOUND controls. Both refs in each swap are real and both call a real
  // engine primitive, so only binding to the owning row can tell them apart.
  const WEED_READER = "src/specializations/SFNozzleEffects.lua:SFNozzleEffects.readEngineWeedState";
  const FRUIT_READER = "src/GrowthBlock.lua:GrowthBlock:_readCellState";
  const swapFruit = verifyNativeFlow({ row: "nativeFruitMap", kind: "native-map", side: "readers",
    ref: WEED_READER }, realScope);
  const swapWeed = verifyNativeFlow({ row: "nativeWeedMap", kind: "native-map", side: "readers",
    ref: FRUIT_READER }, realScope);
  if (swapFruit && swapFruit.includes("nativeFruitMap") && swapWeed && swapWeed.includes("nativeWeedMap")
      && verifyNativeFlow({ row: "nativeWeedMap", kind: "native-map", side: "readers", ref: WEED_READER }, realScope) === null
      && verifyNativeFlow({ row: "nativeFruitMap", kind: "native-map", side: "readers", ref: FRUIT_READER }, realScope) === null)
    pass("self-control: a real WEED reader is refused for nativeFruitMap and a real FRUIT reader for nativeWeedMap, each by its own row's name, while both verify on their OWN row");
  else fail("self-control: the map-bound swap was not refused (fruit<-weed: " + swapFruit +
    " | weed<-fruit: " + swapWeed + ")");

  // George's exact FALSE GREEN: a real SoilBlends.appendNames call on a product-name list, which
  // the symbol-presence rule accepted as a spray adapter.
  const NAMEPOP = "src/hooks/HookManager.lua:HookManager.buildCustomNamePopulation";
  const namePopWhy = verifyNativeFlow({ row: "nativeSprayMap", kind: "native-map",
    side: "adapters", ref: NAMEPOP }, realScope);
  if (namePopWhy && namePopWhy.includes("no adapter proof is registered"))
    pass("self-control: buildCustomNamePopulation is REFUSED as a spray adapter despite its real SoilBlends.appendNames call, because no proof is registered for that ref and the rule fails closed rather than accepting a symbol");
  else fail("self-control: the appendNames false green was not refused (" + namePopWhy + ")");

  // and if it WERE registered, the operation proof must still refuse it: it performs no
  // addSprayType call at all. Proved directly against the registered spray-registration proof.
  const regProof = ADAPTER_PROOFS["nativeSprayMap|src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes"];
  const npNode = functionNodeIn(realScope("src/hooks/HookManager.lua"),
    "HookManager.buildCustomNamePopulation", "sc-namepop");
  if (!npNode.error && regProof(npNode.fn) !== null
      && regProof(functionNodeIn(realScope("src/hooks/HookManager.lua"),
           "HookManager:registerCustomSprayTypes", "sc-reg").fn) === null)
    pass("self-control: the registration PROOF itself refuses buildCustomNamePopulation (no addSprayType call) while accepting the real registration, so the refusal is the operation and not the routing");
  else fail("self-control: the registration proof did not discriminate (" +
    (npNode.error || regProof(npNode.fn)) + ")");

  // a crafted lime function with both symbols present and NO chain at all
  const limeFake = [
    'function FakeLime.configure(name)',
    '    local limeType = g_sprayTypeManager:getSprayTypeByName("LIME")',
    '    local limeGroundType = limeType and limeType.sprayGroundType or 1',
    '    -- LIME and sprayGroundType are both present, and nothing is selected or passed on',
    '    return "LIME", limeGroundType',
    'end',
  ].join("\n");
  const limeProof = ADAPTER_PROOFS["nativeLimeMap|src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes"];
  const fakeNode = functionNodeIn(limeFake, "FakeLime.configure", "sc-limefake");
  if (!fakeNode.error && (limeProof(fakeNode.fn) || "").includes("no LIQUIDLIME branch"))
    pass("self-control: a crafted lime function with the LIME literal AND sprayGroundType present but no branch, assignment or call-argument chain is refused by name");
  else fail("self-control: the lime co-presence fake was not refused (" +
    (fakeNode.error || limeProof(fakeNode.fn)) + ")");

  // every registered proof, driven with a crafted positive and one negative per link in its
  // chain; each negative must be refused for ITS OWN reason, not by accident
  const proofOf = (proof, code, entry) => {
    const nd = functionNodeIn(code, entry, "sc-proof");
    return nd.error ? "HARNESS: " + nd.error : proof(nd.fn);
  };
  const reasonIs = (got, part) => typeof got === "string" && !got.startsWith("HARNESS") && got.includes(part);

  const REG_OK = `function Fake.reg(name)
    g_sprayTypeManager:addSprayType(name, 1, 1, 3, false)
end`;
  const REG_TEXT_ONLY = `function Fake.reg(name)
    local s = "g_sprayTypeManager:addSprayType(name)"
    -- g_sprayTypeManager:addSprayType(name)
    return s
end`;
  const REG_OTHER_RECEIVER = `function Fake.reg(name)
    otherManager:addSprayType(name, 1, 1, 3, false)
end`;
  const REG_REFERENCE_ONLY = `function Fake.reg(name)
    local f = g_sprayTypeManager.addSprayType
    return f
end`;
  if (proofOf(regProof, REG_OK, "Fake.reg") === null
      && reasonIs(proofOf(regProof, REG_TEXT_ONLY, "Fake.reg"), "performs no g_sprayTypeManager:addSprayType")
      && reasonIs(proofOf(regProof, REG_OTHER_RECEIVER, "Fake.reg"), "performs no g_sprayTypeManager:addSprayType")
      && reasonIs(proofOf(regProof, REG_REFERENCE_ONLY, "Fake.reg"), "performs no g_sprayTypeManager:addSprayType"))
    pass("self-control: the registration proof needs a REAL addSprayType call on g_sprayTypeManager; the name in a string, in a comment, on another receiver, or as a bare reference is refused");
  else fail("self-control: the registration proof did not discriminate its crafted shapes");

  const hookProof = ADAPTER_PROOFS["nativeSprayMap|src/hooks/HookManager.lua:HookManager:installDensityMapSprayHook"];
  const hookWith = (target, wrapper, body) => `function Fake.hook(self)
    local remap = {}
    ${target} = ${wrapper}(${target},
        function(s, dt)
            local wap = s.spec_sprayer.workAreaParameters
${body}
        end)
end`;
  const GOOD_BODY = `            local vanillaIdx = remap[wap.sprayType]
            if vanillaIdx then wap.sprayType = vanillaIdx end`;
  const HOOK_OK = hookWith("Sprayer.onStartWorkAreaProcessing", "Utils.appendedFunction", GOOD_BODY);
  const HOOK_PREPENDED = hookWith("Sprayer.onStartWorkAreaProcessing", "Utils.prependedFunction", GOOD_BODY);
  const HOOK_WRONG_TARGET = hookWith("Sprayer.onEndWorkAreaProcessing", "Utils.appendedFunction", GOOD_BODY);
  const HOOK_BARE_CALL = `function Fake.hook(self)
    local remap = {}
    Utils.appendedFunction(Sprayer.onStartWorkAreaProcessing, function(s, dt)
        local wap = s.spec_sprayer.workAreaParameters
${GOOD_BODY}
    end)
end`;
  const HOOK_NO_ASSIGN = hookWith("Sprayer.onStartWorkAreaProcessing", "Utils.appendedFunction",
    `            local vanillaIdx = remap[wap.sprayType]
            if vanillaIdx then wap.otherField = vanillaIdx end`);
  const HOOK_UNRELATED_SOURCE = hookWith("Sprayer.onStartWorkAreaProcessing", "Utils.appendedFunction",
    `            local vanillaIdx = somethingElse[wap.sprayType]
            if vanillaIdx then wap.sprayType = vanillaIdx end`);
  const WRONG_ENTRY = "does not assign Sprayer.onStartWorkAreaProcessing";
  if (proofOf(hookProof, HOOK_OK, "Fake.hook") === null
      && reasonIs(proofOf(hookProof, HOOK_PREPENDED, "Fake.hook"), WRONG_ENTRY)
      && reasonIs(proofOf(hookProof, HOOK_WRONG_TARGET, "Fake.hook"), WRONG_ENTRY)
      && reasonIs(proofOf(hookProof, HOOK_BARE_CALL, "Fake.hook"), WRONG_ENTRY)
      && reasonIs(proofOf(hookProof, HOOK_NO_ASSIGN, "Fake.hook"), "never assigns wap.sprayType")
      && reasonIs(proofOf(hookProof, HOOK_UNRELATED_SOURCE, "Fake.hook"), "not sourced from the remap lookup"))
    pass("self-control: the remap proof demands the appended assignment on Sprayer.onStartWorkAreaProcessing AND a callback that assigns wap.sprayType from the remap lookup; prepended, wrong target, bare call, no assignment and an unrelated source are each refused for their own reason");
  else fail("self-control: the remap proof did not discriminate its crafted shapes (" +
    [HOOK_OK, HOOK_PREPENDED, HOOK_WRONG_TARGET, HOOK_BARE_CALL, HOOK_NO_ASSIGN, HOOK_UNRELATED_SOURCE]
      .map((c) => proofOf(hookProof, c, "Fake.hook")).join(" | ") + ")");

  const limeWith = (fetchName, groundArg, thirdArg) => `function Fake.lime(self)
    local limeType = g_sprayTypeManager:getSprayTypeByName("${fetchName}")
    local limeGroundType = limeType and limeType.sprayGroundType or 1
    for _, name in ipairs(names) do
        local groundType = defaultGround
        if name == "LIQUIDLIME" then groundType = limeGroundType end
        g_sprayTypeManager:addSprayType(name, 1, ${thirdArg}, ${groundArg}, false)
    end
end`;
  const LIME_OK = limeWith("LIME", "groundType", "1");
  const LIME_WRONG_SOURCE = limeWith("FERTILIZER", "groundType", "1");
  const LIME_NOT_REACHING = limeWith("LIME", "defaultGround", "1");
  const LIME_THIRD_ARG = limeWith("LIME", "defaultGround", "groundType");
  if (proofOf(limeProof, LIME_OK, "Fake.lime") === null
      && reasonIs(proofOf(limeProof, LIME_WRONG_SOURCE, "Fake.lime"), "not derived from a spray type fetched by the name LIME")
      && reasonIs(proofOf(limeProof, LIME_NOT_REACHING, "Fake.lime"), "never passes groundType as addSprayType's fourth argument")
      && reasonIs(proofOf(limeProof, LIME_THIRD_ARG, "Fake.lime"), "never passes groundType as addSprayType's fourth argument"))
    pass("self-control: the lime proof demands the LIQUIDLIME branch, a LIME-derived ground type, AND groundType in addSprayType's fourth argument; a wrong-type derivation, a value that never reaches the call, and the wrong argument position are each refused for their own reason");
  else fail("self-control: the lime proof did not discriminate its crafted shapes (" +
    [LIME_OK, LIME_WRONG_SOURCE, LIME_NOT_REACHING, LIME_THIRD_ARG]
      .map((c) => proofOf(limeProof, c, "Fake.lime")).join(" | ") + ")");

  const UNRELATED = "src/MaterialDown.lua:MaterialDown.bandForDays";
  const adSpray = verifyNativeFlow({ row: "nativeSprayMap", kind: "native-map", side: "adapters",
    ref: UNRELATED }, realScope);
  const adLime = verifyNativeFlow({ row: "nativeLimeMap", kind: "native-map", side: "adapters",
    ref: UNRELATED }, realScope);
  const refreshAsAdapter = verifyNativeFlow({ row: "nativeSprayMap", kind: "native-map",
    side: "adapters", ref: "src/hooks/HookManager.lua:HookManager:refreshAllSprayerEffects" }, realScope);
  // the requirement is that each is refused BY THE OWNING ROW AND THE REF, whichever layer
  // catches it: an unregistered ref fails closed, a registered one fails its operation proof
  const namesRowAndRef = (why, row, ref) =>
    typeof why === "string" && why.includes(row) && why.includes(ref);
  if (namesRowAndRef(adSpray, "nativeSprayMap", UNRELATED)
      && namesRowAndRef(adLime, "nativeLimeMap", UNRELATED)
      && namesRowAndRef(refreshAsAdapter, "nativeSprayMap", "refreshAllSprayerEffects"))
    pass("self-control: an unrelated no-write function is refused as an adapter by the owning row AND the ref, and a visual-effects refresh is refused the same way, so not writing proves nothing");
  else fail("self-control: a no-write function was accepted as an adapter (spray: " + adSpray +
    " | lime: " + adLime + " | refresh: " + refreshAsAdapter + ")");

  if (verifyNativeFlow({ row: "nativeSprayMap", kind: "native-map", side: "adapters",
        ref: "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes" }, realScope) === null
   && verifyNativeFlow({ row: "nativeSprayMap", kind: "native-map", side: "adapters",
        ref: "src/hooks/HookManager.lua:HookManager:installDensityMapSprayHook" }, realScope) === null
   && verifyNativeFlow({ row: "nativeLimeMap", kind: "native-map", side: "adapters",
        ref: "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes" }, realScope) === null)
    pass("self-control: the real adapters still verify, each on the map whose path it configures (spray-type registration, the density-map remap, and the LIME ground-type selection)");
  else fail("self-control: a real adapter was refused");

  if (verifyNativeFlow({ row: "notAKnownNativeMap", kind: "native-map", side: "writers",
        ref: "src/EstablishmentFailure.lua:EstablishmentFailure:_clearWeeds" }, realScope) !== null)
    pass("self-control: a native row with no declared primitives FAILS CLOSED rather than borrowing another map's proof");
  else fail("self-control: an unknown native row was accepted");

  // a HOLE in the adapters list must be refused while the hidden entry is proven invisible
  const sparseAdapters = [
    'AuthorityDisposition = { rows = {} }',
    'local r = { name = "nativeSprayMap", kind = "native-map", writers = {}, readers = {} }',
    'r.adapters = {}',
    'r.adapters[1] = "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes"',
    'r.adapters[3] = "src/HIDDEN_BEHIND_THE_HOLE.lua:nobody"',
    'AuthorityDisposition.rows[1] = r',
  ].join("\n");
  const ae = enumerateRuntime(sparseAdapters, "sc-adapters");
  const sawSparse = !ae.error && (ae.flowSparse || []).some(([rw, sd]) => rw === "nativeSprayMap" && sd === "adapters");
  const hiddenInvisible = !ae.error && !(ae.flows || []).some((fl) => fl.ref.includes("HIDDEN_BEHIND_THE_HOLE"));
  if (sawSparse && hiddenInvisible)
    pass("self-control: a hole in the ADAPTERS list is refused by name before enumeration, and the entry behind the hole is proven invisible to ipairs");
  else fail("self-control: the sparse adapters list was not refused (sparse=" + sawSparse +
    " hiddenInvisible=" + hiddenInvisible + ")");

  const badTypeAdapters = [
    'AuthorityDisposition = { rows = {} }',
    'local r = { name = "nativeSprayMap", kind = "native-map", writers = {}, readers = {} }',
    'r.adapters = { 12345 }',
    'AuthorityDisposition.rows[1] = r',
  ].join("\n");
  const be = enumerateRuntime(badTypeAdapters, "sc-adapter-type");
  if (!be.error && (be.flowBadType || []).some(([rw, sd]) => rw === "nativeSprayMap" && sd === "adapters"))
    pass("self-control: a non-string adapter entry is refused as a source-schema break");
  else fail("self-control: a non-string adapter entry was accepted");

  // the adapter SET: completeness and repetition are their own checks
  const REG_R = "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes";
  const HOOK_R = "src/hooks/HookManager.lua:HookManager:installDensityMapSprayHook";
  const mk = (row, side, ref) => ({ row, kind: "native-map", side, ref });
  const fullSet = [mk("nativeSprayMap", "adapters", REG_R), mk("nativeSprayMap", "adapters", HOOK_R),
    mk("nativeLimeMap", "adapters", REG_R)];
  const bothRows = ["nativeSprayMap", "nativeLimeMap"];
  const hasAll = (ps, ...parts) => parts.every((x) => ps.some((p) => p.includes(x)));
  const required = Object.entries(REQUIRED_ADAPTERS).flatMap(([row, refs]) => refs.map((r) => row + "|" + r));
  if (flowSetProblems(fullSet, bothRows).length === 0
      && required.every((k) => typeof ADAPTER_PROOFS[k] === "function"))
    pass("self-control: the complete adapter set raises nothing, and every required adapter has a registered proof");
  else fail("self-control: the complete adapter set was refused, or a required adapter has no proof: " +
    JSON.stringify(flowSetProblems(fullSet, bothRows)));
  const repeated = [mk("nativeSprayMap", "adapters", REG_R), mk("nativeSprayMap", "adapters", REG_R),
    mk("nativeLimeMap", "adapters", REG_R)];
  if (hasAll(flowSetProblems(repeated, bothRows), "duplicate entry", "must declare required adapter", HOOK_R))
    pass("self-control: repeating one registered adapter to hide the missing one is refused twice over, as a duplicate AND as the absent required remap");
  else fail("self-control: a repeated adapter standing in for the missing one was accepted: " +
    JSON.stringify(flowSetProblems(repeated, bothRows)));
  const noRemap = [mk("nativeSprayMap", "adapters", REG_R), mk("nativeLimeMap", "adapters", REG_R)];
  if (hasAll(flowSetProblems(noRemap, bothRows), "nativeSprayMap must declare required adapter", HOOK_R))
    pass("self-control: dropping the density-map remap from the spray adapters is refused by owning row and ref");
  else fail("self-control: a dropped required adapter was accepted");
  const noLimeAdapters = [mk("nativeSprayMap", "adapters", REG_R), mk("nativeSprayMap", "adapters", HOOK_R)];
  if (hasAll(flowSetProblems(noLimeAdapters, bothRows), "nativeLimeMap must declare required adapter", REG_R))
    pass("self-control: a lime row with no adapters at all is refused by owning row and ref");
  else fail("self-control: an empty lime adapter list was accepted");
  if (hasAll(flowSetProblems(fullSet, ["nativeSprayMap"]), "row nativeLimeMap is absent"))
    pass("self-control: a missing native row is refused rather than skipped");
  else fail("self-control: a missing native row was skipped");
  const dupWriter = [mk("nativeWeedMap", "writers", "src/EstablishmentFailure.lua:EstablishmentFailure:_clearWeeds"),
    mk("nativeWeedMap", "writers", "src/EstablishmentFailure.lua:EstablishmentFailure:_clearWeeds")].concat(fullSet);
  if (hasAll(flowSetProblems(dupWriter, bothRows), "nativeWeedMap.writers lists", "duplicate entry"))
    pass("self-control: a repeated WRITER entry is refused too, since the repetition hole is the same on every side");
  else fail("self-control: a repeated writer entry was accepted");
  const sameRefOtherSide = [mk("nativeWeedMap", "writers", "src/x.lua:f"), mk("nativeWeedMap", "readers", "src/x.lua:f")].concat(fullSet);
  if (flowSetProblems(sameRefOtherSide, bothRows).length === 0)
    pass("self-control: the same ref on two different sides is a real relationship, not a repeat");
  else fail("self-control: one ref on writers AND readers was wrongly refused as a repeat");

  // the stream rule, against the REAL network sources
  const streamed = streamedMembers(realScope);
  if (streamed.missing.length) fail("self-control: a network source is unreadable: " + streamed.missing.join(", "));
  else if (streamed.members.has("coverageFraction") && !streamed.members.has("sessionCoverageCells"))
    pass("self-control: the real network sources stream the coverageFraction AGGREGATE and never the cell-keyed sessionCoverageCells, which is the derivation behind coverageClaims being server-only at cell grain");
  else fail("self-control: the stream scan disagrees with the network source (aggregate=" +
    streamed.members.has("coverageFraction") + " cells=" + streamed.members.has("sessionCoverageCells") + ")");

  const sFake = { name: "sc", mpVisibility: "server-only", streamedAggregate: "noSuchMemberAnywhere" };
  if (verifyStreamClaim(sFake, ["sessionCoverageCells"], streamed).some((p) => p.includes("never written to a stream")))
    pass("self-control: an aggregate nobody streams is refused by name");
  else fail("self-control: a false streamed aggregate was accepted");

  const sSynced = { name: "sc", mpVisibility: "synced", streamedAggregate: "coverageFraction" };
  if (verifyStreamClaim(sSynced, ["sessionCoverageCells"], streamed).some((p) => p.includes("must be server-only")))
    pass("self-control: a row whose records never cross the wire cannot claim synced");
  else fail("self-control: a false synced claim was accepted");

  const sCrossing = { name: "sc", mpVisibility: "server-only", streamedAggregate: "coverageFraction" };
  if (verifyStreamClaim(sCrossing, ["coverageFraction"], streamed).some((p) => p.includes("IS streamed")))
    pass("self-control: a row whose own records DO cross the wire cannot claim server-only at that grain");
  else fail("self-control: a false server-only claim was accepted");

  const colonForm = splitScope("src/a/b.lua:Holder:method");
  if (colonForm && colonForm.file === "src/a/b.lua" && colonForm.entry === "Holder:method")
    pass("self-control: file.lua:Holder:method parses by the explicit schema, never by last-colon guessing");
  else fail("self-control: the Holder:method schema did not parse (" + JSON.stringify(colonForm) + ")");
  if (splitScope("/abs/x.lua:f") === null && splitScope("C:/x.lua:f") === null && splitScope("a\\b.lua:f") === null)
    pass("self-control: a leading slash, a drive letter and a backslash path are each refused as non-normalized");
  else fail("self-control: a non-normalized path was accepted");
}

// ── the inventory itself ──────────────────────────────────────────────────────────────────────
const inventoryPath = join(ROOT, INVENTORY_REL);
if (!existsSync(inventoryPath)) {
  fail("the machine-readable inventory " + INVENTORY_REL + " does not exist (RED until slice A lands)");
} else {
  const e = enumerateRuntime(readFileSync(inventoryPath, "utf8"), "inventory");
  if (e.error) {
    fail(e.error);
  } else {
    for (const rowName of e.decorative) fail("row " + rowName + " carries a decorative, non-table retirement");
    if (e.rowsSparse) fail("the rows array itself is SPARSE; a hole hides every later row from this enumeration");
    for (const rowName of e.sparse || []) fail("row " + rowName + " has a SPARSE retirements list; a hole hides every later retirement from both audits");
    if (e.entries.length === 0) {
      fail("the runtime inventory declares NO retirements; George's ruling requires zoneData's old decision surface declared, at least");
    }
    const readScope = (f) => {
      const p = resolveWithin(f);
      if (p === null) {
        fail("scope or ref path " + JSON.stringify(f) + " resolves OUTSIDE the repository root; refusing to read it");
        return null;
      }
      return existsSync(p) ? readFileSync(p, "utf8") : null;
    };
    for (const [rowName, side] of (e.flowSparse || [])) {
      fail("row " + rowName + " has a SPARSE " + side + " list; a hole hides every later entry from enumeration");
    }
    for (const [rowName, side] of (e.flowBadType || [])) {
      fail("row " + rowName + " has a non-string entry in " + side + "; a source ref must be a string");
    }
    for (const flow of (e.flows || [])) {
      if (flow.kind !== "native-map") continue;
      const why = verifyNativeFlow(flow, readScope);
      if (why) fail(why);
      else pass(flow.row + "." + flow.side + " " + flow.ref.slice(0, 64) + " holds semantically");
    }
    const setProblems = flowSetProblems(e.flows || [], (e.rows || []).map((r) => r.name));
    if (setProblems.length) for (const p of setProblems) fail(p);
    else pass("every native row declares its REQUIRED adapter set and no flow entry is listed twice");
    const streamedReal = streamedMembers(readScope);
    for (const rel of streamedReal.missing) fail("network source " + rel + " could not be read for the stream check");
    for (const row of (e.rows || [])) {
      if (!row.streamedAggregate) continue;
      const accesses = e.entries.filter((x) => x.row === row.name).map((x) => x.access).filter(Boolean);
      const problems = verifyStreamClaim(row, accesses, streamedReal);
      if (problems.length) for (const p of problems) fail(p);
      else pass(row.name + ": the client sees only the streamed aggregate " + row.streamedAggregate +
        ", its cell-keyed records never cross the wire, and the row declares server-only");
    }
    const verified = new Set();
    for (const entry of e.entries) {
      const label = (entry.row || "?") + "/" + (entry.id || "?");
      const why = verifyEntry(entry, readScope, label);
      if (why) fail(why);
      else { verified.add(entry.id); pass(label + " verified in phase " + entry.phase); }
    }
    for (const p of reconcile(e.entries.map((x) => x.id), verified)) fail(p);
  }
}

console.log(failures === 0
  ? "PASS - every self-control held and every runtime retirement verified"
  : "FAIL - " + failures + " refusal(s) above");
process.exit(failures === 0 ? 0 : 1);
