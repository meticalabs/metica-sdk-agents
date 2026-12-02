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
has() { grep -qF -- "$2" "$1"; }
verdict_count() { grep -c '"rule":' "$1"; }
question_count() { grep -c '^    "' "$1"; }

echo "== ab-assignment scan =="

bash "$SCAN" "$FIX/before" > "$WORK/before.json"
bash "$SCAN" "$FIX/after" > "$WORK/after.json"
check "missing SetUserId is a FAIL verdict citing the wrapper MAX init" \
  'flat "$WORK/before.json" | grep -q "\"rule\": \"ab_assignment_user_id_known\", \"level\": \"FAIL\", \"reason\": \"[^\"]*\", \"sites\": \"Library/PackageCache/com.northwind.adkit@5f2c91e0b7aa/Runtime/AdKit.cs:25\""'
check "missing SetUserId is the only verdict" '[ "$(verdict_count "$WORK/before.json")" -eq 1 ]'
check "wrapper hits are owned by the wrapper" \
  'has "$WORK/before.json" "\"owner\": \"wrapper:com.northwind.adkit\""'
check "fixed version has no verdicts" '[ "$(verdict_count "$WORK/after.json")" -eq 0 ]'
check "fixed version asks the model one question, about call order" \
  '[ "$(question_count "$WORK/after.json")" -eq 1 ] && has "$WORK/after.json" "Does MaxSdk.SetUserId (Assets/Game/Scripts/AdsManager.cs:46) run before"'

check "a project with every manifest package on disk has no unscanned-package question" \
  '! has "$WORK/before.json" "the scan did not read them"'

cp -R "$FIX/before" "$WORK/unfetched"
mkdir -p "$WORK/unfetched/Packages/StudioEmbedded"
printf '{\n  "name": "com.studio.embedded",\n  "version": "1.0.0"\n}\n' > "$WORK/unfetched/Packages/StudioEmbedded/package.json"
sed -i.bak 's|"com.northwind.adkit": |"com.studio.missing": "1.0.0",\
    "com.studio.local": "file:../../Local/com.studio.local",\
    "com.studio.embedded": "file:StudioEmbedded",\
    "com.northwind.adkit": |' "$WORK/unfetched/Packages/manifest.json"
rm "$WORK/unfetched/Packages/manifest.json.bak"
bash "$SCAN" "$WORK/unfetched" > "$WORK/unfetched.json"
check "manifest packages with no source on disk are one question, vendor and on-disk packages left out" \
  'has "$WORK/unfetched.json" "\"Packages/manifest.json lists com.studio.missing, com.studio.local, and no source for them is under Packages/ or Library/PackageCache/"'
check "the unscanned-package entry does not answer the other questions" \
  'has "$WORK/unfetched.json" "The entry does not answer the questions below."'
check "unscanned packages do not remove a verdict" \
  '[ "$(verdict_count "$WORK/unfetched.json")" -eq 1 ] && has "$WORK/unfetched.json" "\"rule\": \"ab_assignment_user_id_known\""'

mkdir -p "$WORK/My Game (1)"
cp -R "$FIX/edge/." "$WORK/My Game (1)/"
{
  printf '// caf\351\n'
  printf 'class Encoding { void A() { ABAssignment.ReportCustomId(@"C:\\d", "a\001b\tc"); } }\n'
  printf 'ABAssignment.ReportCustomId("%s\303\251");\n' "$(printf '%210s' '' | tr ' ' 'a')"
} > "$WORK/My Game (1)/Assets/Game/Encoding.cs"
bash "$SCAN" "$WORK/My Game (1)" > "$WORK/edge.json"
check "a project path with regex characters gives relative files" \
  'has "$WORK/edge.json" "\"file\": \"Assets/Game/Boot.cs\""'
check "expression-bodied and one-line method bodies count as calls" \
  '[ "$(verdict_count "$WORK/edge.json")" -eq 0 ]'
check "a one-line method body is listed as a call" \
  'has "$WORK/edge.json" "\"line\": 11, \"owner\": \"game\", \"definition\": false, \"kinds\": [\"ABAssignment.ReportAdsInit\"]"'
check "a space before the parenthesis still finds MaxSdk.InitializeSdk" \
  'has "$WORK/edge.json" "\"max_init\""'
check "banner-like calls outside the SDK API are one question, in game code and in a package" \
  'has "$WORK/edge.json" "Are these ad banners or MRecs (Assets/Game/Boot.cs:24, Assets/Game/Boot.cs:25, Packages/com.studio.shop/Runtime/Shop.cs:3)?"'
check "a method declaration is listed as a definition" \
  'has "$WORK/edge.json" "\"line\": 22, \"owner\": \"game\", \"definition\": true"'
check "PromoBanner.Show is not a banner hit" \
  '! has "$WORK/edge.json" "PromoBanner"'
check "Assets/Samples hits are owned by the sample" \
  'has "$WORK/edge.json" "\"file\": \"Assets/Samples/Basic/SampleAds.cs\", \"line\": 3, \"owner\": \"sample\""'
check "a call found only in sample code is a question, not a verdict" \
  'has "$WORK/edge.json" "ABAssignment.ReportRemoteConfig is called only in sample code (Assets/Samples/AB Assignment/2.2.1/Basic integration/ABAssignmentRemoteConfig.cs:6)."'
check "copied package sources and folders Unity does not import are skipped" \
  '! has "$WORK/edge.json" "Assets/ABAssignment/" && has "$WORK/edge.json" "\"mode\": \"automatic\""'
check "comment lines are skipped" \
  '! has "$WORK/edge.json" "comment only"'
check "a file with a non-UTF-8 byte is still read, and backslashes are escaped" \
  'has "$WORK/edge.json" "ReportCustomId(@\\\"C:\\\\d\\\", \\\"ab c\\\");"'
check "a long line is cut before a split UTF-8 character" \
  'has "$WORK/edge.json" "aaaa\"}"'
check "control characters and split bytes never reach the JSON" \
  '! LC_ALL=C grep -q "[^ -~]" "$WORK/edge.json"'

bash "$SCAN" "$FIX/unwired" > "$WORK/unwired.json"
check "an SDK banner with no placement setter is a FAIL verdict citing the calls" \
  'flat "$WORK/unwired.json" | grep -q "\"rule\": \"ab_assignment_placements_tagged\", \"level\": \"FAIL\", \"reason\": \"[^\"]*\", \"sites\": \"Assets/Game/AdsBoot.cs:9, Assets/Game/AdsBoot.cs:10\""'
check "ABAssignment used with no Initialize, ReportRemoteConfig or ReportAdsInit gives three more verdicts" \
  '[ "$(verdict_count "$WORK/unwired.json")" -eq 4 ] && has "$WORK/unwired.json" "\"rule\": \"ab_assignment_initialized\"" && has "$WORK/unwired.json" "\"rule\": \"ab_assignment_remote_config_reported\"" && has "$WORK/unwired.json" "\"rule\": \"ab_assignment_ads_init_reported\""'
check "AssignmentMode.ClientManaged with no SetAssignmentMode call stays automatic" \
  'has "$WORK/unwired.json" "\"mode\": \"automatic\""'

bash "$SCAN" "$FIX/client-managed" > "$WORK/client-managed.json"
check "SetAssignmentMode split across two lines is client-managed, with no Remote Config verdict" \
  'has "$WORK/client-managed.json" "\"mode\": \"client-managed\"" && [ "$(verdict_count "$WORK/client-managed.json")" -eq 0 ]'

bash "$SCAN" "$FIX/vendored" > "$WORK/vendored.json"
check "a wrapper's bundled SDK copy and tests do not hide the banner placement FAIL" \
  'flat "$WORK/vendored.json" | grep -q "\"rule\": \"ab_assignment_placements_tagged\", \"level\": \"FAIL\", \"reason\": \"[^\"]*\", \"sites\": \"Library/PackageCache/com.studio.ads@1a2b3c/Runtime/StudioAds.cs:6\"" && [ "$(verdict_count "$WORK/vendored.json")" -eq 1 ]'
check "folders with an SDK asmdef and Tests are skipped" \
  '! has "$WORK/vendored.json" "/Vendor/" && ! has "$WORK/vendored.json" "/Tests/"'
check "a wrapper's own code in a MeticaSdk folder is scanned" \
  'has "$WORK/vendored.json" "\"file\": \"Library/PackageCache/com.studio.ads@1a2b3c/Runtime/MeticaSdk/StudioMeticaRoute.cs\", \"line\": 3, \"owner\": \"wrapper:com.studio.ads\", \"definition\": false, \"kinds\": [\"metica_init\"]"'
check "an interface method declaration is a definition, not a setter call" \
  'has "$WORK/vendored.json" "\"line\": 3, \"owner\": \"game\", \"definition\": true, \"kinds\": [\"banner_mrec_placement_setter\"]"'
check "SetAssignmentMode(Automatic) next to a ClientManaged comparison stays automatic" \
  'has "$WORK/vendored.json" "\"mode\": \"automatic\""'
check "long string literals are redacted from the code field" \
  'has "$WORK/vendored.json" "\\\"<redacted>\\\"" && ! has "$WORK/vendored.json" "0123456789abcdef0123456789abcdef"'

cp -R "$FIX/vendored" "$WORK/variable-mode"
sed -i.bak 's/SetAssignmentMode(AssignmentMode.Automatic)/SetAssignmentMode(settings.Mode)/' "$WORK/variable-mode/Assets/Game/Ads.cs"
rm "$WORK/variable-mode/Assets/Game/Ads.cs.bak"
sed -i.bak '/ReportRemoteConfig/d' "$WORK/variable-mode/Assets/Game/Ads.cs"
rm "$WORK/variable-mode/Assets/Game/Ads.cs.bak"
bash "$SCAN" "$WORK/variable-mode" > "$WORK/variable-mode.json"
check "a mode the scan cannot read is a question, not a Remote Config verdict" \
  'has "$WORK/variable-mode.json" "\"mode\": \"unknown\"" && has "$WORK/variable-mode.json" "Which AssignmentMode does ABAssignment.SetAssignmentMode set at Assets/Game/Ads.cs:10?" && ! has "$WORK/variable-mode.json" "ab_assignment_remote_config_reported\", \"level\""'

mkdir -p "$WORK/review/Assets/Game" "$WORK/review/Assets/Scripts/AB/Tests" "$WORK/review/Assets/Scripts/Ads/MaxSdk"
cat > "$WORK/review/Assets/Game/Ads.cs" <<'EOF'
class Ads : IAds
{
    void Boot()
    {
        ABAssignment.SetAssignmentMode(isOwn ? AssignmentMode.ClientManaged : AssignmentMode.Automatic);
        ABAssignment.ReportAdsInit(AdsInitStage.Started);
        MaxSdk.ShowInterstitial(
            adUnitId, ABAssignment.TagPlacement(placement));
        Login("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc", ABAssignment.UserId);
    }
    void IAds.SetBannerPlacement(string adUnitId, string placement) { }
    [Preserve] public void SetMRecPlacement(string adUnitId, string placement) { }
    public delegate void SetBannerPlacement(string adUnitId, string placement);
    public new void ShowBanner(string adUnitId) { }
}
EOF
printf 'class AbBoot { void Awake() { ABAssignment.Initialize(options); } }\n' > "$WORK/review/Assets/Scripts/AB/Tests/AbBoot.cs"
printf 'class MaxAds { void Start() { MaxSdk.InitializeSdk(); MaxSdk.CreateBanner("b", pos); } }\n' > "$WORK/review/Assets/Scripts/Ads/MaxSdk/MaxAds.cs"
bash "$SCAN" "$WORK/review" > "$WORK/review.json"
check "SetAssignmentMode with a conditional argument is unknown" \
  'has "$WORK/review.json" "\"mode\": \"unknown\""'
check "explicit, attributed, delegate and new-modifier declarations do not hide the placement FAIL" \
  'has "$WORK/review.json" "\"rule\": \"ab_assignment_placements_tagged\"" && [ "$(grep -c "\"definition\": true" "$WORK/review.json")" -eq 4 ]'
check "Tests and MaxSdk folders inside Assets are game code" \
  'has "$WORK/review.json" "Assets/Scripts/AB/Tests/AbBoot.cs" && has "$WORK/review.json" "Assets/Scripts/Ads/MaxSdk/MaxAds.cs" && ! has "$WORK/review.json" "ab_assignment_initialized\", \"level\""'
check "a call on a continuation line is a call" \
  'has "$WORK/review.json" "\"line\": 8, \"owner\": \"game\", \"definition\": false, \"kinds\": [\"tag_placement\",\"ABAssignment.TagPlacement\"]"'
check "a token with dots is redacted" \
  '! has "$WORK/review.json" "eyJhbGciOiJIUzI1NiJ9"'

bash "$SCAN" "$WORK/missing" > /dev/null 2>&1
check "a missing project exits 2" '[ $? -eq 2 ]'

echo
[ "$fails" -eq 0 ] && { echo "ab-scan: all passed"; exit 0; }
echo "ab-scan: $fails failed"
exit 1
