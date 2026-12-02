#!/bin/bash
# ab-assignment-scan.sh <unity-project> - lists the AB Assignment, MeticaSDK and MAX call sites in game code and
# studio wrappers as JSON, with the verdicts a text search alone can decide (see references/ab-assignment.md,
# "Scan verdicts").
set -euo pipefail
export LC_ALL=C

PROJECT="${1:-}"
[ -n "$PROJECT" ] && [ -d "$PROJECT" ] || { echo "usage: ab-assignment-scan.sh <unity-project-dir>" >&2; exit 2; }
CDPATH='' cd -- "$PROJECT"
export AB_SCAN_PROJECT="$PWD"

CALL='[[:space:]]*\('
PATTERN="MeticaSdk\.(Initialize|InitializeAsync|InitializeAnalytics)$CALL|MeticaInitConfig$CALL|MaxSdk\.(InitializeSdk|SetUserId)$CALL|ABAssignment\.[A-Za-z]+|TagPlacement$CALL|Create(Banner|MRec|Mrec)$CALL|Show(Banner|MRec|Mrec|Interstitial|Rewarded|RewardedAd|AppOpenAd)$CALL|(Banner|MRec|Mrec|Interstitial|Rewarded|AppOpen)\.Show$CALL|Set(Banner|MRec|Mrec)Placement$CALL"
VENDOR_PACKAGES='com\.unity\.|com\.applovin\.|com\.google\.|com\.metica\.|com\.abassignment\.unity'
VENDOR="^Assets/(MeticaSdk|MaxSdk)/|^(Packages|Library/PackageCache)/($VENDOR_PACKAGES)"

package_on_disk() {
  [ -d "Packages/$1" ] && return 0
  compgen -G "Library/PackageCache/$1@*" > /dev/null && return 0
  compgen -G 'Packages/*/package.json' > /dev/null &&
    grep -qsE "\"name\"[[:space:]]*:[[:space:]]*\"${1//./\\.}\"" Packages/*/package.json
}

AB_SCAN_UNSCANNED=""
if [ -f Packages/manifest.json ]; then
  AB_SCAN_UNSCANNED="$(
    tr -d '\r\n' < Packages/manifest.json |
      sed -nE 's/.*"dependencies"[[:space:]]*:[[:space:]]*\{([^}]*)\}.*/\1/p' |
      { grep -oE '"[^"]+"[[:space:]]*:' || true; } | sed -E 's/^"([^"]+)".*/\1/' |
      { grep -vE "^($VENDOR_PACKAGES)" || true; } |
      while IFS= read -r package; do package_on_disk "$package" || printf '%s, ' "$package"; done
  )"
  AB_SCAN_UNSCANNED="${AB_SCAN_UNSCANNED%, }"
fi
export AB_SCAN_UNSCANNED

roots=()
for root in Assets Packages Library/PackageCache; do
  [ -d "$root" ] && roots+=("$root")
done

AB_SCAN_PACKAGE_COPY=""
if [ "${#roots[@]}" -gt 0 ]; then
  AB_SCAN_PACKAGE_COPY="$(
    find "${roots[@]}" \( -name 'AB.Assignment.asmdef' -o -name 'Metica.SDK.asmdef' -o -name 'Metica.Core.asmdef' \
      -o -name 'MaxSdk.Scripts.asmdef' \) -exec dirname {} \; | sed 's|$|/|'
    if [ -d Assets ]; then grep -rlaE --include='*.cs' 'namespace[[:space:]]+AB\.Assignment([^A-Za-z0-9_]|$)' Assets || true; fi
  )"
fi
export AB_SCAN_PACKAGE_COPY

{
  if [ "${#roots[@]}" -gt 0 ]; then
    grep -rnaE --include='*.cs' "$PATTERN" "${roots[@]}" | grep -avE "$VENDOR" || true
  fi
} | sort -t: -k1,1 -k2,2n | awk '
function esc(s) {
  gsub(/\\/, "&&", s); gsub(/"/, "\\\"", s); gsub(/\t/, " ", s); gsub(/[\001-\037]/, "", s)
  return s
}
function clip(s) {
  if (length(s) <= 240) return s
  s = substr(s, 1, 240); sub(/[^ -~]+$/, "", s)
  return s
}
function owner_of(file,   parts, name) {
  if (file ~ /^Assets\/Samples\//) return "sample"
  if (file ~ /^Assets\//) return "game"
  split(file, parts, "/")
  name = (parts[1] == "Packages") ? parts[2] : parts[3]
  sub(/@.*/, "", name)
  return "wrapper:" name
}
function package_copy(file,   i) {
  for (i = 1; i <= copies; i++) if (copy[i] != "" && index(file, copy[i]) == 1) return 1
  return 0
}
function kinds_of(s,   list, name) {
  s = " " s; list = ""
  if (s ~ /[^A-Za-z0-9_]MeticaSdk\.(Initialize|InitializeAsync)[ \t]*\(/) list = list ",metica_init"
  if (s ~ /[^A-Za-z0-9_]MeticaSdk\.InitializeAnalytics[ \t]*\(/) list = list ",metica_init_analytics"
  if (s ~ /[^A-Za-z0-9_]MeticaInitConfig[ \t]*\(/) list = list ",metica_init_config"
  if (s ~ /[^A-Za-z0-9_]MaxSdk\.InitializeSdk[ \t]*\(/) list = list ",max_init"
  if (s ~ /[^A-Za-z0-9_]MaxSdk\.SetUserId[ \t]*\(/) list = list ",max_set_user_id"
  if (s ~ /[^A-Za-z0-9_]TagPlacement[ \t]*\(/) list = list ",tag_placement"
  if (s ~ /[^A-Za-z0-9_]Create(Banner|MRec|Mrec)[ \t]*\(/) list = list ",banner_mrec_create"
  if (s ~ /[^A-Za-z0-9_](Show(Banner|MRec|Mrec)|(Banner|MRec|Mrec)\.Show)[ \t]*\(/) list = list ",banner_mrec_show"
  if (s ~ /[^A-Za-z0-9_]Set(Banner|MRec|Mrec)Placement[ \t]*\(/) list = list ",banner_mrec_placement_setter"
  if (s ~ /[^A-Za-z0-9_](Show(Interstitial|Rewarded|RewardedAd|AppOpenAd)|(Interstitial|Rewarded|AppOpen)\.Show)[ \t]*\(/) list = list ",fullscreen_show"
  while (match(s, /[^A-Za-z0-9_]ABAssignment\.[A-Za-z]+/)) {
    name = ",ABAssignment." substr(s, RSTART + 14, RLENGTH - 14)
    if (index(list ",", name ",") == 0) list = list name
    s = substr(s, RSTART + RLENGTH)
  }
  return substr(list, 2)
}
function declares(code,   first) {
  if (!match(code, /^[A-Za-z_][A-Za-z0-9_.<>?]*[ \t]+[A-Za-z_][A-Za-z0-9_.]*[ \t]*\(/)) return 0
  first = code; sub(/[ \t].*/, "", first)
  return first !~ /^(return|await|new|yield|throw|else|case|in|is|as|not|and|or|do|goto|select|where|when|ref|out|from|let|orderby|on|by|into|group)$/
}
function body_of(code,   rest, modifiers) {
  while (1) {
    rest = code; sub(/^[ \t{]+/, "", rest)
    while (substr(rest, 1, 1) == "[" && index(rest, "]")) { rest = substr(rest, index(rest, "]") + 1); sub(/^[ \t]+/, "", rest) }
    modifiers = sub(/^((public|private|internal|protected|static|async|override|virtual|sealed|extern|abstract|partial|unsafe)[ \t]+)+/, "", rest)
    if (!modifiers && rest !~ /^(interface|class|struct|record|enum|delegate)[ \t]/ && !declares(rest)) return code
    code = match(rest, /[={]/) ? substr(rest, RSTART + 1) : ""
  }
}
function redact(s,   out, literal) {
  out = ""
  while (match(s, /"[A-Za-z0-9_.+\/=:-]+"/)) {
    literal = substr(s, RSTART, RLENGTH)
    out = out substr(s, 1, RSTART - 1) ((RLENGTH >= 22 && literal ~ /[0-9]/) ? "\"<redacted>\"" : literal)
    s = substr(s, RSTART + RLENGTH)
  }
  return out s
}
function call_text(file, line, name,   text, current, n, start) {
  text = ""; n = 0
  while ((getline current < file) > 0) {
    n++
    if (n < line) continue
    sub(/\/\/.*/, "", current)
    text = text " " current
    start = index(text, name)
    if (start && index(substr(text, start), ")")) break
    if (n >= line + 5) break
  }
  close(file)
  text = substr(text, index(text, name))
  return substr(text, 1, index(text, ")"))
}
function add_site(list, site) { return list == "" ? site : list ", " site }
BEGIN { copies = split(ENVIRON["AB_SCAN_PACKAGE_COPY"], copy, "\n") }
{
  if (!match($0, /:[0-9]+:/)) next
  file = substr($0, 1, RSTART - 1); line = substr($0, RSTART + 1, RLENGTH - 2); code = substr($0, RSTART + RLENGTH)
  sub(/^[ \t]+/, "", code)
  if (code ~ /^(\/\/|\/\*|\*)/ || ("/" file) ~ /\/\.|~\/|\/Editor\// || file ~ /^(Packages|Library\/PackageCache)\/.*\/Tests\// || package_copy(file)) next
  usage = body_of(code)
  owner = owner_of(file); scope = (owner == "sample") ? "sample" : "live"
  kinds = kinds_of(usage); definition = 0
  if (kinds == "") { kinds = kinds_of(code); definition = 1 }
  if (kinds == "") next
  quoted = kinds; gsub(/,/, "\",\"", quoted)
  hits = hits (hits == "" ? "" : ",\n") "    {\"file\": \"" esc(file) "\", \"line\": " line ", \"owner\": \"" esc(owner) "\", \"definition\": " (definition ? "true" : "false") ", \"kinds\": [\"" quoted "\"], \"code\": \"" esc(clip(redact(code))) "\"}"
  if (definition) next
  site = file ":" line
  n = split(kinds, kind, ",")
  for (i = 1; i <= n; i++) seen[scope, kind[i]] = add_site(seen[scope, kind[i]], site)
  if (scope == "sample") next
  if (kinds ~ /ABAssignment\./) ab_used = 1
  if (kinds ~ /ABAssignment\.SetAssignmentMode(,|$)/) {
    mode_argument = call_text(file, line, "ABAssignment.SetAssignmentMode")
    names_client = mode_argument ~ /AssignmentMode\.ClientManaged/
    names_automatic = mode_argument ~ /AssignmentMode\.Automatic/
    if (names_client && !names_automatic && mode_argument !~ /\?/) mode_client = add_site(mode_client, site)
    else if (names_automatic && !names_client && mode_argument !~ /\?/) mode_automatic = add_site(mode_automatic, site)
    else mode_unknown = add_site(mode_unknown, site)
  }
  if (kinds ~ /banner_mrec_(show|create)/ && kinds !~ /tag_placement/) {
    if ((" " usage) ~ /[^A-Za-z0-9_](MaxSdk|MeticaSdk\.Ads)\.(Create|Show)(Banner|MRec|Mrec)[ \t]*\(/) sdk_banners = add_site(sdk_banners, site)
    else other_banners = add_site(other_banners, site)
  }
}
function verdict(rule, reason, sites) {
  verdicts = verdicts (verdicts == "" ? "" : ",\n") "    {\"rule\": \"" rule "\", \"level\": \"FAIL\", \"reason\": \"" esc(reason) "\", \"sites\": \"" esc(sites) "\"}"
}
function question(text) { questions = questions (questions == "" ? "" : ",\n") "    \"" esc(text) "\"" }
function missing(rule, reason, sites, call, kind) {
  if (seen["sample", kind] == "") verdict(rule, reason, sites)
  else question(call " is called only in sample code (" seen["sample", kind] "). Does game code call into that sample code? If it does not, " rule " fails: " reason ".")
}
END {
  if (ENVIRON["AB_SCAN_UNSCANNED"] != "")
    question("Packages/manifest.json lists " ENVIRON["AB_SCAN_UNSCANNED"] ", and no source for them is under Packages/ or Library/PackageCache/, so the scan did not read them. A verdict above takes the scan exit only when game code on that route calls into one of these packages (cite that call), and a route with no init hit can be in one of them. The entry does not answer the questions below.")
  max_inits = seen["live", "max_init"]; set_user_ids = seen["live", "max_set_user_id"]
  if (max_inits != "" && set_user_ids == "")
    missing("ab_assignment_user_id_known", "MaxSdk.InitializeSdk runs and nothing in game code or studio wrappers calls MaxSdk.SetUserId, so the MAX route has no user id", max_inits, "MaxSdk.SetUserId", "max_set_user_id")
  if (max_inits != "" && set_user_ids != "")
    question("Does MaxSdk.SetUserId (" set_user_ids ") run before MaxSdk.InitializeSdk (" max_inits ") on every MAX-route path, with the id the Metica route gets?")
  if (seen["live", "banner_mrec_placement_setter"] == "") {
    if (sdk_banners != "")
      missing("ab_assignment_placements_tagged", "A MaxSdk / MeticaSdk banner or MRec is created or shown and nothing in game code or studio wrappers calls a banner / MRec placement setter", sdk_banners, "A banner / MRec placement setter", "banner_mrec_placement_setter")
    if (other_banners != "")
      question("Are these ad banners or MRecs (" other_banners ")? Answer from the game code at each site: a call on the object that game code also shows interstitial or rewarded ads through is an ad banner. An ad banner or MRec with no TagPlacement and no placement setter fails ab_assignment_placements_tagged. A wrapper with no source in the project does not change that: the game-code call passes no tagged placement.")
  }
  if (mode_client != "" && mode_automatic != "") mode_unknown = add_site(mode_unknown, mode_client ", " mode_automatic)
  client_managed = (mode_client != "" && mode_unknown == "")
  if (mode_unknown != "")
    question("Which AssignmentMode does ABAssignment.SetAssignmentMode set at " mode_unknown "? With ClientManaged, ab_assignment_remote_config_reported does not apply; with Automatic, it fails when no ABAssignment.ReportRemoteConfig call exists.")
  if (ab_used && seen["live", "ABAssignment.Initialize"] == "")
    missing("ab_assignment_initialized", "The game calls ABAssignment but never ABAssignment.Initialize", "", "ABAssignment.Initialize", "ABAssignment.Initialize")
  if (ab_used && !client_managed && mode_unknown == "" && seen["live", "ABAssignment.ReportRemoteConfig"] == "")
    missing("ab_assignment_remote_config_reported", "Automatic mode and no ABAssignment.ReportRemoteConfig call, so no device is ever assigned", "", "ABAssignment.ReportRemoteConfig", "ABAssignment.ReportRemoteConfig")
  if (ab_used && seen["live", "ABAssignment.ReportAdsInit"] == "")
    missing("ab_assignment_ads_init_reported", "No ABAssignment.ReportAdsInit call on either route", "", "ABAssignment.ReportAdsInit", "ABAssignment.ReportAdsInit")
  print "{\n  \"schema\": \"ab-assignment-scan\",\n  \"project\": \"" esc(ENVIRON["AB_SCAN_PROJECT"]) "\","
  print "  \"mode\": \"" (client_managed ? "client-managed" : (mode_unknown != "" ? "unknown" : "automatic")) "\","
  print "  \"verdicts\": [\n" verdicts "\n  ],"
  print "  \"for_the_model\": [\n" questions "\n  ],"
  print "  \"hits\": [\n" hits "\n  ]\n}"
}'
