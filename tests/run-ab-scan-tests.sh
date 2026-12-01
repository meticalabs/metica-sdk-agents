#!/bin/bash
# run-ab-scan-tests.sh - checks scripts/ab-assignment-scan.sh verdicts on a studio-wrapper fixture before and after its SetUserId fix.
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
echo "== ab-assignment scan =="
python3 - "$REPO" <<'PY'
import json, subprocess, sys
repo = sys.argv[1]
def scan(side):
    out = subprocess.run(["bash", f"{repo}/scripts/ab-assignment-scan.sh", f"{repo}/tests/fixtures/ab-scan/{side}"],
                         check=True, capture_output=True, text=True).stdout
    return json.loads(out)
failures = 0
def check(label, actual, expected):
    global failures
    ok = actual == expected; failures += not ok
    print(f"  {'PASS' if ok else 'FAIL'}  {label}" + ("" if ok else f" (got {actual!r}, want {expected!r})"))
before, after = scan("before"), scan("after")
check("missing SetUserId is a FAIL verdict", [v["rule"] for v in before["verdicts"]], ["ab_assignment_user_id_known"])
check("verdict cites the wrapper MAX init", before["verdicts"][0]["sites"], "Library/PackageCache/com.northwind.adkit@5f2c91e0b7aa/Runtime/AdKit.cs:25")
check("fixed side has no verdicts", after["verdicts"], [])
check("fixed side asks the model about call order", len(after["for_the_model"]), 1)
check("wrapper hits are owned by the wrapper", {h["owner"] for h in before["hits"] if h["file"].startswith("Library/")}, {"wrapper:com.northwind.adkit"})
sys.exit(1 if failures else 0)
PY
