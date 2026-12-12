"""Mutation battery for material wetness reading the Weather Guard day read (WG #12 / #13).

One bar: SF-WG12-material_wetness_day_read_test.lua, through a filtered copy of run-tests.mjs written
beside the runner and deleted in `finally`. One mutant at a time; each anchor must occur exactly once,
the mutation must change the file, and the file is restored by hash after each mutant and in `finally`.
"""
import hashlib
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
BARS = ["SF-WG12-material_wetness_day_read_test.lua"]
RUNNER = os.path.join(HERE, "run-tests.mjs")
SEL = os.path.join(HERE, "run-mut-sfwg12.mjs")
ANCHOR = "let testFiles = allTestFiles;"
MW = "src/MaterialWetness.lua"

MUTANTS = [
    ("M1 the day read is never used (old getEffectiveRain read)", MW,
     'if type(wg.getForecastDayRain) == "function" then',
     'if false and type(wg.getForecastDayRain) == "function" then'),
    ("M2 the day read asks for tomorrow", MW,
     "wg:getForecastDayRain(0)", "wg:getForecastDayRain(1)"),
    ("M3 a nil day read falls back to getEffectiveRain (fill back in)", MW,
     'if not ok or type(day) ~= "table" then return nil end',
     'if not ok or type(day) ~= "table" then return wg.getEffectiveRain and wg:getEffectiveRain(0) or nil end'),
    ("M4 an erroring day read is not caught", MW,
     "local ok, day = pcall(function() return wg:getForecastDayRain(0) end)",
     "local ok, day = true, wg:getForecastDayRain(0)"),
    ("M5 rainHours is ignored (sub-threshold scale wets)", MW,
     "or hours <= 0 then return nil end", "then return (scale ~= nil and scale > 0) and { rainScale = scale, isRaining = true } or nil end"),
    ("M6 rainHours must be above 1 hour", MW,
     "or hours <= 0 then return nil end", "or hours <= 1 then return nil end"),
    ("M7 the scale is replaced by a fixed 1", MW,
     "return { rainScale = scale, isRaining = true }", "return { rainScale = 1, isRaining = true }"),
    ("M8 the scale is halved", MW,
     "return { rainScale = scale, isRaining = true }", "return { rainScale = scale * 0.5, isRaining = true }"),
    ("M9 a partly covered day is dropped", MW,
     "local hours = tonumber(day.rainHours)",
     "local hours = (tonumber(day.coveredHours) or 24) < 24 and 0 or tonumber(day.rainHours)"),
    ("M10 rain is read from rainHours as the scale", MW,
     "local scale = tonumber(day.rainScale)", "local scale = tonumber(day.rainHours)"),
    ("M11 an unreadable scale reads as a full rain day", MW,
     "local scale = tonumber(day.rainScale)", "local scale = tonumber(day.rainScale) or 1"),
    ("M12 the fallback for an older Weather Guard is removed", MW,
     "    if wg.getEffectiveRain == nil then return nil end\n    local ok, rain",
     "    do return nil end\n    local ok, rain"),
    ("M13 the day read is asked on every settled day, not only today", MW,
     "        rain = self:readRainToday()\n    end\n",
     "    end\n    rain = self:readRainToday()\n"),
]


def sha(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def run_bars():
    r = subprocess.run(["node", os.path.basename(SEL)], cwd=HERE, capture_output=True, text=True, timeout=110)
    out = (r.stdout or "") + (r.stderr or "")
    tail = [ln for ln in out.splitlines() if ln.strip()][-1:] or [""]
    return r.returncode, tail[0]


def main():
    p = os.path.join(ROOT, MW)
    base = sha(p)
    orig = open(p, "rb").read()
    src_runner = open(RUNNER, encoding="utf-8").read()
    assert src_runner.count(ANCHOR) == 1, "runner anchor missing"
    open(SEL, "w", encoding="utf-8", newline="\n").write(
        src_runner.replace(ANCHOR, "let testFiles = allTestFiles.filter((f) => %s.includes(f));" % json.dumps(BARS)))
    survived = []
    try:
        rc, tail = run_bars()
        print("BASE   rc=%d  %s" % (rc, tail))
        assert rc == 0, "the bar is not green on the head; no battery"
        for name, f, old, new in MUTANTS:
            text = orig.decode("utf-8")
            assert text.count(old) == 1, "%s: anchor found %d times" % (name, text.count(old))
            mutated = text.replace(old, new)
            assert mutated != text
            open(p, "wb").write(mutated.encode("utf-8"))
            landed = sha(p) != base
            rc, tail = run_bars()
            open(p, "wb").write(orig)
            assert sha(p) == base, "restore failed after %s" % name
            print("%s %s  landed=%s  %s" % ("KILLED  " if rc != 0 else "SURVIVED", name, landed, tail))
            if rc == 0:
                survived.append(name)
    finally:
        open(p, "wb").write(orig)
        if os.path.exists(SEL):
            os.remove(SEL)
        print("file restored to base hash: %s" % (sha(p) == base))
    print("killed %d, survived %d of %d" % (len(MUTANTS) - len(survived), len(survived), len(MUTANTS)))
    for s in survived:
        print("  SURVIVOR:", s)
    sys.exit(1 if survived else 0)


main()
