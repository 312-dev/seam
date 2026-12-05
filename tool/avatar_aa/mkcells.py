"""Cell rectangles of the AA lab's static page (avatar_aa_lab.dart layout:
top 64, left 56, row 88, sizes 72/48/32 letters then photos, 8 dp gaps),
in device px. Logcat truncates the app's own AA_CELLS line, so the layout is
recomputed here and checked against the part of that line that survives."""
import json, sys
dpr = float(sys.argv[1]) if len(sys.argv) > 1 else 2.625
cells = {}
for row, v in enumerate(["V0", "V0c", "V1", "V2", "V2b", "V3", "V5"]):
    x = 56.0
    for kind in ("letter", "photo"):
        for s in (72.0, 48.0, 32.0):
            cells[f"{v}-{kind}-{int(s)}"] = [x * dpr, (64 + row * 88) * dpr, s * dpr]
            x += s + 8
print(json.dumps({"dpr": dpr, "cells": cells}))
