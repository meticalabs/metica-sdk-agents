# Sub-agent output contracts

Every sub-agent in this plugin emits a final fenced JSON block. The orchestrator parses the JSON, never the surrounding prose.

## Parsing rules

- Wrap the JSON in a fenced ```` ```json ```` block.
- The block must be the **last** ```` ```json ```` block in the message. The orchestrator extracts via regex: `(?s)```json\s*(.*?)\s*```(?![\s\S]*```json)`.
- Each object carries a `"schema"` field with a plain stable name (`compat-checker`, `validator`). When a contract's JSON changes, update this doc in the same commit.
- Unknown fields are ignored. Missing required fields fail parsing.
- All string fields may be empty (`""`); use `null` only where explicitly allowed.

## Vocabulary (consistent across all contracts)

- `status` — one of `PASS`, `WARN`, `BLOCK`, `FAIL` (per-contract subset documented below).
- `level` — one of `PASS`, `WARN`, `FAIL`, `UNKNOWN`, `ADVISORY` (per-contract subset documented below).
- Top-level `error` is set when the agent could not complete (broken project, missing inputs). When `error` is non-null, `status` must be `FAIL` (validator) or `BLOCK` (compat-checker), and `checks` may be empty.

---

## `compat-checker`

The producer is now **agent prose** (`agents/unity-compat-checker.md`) — the agent reads the
project's marker files and `metica-versions.yaml` and reasons about each check. The JSON
shape below is unchanged, so the orchestrator's parsing is unaffected.

**Allowed values:**
- `status`: `PASS`, `BLOCK`
- `checks[].id`: `unity`, `java`, `max`, `android_api`, `gradle`, `scripting_backend`, `metica_sdk`
- `checks[].level`: `PASS`, `WARN`, `FAIL`, `UNKNOWN`
- `target_sdk`: target SDK version string — an explicit `VERSION`, otherwise the latest published release from `scripts/resolve-sdk-release.sh`
- `warnings`: strings; carries the carried-minimums notice when `target_sdk` has no `metica-versions.yaml` row
- `detected`: detected version/value string, or `null` if detection failed (then `level: UNKNOWN`).
- `required`: human-readable constraint, e.g. `>=2021.3`.
- `hint`: required when `level` is `WARN` or `FAIL`; one-line remediation. Empty otherwise.

**Status rule:** `status = "BLOCK"` if any check has `level: FAIL` OR top-level `error != null`. Otherwise `status = "PASS"`. `WARN` and `UNKNOWN` do not block but surface to the user.

**Concrete example:**

```json
{
  "schema": "compat-checker",
  "status": "BLOCK",
  "target_sdk": "2.4.3",
  "error": null,
  "warnings": [],
  "checks": [
    { "id": "unity",             "detected": "2020.3.24f1", "required": ">=2021.3", "level": "FAIL",    "hint": "Upgrade Unity to 2021.3 LTS or later." },
    { "id": "java",              "detected": "11.0.21",     "required": ">=11",     "level": "PASS",    "hint": "" },
    { "id": "max",               "detected": "8.6.3",       "required": ">=8.2.0",  "level": "PASS",    "hint": "" },
    { "id": "android_api",       "detected": "23",          "required": ">=23",     "level": "PASS",    "hint": "" },
    { "id": "gradle",            "detected": null,          "required": ">=7.0",    "level": "UNKNOWN", "hint": "Custom Gradle template not present; using Unity default." },
    { "id": "scripting_backend", "detected": "Mono",        "required": "IL2CPP|Mono", "level": "PASS", "hint": "" },
    { "id": "metica_sdk",        "detected": "2.4.3",       "required": ">=2.4.0",  "level": "PASS",    "hint": "" }
  ]
}
```

---

## Max-callsite inventory (no JSON contract)

The integrator scans for MaxSdk callsites directly via the Bash tool (`grep` to locate, then `Read` each hit's context to drop comment/string matches) and reasons over each hit inline; the inventory lives in the agent's reasoning. See `agents/unity-integrator.md` (Step 5) for the canonical scan snippet.

---

## `validator`

The producer is **agent prose** (`agents/unity-validator.md`): a single pass in which the
validator reads the project's code, reasons about every rule, and cites the lines that prove
each verdict. It shells out for the Unity batch compile (`scripts/compile-check.sh`) behind
`compiles_cleanly` and a read-only `git show` of the `pre-metica-integration` tag behind
`holdout_matches_baseline`. Its semantic verdicts gate `status` like any other check.

**Allowed values:**
- `status`: `PASS`, `FAIL`
- `warnings`: array of human-readable strings, one per problem no rule covers, each with its `file:line`; `[]` when there is none.
- `checks[].level`: `PASS`, `FAIL`, `ADVISORY`, `WARN` (`WARN` is a non-blocking "could not verify" signal, used by `compiles_cleanly` when the compile is skipped; like `ADVISORY` it does not affect `status`).
- `checks[].rule`: short snake_case identifier (e.g. `privacy_before_init`, `init_count`, `rewarded_callbacks_subscribed`).
- `checks[].location`: `<path>:<line>` (or `""` when scope-wide). The path component is **opaque** — pass it through to the user verbatim; do not parse or join against it. To separate the line number, split on the **last** `:` (the path itself may contain a colon — e.g. a Windows drive letter `C:\...` — but the line number never does, so the last `:` is the right boundary).
- `checks[].detail`: one-line message describing what was found.
- `checks[].evidence` *(optional)*: array of `{ "file", "line", "snippet", "role" }` where `role` ∈ `entry` | `hop` | `terminal`. **Required on the behavioral rules; a PASS on one needs ≥2 entries forming an entry→terminal chain.** The validator confirms each citation by reading the file at the cited line before trusting it; a citation that does not resolve forces the rule off PASS.
- `checks[].confidence` *(optional)*: `"high"` | `"low"`.
- `checks[].reasoning` *(optional)*: one short paragraph (≤4 sentences) on the behavioral checks.
- `checks[].unresolved` *(optional)*: array of edge descriptions the validator could not follow (DI, reflection, `SendMessage`, missing subscriber). When non-empty, the check is `ADVISORY`, not a blind `FAIL`.

**Rules emitted** (full descriptions in `agents/unity-validator.md`):

- `init_count` — exactly one full-init call site (`MeticaSdk.Initialize(` or `MeticaSdk.InitializeAsync(`, counted together; `InitializeAnalytics(` doesn't count). Init rules generally cover both forms — for the async form, init completes when the awaited task resolves, so "downstream of `OnInitialized`" and "after the `await`" are equivalent gates.
- `privacy_before_init` — privacy calls before `Initialize` (same-file ordering). FAIL when present-but-after-`Initialize`; **ADVISORY** (not FAIL) when absent and a CMP/UMP is detected (consent may be CMP-managed — confirm it reaches both paths before init); FAIL when absent with no CMP.
- `sdk_calls_on_main_thread` — **behavioral, FAIL-capable**. Every `MeticaSdk` `Initialize`/`Load*`/`Show*`/`Create*` must run on the Unity main thread (the SDK captures the `SynchronizationContext` at the call site). **FAIL** a call provably reachable only from an off-main context (CMP/consent callback, AppLovin/Amazon callback, `Task`/`ThreadPool`/`new Thread`, `async` after `ConfigureAwait(false)`) with no marshal to the main thread; **ADVISORY** when the calling thread can't be proven. Validator reads the vendored callback proxies to cite the mechanism. `Initialize` specifically: the init-completion callback (`OnInitialized`) marshals back to the `SynchronizationContext` captured **at the `Initialize` call site**, so kicking init off from a consent/UMP callback or a `Task` continuation can make it run off-main or never fire (no ads / forced-holdout); in an `async` init flow an `await` before the `Initialize`/`InitializeAsync` call can silently move execution off the main thread; game code must also not consume a callback's payload from a background thread.
- `<format>_callbacks_subscribed` — for each used format (banner, interstitial, rewarded, mrec), `OnAdLoadSuccess` + `OnAdLoadFailed` subscribed.
- `rewarded_reward_callback` — when rewarded is used, `OnAdRewarded` subscribed.
- `<format>_load_show_parity` — every Load has a matching Show (banner, interstitial, rewarded, mrec).
- `interstitial_reload_on_hidden` / `rewarded_reload_on_hidden` — **behavioral**: reload reachable from the `OnAdHidden` subscriber, *following indirection* (named helpers, flag-driven `Update`/coroutine, events, async continuations) — not just textual presence of `OnAdHidden`.
- `interstitial_show_ready_guard` / `rewarded_show_ready_guard` — **behavioral**: every call path reaching `Show<Format>` first observes `IsReady` for the same id (ADVISORY if not).
- `<format>_show_after_init` (banner, interstitial, rewarded, mrec) — **behavioral**: every call path reaching `Show<Format>` (incl. `ShowBanner`/`ShowMrec`) is only reachable **after** MeticaSDK init has *completed* (the `OnInitialized` callback fired — not when `MeticaSdk.Initialize` was merely *called*). Accepted gates: the show is downstream of `OnInitialized`, guarded by an init-complete flag set inside it, or — interstitial/rewarded only — guarded by `IsReady` (banner/MRec have no `IsReady`). ADVISORY when a show can run before init completes or no gate is provable; never affects `status`.
- `<format>_load_after_init` (banner, interstitial, rewarded, mrec) — **behavioral**: every call path reaching `Load<Format>` (and `Create<Format>` for banner/mrec) is only reachable **after** init has *completed*. Accepted proof: the load originates from the `OnInitialized` path — directly (the canonical `Init<Format>` is called inside `OnInitialized`) or via a reload/backoff-retry chain rooted in a post-init load. ADVISORY when a load can run before init completes (e.g. issued from `Awake()` / `Start()`) or no gate is provable; never affects `status`.
- `placement_ids_match` — **behavioral**: per format, the placement/ad-unit id passed to `Load*` is provably the same value as the one passed to `Show*` across all call paths.
- `adunit_routing_unreliable` — **behavioral, FAIL-capable** (project-wide). A returned `MeticaAd.adUnitId` is not a reliable routing signal — SmartFloors serves trial Metica-dedicated ad units regardless of the requested id, and a holdout ad unit can appear in the trial route as a connection-issue fallback (see `references/smartfloors-user-groups.md`). **FAIL** when a guard branches on a returned `ad.adUnitId == / != <configured>` (or a stored copy) and that branch gates an ad-control decision (ad-unit selection/branch, a `Load*`/`Show*` gate, or an ad-lifecycle state switch) **or drops callback processing** (an early return that skips revenue forwarding, reward granting, or lifecycle handling on id mismatch — a MAX idiom that silently drops revenue under Metica; key per-format routing on the ad format / callback source, not id equality). PASS when the returned id is only logged/attributed or never compared; group-aware branching (`response.SmartFloors.UserGroup` / `IsForcedHoldout`) is the sanctioned pattern and is **not** flagged. `ADVISORY` (with `unresolved`) when the flow can't be traced — never a blind FAIL.
- `load_callback_fields_unreliable` — **behavioral, FAIL-capable** (project-wide). On SmartFloors trial, loading is decoupled from the game: the load callback reports whichever internal instance resolved first (usually the zero-floor fallback) and the SDK afterwards rotates inventory silently with no further game events, so the callback's `MeticaAd` payload fields (`revenue`, `adUnitId`, `networkName`) are biased/stale/substituted on trial (see `references/smartfloors-user-groups.md`) — a gate built on them misbehaves only for trial users. **FAIL** when a load-callback payload field is persisted (or used inline) in a conditional that gates showing or loading (e.g. an eCPM threshold on stored load-callback revenue, or a `networkName` branch selecting load/show behavior); an `adUnitId`-equality guard against a configured id (or a stored copy) stays under `adunit_routing_unreliable` (never emitted under both). **ADVISORY** when the payload `adUnitId` is persisted and fed back into subsequent MeticaSdk calls (`Load*` / `Show*` / `Is<Format>Ready` with a callback-derived id rather than the configured publisher id) — currently neutralized by the SDK on trial but version-fragile. **PASS** when payload fields are only logged/attributed/forwarded to revenue trackers or never read. `ADVISORY` (with `unresolved`) when the flow can't be traced — never a blind FAIL.
- `default_adunit_is_applovin` — **behavioral, FAIL-capable** (project-wide). The ad-unit ids the app configures and passes to `Load*`/`Show*`/`Create*` (including the default arm of an id-selection fallback) must be the game's own AppLovin MAX ad units; Metica-dedicated ad units are provisioned for the SDK's internal trial routing and are never configured app-side — the requested id passes through for holdout users (see `references/smartfloors-user-groups.md`), so a Metica-dedicated default puts the control arm on the wrong unit and invalidates the trial-vs-holdout comparison. Judged by provenance, not value: a constant/config key or nearby comment marking the id as Metica's, or a `UseMetica`/SmartFloors-group branch selecting a different id per arm (every arm must request the same publisher unit). **FAIL** when a Metica-marked id is the id an SDK call requests; **PASS** when every configured id is the game's own MAX unit; a stored callback-derived id fed back into SDK calls stays under `load_callback_fields_unreliable` (never emitted under both). `ADVISORY` (with `unresolved`) when provenance can't be judged — never a blind FAIL.
- `smartfloors_group_branch_complete` — **behavioral, FAIL-capable** (project-wide). Group-aware ad control is sanctioned, but both SmartFloors groups must reach ads (holdout waterfall + trial single call). **FAIL** when a branch on `response.SmartFloors.UserGroup` / `IsForcedHoldout` gates ad loading/showing and leaves a group with no reachable `Load*`/`Show*` path (e.g. `if (IsForcedHoldout) StartAdLoading();` with no `else` starves trial — the no-ads-for-trial regression the removed analytics-only rule guarded). PASS when every group's branch reaches an ad-load path; not fired when the group is only logged/attributed. `ADVISORY` (with `unresolved`) when branches can't be traced. Checks branch completeness, not which strategy each group uses.
- `holdout_matches_baseline` — **behavioral, ADVISORY** (project-wide). The holdout group is the experiment's control and must reproduce the game's **baseline** ad behavior — the non-Metica implementation (see `references/smartfloors-user-groups.md`); the trial (Metica) branch is expected to differ and is never compared. Requires a holdout branch to judge — a branch on `response.SmartFloors.UserGroup`/`IsForcedHoldout` (or a stored copy); a single N/A PASS row when no such branch exists. Baseline sources, in order: a non-Metica arm still in the code (Max call sites behind a `MeticaAdService.UseMetica` switch — the `UseMetica == false` arm is a baseline source, never the holdout branch — or a dedicated Max wrapper file), else the pre-Metica logic via the `pre-metica-integration` git tag (read-only `git -C "$PROJECT" show`; a missing repo or tag means no baseline). Compares the holdout branch against it — load timing/cadence (artificial delays, retry/backoff shape), reload-on-hidden, show gating, callback handling, revenue forwarding, placement/ad-unit usage — and surfaces each divergence (a drifted holdout invalidates the trial-vs-holdout comparison). `evidence` entries cite working-tree files only; the tagged baseline is referenced in `reasoning`/`detail` as `pre-metica-integration:<path>:<line>`, never as an `evidence` entry. A lead, not a proven defect — never FAIL. PASS when holdout mirrors the baseline, or when no baseline is visible (no non-Metica arm, no tag). A baseline-divergent banner recreate delay stays under `banner_recreate_delay` (never emitted under both).
- `load_dedup_flag_wedge` — **behavioral, ADVISORY** (project-wide). Flags a self-managed ad state flag (`isLoading` / `isShow`) gating `Load`/`Show` that isn't cleared on every terminal event (load fail, show fail, hidden): redundant (the SDK dedups) and wedge-prone (a missed terminal callback leaves it stuck, blocking all later load/show/reload/retry). Recommendation only; never FAIL, never gates `status`. A show-window guard cleared in both `OnAdHidden` and `OnAdShowFailed` is the sanctioned `no_load_during_show` shape — not flagged (load fail is not one of its terminals).
- `no_load_during_show` — **behavioral, FAIL-capable** (project-wide). MeticaSDK mishandles a `Load*` issued while a fullscreen ad is displaying (it disrupted the in-flight show in a shipped game), so loads must stay out of the show window (`Show*`/`OnAdShowSuccess` → that ad's `OnAdHidden`/`OnAdShowFailed`). Version-gated: when `references/metica-sdk-migration.md` records the SDK release fixing load-during-show and the installed version is at/above it, a single PASS row citing that entry. **FAIL** when a `Load*` (any format) is provably reachable during a fullscreen show — inside an interstitial/rewarded mid-show handler (`OnAdShowSuccess`, `OnAdClicked`, `OnAdRevenuePaid`, `OnAdRewarded`, or a leftover MAX `OnAdDisplayedEvent`) or a chain rooted in one; banner/MRec lifecycle handlers are never mid-show entries. **ADVISORY** when a load path can coincide with a show but overlap isn't provable (periodic/scheduled loader, user-driven load) and no is-showing guard exists — the recommended guard is set on show and cleared in both `OnAdHidden` and `OnAdShowFailed`; the canonical same-format `OnAdLoadFailed` backoff retry is exempt (that format has no ad to show, so it cannot overlap its own show window; cross-format overlap is accepted as unprovable noise, not flagged). **PASS** when every load path runs outside the show window (initial loads from `OnInitialized`, reloads from `OnAdHidden`/`OnAdShowFailed`, the exempt retry) or sits behind an is-showing guard — a single N/A PASS row when no load is reachable from any show window, a cited guard chain (≥2 evidence) when the PASS rests on a guard. `ADVISORY` (with `unresolved`) when the flow can't be traced — never a blind FAIL.
- `banner_recreate_delay` — **behavioral, FAIL-capable**. A timed delay between banner teardown and recreation (`DestroyBanner`/`HideBanner` → `WaitForSeconds`/`Invoke`/`Task.Delay`/timer → `CreateBanner`/`LoadBanner`/`ShowBanner`) changes the effective banner refresh cadence and skews the trial-vs-holdout comparison (see `references/smartfloors-user-groups.md`) when it differs between the compared arms (a shipped game delayed banner recreation on its Metica route only). Branch axes: a SmartFloors group branch (`response.SmartFloors.UserGroup`/`IsForcedHoldout`, or a stored copy) and/or the `MeticaAdService.UseMetica` arms. **FAIL** when both arms of such a branch are visible and the delay differs between them — present in only one arm, or a different duration per arm; **ADVISORY** when a timed delay precedes banner (re)creation and no in-code comparison arm exists (surfaced with "confirm the delay matches the pre-Metica/holdout banner cadence"); **PASS** with no artificial delay or a delay provably identical across arms; a single N/A PASS row when the project never tears down and recreates a banner (canonical `Create` once → `Show`, SDK auto-refreshes). Frame-boundary yields (`yield return null`, `WaitForEndOfFrame`) are not flagged. `ADVISORY` (with `unresolved`) when the flow can't be traced — never a blind FAIL.
- `banner_setter_after_create` / `mrec_setter_after_create` — **behavioral, FAIL-capable**. Every `MeticaSdk.Ads.SetBanner*` / `SetMrec*` for an `adUnitId` must be preceded on every path by `CreateBanner`/`CreateMrec` for the same id; a pre-create setter silently no-ops (wrapper warns `BANNER not found for adUnitId`), the bug that disabled `adaptive_banner=true` in a shipped game. FAIL when a setter precedes its create; ADVISORY (with `unresolved`) when ordering can't be traced. On **SDK ≥ 2.4.2 (Android)** banner/MRec creation and display are separate steps (canonical lifecycle `Create` → `Show`; the SDK loads/auto-refreshes, so an explicit `Load` is only for manual refresh), so the same create-precedence covers a banner/MRec `Show`/`Load`: FAIL when one isn't preceded on every path by a `Create` for the same id. On **installed** SDK `≥ 2.45.0` (read from `Assets/MeticaSdk/Runtime/Sdk/MeticaSdk.cs` → `Version`) the native bridge buffers pre-create **value setters** only — `SetBannerExtraParameter` / `SetBannerLocalExtraParameter` / `SetBannerCustomData` and `SetMrec*` equivalents — and applies them on `Create*`: PASS those six with `detail: "buffered pre-create — 2.45.0+ native (see references/metica-sdk-migration.md)"`. FAIL stands on every version for pre-create `SetBanner/MrecPlacement`, `SetBannerBackgroundColor`, and `SetBannerWidth` (not buffered), and for a `Show`/`Load` without a preceding `Create`.
- `interstitial_setter_after_create` / `rewarded_setter_after_create` — **behavioral**. Same shape for `SetInterstitial*` / `SetRewardedAd*` extra-parameter setters; the validator **reads the vendored SDK** to confirm cache-vs-drop semantics — **FAIL** a pre-load setter when the source shows the param is dropped, PASS when cached, `ADVISORY` (`confidence: low`, "verify with the team") when unconfirmable.
- `threepa_forwarder_in_revenue_paid` — **behavioral, FAIL-capable**. When a 3PA SDK (Adjust, Firebase Analytics, AppsFlyer, AppMetrica) is present, its ad-revenue forwarding call must live inside a `MeticaAdsCallbacks.<Format>.OnAdRevenuePaid` handler. **FAIL** when found inside `OnAdHidden` / a dismissal hook / any other lifecycle hook (revenue then reports only on dismissal — click-through users lose every event). **ADVISORY** when correctly inside `OnAdRevenuePaid` (on SDK < 2.4.2 dispatch rides Unity's main thread via `SynchronizationContext.Post`, so click-through-no-return may still lose events), or when `MeticaAds.RevenueCallbackDelivery` on a ≥2.4.2 project doesn't match the game's MAX threading per the delivery-mode rule in `references/3pa-forwarders.md` (or, when MAX threading isn't observable, when no explicit mode is set before `Initialize`), or when it is set only after `Initialize`. Under `CallbackDelivery.NativeThread` the handler runs off the Unity main thread and two more FAILs apply: a handler whose call chain touches a Unity-main-thread-only API (the throw silently aborts the rest of the handler), and a forwarder wrapped in a main-thread marshal inside the handler (the player loop is paused during fullscreen display, so the posted report is lost on app-death-mid-ad — report first on the native thread, marshal Unity work after).
- `format_path_symmetry` — **behavioral, ADVISORY**. Interstitial vs rewarded should be structurally symmetric (load-failure retry, already-loaded fast path, reload-on-hidden, callback parity); an unexplained asymmetry is surfaced as a suspect.
- `callbacks_fire_on_every_path` — **behavioral, FAIL-capable**. Every stored ad callback must fire exactly once on every terminal path (already-loaded fast path, load fail, show fail, hidden-without-reward). **FAIL** a callback provably parked-and-never-fired on a reachable path (UI hangs → "looks slow") or leaking stale into the next show; `ADVISORY` when flow is untraceable.
- `init_callback_all_paths` — **behavioral, FAIL-capable**. `OnInitialized` must fire on every init path incl. early-return / empty-config (first loads run inside it), and auction-affecting extra params must be set before it fires. **FAIL** an init path that returns without invoking the callback; `ADVISORY` if untraceable.
- `init_gated_on_cmp` — **behavioral, FAIL-capable**. When a consent management platform (Google UMP, AppLovin `MaxCmpService`, or a host-custom consent gate) is present, `MeticaSdk.Initialize` + preceding privacy setters must run **only after the CMP resolves consent** (from its completion callback), never unconditionally from `Awake()`/`Start()` or a bootstrap ahead of it — initializing first ships wrong/empty consent to MeticaSDK and the mediated ad networks (a compliance violation). **FAIL** when a CMP is present and `Initialize` is provably reachable before the CMP callback fires; **PASS** when init is downstream of the CMP callback, or when no CMP is detected (single PASS row); **ADVISORY** (with `unresolved`) when a CMP is present but the consent→init ordering can't be traced. Composes with — does not duplicate — `init_callback_all_paths` (callback fires on every path) and `sdk_calls_on_main_thread` (CMP callback marshals init to the main thread).
- `init_reentry_guarded` — **behavioral, FAIL-capable**. The init + callback-subscription path must not be re-executable at runtime: each re-run re-subscribes every `MeticaAdsCallbacks.* +=` handler, and every subsequent callback fires once per subscription (duplicate revenue reports, duplicate reward grants). Distinct from `init_count` (textual call-site count — this rule judges **runtime re-entry through one site**: scene-reloaded bootstrap `Start()`, retry/focus/login handlers, multiple runtime paths). **FAIL** when re-entry is provable and the subscriptions have no re-entry guard (idempotency flag before any `+=`, or `-=` before `+=`); **PASS** when guarded or provably single-shot; **ADVISORY** (with `unresolved`) when reachability can't be traced.
- `retry_ownership` — **behavioral**. **FAIL** when `disable_auto_retries` (or equivalent) is set and no client retry path exists; **ADVISORY** for dead retry logic (a counter declared/reset but never incremented or read).
- `dead_code_signal` — **behavioral, ADVISORY**. A field/list carefully populated but never read (or a method never called) likely marks a call lost in a rewrite — surfaced to flag, not delete.
- `revenue_callback_subscribed` — ADVISORY.
- `placeholder_ids_replaced` — FAIL when `"YOUR_METICA_API_KEY"` / `"YOUR_METICA_APP_ID"` / `"YOUR_MAX_SDK_KEY"` / `"REPLACE_ME"` appears as a **string-literal value** in source. A constant merely *named* `YOUR_METICA_API_KEY` holding a real value does not false-positive.
- `user_id_not_test_value` — the 3rd positional arg of `MeticaInitConfig(api, app, userId)`. **PASS** `null` / empty string (MeticaSDK auto-generates a stable per-device userId — a valid production setting) and real ids; **FAIL** a hardcoded test literal (`"test"` / `"test-user"` / `"debug"` / `"dummy"` / a digits-only string / any value containing `test`/`debug`/`dummy`, matched at delimiter boundaries so `"contest-user-42"` doesn't false-positive); **ADVISORY** for the Metica debug overrides `metica-force-holdout` / `metica-force-test` / `metica-force-trial`. Handles multi-line constructor calls.
- `mrec_callbacks_subscribed` / `mrec_load_show_parity` — same shape as the banner/interstitial/rewarded rules. Note the SDK casing: `MeticaSdk.Ads.LoadMrec` / `MeticaAdsCallbacks.Mrec.*` (lowercase `r`).
- `interstitial_show_failed_subscribed` / `rewarded_show_failed_subscribed` — FAIL when the format is used but `OnAdShowFailed` is not subscribed. Without it the canonical reload-on-hidden loop stalls on the first show-failure: `OnAdHidden` does NOT fire after a show-fail, so the next ad is never loaded.
- `compiles_cleanly` — the authoritative "does this integration actually build" check, delegated to `scripts/compile-check.sh` (Unity batch-mode — the only compiler that sees Unity's assemblies, asmdefs and scripting defines). **PASS** when the project compiles with no `error CS####`; **one FAIL per compile error** with `location` = `<file>:<line>` and `detail` carrying the `CS####: message` (catches the docs-transcription class — unqualified nested enum, wrong property casing — without bespoke per-bug rules); **WARN** (non-blocking) when the check is skipped (no Unity located / `METICA_SKIP_COMPILE=1`) or Unity could not complete (license/timeout/crash). On by default; the plugin's own test suites export `METICA_SKIP_COMPILE=1` so synthetic fixtures never launch Unity.
- `max_api_use_metica` — emits **one row per match** for every Max-API call site whose replacement is documented in `references/max-metica-api-map.tsv` with `kind=rename` or `kind=signature-change`. The scan covers all non-exempt namespaces — `MaxSdk.`, `MaxSdkBase.`, `MaxSdkCallbacks.`, `MaxCmpService.` (not just `MaxSdk.`; `MaxSdkUtils.*` is exempt). `level` is **FAIL** in any file that also references `MeticaSdk.` (Metica owns the live `AppLovinSdk` instance, so the direct `MaxSdk.*` call is dead) and **ADVISORY** in a pure-Max file (e.g. a side-by-side `AdManager.cs` wrapper). **Exemption:** a Max call site reachable only under the false branch of a `MeticaAdService.UseMetica` switch (the integrator's `MAX_MODE=switchable` output) is the sanctioned coexistence path — not flagged; the validator verifies the gate by reading the code (the integrator's Task prompt may state `MAX_MODE=switchable` as context, never trusted alone), and an ungated call keeps the FAIL model. `detail` carries the suggested replacement. Single **PASS** row when no matches anywhere.
- `max_api_unsupported` — companion rule for `kind=drop` rows (no MeticaSdk equivalent — App Open Ads, segment targeting, expanded/collapsed banner callbacks, etc.). Same FAIL/ADVISORY/PASS model **and the same switchable-gate exemption**. `detail` advises removing the call or isolating it behind a Max-only code path. `MaxSdkUtils.*` is exempt (stateless helpers, mix-safe).
- `metica_deprecated_api` — **ADVISORY**. Use of an **obsoleted** or **signature-changed** MeticaSDK symbol per `references/metica-sdk-migration.md` for the installed SDK version (seed: `MeticaSmartFloors.IsSuccess` → `IsForcedHoldout` / `UserGroup`). Obsolete symbols still compile (`[Obsolete]` warns, so `compiles_cleanly` misses them); this is the post-upgrade confirmation that no stale usage remains. `detail` carries the replacement. Single **PASS** row when no matches.
- `ab_assignment_initialized` / `ab_assignment_decision_timing` / `ab_assignment_remote_config_reported` / `ab_assignment_single_route` / `ab_assignment_user_id_known` / `ab_assignment_ads_init_reported` / `ab_assignment_placements_tagged` - **emitted only when the AB Assignment package (`com.abassignment.unity`) is present**; `references/ab-assignment.md` is the source of truth for all seven. `_initialized`: `ABAssignment.Initialize` once at app start with MeticaSDK's app id and API key. `_decision_timing` (behavioral): the group is first read when ads start, never at app start. `_remote_config_reported` (behavioral, automatic mode): every Remote Config outcome is reported, only server values are passed, no in-app default for `metica_assignment`. `_single_route` (behavioral): the MeticaSDK ads init and the game's MAX init are on opposite branches of the runtime decision (an analytics-only init before it, `InitializeAnalytics` or `Initialize` with a `null` `MeticaMediationInfo`, is fine). `_user_id_known` (behavioral): every user id reaching MeticaSDK or MAX is `ABAssignment.UserId` or reported to the package, `MaxSdk.SetUserId` runs before `MaxSdk.InitializeSdk`, every `MeticaInitConfig` has the same id, and in automatic mode both routes use the same one; a `null` MeticaSDK user id FAILs here even though `user_id_not_test_value` passes it. `_ads_init_reported` (behavioral): `ReportAdsInit` start and outcome on both routes. `_placements_tagged` (behavioral): every placement goes through `TagPlacement` on both routes, and each banner / MRec placement setter runs after every create of its ad view. All are FAIL-capable, with ADVISORY when a path cannot be traced. A Max call on the false branch of the package's decision is the Baseline route and gets the max-API rules' switchable-gate exemption.

**Status rule:** `status = "FAIL"` if top-level `error != null` or any check has `level: "FAIL"`. `ADVISORY` and `WARN` never affect status.

**Concrete example:**

```json
{
  "schema": "validator",
  "status": "FAIL",
  "error": null,
  "warnings": [],
  "checks": [
    { "rule": "init_count",               "location": "Assets/Scripts/Metica/MeticaAdService.cs:14", "level": "PASS", "detail": "MeticaSdk.Initialize called exactly once." },
    { "rule": "privacy_before_init",       "location": "Assets/Scripts/Metica/MeticaAdService.cs:14", "level": "PASS", "detail": "SetHasUserConsent and SetDoNotSell called before Initialize." },
    { "rule": "placeholder_ids_replaced",  "location": "Assets/Scripts/Metica/MeticaAdService.cs:18", "level": "FAIL", "detail": "Placeholder credential leaked into source (YOUR_* / REPLACE_ME). Replace with real values before shipping." },
    {
      "rule": "rewarded_reload_on_hidden",
      "location": "Assets/Scripts/Metica/MeticaModule.cs:833",
      "level": "PASS",
      "confidence": "high",
      "evidence": [
        { "file": "Assets/Scripts/Metica/MeticaModule.cs", "line": 833, "snippet": "void RewardedAdsView_OnAdClosed(MeticaAd ad)", "role": "entry" },
        { "file": "Assets/Scripts/Metica/MeticaModule.cs", "line": 838, "snippet": "if (m_IsAutoReload) RestartRewardedCycle();",          "role": "hop" },
        { "file": "Assets/Scripts/Metica/MeticaModule.cs", "line": 712, "snippet": "MeticaSdk.Ads.LoadRewarded(m_Config.rewardedID);",      "role": "terminal" }
      ],
      "reasoning": "OnAdClosed → RestartRewardedCycle → LoadRewarded, guarded by the auto-reload flag set on init. The call chain proves reload is reachable even though no Load appears textually inside the handler.",
      "unresolved": []
    }
  ]
}
```

---

## `ab-assignment-scan` (script output)

`scripts/ab-assignment-scan.sh <project>` prints one JSON object; the `ab-assignment` skill saves it and passes its path to the validator as `AB_SCAN`.

- `schema`: `"ab-assignment-scan"`; `project`: the absolute project path.
- `mode`: `client-managed` when every `ABAssignment.SetAssignmentMode` call in game code or a studio wrapper passes `AssignmentMode.ClientManaged`; `unknown` when a call passes something else (a variable, a conditional) or the calls disagree: `for_the_model` then asks, and the Remote Config verdict is left out; otherwise `automatic`. Comments inside the call are ignored.
- Key order: `verdicts`, `for_the_model`, then `hits`, so a truncated read keeps the verdicts.
- Scanned: `.cs` files under `Assets/`, `Packages/` and `Library/PackageCache/`.
  Skipped: `Assets/MeticaSdk/`, `Assets/MaxSdk/`, the Unity, AppLovin, Google and Metica packages, paths Unity does not import (a folder ending in `~`, a name starting with `.`), `Editor` folders, `Tests` folders inside a package, a folder holding `AB.Assignment.asmdef`, `Metica.SDK.asmdef`, `Metica.Core.asmdef` or `MaxSdk.Scripts.asmdef` (an SDK copy bundled in a wrapper, or the AB Assignment source copied into `Assets/`), and a file under `Assets/` declaring `namespace AB.Assignment`.
- `hits[]`: `{ file, line, owner, definition, kinds[], code }`. `file` is relative to the project; `owner` is `game`, `sample` (under `Assets/Samples/`) or `wrapper:<package>`; `definition` is true when the line only declares a method, delegate or type member with a scanned name (modifiers, attributes and explicit interface names included); `code` is the line, cut at 240 bytes, with every string literal of 20 or more characters from letters, digits and `_ . + / = : -` that holds a digit replaced by `"<redacted>"`, so keys stay out of the transcript; `kinds` holds `metica_init`, `metica_init_analytics`, `metica_init_config`, `max_init`, `max_set_user_id`, `tag_placement`, `banner_mrec_create`, `banner_mrec_show`, `banner_mrec_placement_setter`, `fullscreen_show` and `ABAssignment.<Method>`.
- Only a hit with `definition` false and an owner of `game` or `wrapper:<package>` decides a verdict.
- `verdicts[]`: `{ rule, level: "FAIL", reason, sites }`, final per "Scan verdicts" in `references/ab-assignment.md`.
- `for_the_model[]`: questions the scan cannot decide: packages `Packages/manifest.json` lists with no source under `Packages/` or `Library/PackageCache/` (SDK and Unity packages left out), the call order of `MaxSdk.SetUserId` and `MaxSdk.InitializeSdk`, banner-like calls outside the `MaxSdk` / `MeticaSdk.Ads` API, a call found only in sample code, and the assignment mode when `mode` is `unknown`.

---

## `integrator` (no JSON contract)

The integrator does not emit JSON — it is the orchestrator. Its final message to the user includes:

1. Whether MaxSDK was present.
2. SDK version installed.
3. Files created / edited (list).
4. Compat-checker summary (one line).
5. Validator summary (one line + `PASS`/`FAIL`).
6. Rollback command (`git reset --hard pre-metica-integration`) **only when the autofix loop cannot clear all FAILs** (a `surface`-class FAIL other than an `ab_assignment_*` row remains, or 3 iterations are exhausted) — never on a FAIL the loop fixes. See the reaction section below.
7. (MaxSDK present + remote-config provider detected) Cohort-gating recipe — see `agents/unity-integrator.md` Step 7.
8. (AB Assignment package present) That the original Max path was kept and that the `ab-assignment` skill wires the package, in place of item 7 - see `agents/unity-integrator.md` Step 7.

The `pre-metica-integration` git tag is created by the integrator before any file change (see integrator.md, workflow step 4).

### Integrator's reaction to sub-agent results

- `compat-checker.status == BLOCK` → abort, print the `FAIL` rows, exit. Do not prompt to override.
- `compat-checker.status == PASS` with any `WARN` → continue, surface warnings.
- `validator.status == FAIL` → run the **integrator-owned autofix loop** (classify each FAIL as `autofix` / `prompt` / `surface`, apply edits with an anchor re-check, log to `$PROJECT/.metica-integration.log`, re-validate; **max 3 iterations**). A `compiles_cleanly` FAIL is **autofix-eligible when the cited file was created or edited by this run** (per the checkpoint log's `WROTE`/`EDITED` lines; the re-validate re-runs the compile, so a wrong fix is caught within the iteration cap) and `surface`-class otherwise (printed verbatim with `file:line`, not auto-edited). Only when the loop cannot clear all FAILs (a `surface`-class FAIL other than an `ab_assignment_*` row remains, or 3 iterations are exhausted) print the rollback command and exit non-zero. When the only FAILs left are `ab_assignment_*` rows, print no rollback command, point the user to the `ab-assignment` skill, and still exit non-zero. Never auto-rollback — rollback stays a *hint*. The validator itself remains **read-only**; the integrator owns all edits and prompts. See `agents/unity-integrator.md` Step 6.5.
- A `compiles_cleanly` **WARN** (compile skipped — no Unity located / `METICA_SKIP_COMPILE=1` — or could not complete) is non-blocking: surface it in the final report so the user knows the build was not verified, but it does not trigger the autofix loop or affect status.
- **Behavioral checks** split into two groups by the level they emit:
  - **Gating** (`*_reload_on_hidden`, `placement_ids_match`, `adunit_routing_unreliable`, `load_callback_fields_unreliable`, `default_adunit_is_applovin`, `smartfloors_group_branch_complete`, `no_load_during_show`, `banner_recreate_delay`, `banner_setter_after_create` / `mrec_setter_after_create`, `interstitial_setter_after_create` / `rewarded_setter_after_create`, `threepa_forwarder_in_revenue_paid`, `callbacks_fire_on_every_path`, `init_callback_all_paths`, `init_gated_on_cmp`, `init_reentry_guarded`, `retry_ownership`, `sdk_calls_on_main_thread`, and the `ab_assignment_*` rules): emit `PASS`/`FAIL`, so they gate `status` like any other check — a `FAIL` triggers the autofix loop, a `PASS` is trusted. **Exception:** `adunit_routing_unreliable`, `load_callback_fields_unreliable`, `default_adunit_is_applovin`, `smartfloors_group_branch_complete`, `no_load_during_show`, `banner_recreate_delay`, `threepa_forwarder_in_revenue_paid`, `callbacks_fire_on_every_path`, `init_callback_all_paths`, `init_gated_on_cmp`, `retry_ownership`, `sdk_calls_on_main_thread`, and `ab_assignment_*` FAILs are **`surface`-class** (`ab_assignment_*` rows are left to the `ab-assignment` skill and alone never trigger the rollback hint; removing ad-unit-id routing, removing a payload-field show/load gate, swapping a Metica-dedicated configured ad unit back to the game's AppLovin unit, fixing a group branch that starves a group of ads, rescheduling a mid-show load, removing a group-asymmetric banner recreate delay, relocating a 3PA forwarder, or fixing a missed-callback / init / consent-ordering / retry / off-main-thread path is game-logic redesign, not a line edit — surfaced for a human); the setter-ordering FAILs are autofix-eligible only when create and setter sit in the same method (else `surface`). A behavioral FAIL with non-empty `unresolved` (the validator was unsure) is also **`surface`-class** — never fed to the autofix loop; a human decides.
  - **ADVISORY-only** (`*_show_ready_guard`, `*_show_after_init`, `*_load_after_init`, `load_dedup_flag_wedge`, `format_path_symmetry`, `holdout_matches_baseline`, `dead_code_signal`, `metica_deprecated_api`): always emit `level: ADVISORY`, so per the Status rule above they surface in the report but never affect `status` and never trigger the autofix loop. (`retry_ownership` is ADVISORY for the dead-counter case, FAIL only when auto-retry is disabled with no client retry.)

  Surface each verdict's `evidence`/`reasoning` in the report regardless of group.

---

## Changing a contract

To change a contract, edit the producing sub-agent's prose and this doc **in the same commit**, keeping the two in lockstep. The plugin release version (`.claude-plugin/plugin.json` + `marketplace.json`) is the only semver in the repo — see the version-bump convention in `CLAUDE.md`.
