# FS25_SoilFertilizer self-test suite

Offline checks that run on Node.js (no game, no admin, no Lua install). The whole
`tools/` directory is excluded from the mod zip by `build.py`, so none of this ships.

## Run it

```bash
bash tools/test/run.sh            # syntax + lint + logic tests (installs deps on first run)
# or, from tools/test/:
npm install                       # once
npm run all                       # everything
npm run syntax                    # Lua 5.1 parse check only
npm run lint                      # FS25 footgun lint only
npm test                          # logic tests only
node run-tests.mjs --loads src/X.lua   # only the logic tests that can reach src/X.lua
node loads-selection-bar.mjs           # the bar for --loads itself
```

`--loads` is for mutation batteries (Tyson's ruling, 2026-09-30): each mutant runs
only against the test files that can see the file it mutates. A test is selected
when its own text names the path (its `--!load` or `--!text` list, or a hand
`loadfile`), and a test that loads `src/main.lua` is always selected. Every test
file runs in its own Lua state, so no other test can see the file. The whole suite
still runs once, green, on the head.

The path is taken relative to the repo root and matched the way the tests spell
it, so `./src/X.lua`, an absolute path in the repo and, on Windows, a different
letter case all select what `src/X.lua` selects. A path outside the repo, or one
that is not a file, is refused. Every `--loads` run first checks the rule the
selection rests on: no `src/` file other than `src/main.lua` loads another
(`source`, `loadfile`, `dofile`, `loadstring` or `require`, called or aliased,
directly or through `_G`, `getfenv(...)` or a local holding one). If one does,
`--loads` fails and names it; run the whole suite instead. A name built at run
time, or an environment passed in as a parameter or a table field, is beyond this
static check.

Each command exits non-zero on failure, so it's CI/pre-commit friendly.

## Wire it into your workflow

- **Validation suite:** `tools/run_all_checks.bat` runs the PowerShell static analysis *and* this suite, then summarises both.
- **Git pre-commit hook (opt-in):** `bash tools/test/install-hooks.sh` installs a hook that runs `npm run check` (syntax + lint) whenever a `.lua` file is staged. Skip once with `git commit --no-verify`; remove with `rm "$(git rev-parse --git-path hooks)/pre-commit"`.

## What it covers

| Layer | Tool | Catches |
|-------|------|---------|
| **Syntax** | `syntax-check.mjs` (`luaparse`, pinned to Lua 5.1) | Parse errors and 5.2+-only constructs (`goto`, `::labels::`) that make the mod fail to load in-game with no message. Runs over every `src/**/*.lua`. |
| **Lint** | `lint.mjs` | FS25-sandbox footguns that *parse* fine but break at runtime - `os.time` / `os.date` / `os.clock`, etc. (see CLAUDE.md "What DOESN'T Work"). |
| **Logic** | `run-tests.mjs` (`fengari` Lua VM) | Behavioural regressions in pure logic - coverage math, fertilizer profiles, nutrient/burn formulas - by loading the real `src` modules against a mocked FS25 environment and asserting. |

The FieldSentry backend ships two of these logic suites, both against pure Lua mocks:

- `fieldsentry_test.lua` - Phase 1: the status/reason API, the manual blacklist, the
  persistence round-trip, and the freeze gate inside `_processOneDailyField`.
- `fieldsentry_phase2_test.lua` - Phase 2 (#654): the contract provider registry and
  unified gate, fail-closed handling of malformed/crashing providers, the favor-tier
  exemption + hinting engine, retroactive nutrient reconciliation (idempotent per
  contract sequence), persistence with schema versioning + v1→v2 migration, and the
  multiplayer FIFO mask sync.
- `fieldsentry_phase3_test.lua` - Phase 3 (#651): the meadow toggle API + persistence and
  the grassland daily profile (regrowth, slow pH drift, pressure shedding) plus the
  daily-loop routing that sends a flagged field down the meadow path.
- `fieldsentry_phase4_test.lua` - Phase 4 (#651): deco / fake-field classification - the
  author/player hint, the injected detector hook (fail-safe), rule order (structural
  before classification), persistence, and reuse of the FR5 mask broadcast.

## Writing a logic test

Add `tools/test/lua/<name>_test.lua`. Declare which real source files to load with a
header comment, then assert with the `T` helpers:

```lua
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/SoilFertilitySystem.lua

local sys = setmetatable({ fieldData = { [1] = { fieldArea = 2.0 } } },
                         { __index = SoilFertilitySystem })
sys:trackSprayerCoverage(1, 100, "FERTILIZER", true)
T.ok("coverage advanced", sys.fieldData[1].sessionCoverageFraction > 0)
```

`T.ok(name, cond)`, `T.eq(name, got, want)`, `T.near(name, got, want, tol)`.

The runner builds one Lua program - `prelude.lua` (engine mock + `T` framework) + the
declared `src` files + your test - and runs it in a fresh fengari state. Load order
matters: declare deps in the same order `src/main.lua` loads them (Logger → Constants →
systems). Construct `self` with `setmetatable({…}, { __index = SoilFertilitySystem })`
and call methods directly so you skip `.new()` (which pulls in the live game). Extend
`prelude.lua` when a function under test reaches for more of the engine.

Each declared file (src and the tools/test/lua models) is wrapped in its own `do ... end` block, as the engine loads each
file as its own chunk: a file's top-level `local`s do not count against the 200-local limit
of the joined program and are not visible to later files or to the test. Globals and shared
module tables behave as before. A test that needs a `src` local must read it through a
global the file already exposes.

## Limits (the "1/10" that still needs a human)

Rendering/HUD layout, real density-map C++ calls, multiplayer-over-the-wire sync, and
GIANTS-engine behaviour can't run here - those still need an in-game test. fengari is
Lua 5.3, so the *syntax* gate is the authoritative 5.1 check; logic tests target
dialect-agnostic math.
