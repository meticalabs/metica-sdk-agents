#!/bin/bash
# run-ab-scan-tests.sh - checks scripts/ab-assignment-scan.sh verdicts, questions and hits on fixtures.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
SCAN="$REPO/scripts/ab-assignment-scan.sh"
FIX="$SCRIPT_DIR/fixtures/ab-scan"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fails=0

check() {
  if eval "$2"; then echo "  ok    $1"; else echo "  FAIL  $1"; fails=$((fails + 1)); fi
}
flat() { tr -d '\n' < "$1" | tr -s ' '; }

echo "== ab-assignment scan =="

bash "$SCAN" "$FIX/before" > "$WORK/before.json"
bash "$SCAN" "$FIX/after" > "$WORK/after.json"
check "missing SetUserId is a FAIL verdict citing the wrapper MAX init" \
  'flat "$WORK/before.json" | grep -q "\"rule\": \"ab_assignment_user_id_known\", \"level\": \"FAIL\", \"reason\": \"[^\"]*\", \"sites\": \"Library/PackageCache/com.northwind.adkit@5f2c91e0b7aa/Runtime/AdKit.cs:25\""'
check "wrapper hits are owned by the wrapper" \
  'grep -q "\"owner\": \"wrapper:com.northwind.adkit\"" "$WORK/before.json"'
check "fixed version has no verdicts" \
  'flat "$WORK/after.json" | grep -q "\"verdicts\": \[ \]"'
check "fixed version asks the model about call order" \
  'grep -q "Does MaxSdk.SetUserId (Assets/Game/Scripts/AdsManager.cs:46) run before" "$WORK/after.json"'

mkdir -p "$WORK/My Game (1)"
cp -R "$FIX/edge/." "$WORK/My Game (1)/"
bash "$SCAN" "$WORK/My Game (1)" > "$WORK/edge.json"
check "a project path with regex characters gives relative files" \
  'grep -q "\"file\": \"Assets/Game/Boot.cs\"" "$WORK/edge.json"'
check "expression-bodied Initialize and SetUserId count as calls" \
  'flat "$WORK/edge.json" | grep -q "\"verdicts\": \[ \]"'
check "a space before the parenthesis still finds MaxSdk.InitializeSdk" \
  'grep -q "\"max_init\"" "$WORK/edge.json"'
check "a non-ad banner-like call is a question, not a verdict" \
  'grep -q "Are these ad banners or MRecs (Assets/Game/Boot.cs:23)" "$WORK/edge.json"'
check "PromoBanner.Show is not a banner hit" \
  '! grep -q "PromoBanner" "$WORK/edge.json"'
check "Assets/Samples hits are owned by the sample and give no verdict" \
  'grep -q "\"owner\": \"sample\"" "$WORK/edge.json"'
check "a copied package source folder is skipped" \
  '! grep -q "Assets/ABAssignment/" "$WORK/edge.json"'
check "comment lines are skipped" \
  '! grep -q "comment only" "$WORK/edge.json"'

bash "$SCAN" "$WORK/missing" > /dev/null 2>&1
check "a missing project exits 2" '[ $? -eq 2 ]'

echo
[ "$fails" -eq 0 ] && { echo "ab-scan: all passed"; exit 0; }
echo "ab-scan: $fails failed"
exit 1
