import { assertStage } from "./p2-stage.mjs";
// p2b-store-gate.mjs - the Node half of the P2-B RED-first gate (GO-20261128-BRIAN-SOIL-2M-P2B-RED-GATE).
//
// The Lua half (tools/test/lua/SOIL-2M-P2B-fine_store_gate_test.lua plus the two adopted Phase 1
// bars) says what the new SoilFineGrid store must DO, and it is red because the store does not
// exist. This half proves three things Lua cannot see, and it is GREEN today, so that it can be
// seen to go red:
//
//   PROVENANCE      the two adopted Phase 1 bars (integrate/soil-2m-phase1 @ 921f5aa8) differ from
//                   their pinned origin blobs ONLY by the declared edits. The declared edits are
//                   reversed here and the result must hash to the pinned origin SHA-256, so a
//                   hand edit that softens a row cannot ride in under the adoption.
//   PAIRING         the module file, the bar load lines and src/main.lua move together, in ONE
//                   commit. While the store is absent no bar declares it (so absence is a NAMED red,
//                   not a "cannot read declared dependency" error) and src/main.lua has zero wiring.
//                   Once it exists every named bar loads it AND src/main.lua sources it EXACTLY ONCE
//                   as a top-level source(modDirectory .. "src/grid/SoilFineGrid.lua"), after the
//                   dependencies it needs. Module present with main.lua unwired (bars green, game
//                   never loads it), duplicate wiring, wiring without the module, and a wrong load
//                   order are all refused. Wiring alone is NOT a gameplay consumer.
//   SELECTION       the two named composites select the intended, independent Lua sets: the accepted
//                   P2-A selection (every test reaching SoilValueMaps, minus the P2-B bar) and the
//                   broader P2-B selection. Each composite is asked (--list-selection) what it would run.
//   NO LIVE CONSUMER  no file in the shipped tree other than the store itself names the store. The
//                   scan is on the AST (luaparse), so a comment or a longer identifier cannot
//                   trip it and a constant-folded string, an escape or a member access cannot hide
//                   from it. This is the C-D-E activation barrier made mechanical for slice B:
//                   B may ADD the store, but a consumer is slice C and must not arrive before
//                   committed save/load (D) and MP snapshot/delta (E). Slices C-D-E must edit this
//                   gate deliberately, in the same reconciled commit that activates them, which
//                   makes the moment of activation a reviewed line and not an accident.
//
// The six at-cutover retirement paths and the carrier predicate are held by the P2-A Node gate and
// the Lua controls; the composite tools/test/run-p2b.mjs runs all of it. Self-controls run FIRST
// and are adversarial: a green run is never the gate judging nothing.
//
// Threat model: an ACCIDENT (a consumer wired early, a bar softened in passing), not a determined
// adversary who can edit this file. That limit is stated, not hidden.
//
// Usage:  node tools/test/p2b-store-gate.mjs [--root=<dir>]
//   --root points the scan at a copy of the tree (used by the mutation battery); the parser still
//   loads from this script's own node_modules.
import { readFileSync, existsSync, readdirSync, statSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { dirname, join, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";
import luaparse from "luaparse";
import { verifyIntegratedConsumers } from "./p2-integrated-consumers.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const rootArg = process.argv.find((a) => a.startsWith("--root="));
const ROOT = resolve(rootArg ? rootArg.slice("--root=".length) : join(HERE, "..", ".."));
assertStage(ROOT);

const MODULE_NAME = "SoilFineGrid";
const MODULE_REL = "src/grid/SoilFineGrid.lua";
const SELECTOR = "src/config/AuthorityDisposition.lua";
const LUA_DIR = "tools/test/lua";
const P2A_BAR_NAME = "SOIL-2M-P2A-authority_disposition_gate_test.lua";
const P2B_BAR_NAME = "SOIL-2M-P2B-fine_store_gate_test.lua";

// The API names this bar fixes (proposed, see the Lua gate). They are unambiguous: none occurs
// anywhere in the shipped tree today, and a consumer that reached the store through an alias
// would still call them.
const API_MEMBERS = new Set([
  "newAuthorityStores", "invalidateMembershipAll", "migrationState",
  "membershipCause", "membershipVersion", "invalidateMembership",
]);

let failures = 0;
const fail = (msg) => { failures += 1; console.log("  FAIL  " + msg); };
const pass = (msg) => console.log("  PASS  " + msg);
const check = (cond, okMsg, badMsg) => { if (cond) pass(okMsg); else fail(badMsg); };

const sha256 = (s) => createHash("sha256").update(s, "utf8").digest("hex").toUpperCase();
const countOf = (text, needle) => (needle === "" ? 0 : text.split(needle).length - 1);

// -- provenance: the declared adoption edits ---------------------------------------------------
const HEADER = [
  "-- P2B-ADOPTED from integrate/soil-2m-phase1 @ 921f5aa8 for GO-20261128-BRIAN-SOIL-2M-P2B-RED-GATE.",
  "-- Selected by " + SELECTOR + " (the P2-B selector). The edits are DECLARED and re-verified byte for byte",
  "-- by tools/test/p2b-store-gate.mjs against the pinned origin hash; do not edit this file by hand.",
  "",
].join("\n");

const LOAD_OLD = "--!load: src/utils/Logger.lua, src/config/Constants.lua, " + MODULE_REL;
const LOAD_NEW = "--!load: src/utils/Logger.lua, src/config/Constants.lua";
const ABS_OLD = 'if not has(name) then return nil, "ABSENT:" .. name end';
const ABS_NEW = 'if not has(name) then error("ABSENT:" .. name, 0) end';

// optional: true marks the one edit that legitimately undoes itself at greening (the load line).
const ADOPTED = [
  {
    file: "SOIL-2M-P1-fine_grid_geometry_test.lua",
    originSha256: "1F78F61ADEE35D128CD7A939F53A67F7792B29E966E300C460D24F6C38D87E75",
    edits: [
      { old: LOAD_OLD, neu: LOAD_NEW, n: 1, optional: true },
      { old: ABS_OLD, neu: ABS_NEW, n: 1 },
    ],
  },
  {
    file: "SOIL-2M-P1C-record_integrity_and_migration_test.lua",
    originSha256: "E807FE5AE5847383FE4A073170F47D63255D065294FAA0690AF8EDF48A926ECA",
    edits: [
      { old: LOAD_OLD, neu: LOAD_NEW, n: 1, optional: true },
      { old: ABS_OLD, neu: ABS_NEW, n: 1 },
      { old: '"g3|%s|ly=%d:%s|gen=%d|cm=%d|', neu: '"g4|%s|ly=%d:%s|gen=%d|cm=%d|', n: 1 },
      { old: 'local hdr = "g3|%s|ly=%d:%s|gen=1|', neu: 'local hdr = "g4|%s|ly=%d:%s|gen=1|', n: 1 },
      { old: ':gsub("^g3", "g1", 1)', neu: ':gsub("^g4", "g1", 1)', n: 1 },
      { old: '"g3|%s|ly=7:default|', neu: '"g4|%s|ly=7:default|', n: 1 },
      { old: '"g3|%s|ly=07:default|', neu: '"g4|%s|ly=07:default|', n: 1 },
    ],
  },
];

// Reverse the declared edits from an adopted file and report whether it hashes to the origin.
// Returns { ok, why, sha, loadLine } where loadLine is "red" (module not loaded) or "green".
function reverseAdoption(rawText, spec, header) {
  if (rawText.charCodeAt(0) === 0xfeff) return { ok: false, why: "a UTF-8 BOM is present" };
  if (rawText.includes("\0")) return { ok: false, why: "a NUL byte is present" };
  let text = rawText.replace(/\r\n/g, "\n");
  if (text.includes("\r")) return { ok: false, why: "a stray CR (not part of CRLF) is present" };
  if (!text.startsWith(header)) return { ok: false, why: "the declared adoption header is missing or altered" };
  text = text.slice(header.length);
  let loadLine = null;
  for (let i = spec.edits.length - 1; i >= 0; i--) {
    const e = spec.edits[i];
    const cOld = countOf(text, e.old);
    const cNew = countOf(text, e.neu);
    if (e.optional) {
      if (cOld === e.n) { loadLine = "green"; continue; }
      if (cOld === 0 && cNew === e.n) { loadLine = "red"; text = text.split(e.neu).join(e.old); continue; }
      return { ok: false, why: "the load line is in neither the red nor the green form (old x" + cOld + ", adopted x" + cNew + ")" };
    }
    if (cNew !== e.n || cOld !== 0) {
      return { ok: false, why: "declared edit " + JSON.stringify(e.neu.slice(0, 40)) + " matched adopted x" + cNew + " (wanted " + e.n + ") with old form x" + cOld + " (wanted 0)" };
    }
    text = text.split(e.neu).join(e.old);
  }
  const sha = sha256(text);
  if (sha !== spec.originSha256) return { ok: false, why: "reversed file hashes to " + sha + ", not the pinned origin " + spec.originSha256, sha, loadLine };
  return { ok: true, why: "", sha, loadLine };
}

console.log("P2-B store gate (provenance, pairing, no live consumer)");
console.log("  root: " + ROOT);

// self-controls for the provenance reversal, on a synthetic origin
{
  const origin = "--!load: a.lua, b.lua, " + MODULE_REL + "\nlocal x = f(1)\n" + ABS_OLD + '\nlocal v = "g3|%s"\n';
  const spec = {
    originSha256: sha256(origin),
    edits: [
      { old: "--!load: a.lua, b.lua, " + MODULE_REL, neu: "--!load: a.lua, b.lua", n: 1, optional: true },
      { old: ABS_OLD, neu: ABS_NEW, n: 1 },
      { old: '"g3|%s"', neu: '"g4|%s"', n: 1 },
    ],
  };
  const forward = (skipLoad) => {
    let t = origin;
    for (const e of spec.edits) { if (e.optional && skipLoad) continue; t = t.split(e.old).join(e.neu); }
    return HEADER + t;
  };
  const red = forward(false);
  const green = forward(true);
  const r1 = reverseAdoption(red, spec, HEADER);
  check(r1.ok && r1.loadLine === "red", "self-control: the declared edits reverse to the origin hash (red load line)", "self-control: a correct red adoption did not reverse (" + r1.why + ")");
  const r2 = reverseAdoption(green, spec, HEADER);
  check(r2.ok && r2.loadLine === "green", "self-control: the same adoption with the module back on the load line (the greening form) also reverses", "self-control: a correct green adoption did not reverse (" + r2.why + ")");
  const r3 = reverseAdoption(red.replace(/\n/g, "\r\n"), spec, HEADER);
  check(r3.ok, "self-control: CRLF working-tree bytes reverse the same as the LF blob", "self-control: CRLF bytes did not reverse (" + r3.why + ")");
  const r4 = reverseAdoption(red.replace("local x = f(1)", "local x = f(2)"), spec, HEADER);
  check(!r4.ok && /hashes to/.test(r4.why), "self-control: a one-character hand edit is refused by hash", "self-control: a hand edit was NOT refused by hash (" + JSON.stringify(r4) + ")");
  const r5 = reverseAdoption(red.replace(ABS_NEW, ABS_OLD), spec, HEADER);
  check(!r5.ok && /declared edit/.test(r5.why), "self-control: an undone declared edit is refused as a count mismatch", "self-control: an undone declared edit was NOT refused (" + JSON.stringify(r5) + ")");
  const r6 = reverseAdoption(red.slice(HEADER.length), spec, HEADER);
  check(!r6.ok && /header/.test(r6.why), "self-control: a missing adoption header is refused", "self-control: a missing header was NOT refused (" + JSON.stringify(r6) + ")");
  const r7 = reverseAdoption(red.replace("local x", "local x\r"), spec, HEADER);
  check(!r7.ok && /stray CR/.test(r7.why), "self-control: a stray CR is refused", "self-control: a stray CR was NOT refused (" + JSON.stringify(r7) + ")");
  const r8 = reverseAdoption(String.fromCharCode(0xfeff) + red, spec, HEADER);
  check(!r8.ok && /BOM/.test(r8.why), "self-control: a BOM is refused", "self-control: a BOM was NOT refused (" + JSON.stringify(r8) + ")");
  const r9 = reverseAdoption(red.replace("--!load: a.lua, b.lua", "--!load: a.lua, c.lua"), spec, HEADER);
  check(!r9.ok && /load line/.test(r9.why), "self-control: a load line in neither form is refused", "self-control: a malformed load line was NOT refused (" + JSON.stringify(r9) + ")");
}

// -- the AST scan for a live consumer ----------------------------------------------------------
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

// A string made only of string literals and `..` is folded, so "Soil" .. "FineGrid" cannot hide.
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

// The one allowed load-wiring is a TOP-LEVEL statement of src/main.lua of exactly this shape:
//   source(modDirectory .. "src/grid/SoilFineGrid.lua")
// A source() inside an if or a function, a different prefix, a second argument, or the same text in any
// other file is not the wiring and is reported as a consumer. Wiring alone is NOT a gameplay consumer.
function wiringLiteral(call) {
  if (!call.base || call.base.type !== "Identifier" || call.base.name !== "source") return null;
  if (!call.arguments || call.arguments.length !== 1) return null;
  const a = call.arguments[0];
  if (a.type !== "BinaryExpression" || a.operator !== ".." || a.left.type !== "Identifier" || a.left.name !== "modDirectory") return null;
  return a.right.type === "StringLiteral" ? unquote(a.right.raw) : null;
}
const isTopLevelCall = (stack) => stack.length === 2 && stack[0].type === "Chunk" && stack[1].type === "CallStatement";

// Returns { hits, wired, order }: wired is the line of each well-formed wiring of the store, order is every
// top-level source(modDirectory .. "<literal>") in src/main.lua in file order (the load order).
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
    if (node.type === "MemberExpression" && node.identifier && API_MEMBERS.has(node.identifier.name)) {
      hits.push({ kind: "api-member:" + node.identifier.name, line });
    }
    if (node.type === "StringLiteral" || (node.type === "BinaryExpression" && node.operator === "..")) {
      if (allowed.has(node)) return;
      const text = foldString(node);
      if (text !== null && text.includes(MODULE_NAME)) hits.push({ kind: "string", line });
    }
  }, []);
  return { hits, wired, order };
}

const BS = String.fromCharCode(92);
const CASES_POS = [
  ["a global call", "local v = SoilFineGrid.get(s, 1, 2)", "identifier"],
  ["a local alias", "local FG = SoilFineGrid", "identifier"],
  ["a member of another table", "local FG = g_mod.holder.SoilFineGrid", "identifier"],
  ["a string index on _G", 'local FG = _G["SoilFineGrid"]', "string"],
  ["a folded concatenation", 'local FG = getfenv(0)["Soil" .. "FineGrid"]', "string"],
  ["a decimal escape in a string", 'local FG = rawget(_G, "Soil' + BS + '70ineGrid")', "string"],
  ["a long string", "local n = [[SoilFineGrid]]", "string"],
  ["a source() of the module outside main.lua", 'source(modDirectory .. "' + MODULE_REL + '")', "string"],
  ["a method call on a registry", "local r = holder:newAuthorityStores(geom)", "api-member:newAuthorityStores"],
  ["a version read", "local v = FG.membershipVersion(store)", "api-member:membershipVersion"],
];
const CASES_NEG = [
  ["a line comment", "-- SoilFineGrid is only a comment here\nlocal a = 1"],
  ["a block comment", "--[[ SoilFineGrid\nstill a comment ]]\nlocal a = 1"],
  ["a longer identifier and a longer member", "local SoilFineGridX = 1\nlocal b = Foo.SoilFineGrids"],
  ["the inventory predicate name", "local ok = AuthorityDisposition.getsFineGridStore(row)"],
  ["a different, near string", 'local s = "SoilFine" .. "Grain"'],
  ["an unrelated member called loadRecord", "local r = ledger.loadRecord"],
];

{
  let bad = [];
  for (const [name, src, kind] of CASES_POS) {
    const r = scanSource(src, "src/hooks/Example.lua");
    if (r.error || !r.hits.some((h) => h.kind === kind)) bad.push(name + " (wanted " + kind + ", got " + JSON.stringify(r.hits || r.error) + ")");
  }
  check(bad.length === 0, "self-control: all " + CASES_POS.length + " crafted consumers are caught, each as its own kind (identifier, member, string index, folded concatenation, escape, long string, misplaced source(), API member)", "self-control: consumers NOT caught: " + bad.join("; "));
}
{
  let bad = [];
  for (const [name, src] of CASES_NEG) {
    const r = scanSource(src, "src/hooks/Example.lua");
    if (r.error || r.hits.length > 0) bad.push(name + " -> " + JSON.stringify(r.hits || r.error));
  }
  check(bad.length === 0, "self-control: all " + CASES_NEG.length + " crafted look-alikes are NOT flagged (comments, longer names, the inventory predicate, a near string, an unrelated loadRecord)", "self-control: look-alikes wrongly flagged: " + bad.join("; "));
}
{
  const W = 'source(modDirectory .. "' + MODULE_REL + '")\n';
  const D = (rel) => 'source(modDirectory .. "' + rel + '")\n';
  const LOGGER = "src/utils/Logger.lua";
  const CONSTANTS = "src/config/Constants.lua";
  const inMain = scanSource(D(LOGGER) + D(CONSTANTS) + W, "src/main.lua");
  check(!inMain.error && inMain.hits.length === 0 && inMain.wired.length === 1 && inMain.order.join(",") === [LOGGER, CONSTANTS, MODULE_REL].join(","),
    "self-control: the load line is allowed as a top-level source(modDirectory .. path) in src/main.lua, counted once, and the load order of its siblings is read back in file order",
    "self-control: the main.lua wiring rule is wrong (" + JSON.stringify(inMain) + ")");
  const elsewhere = scanSource(W, "src/hooks/Example.lua");
  check(!elsewhere.error && elsewhere.hits.length > 0 && elsewhere.wired.length === 0, "self-control: the same wiring text in any file other than src/main.lua is a flagged consumer, never wiring", "self-control: wiring outside main.lua was not flagged (" + JSON.stringify(elsewhere) + ")");
  const notSource = scanSource('local p = modDirectory .. "' + MODULE_REL + '"\n', "src/main.lua");
  check(!notSource.error && notSource.hits.length > 0 && notSource.wired.length === 0, "self-control: the load path in main.lua outside a source() call is flagged, not wiring", "self-control: a non-source use of the path in main.lua was not flagged (" + JSON.stringify(notSource) + ")");
  const conditional = scanSource("if g_currentMission then\n  " + W + "end\n", "src/main.lua");
  const inFunction = scanSource("local function load()\n  " + W + "end\n", "src/main.lua");
  check(!conditional.error && conditional.wired.length === 0 && conditional.hits.length > 0 && !inFunction.error && inFunction.wired.length === 0 && inFunction.hits.length > 0,
    "self-control: a source() of the store inside an if or a function is NOT the wiring (the store would load conditionally, or never), so it is flagged and counts as no wiring",
    "self-control: a conditional or nested source() was accepted as the wiring (" + JSON.stringify({ conditional, inFunction }) + ")");
  const prefix = scanSource('source(baseDirectory .. "' + MODULE_REL + '")\n', "src/main.lua");
  const twoArgs = scanSource('source(modDirectory .. "' + MODULE_REL + '", 1)\n', "src/main.lua");
  check(!prefix.error && prefix.wired.length === 0 && prefix.hits.length > 0 && !twoArgs.error && twoArgs.wired.length === 0 && twoArgs.hits.length > 0,
    "self-control: a source() with a different path prefix, or an extra argument, is not the wiring",
    "self-control: a malformed source() was accepted as the wiring (" + JSON.stringify({ prefix, twoArgs }) + ")");
  const doubled = scanSource(W + W, "src/main.lua");
  check(!doubled.error && doubled.wired.length === 2 && doubled.order.filter((x) => x === MODULE_REL).length === 2,
    "self-control: wiring the store twice is counted as two (so the exactly-once rule can refuse it)",
    "self-control: a doubled wiring was not counted as two (" + JSON.stringify(doubled) + ")");
}
{
  check(scanSource("local = = =", "src/x.lua").error !== undefined, "self-control: a file that does not parse is an ERROR, never an empty scan", "self-control: a syntax error produced an empty scan");
}

// -- gather the shipped tree -------------------------------------------------------------------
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
const srcFiles = luaFiles.filter((f) => f.startsWith("src/"));
check(luaFiles.includes("src/main.lua") && srcFiles.length >= 30,
  "the scan reaches the real shipped tree: " + luaFiles.length + " Lua files, " + srcFiles.length + " under src/, src/main.lua included",
  "the scan did not reach the shipped tree (" + luaFiles.length + " files, " + srcFiles.length + " under src/, main.lua " + luaFiles.includes("src/main.lua") + ")");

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

// -- no live consumer --------------------------------------------------------------------------
// The tree scan, kept apart from the filesystem so a self-control can drive it on a synthetic tree.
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
    // P2-C may depend on the store only in its dormant receipt module. The
    // P2-C gate independently checks that this module has no gameplay caller.
    // Ownership revision is the sole already-reviewed live authority hook.
    const lines = code.split(/\r?\n/);
    const permissionAnchor = rel === "src/SoilFertilitySystem.lua"
      && code.includes("function SoilFertilitySystem:onFieldOwnershipChanged")
      && code.includes("pcall(grid.notePermissionChange, reg, farmlandId)")
      && code.includes('grid.markPermissionFault(reg, "OWNERSHIP_PERMISSION_REVISION")');
    for (const h of r.hits) {
      const ownershipAlias = permissionAnchor && h.kind === "identifier"
        && lines[h.line - 1]?.trim() === "local grid = SoilFineGrid";
      if (rel !== "src/grid/SoilApplicationReceipt.lua" && !ownershipAlias) {
        consumers.push(rel + ":" + h.line + " (" + h.kind + ")");
      }
    }
    wired += r.wired.length;
    if (rel === "src/main.lua") mainOrder = r.order;
  }
  return { consumers, errors, wired, scanned, mainOrder };
}

{
  const synth = scanAll([
    { rel: "src/a.lua", code: "local x = 1\n" },
    { rel: "src/b.lua", code: "local FG = SoilFineGrid\n" },
    { rel: MODULE_REL, code: "SoilFineGrid = {}\n" },
    { rel: "src/main.lua", code: 'source(modDirectory .. "' + MODULE_REL + '")\n' },
  ]);
  check(synth.consumers.length === 1 && synth.consumers[0].startsWith("src/b.lua:") && synth.scanned === 3 && synth.wired === 1 && synth.errors.length === 0 && synth.mainOrder && synth.mainOrder.join(",") === MODULE_REL,
    "self-control: the tree scan finds a consumer planted in a synthetic tree, skips only the store itself, counts the main.lua wiring and its load order, and scans every other file",
    "self-control: the tree scan is wrong on a synthetic tree (" + JSON.stringify(synth) + ")");
  const permitted = scanAll([
    { rel: "src/grid/SoilApplicationReceipt.lua", code: "local F = SoilFineGrid\n" },
    { rel: "src/SoilFertilitySystem.lua", code: [
      "function SoilFertilitySystem:onFieldOwnershipChanged(farmlandId)",
      "  local grid = SoilFineGrid",
      "  pcall(grid.notePermissionChange, reg, farmlandId)",
      '  grid.markPermissionFault(reg, "OWNERSHIP_PERMISSION_REVISION")',
      "end", ""].join("\n") },
  ]);
  check(permitted.consumers.length === 0 && permitted.scanned === 2,
    "self-control: the dormant receipt dependency and exact permission-revision alias are the only P2-C allowances",
    "self-control: the P2-C allowances drifted: " + JSON.stringify(permitted));
  const extra = scanAll([{ rel: "src/SoilFertilitySystem.lua", code: [
    "function SoilFertilitySystem:onFieldOwnershipChanged(farmlandId)",
    "  local grid = SoilFineGrid",
    "  pcall(grid.notePermissionChange, reg, farmlandId)",
    '  grid.markPermissionFault(reg, "OWNERSHIP_PERMISSION_REVISION")',
    "end", "local other = SoilFineGrid", ""].join("\n") }]);
  check(extra.consumers.length === 1 && extra.consumers[0].includes("identifier"),
    "self-control: another store reference in the ownership file remains a detected consumer",
    "self-control: an unrelated store reference escaped: " + JSON.stringify(extra));
}

const realScan = scanAll(luaFiles.map((rel) => ({ rel, code: readFileSync(join(ROOT, rel), "utf8") })));
const wiredLines = realScan.wired;
{
  const storeInTree = luaFiles.includes(MODULE_REL) ? 1 : 0;
  check(realScan.scanned === luaFiles.length - storeInTree,
    "the scan covered every Lua file in the tree (" + realScan.scanned + " of " + (luaFiles.length - storeInTree) + ", the store itself excluded)",
    "the scan covered " + realScan.scanned + " files but the tree has " + (luaFiles.length - storeInTree) + " besides the store");
  check(realScan.errors.length === 0, "every scanned file parses, so no file is skipped by a parse error", "files that did not parse (the scan cannot vouch for them): " + realScan.errors.join("; "));
  const integratedProblems = verifyIntegratedConsumers(ROOT, "p2b", realScan.consumers, realScan.mainOrder);
  check(integratedProblems.length === 0,
    "the complete store scan matches the integrated reference counts or the pre-integration zero-consumer rule",
    "integrated store consumer contract changed: " + integratedProblems.join("; "));
}

// -- the store must not depend on Lua 5.3-only library functions -------------------------------
// The Lua half replaces string.pack, string.unpack and string.packsize with raising stubs and
// counts every call (row E6), but a stub cannot catch a capture made at LOAD time, because the
// store module runs before the bar installs them:
//     local pk = string.pack          -- escapes the stub entirely
//     local s = string                -- so does a library ALIAS, and so does every path that reaches one:
//     local pack64 = s.pack           --   _G.string, rawget(_G, "string"), getfenv(0).string,
//                                     --   getmetatable("").__index, a table field, an argument ...
// and a stub cannot see table.move, math.type or the utf8 library at all. So the ban is enforced
// on the SOURCE, on the AST, which is why `unpackIds` and a string literal that happens to spell
// "string.pack" are not hits while `string["pa" .. "ck"]` is.
//
// The rule is FAIL-CLOSED rather than alias-chasing. Following `local s = string` through every
// assignment, argument, return value and table field is a data-flow analysis the AST cannot do
// soundly, so the FIRST link of any alias chain is refused instead:
//   - a library table (string, table, math, coroutine) may appear only as the base of a reference
//     to a member on an explicit allow-list, so `local s = string` and `f(string)` are hits;
//   - the global environment and the functions that reach a global by name (_G, _ENV, getfenv,
//     setfenv, getmetatable, debug, package, require, load, loadstring, dofile, loadfile, module)
//     may not be named at all, which closes _G.string, rawget(_G, "string"), getfenv(0).string and
//     getmetatable("").__index;
//   - utf8 may not be named, and the removed global unpack may not be named, called or captured.
// A reference to an allow-listed FUNCTION may be captured freely: `local floor = math.floor` is the
// ordinary Lua 5.1 idiom and stays legal. An alias of a library TABLE can never be built, so there
// is no second link to follow.
//
// The allow-list is the INTERSECTION of Lua 5.1 (the game) and Lua 5.3 (this test engine), not
// Lua 5.1 alone. A function the game has and the engine lacks (table.getn, math.pow) would pass in
// the game and raise in the bar, so the store must not use it either; it is the same rule that bans
// the removed global unpack in both directions. FIVE_THREE_ONLY records what the allow-list must
// never admit, and a generated control below proves each entry is refused.
//
// One route needs no library name at all: a string VALUE reaches string.pack through its string
// metatable, as ("<d"):pack(1), as ("x").pack, or with no literal in sight:
//     local format = "<d"; local pack64 = format.pack
// In this test engine that last capture is the real function, made at LOAD time, so it escapes the
// Lua half's runtime stubs exactly as `local pk = string.pack` does. The AST has no types, so it cannot
// tell a string-valued variable from an ordinary table, and the rule does not try: a member or index
// access NAMED pack, unpack or packsize is refused on EVERY base (a variable, a literal, a call
// result, a field chain, an index result, a constructor), as a dot, as a colon method call, and as a
// bracket whose key folds statically from string literals and `..` (escapes and long strings decoded).
// The price is that no store field may be named pack, unpack or packsize, as a read, a write or a
// method definition (`function M.pack()`); unpackIds and the like are different identifiers and are
// not hits. A table constructor key (`{ pack = 1 }`) defines a field and does not access one, so it is
// not a hit, but reading it back needs `.pack`, which is.
//
// WHAT THIS DOES NOT DECIDE. A key the AST cannot fold is a DYNAMIC computed key: `value[key]` with a
// variable, `f[string.char(112, 97, 99, 107)]`, `f[table.concat({ "pa", "ck" })]`, a call result.
// A bare `value[key]` is ordinary Lua everywhere, so refusing it would refuse any store, and this scan
// is an AST gate, NOT a general data-flow proof. A computed key into a LIBRARY table is still refused
// (string[?]); a computed key into any other value needs direct production-source review, as does
// everything else this scan cannot see. The runtime stubs in the Lua half stay the second net for
// every call made after load, and the LIMITS list below pins this boundary so the comment cannot
// drift from the scan. FS25 runs Lua 5.1; this test engine is 5.3, so any rule broken means the bar
// and the game disagree about the same file.
const NL = String.fromCharCode(10);
const FIVE_THREE_ONLY = {
  string: ["pack", "unpack", "packsize"],
  table: ["pack", "unpack", "move"],
  math: ["type", "tointeger", "ult", "maxinteger", "mininteger"],
  coroutine: ["close", "isyieldable"],
};
const LIB_ALLOW = {
  string: new Set(["byte", "char", "dump", "find", "format", "gmatch", "gsub", "len", "lower", "match", "rep", "reverse", "sub", "upper"]),
  table: new Set(["concat", "insert", "remove", "sort"]),
  math: new Set(["abs", "acos", "asin", "atan", "ceil", "cos", "deg", "exp", "floor", "fmod", "huge", "log", "max", "min", "modf", "pi", "rad", "random", "randomseed", "sin", "sqrt", "tan"]),
  coroutine: new Set(["create", "resume", "running", "status", "wrap", "yield"]),
};
const REACH_BANNED = new Set(["_G", "_ENV", "getfenv", "setfenv", "getmetatable", "debug", "package", "require", "module", "load", "loadstring", "dofile", "loadfile"]);
const STRING_ONLY_53 = new Set(["pack", "unpack", "packsize"]);

function scanFiveThree(code) {
  let ast;
  try { ast = luaparse.parse(code, { luaVersion: "5.1", comments: false, locations: true }); }
  catch (e) { return { error: String(e.message || e), hits: [] }; }
  const hits = [];
  const add = (kind, node) => hits.push(kind + "@" + (node.loc ? node.loc.start.line : 0));
  walk(ast, (node, stack) => {
    const parent = stack.length ? stack[stack.length - 1] : null;
    if (node.type === "Identifier") {
      // a field name (a.b, { b = 1 }) is not a variable, so only a bare name can be a library or a global
      if (parent && parent.type === "MemberExpression" && parent.identifier === node) return;
      if (parent && parent.type === "TableKeyString" && parent.key === node) return;
      const allow = LIB_ALLOW[node.name];
      if (allow) {
        if (parent && parent.type === "MemberExpression" && parent.base === node) {
          if (!allow.has(parent.identifier.name)) add(node.name + "." + parent.identifier.name, node);
        } else if (parent && parent.type === "IndexExpression" && parent.base === node) {
          // a["b"] form, with the key folded so a concatenation cannot hide it
          const key = foldString(parent.index);
          if (key === null) add(node.name + "[?]", node);
          else if (!allow.has(key)) add(node.name + "[" + key + "]", node);
        } else {
          add("capture(" + node.name + ")", node);
        }
      } else if (node.name === "utf8") {
        add("utf8", node);
      } else if (REACH_BANNED.has(node.name)) {
        add("reach(" + node.name + ")", node);
      } else if (node.name === "unpack") {
        // `unpack` is the 5.1 spelling and was REMOVED in 5.2, so it works in the game and raises
        // here. Banned in both directions, called or captured: the store must behave the same in both engines.
        add(parent && parent.type === "CallExpression" && parent.base === node ? "unpack()" : "unpack", node);
      }
    }
    // the name is refused on EVERY base: without types a string-valued variable looks like any table
    if (node.type === "MemberExpression" && node.identifier && STRING_ONLY_53.has(node.identifier.name)) {
      add((node.indexer === ":" ? ":" : ".") + node.identifier.name, node);
    }
    if (node.type === "IndexExpression") {
      const key = foldString(node.index);
      if (key !== null && STRING_ONLY_53.has(key)) add("[" + key + "]", node);
    }
  }, []);
  return { hits };
}

{
  const POS = [
    ["a call to string.pack", 'local p = string.pack("<d", 1)' + NL, "string.pack"],
    ["a LOAD-TIME capture of string.pack, which the Lua stub cannot catch", "local pk = string.pack" + NL, "string.pack"],
    ["string.unpack", "local a, b = string.unpack(f, s)" + NL, "string.unpack"],
    ["string.packsize", 'local n = string.packsize("<d")' + NL, "string.packsize"],
    ["the index form", 'local p = string["pack"]' + NL, "string[pack]"],
    ["the index form hidden in a concatenation", 'local p = string["pa" .. "ck"]' + NL, "string[pack]"],
    ["table.pack", "local t = table.pack(1, 2)" + NL, "table.pack"],
    ["table.unpack", "local a = table.unpack(t)" + NL, "table.unpack"],
    ["table.move", "table.move(a, 1, 2, 1, b)" + NL, "table.move"],
    ["math.type", 'if math.type(x) == "integer" then end' + NL, "math.type"],
    ["math.tointeger", "local i = math.tointeger(x)" + NL, "math.tointeger"],
    ["the utf8 library", 'local n = utf8.len("a")' + NL, "utf8"],
    ["a call to the removed global unpack", "local a = unpack({ 1, 2 })" + NL, "unpack()"],
    // The alias family. Each of these returned NO hit from the previous rule, which looked only at a
    // member expression whose immediate base was literally string, table, math or coroutine.
    ["a local alias of the string library, then s.pack", "local s = string" + NL + "local pack64 = s.pack" + NL, "capture(string)"],
    ["a local alias through _G, then s.pack", "local s = _G.string" + NL + "local pack64 = s.pack" + NL, "reach(_G)"],
    ["a CHAINED alias: local s = string, local t = s, then t.pack", "local s = string" + NL + "local t = s" + NL + "local pack64 = t.pack" + NL, "capture(string)"],
    ["an alias stored in a table field", "local M = { lib = string }" + NL + "local pk = M.lib.pack" + NL, "capture(string)"],
    ["an alias handed through a function", "local function id(x) return x end" + NL + "local s = id(string)" + NL + "local pk = s.pack" + NL, "capture(string)"],
    ["an alias assigned to an upvalue inside a function", "local s" + NL + "local function init() s = string end" + NL, "capture(string)"],
    ["the math library aliased to reach math.type", "local m = math" + NL + "local ty = m.type" + NL, "capture(math)"],
    ["the table library aliased to reach table.move", "local t = table" + NL + "local mv = t.move" + NL, "capture(table)"],
    ["rawget(_G, ...)", 'local s = rawget(_G, "string")' + NL + "local pack64 = s.pack" + NL, "reach(_G)"],
    ["_G with a string index", 'local s = _G["string"]' + NL, "reach(_G)"],
    ["_G with an index folded from a concatenation", 'local s = _G["str" .. "ing"]' + NL, "reach(_G)"],
    ["getfenv(0)", "local s = getfenv(0).string" + NL, "reach(getfenv)"],
    ["the string metatable", 'local s = getmetatable("").__index' + NL, "reach(getmetatable)"],
    ["package.loaded", "local s = package.loaded.string" + NL, "reach(package)"],
    ["require", 'local s = require("string")' + NL, "reach(require)"],
    ["loadstring", 'local s = loadstring("return string")()' + NL, "reach(loadstring)"],
    ["a computed key into a library", 'local k = "pack"' + NL + "local pk = string[k]" + NL, "string[?]"],
    ["the removed global unpack captured, not called", "local up = unpack" + NL + "local a = up({ 1, 2 })" + NL, "unpack"],
    ["table.getn, which Lua 5.1 has and this engine lacks", "local n = table.getn(t)" + NL, "table.getn"],
    ["math.pow, which Lua 5.1 has and this engine lacks", "local p = math.pow(2, 3)" + NL, "math.pow"],
    ["math.maxinteger, which only 5.3 has", "local big = math.maxinteger" + NL, "math.maxinteger"],
    ["the pack method on a string value", 'local p = ("<d"):pack(1)' + NL, ":pack"],
    ["the unpack method on a string variable", 'local f = "<d"' + NL + "local a = f:unpack(s)" + NL, ":unpack"],
    ["the packsize method on a string value", 'local n = ("<d"):packsize()' + NL, ":packsize"],
    ["a dot index of pack on a string literal", 'local pk = ("x").pack' + NL, ".pack"],
    ["an index of pack on a string literal, folded", 'local pk = ("x")["pa" .. "ck"]' + NL, "[pack]"],
    // The variable-held string family. The previous rule special-cased pack, unpack and packsize only
    // for a method call, a string-literal base or a named library base, so every one of these returned NO hit.
    ["THE EXACT COUNTEREXAMPLE: a variable-held string, then .pack, captured at module load", 'local format = "<d"; local pack64 = format.pack' + NL, ".pack"],
    ["the same counterexample on two lines", 'local format = "<d"' + NL + "local pack64 = format.pack" + NL, ".pack"],
    ["unpack by dot on a variable-held string", 'local f = "<d"' + NL + "local up = f.unpack" + NL, ".unpack"],
    ["packsize by dot on a variable-held string", 'local f = "<d"' + NL + "local ps = f.packsize" + NL, ".packsize"],
    ["pack by colon on a variable-held string", 'local f = "<d"' + NL + "local s = f:pack(1)" + NL, ":pack"],
    ["pack by a bracket on a variable-held string", 'local f = "<d"' + NL + 'local pk = f["pack"]' + NL, "[pack]"],
    ["pack by a concatenated bracket on a variable-held string", 'local f = "<d"' + NL + 'local pk = f["pa" .. "ck"]' + NL, "[pack]"],
    ["unpack by a concatenated bracket on a variable-held string", 'local f = "<d"' + NL + 'local up = f["un" .. "pack"]' + NL, "[unpack]"],
    ["pack on a call result", 'local function g() return "<d" end' + NL + "local pk = g().pack" + NL, ".pack"],
    ["pack on a field of an ordinary table, read and written (the old control that PERMITTED this is reversed)", "local t = {}" + NL + "t.pack = 1" + NL + "local y = t.pack" + NL, ".pack"],
    ["a function DEFINITION named pack, which the scan cannot tell from an access", "local M = {}" + NL + "function M.pack() end" + NL, ".pack"],
    ["a method DEFINITION named unpack", "local M = {}" + NL + "function M:unpack() end" + NL, ":unpack"],
    ["a library name used as a parameter, which shadows the library", "local function f(table) return table end" + NL, "capture(table)"],
  ];
  // every 5.3-only member of every library, generated from the record, so the allow-list cannot re-admit one
  for (const [lib, names] of Object.entries(FIVE_THREE_ONLY)) {
    for (const n of names) POS.push(["the 5.3-only " + lib + "." + n + " (generated)", "local v = " + lib + "." + n + NL, lib + "." + n]);
  }
  // pack, unpack and packsize on EVERY base in EVERY accessor form, generated so no name, base shape or form is left to a hand-written case
  {
    const BS = String.fromCharCode(92);
    const BASES = [
      ["a variable-held string", 'local b = "<d"' + NL, "b"],
      ["an unrelated table", "local b = {}" + NL, "b"],
      ["a string literal", "", '("<d")'],
      ["a call result", 'local function g() return "<d" end' + NL, "g()"],
      ["a field chain", 'local o = { a = { b = "<d" } }' + NL, "o.a.b"],
      ["an index result", 'local o = { "<d" }' + NL, "o[1]"],
      ["a table constructor", "", "({})"],
    ];
    const ACCESS = [
      ["a dot", (e, n) => e + "." + n, (n) => "." + n],
      ["a colon method call", (e, n) => e + ":" + n + "(1)", (n) => ":" + n],
      ["a bracket with the literal key", (e, n) => e + '["' + n + '"]', (n) => "[" + n + "]"],
      ["a bracket with a concatenated key", (e, n) => e + '["' + n.slice(0, 2) + '" .. "' + n.slice(2) + '"]', (n) => "[" + n + "]"],
      ["a bracket with a decimal-escaped key", (e, n) => e + '["' + BS + n.charCodeAt(0) + n.slice(1) + '"]', (n) => "[" + n + "]"],
      ["a bracket with a long-string key", (e, n) => e + "[ [[" + n + "]] ]", (n) => "[" + n + "]"],
    ];
    for (const n of FIVE_THREE_ONLY.string) {
      for (const [baseName, pre, expr] of BASES) {
        for (const [accName, build, want] of ACCESS) {
          POS.push([n + " by " + accName + " on " + baseName + " (generated)", pre + "local r = " + build(expr, n) + NL, want(n)]);
        }
      }
    }
  }
  const NEG = [
    ["the store's own unpackIds", "local function unpackIds(s, w) return s, w end" + NL + 'local x = unpackIds("a", 8)' + NL],
    ["a table constructor key spelled pack, unpack or packsize, which defines a field and does not access one", 'local t = { pack = 1, ["unpack"] = 2, packsize = 3 }' + NL],
    ["fields and keys that merely CONTAIN the names, so the rule is exact-name and not a substring match",
      "local t = {}" + NL + "t.packet = 1" + NL + "t.unpackIds = 2" + NL + "t.repack = 3" + NL + "t.packsizes = 4" + NL +
      'local y = t.packet + t.unpackIds + t.repack + t.packsizes + t["packs"] + t["un" .. "packed"] + t["pack" .. "age"]' + NL],
    ["a string that merely spells string.pack", 'local s = "string.pack is 5.3 only"' + NL],
    ["a local shadowing the name", "local pack = 1" + NL + "local y = pack + 1" + NL],
    ["the 5.1 functions the store really uses", "local c = string.char(65)" + NL + "local b = string.byte(c)" + NL +
      "local f = math.floor(1.5)" + NL + "local r = string.rep(c, 2)" + NL + "local s = table.concat({ c }, c)" + NL],
    ["string.format with an integer conversion, which is legal 5.1", 'local s = string.format("%d", 7)' + NL],
    // Legitimate Lua 5.1 that the fail-closed rule must NOT refuse.
    ["the local-caching idiom for allow-listed functions",
      "local floor = math.floor" + NL + "local concat = table.concat" + NL + "local sfmt = string.format" + NL + "local huge = math.huge" + NL +
      "local n = floor(huge) + #concat({ sfmt('%d', 1) })" + NL],
    ["the other everyday library calls", "local t = {}" + NL + "table.insert(t, 1)" + NL + "table.remove(t)" + NL +
      "table.sort(t, function(a, b) return a < b end)" + NL + "local m = math.max(1, 2) + math.min(1, 2) + math.ceil(1.5) + math.abs(-1) + math.sqrt(4) + math.log(8)" + NL],
    ["string methods called on values", 'local s = ("abc"):upper()' + NL + "local b = s:byte(1)" + NL + "local r = s:rep(2)" + NL + "local u = s:sub(1, 2)" + NL +
      "local f = s:format(1)" + NL + 'local g = s:gsub("a", "b")' + NL + 'local i = s:find("a")' + NL + 'local m = s:match("a")' + NL + "local n = s:len() + #s:lower() + #s:reverse()" + NL],
    ["fields and methods that merely share a library's name",
      "local t = { string = 1, table = 2, math = 3, utf8 = 4 }" + NL + "local y = t.string + t.table + t.math + t.utf8" + NL +
      "local o = {}" + NL + "function o:table() return 1 end" + NL + "local z = o:table()" + NL],
    ["a weak-keyed cache and the plain globals the store really uses",
      'local cache = setmetatable({}, { __mode = "k" })' + NL + 'local ok = pcall(error, "x")' + NL + 'local n = tonumber("5") + select("#", 1, 2)' + NL +
      'local v = rawget(cache, "string")' + NL + "local e = rawequal(cache, cache)" + NL + "for k, w in pairs(cache) do end" + NL +
      'local ty = type(n) == "number" and tostring(n)' + NL],
    ["a comment that spells an alias", "-- local s = string, or _G.string, or getfenv(0)" + NL + "local a = 1" + NL],
    ["a string that spells the reach names", 'local s = "rawget(_G, string) and getmetatable are only text here"' + NL],
  ];
  // every allow-listed member of every library, named directly, as a call and as a captured value
  {
    let all = "";
    for (const [lib, set] of Object.entries(LIB_ALLOW)) for (const n of set) all += "local v_" + lib + "_" + n + " = " + lib + "." + n + NL;
    NEG.push(["every allow-listed member of every library, named directly (generated)", all]);
  }
  const SYNTAX = [
    ["integer division", "local x = 1 // 2" + NL],
    ["a bitwise operator", "local x = 1 & 2" + NL],
    ["a goto", "goto done" + NL + "::done::" + NL],
  ];
  // The documented LIMIT: dynamic computed keys. These are NOT decided by the scan (zero hits is the pinned fact, not an endorsement).
  const LIMITS = [
    ["a key held in a variable", 'local f = "<d"' + NL + 'local k = "pack"' + NL + "local p = f[k]" + NL],
    ["a key built with string.char", 'local f = "<d"' + NL + "local p = f[string.char(112, 97, 99, 107)]" + NL],
    ["a key built with table.concat", 'local f = "<d"' + NL + 'local p = f[table.concat({ "pa", "ck" })]' + NL],
    ["a key returned by a call", 'local f = "<d"' + NL + 'local function name() return "pack" end' + NL + "local p = f[name()]" + NL],
  ];
  const limitBad = [];
  for (const [name, code] of LIMITS) {
    const r = scanFiveThree(code);
    if (r.error) { limitBad.push(name + " did not parse: " + r.error); continue; }
    if (r.hits.length !== 0) limitBad.push(name + " is now flagged " + JSON.stringify(r.hits) + ", so the documented limit is out of date");
  }
  const bad = [];
  for (const [name, code, want] of POS) {
    const r = scanFiveThree(code);
    if (r.error) { bad.push(name + " did not parse: " + r.error); continue; }
    if (!r.hits.some((h) => h.startsWith(want + "@"))) bad.push(name + " was NOT flagged as " + want + " (got " + JSON.stringify(r.hits) + ")");
  }
  for (const [name, code] of NEG) {
    const r = scanFiveThree(code);
    if (r.error) { bad.push(name + " did not parse: " + r.error); continue; }
    if (r.hits.length !== 0) bad.push(name + " was WRONGLY flagged: " + JSON.stringify(r.hits));
  }
  for (const [name, code] of SYNTAX) {
    const r = scanFiveThree(code);
    if (!r.error) bad.push(name + " parsed as Lua 5.1, so the parse rule does not refuse 5.3-only syntax");
  }
  check(bad.length === 0,
    "self-control: the Lua 5.1 dependency scan flags each of the " + POS.length + " banned forms (direct, load-time capture, folded index, local and chained alias, _G, rawget(_G), getfenv, the string metatable, and a dot, colon or statically folded bracket access named pack, unpack or packsize on every base, including the exact variable-held-string counterexample), leaves each of the " + NEG.length + " legitimate Lua 5.1 shapes alone, and refuses each of the " + SYNTAX.length + " pieces of 5.3-only syntax by failing to parse",
    "self-control: the Lua 5.1 dependency scan is wrong: " + bad.join("; "));
  check(limitBad.length === 0,
    "self-control: the documented limit holds as stated: " + LIMITS.length + " dynamic computed-key forms (a variable, string.char, table.concat, a call result) are NOT decided by this AST scan, so a computed key into a non-library value still needs direct production-source review",
    "self-control: the documented limit no longer matches the scan, so the header comment and this list are out of date: " + limitBad.join("; "));
}

const storePresentFor53 = existsSync(join(ROOT, MODULE_REL));
if (!storePresentFor53) {
  console.log("  SKIP  the store is absent, so there is no module to scan for Lua 5.3 dependencies; the controls above ran and the Lua half carries the named red");
} else {
  const r = scanFiveThree(readFileSync(join(ROOT, MODULE_REL), "utf8"));
  check(!r.error,
    MODULE_REL + " parses as Lua 5.1, so it uses no 5.3-only syntax",
    MODULE_REL + " does not parse as Lua 5.1 (it cannot run in the game): " + r.error);
  check(r.hits.length === 0,
    MODULE_REL + " names no library member outside the Lua 5.1 and 5.3 allow-list, captures no library table, reaches no global by name (_G, rawget(_G), getfenv, getmetatable), names no utf8 or removed unpack, and has no dot, colon or statically folded bracket access named pack, unpack or packsize on any base (a dynamic computed key is not decided by this scan and needs direct source review)",
    MODULE_REL + " depends on functions FS25's Lua 5.1 does not have, or captures a library table or the global environment: " + r.hits.join(", "));
}

// -- pairing of the module, the bars and src/main.lua -------------------------------------------
// The one-line state shown in the final summary, from the SAME wired count the pairing judge uses, so an
// UNWIRED or duplicate-wired store is never reported as wired once.
function describeWiring(moduleExists, wired) {
  if (!moduleExists) return wired === 0 ? "absent, main.lua unwired" : "absent, but src/main.lua sources it x" + wired + " (WIRING WITHOUT MODULE)";
  if (wired === 1) return "present, wired once in src/main.lua";
  if (wired === 0) return "present, UNWIRED in src/main.lua";
  return "present, wired " + wired + " times in src/main.lua (DUPLICATE WIRING)";
}

// Pure, so a self-control can drive every state. s = { moduleExists, wired (well-formed wirings of the
// store in src/main.lua), order (top-level source() paths of main.lua in file order), bars (each
// { file, declares }), storeDeps (what the store itself needs first), barDeps (the P2-B bar's load list) }.
function judgePairing(s) {
  const p = [];
  if (!s.moduleExists) {
    if (s.wired !== 0) p.push("WIRING WITHOUT MODULE: src/main.lua sources " + MODULE_REL + " x" + s.wired + " but the file does not exist (the game fails at load)");
    for (const b of s.bars) if (b.declares) p.push(b.file + ": the bar DECLARES the store but the module is ABSENT (absence must be a named red, not a load error)");
    return p;
  }
  if (s.wired === 0) p.push("UNWIRED: the store exists but src/main.lua does not source it, so a bar can be green while the game never loads the store (greening wires main.lua in the same commit)");
  if (s.wired > 1) p.push("DUPLICATE WIRING: src/main.lua sources the store x" + s.wired + " (the module would run twice)");
  for (const b of s.bars) if (!b.declares) p.push(b.file + ": the store EXISTS but the bar does NOT declare it (greening creates the module AND wires every bar load line in one commit)");
  if (s.wired === 1) {
    const at = s.order.indexOf(MODULE_REL);
    for (const d of s.storeDeps) {
      const i = s.order.indexOf(d);
      if (i < 0) p.push("ORDER: src/main.lua never sources " + d + ", which the store needs");
      else if (i > at) p.push("ORDER: src/main.lua sources " + d + " AFTER the store, which needs it first");
    }
    for (const d of s.barDeps) {
      if (d === MODULE_REL) continue;
      const i = s.order.indexOf(d);
      if (i > at) p.push("ORDER: src/main.lua sources " + d + " AFTER the store (the bars load it first)");
    }
  }
  return p;
}

{
  const LG = "src/utils/Logger.lua";
  const CN = "src/config/Constants.lua";
  const AD = "src/config/AuthorityDisposition.lua";
  const bars = (declares) => ["a_test.lua", "b_test.lua", "c_test.lua"].map((file) => ({ file, declares }));
  const good = { moduleExists: true, wired: 1, order: [LG, CN, MODULE_REL], bars: bars(true), storeDeps: [LG, CN], barDeps: [LG, CN, AD, MODULE_REL] };
  const absent = { moduleExists: false, wired: 0, order: [LG, CN], bars: bars(false), storeDeps: [LG, CN], barDeps: [LG, CN, AD] };
  const states = [
    ["store absent, no wiring, no bar declares it (today's red state)", absent, 0, ""],
    ["store present, bars declare it, main.lua wires it once in order (the greening state)", good, 0, ""],
    ["store present with its AuthorityDisposition dependency sourced BEFORE it", { ...good, order: [LG, CN, AD, MODULE_REL] }, 0, ""],
    ["store present, bars green, main.lua UNWIRED", { ...good, wired: 0, order: [LG, CN] }, 1, "UNWIRED"],
    ["store present, wired twice", { ...good, wired: 2, order: [LG, CN, MODULE_REL, MODULE_REL] }, 1, "DUPLICATE"],
    ["store wired before the Constants it needs", { ...good, order: [LG, MODULE_REL, CN] }, 1, "ORDER"],
    ["store wired but main.lua never sources a dependency", { ...good, order: [LG, MODULE_REL] }, 1, "ORDER"],
    ["store wired before AuthorityDisposition, which the bars load first", { ...good, order: [LG, CN, MODULE_REL, AD] }, 1, "ORDER"],
    ["store wired before a dependency only the store itself declares", { ...good, storeDeps: [LG, CN, "src/x/Extra.lua"], order: [LG, CN, MODULE_REL, "src/x/Extra.lua"] }, 1, "which needs it first"],
    ["store present, one bar does not declare it", { ...good, bars: [...bars(true).slice(0, 2), { file: "c_test.lua", declares: false }] }, 1, "does NOT declare"],
    ["store absent but main.lua wires it", { ...absent, wired: 1, order: [LG, CN, MODULE_REL] }, 1, "WIRING WITHOUT MODULE"],
    ["store absent but a bar declares it", { ...absent, bars: [...bars(false).slice(0, 2), { file: "c_test.lua", declares: true }] }, 1, "ABSENT"],
  ];
  let bad = [];
  for (const [name, s, wantCount, wantText] of states) {
    const got = judgePairing(s);
    const okCount = wantCount === 0 ? got.length === 0 : got.length >= 1 && got.some((x) => x.includes(wantText));
    if (!okCount) bad.push(name + " -> " + JSON.stringify(got));
  }
  check(bad.length === 0,
    "self-control: the pairing judge allows the two coherent states (absent and fully wired) and refuses each of the " + states.filter((x) => x[2] === 1).length + " incoherent ones (unwired, duplicate, wrong order, missing dependency, a bar out of step, wiring without the module)",
    "self-control: the pairing judge is wrong for: " + bad.join("; "));
}

{
  const states = [
    ["present and wired once", true, 1, "present, wired once in src/main.lua"],
    ["present and UNWIRED", true, 0, "present, UNWIRED in src/main.lua"],
    ["present and wired twice", true, 2, "present, wired 2 times in src/main.lua (DUPLICATE WIRING)"],
    ["absent and unwired", false, 0, "absent, main.lua unwired"],
    ["absent but wired", false, 1, "absent, but src/main.lua sources it x1 (WIRING WITHOUT MODULE)"],
  ];
  const bad = [];
  for (const [name, exists, wired, want] of states) {
    const got = describeWiring(exists, wired);
    if (got !== want) bad.push(name + " -> " + JSON.stringify(got));
    if (got.includes("wired once") && !(exists && wired === 1)) bad.push(name + " is reported as wired once");
  }
  check(bad.length === 0,
    "self-control: the final summary says wired once only for a present store wired exactly once, and names UNWIRED, DUPLICATE WIRING and WIRING WITHOUT MODULE as such",
    "self-control: the final summary misreports the wiring: " + bad.join("; "));
}

const moduleExists = existsSync(join(ROOT, MODULE_REL));
const loadLinesOf = (text) => {
  const out = [];
  for (const m of text.matchAll(/^--!load:\s*(.*)$/gm)) for (const p of m[1].split(",")) out.push(p.trim());
  return out;
};
const BARS = [
  ...ADOPTED.map((a) => a.file),
  P2B_BAR_NAME,
];
const barLoads = {};
for (const file of BARS) {
  const full = join(ROOT, LUA_DIR, file);
  if (!existsSync(full)) { fail(file + " is missing from " + LUA_DIR); continue; }
  barLoads[file] = loadLinesOf(readFileSync(full, "utf8"));
}
{
  const present = BARS.filter((f) => barLoads[f]);
  const problems = judgePairing({
    moduleExists,
    wired: realScan.wired,
    order: realScan.mainOrder || [],
    bars: present.map((file) => ({ file, declares: barLoads[file].includes(MODULE_REL) })),
    storeDeps: barLoads[ADOPTED[0].file] ? barLoads[ADOPTED[0].file].filter((d) => d !== MODULE_REL) : [],
    barDeps: barLoads[P2B_BAR_NAME] || [],
  });
  check(realScan.mainOrder !== null, "src/main.lua was scanned and its load order read (" + (realScan.mainOrder || []).length + " top-level source() calls)", "src/main.lua was not scanned, so the wiring cannot be judged");
  if (problems.length === 0) {
    pass(moduleExists
      ? "the store exists, all " + present.length + " named bars load it, and src/main.lua sources it exactly once, in load order (wiring is not a gameplay consumer)"
      : "the store is absent: no named bar declares it (absence is a named red) and src/main.lua has zero wiring");
  } else {
    for (const m of problems) fail(m);
  }
}

// -- provenance of the adopted bars ------------------------------------------------------------
for (const spec of ADOPTED) {
  const full = join(ROOT, LUA_DIR, spec.file);
  if (!existsSync(full)) { fail(spec.file + " is missing, so its adoption cannot be verified"); continue; }
  const r = reverseAdoption(readFileSync(full, "utf8"), spec, HEADER);
  check(r.ok, spec.file + ": reversing the " + spec.edits.length + " declared edits gives the pinned origin hash " + spec.originSha256.slice(0, 12) + "... (load line " + r.loadLine + ")",
    spec.file + ": adoption not verified: " + r.why);
}

// -- the bar still selects everything it should ------------------------------------------------
{
  const all = existsSync(join(ROOT, LUA_DIR)) ? readdirSync(join(ROOT, LUA_DIR)).filter((n) => n.endsWith("_test.lua")) : [];
  const selected = all.filter((n) => readFileSync(join(ROOT, LUA_DIR, n), "utf8").includes(SELECTOR));
  const want = [...BARS, P2A_BAR_NAME];
  const missing = want.filter((n) => !selected.includes(n));
  check(missing.length === 0,
    "the runner's --loads " + SELECTOR + " selection still reaches all " + want.length + " bars (the two adopted Phase 1 bars, the P2-A bar and the P2-B bar)",
    "bars that --loads " + SELECTOR + " no longer selects: " + missing.join(", "));
}

// -- the two named composites select the intended, independent Lua sets -------------------------
// Pure judge first (driven by self-controls), then the real composites are asked what they would run.
function judgeSelection(s) {
  const p = [];
  const dup = (xs) => xs.length !== new Set(xs).size;
  if (s.p2a.length === 0 || s.p2b.length === 0 || s.p2aFull.length === 0) p.push("a selection came back empty");
  if (dup(s.p2a) || dup(s.p2b)) p.push("a selection lists a file twice");
  for (const b of BARS) {
    if (s.p2a.includes(b)) p.push("run-p2a.mjs selects " + b + " (the P2-A composite would go red for a store its slice never asked for)");
    if (!s.p2b.includes(b)) p.push("run-p2b.mjs does not select " + b);
  }
  if (!s.p2a.includes(P2A_BAR_NAME)) p.push("run-p2a.mjs does not select the P2-A authority bar");
  if (!s.p2b.includes(P2A_BAR_NAME)) p.push("run-p2b.mjs does not select the P2-A authority bar (it is the broader composite)");
  const dropped = s.p2aFull.filter((f) => !s.p2a.includes(f));
  const extra = s.p2a.filter((f) => !s.p2aFull.includes(f));
  if (dropped.length !== 1 || dropped[0] !== P2B_BAR_NAME) p.push("the P2-A selection must be the plain --loads SoilValueMaps selection minus exactly " + P2B_BAR_NAME + "; it drops [" + dropped.join(", ") + "]");
  if (extra.length) p.push("the P2-A selection adds files the plain selection does not: " + extra.join(", "));
  if (s.p2a.length === s.p2b.length && s.p2a.every((f) => s.p2b.includes(f))) p.push("the two composites select the same set");
  return p;
}

{
  const common = ["c1_test.lua", "c2_test.lua", P2A_BAR_NAME];
  const full = [...common, P2B_BAR_NAME];
  const p2a = common;
  const p2b = [...BARS, P2A_BAR_NAME];
  const states = [
    ["the intended sets", { p2a, p2b, p2aFull: full }, 0, ""],
    ["P2-A still pulls the P2-B bar in (no exclusion)", { p2a: full, p2b, p2aFull: full }, 1, "selects " + P2B_BAR_NAME],
    ["P2-A pulls an adopted Phase 1 bar in", { p2a: [...common, BARS[0]], p2b, p2aFull: [...full, BARS[0]] }, 1, "selects " + BARS[0]],
    ["P2-A exclusion too wide (drops the P2-A bar as well)", { p2a: ["c1_test.lua", "c2_test.lua"], p2b, p2aFull: full }, 1, "P2-A authority bar"],
    ["P2-A selection drifts (adds a file the plain selection lacks)", { p2a: [...common, "extra_test.lua"], p2b, p2aFull: full }, 1, "adds files"],
    ["P2-B composite loses the P2-B bar", { p2a, p2b: p2b.filter((f) => f !== P2B_BAR_NAME), p2aFull: full }, 1, "does not select " + P2B_BAR_NAME],
    ["the two composites select the same set", { p2a, p2b: p2a, p2aFull: full }, 1, "same set"],
    ["an empty selection", { p2a: [], p2b, p2aFull: full }, 1, "empty"],
  ];
  let bad = [];
  for (const [name, s, wantCount, wantText] of states) {
    const got = judgeSelection(s);
    const ok = wantCount === 0 ? got.length === 0 : got.some((x) => x.includes(wantText));
    if (!ok) bad.push(name + " -> " + JSON.stringify(got));
  }
  check(bad.length === 0,
    "self-control: the selection judge allows the intended independent sets and refuses each of the " + states.filter((x) => x[2] === 1).length + " drifted ones",
    "self-control: the selection judge is wrong for: " + bad.join("; "));
}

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
  const full = list([join(HERE, "run-tests.mjs"), "--loads", "src/maps/SoilValueMaps.lua", "--list-selection"]);
  const err = [p2a, p2b, full].filter((x) => x.error).map((x) => x.error);
  if (err.length) {
    fail("the composites could not report their selection: " + err.join(" | "));
  } else {
    const problems = judgeSelection({ p2a: p2a.files, p2b: p2b.files, p2aFull: full.files });
    check(problems.length === 0,
      "run-p2a.mjs selects the accepted P2-A set (" + p2a.files.length + " files: every test reaching SoilValueMaps minus the P2-B bar) and run-p2b.mjs the broader P2-B set (" + p2b.files.length + " files): independent, as intended",
      "composite selection is not the intended independent sets: " + problems.join("; "));
  }
}

console.log("\nP2-B store gate: " + (failures === 0 ? "PASS" : "FAIL (" + failures + ")") +
  " - store module " + describeWiring(moduleExists, realScan.wired) + "; the Lua half carries the named reds");
process.exit(failures === 0 ? 0 : 1);
