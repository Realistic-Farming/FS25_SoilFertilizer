# #1289 card buttons: does the bar catch the versions that would ship it wrong?
#
#   M1  buttons always shown              they show with no field selected
#   M2  Field Detail opens the planner    the wrong dialog behind the button
#   M3  nil field guard dropped           a click with no field opens a dialog on nil
#   M4  raw English instead of page tr    the label skips the page translator
#   M5  footer gets the buttons back      the shared footer changes again
#   M6  paint call dropped from refresh   the buttons never show
#   M7  XML onClick name wrong            the click finds no method
#   M8  planner opens on a fixed field    not the selected field
#
# Every edit asserts it LANDED by exact occurrence count; restore is proved by sha256.
# "DID NOT APPLY" never counts as a kill. Run from the repo root: python3 tools/test/mutate_sf1289_card_buttons.py
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)
PANEL = "src/ui/RfPdaSoilPanel.lua"
PAGE = "src/ui/RfPdaMenuPage.lua"
XML = "xml/gui/RfPdaMenuPage.xml"

MUTATIONS = [
 ("M1-always-shown", PANEL, [("    local shown = fieldId ~= nil\n", "    local shown = true\n", 1)]),
 ("M2-detail-opens-planner", PANEL, [('RfPdaSoilPanel.soilDialog("rfSoilFieldDetailDialog", "SoilFieldDetailDialog")', 'RfPdaSoilPanel.soilDialog("rfRotationPlannerDialog", "RotationPlannerDialog")', 1)]),
 ("M3-nil-guard-dropped", PANEL, [("function RfPdaSoilPanel.openFieldDetail(fieldId)\n    if fieldId == nil then return false end\n", "function RfPdaSoilPanel.openFieldDetail(fieldId)\n", 1)]),
 ("M4-raw-english", PANEL, [('btn:setText(tr(key, fallback))', 'btn:setText(fallback)', 1)]),
 ("M5-footer-buttons-back", PAGE, [("self.menuButtonInfo = { self.btnBack, self.btnHelp }", "self.menuButtonInfo = { self.btnBack, self.btnHelp, self.btnFieldDetail, self.btnRotationPlanner }", 1)]),
 ("M6-paint-call-dropped", PANEL, [("    if type(RfPdaSoilPanel.refreshCardButtons) == \"function\" then", "    if false then", 1)]),
 ("M7-xml-onclick-wrong", XML, [('onClick="onClickSoilRotationPlanner"', 'onClick="onClickSoilRotationPlannerX"', 1)]),
 ("M8-planner-fixed-field", PANEL, [("    dlg.show(fieldId)\n    return true\nend\n\n--- Text and visibility", "    dlg.show(1)\n    return true\nend\n\n--- Text and visibility", 1)]),
]

def sha(path): return hashlib.sha256(open(path, "rb").read()).hexdigest()
def run():
    r = subprocess.run(["node", "tools/test/run-tests.mjs", "--loads", PANEL], cwd=ROOT, capture_output=True, text=True)
    return r.returncode, r.stdout
def main():
    want = sys.argv[1:]
    killed = total = 0
    for name, rel, edits in MUTATIONS:
        if want and not any(name.startswith(w) for w in want): continue
        path = p(rel); orig = open(path).read(); h = sha(path)
        new = orig
        ok = True
        for old, rep, n in edits:
            if new.count(old) != n: ok = False; break
            new = new.replace(old, rep)
        if not ok:
            print(name, "DID NOT APPLY"); continue
        total += 1
        open(path, "w").write(new)
        try:
            code, out = run()
        finally:
            open(path, "w").write(orig)
        assert sha(path) == h, "restore failed " + name
        hit = [l for l in out.splitlines() if "SF-1289" in l and l.startswith("✗")]
        if hit: killed += 1; print(name, "KILLED")
        else: print(name, "SURVIVED")
    print("killed %d/%d" % (killed, total))
    sys.exit(0 if killed == total else 1)
main()
