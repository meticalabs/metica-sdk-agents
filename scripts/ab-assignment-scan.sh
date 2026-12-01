#!/bin/bash
# ab-assignment-scan.sh <unity-project> - lists the AB Assignment, MeticaSDK and MAX call sites in game code and
# studio wrappers as JSON, with the verdicts a text search alone can decide (see references/ab-assignment.md,
# "Scan verdicts").
set -euo pipefail

PROJECT="${1:-}"
[ -n "$PROJECT" ] && [ -d "$PROJECT" ] || { echo "usage: ab-assignment-scan.sh <unity-project-dir>" >&2; exit 2; }
PROJECT="$(cd "$PROJECT" && pwd)"

PATTERN='MeticaSdk\.(Initialize|InitializeAsync|InitializeAnalytics)\(|MeticaInitConfig\(|MaxSdk\.(InitializeSdk|SetUserId)\(|ABAssignment\.[A-Za-z]+|TagPlacement\(|Create(Banner|MRec|Mrec)\(|Show(Banner|MRec|Mrec|Interstitial|Rewarded|RewardedAd|AppOpenAd)\(|(Banner|MRec|Mrec|Interstitial|Rewarded|AppOpen)\.Show\(|Set(Banner|MRec|Mrec)Placement\('
VENDOR='/Assets/(MeticaSdk|MaxSdk)/|/(Packages|PackageCache)/(com\.unity\.|com\.applovin\.|com\.google\.|com\.metica\.|com\.abassignment\.unity)'

roots=()
for root in Assets Packages Library/PackageCache; do
  [ -d "$PROJECT/$root" ] && roots+=("$PROJECT/$root")
done

{
  if [ "${#roots[@]}" -gt 0 ]; then
    grep -rnE --include='*.cs' "$PATTERN" "${roots[@]}" | grep -vE "$VENDOR" || true
  fi
} | LC_ALL=C sort -t: -k1,1 -k2,2n | awk -v project="$PROJECT/" '
function esc(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); gsub(/\t/, " ", s); gsub(/\r/, "", s); return s }
function owner_of(rel,   parts, n, i) {
  if (rel ~ /^Assets\//) return "game"
  n = split(rel, parts, "/")
  for (i = 1; i < n; i++) if (parts[i] == "Packages" || parts[i] == "PackageCache") { sub(/@.*/, "", parts[i + 1]); return "wrapper:" parts[i + 1] }
  return "other"
}
function add_site(list, site) { return list == "" ? site : list ", " site }
{
  first = index($0, ":"); path = substr($0, 1, first - 1); rest = substr($0, first + 1)
  second = index(rest, ":"); line = substr(rest, 1, second - 1); text = substr(rest, second + 1)
  code = text; sub(/^[ \t]+/, "", code)
  if (code ~ /^(\/\/|\/\*|\*)/) next
  rel = path; sub("^" project, "", rel)
  site = rel ":" line
  definition = (code ~ /^((public|private|internal|protected|static|async|override|virtual|sealed|extern)[ \t]+)+/) ? 1 : 0
  kinds = ""
  if (code ~ /MeticaSdk\.(Initialize|InitializeAsync)\(/) kinds = kinds ",\"metica_init\""
  if (code ~ /MeticaSdk\.InitializeAnalytics\(/) kinds = kinds ",\"metica_init_analytics\""
  if (code ~ /MeticaInitConfig\(/) kinds = kinds ",\"metica_init_config\""
  if (code ~ /MaxSdk\.InitializeSdk\(/) kinds = kinds ",\"max_init\""
  if (code ~ /MaxSdk\.SetUserId\(/) kinds = kinds ",\"max_set_user_id\""
  if (code ~ /TagPlacement\(/) kinds = kinds ",\"tag_placement\""
  if (code ~ /Create(Banner|MRec|Mrec)\(/) kinds = kinds ",\"banner_mrec_create\""
  if (code ~ /Show(Banner|MRec|Mrec)\(|(Banner|MRec|Mrec)\.Show\(/) kinds = kinds ",\"banner_mrec_show\""
  if (code ~ /Set(Banner|MRec|Mrec)Placement\(/) kinds = kinds ",\"banner_mrec_placement_setter\""
  if (code ~ /Show(Interstitial|Rewarded|RewardedAd|AppOpenAd)\(|(Interstitial|Rewarded|AppOpen)\.Show\(/) kinds = kinds ",\"fullscreen_show\""
  scan = code
  while (match(scan, /ABAssignment\.[A-Za-z]+/)) {
    method = substr(scan, RSTART + 13, RLENGTH - 13)
    kinds = kinds ",\"ABAssignment." method "\""
    if (!definition) ab_used = 1
    if (!definition && method == "Initialize") ab_initialize = 1
    if (!definition && method == "ReportRemoteConfig") ab_remote_config = 1
    if (!definition && method == "ReportAdsInit") ab_ads_init = 1
    if (!definition && method == "SetAssignmentMode" && code ~ /ClientManaged/) client_managed = 1
    scan = substr(scan, RSTART + RLENGTH)
  }
  if (kinds == "") next
  owner = owner_of(rel)
  hits = hits (hits == "" ? "" : ",\n") sprintf("    {\"file\": \"%s\", \"line\": %d, \"owner\": \"%s\", \"definition\": %s, \"kinds\": [%s], \"code\": \"%s\"}", esc(rel), line, esc(owner), definition ? "true" : "false", substr(kinds, 2), esc(substr(code, 1, 240)))
  if (definition) next
  if (kinds ~ /"max_init"/) max_inits = add_site(max_inits, site)
  if (kinds ~ /"max_set_user_id"/) set_user_ids = add_site(set_user_ids, site)
  if (kinds ~ /"banner_mrec_placement_setter"/) placement_setter = 1
  if (kinds ~ /"banner_mrec_(show|create)"/ && kinds !~ /"tag_placement"/) untagged_banner = add_site(untagged_banner, site)
}
function verdict(rule, reason, sites) {
  verdicts = verdicts (verdicts == "" ? "" : ",\n") sprintf("    {\"rule\": \"%s\", \"level\": \"FAIL\", \"reason\": \"%s\", \"sites\": \"%s\"}", rule, esc(reason), esc(sites))
}
function question(text) { questions = questions (questions == "" ? "" : ",\n") sprintf("    \"%s\"", esc(text)) }
END {
  if (max_inits != "" && set_user_ids == "")
    verdict("ab_assignment_user_id_known", "MaxSdk.InitializeSdk runs and nothing in game code or studio wrappers calls MaxSdk.SetUserId, so the MAX route has no user id", max_inits)
  if (max_inits != "" && set_user_ids != "")
    question("Does MaxSdk.SetUserId (" set_user_ids ") run before MaxSdk.InitializeSdk (" max_inits ") on every MAX-route path, with the id the Metica route gets?")
  if (untagged_banner != "" && !placement_setter)
    verdict("ab_assignment_placements_tagged", "A banner or MRec is created or shown with no TagPlacement on that call and no banner / MRec placement setter anywhere", untagged_banner)
  if (ab_used && !ab_initialize)
    verdict("ab_assignment_initialized", "The game calls ABAssignment but never ABAssignment.Initialize", "")
  if (ab_used && !client_managed && !ab_remote_config)
    verdict("ab_assignment_remote_config_reported", "Automatic mode and no ABAssignment.ReportRemoteConfig call, so no device is ever assigned", "")
  if (ab_used && !ab_ads_init)
    verdict("ab_assignment_ads_init_reported", "No ABAssignment.ReportAdsInit call on either route", "")
  printf "{\n  \"schema\": \"ab-assignment-scan\",\n  \"project\": \"%s\",\n", esc(substr(project, 1, length(project) - 1))
  printf "  \"mode\": \"%s\",\n", client_managed ? "client-managed" : "automatic"
  printf "  \"hits\": [\n%s\n  ],\n", hits
  printf "  \"verdicts\": [\n%s\n  ],\n", verdicts
  printf "  \"for_the_model\": [\n%s\n  ]\n}\n", questions
}'
