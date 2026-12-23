# AB Assignment (`com.abassignment.unity`) integration rules

AB Assignment is Metica's Unity package that splits players into a **Metica** group (ads through MeticaSDK) and a **Baseline** group (ads through the game's own MAX code), keeps the split fixed per install, and reports the group to Metica so revenue can be compared.
It has no dependency on MeticaSDK, MAX or Firebase: the game wires those, and the package only says which route a player takes.

This file is the single source of truth for how the package is wired next to MeticaSDK.
The `ab-assignment` skill (which wires the package) and the validator (`ab_assignment_*` rules) both read it. The integrator reads only "Detecting the package", to keep the game's MAX path when the package is installed.
The package's own README is the upstream reference: <https://github.com/meticalabs/ab-assignment-unity>.
The rules below follow package version 2.3.0, installed with this line in `Packages/manifest.json`:

```json
"com.abassignment.unity": "https://github.com/meticalabs/ab-assignment-unity.git?path=/Packages/com.abassignment.unity#v2.3.0"
```

## Detecting the package

- Present: `Packages/manifest.json` lists `"com.abassignment.unity"`, `Packages/com.abassignment.unity/` exists (embedded copy), the package sources are copied under `Assets/` (an `AB.Assignment.asmdef` or a `namespace AB.Assignment` there), or game code calls `ABAssignment.`. Game code uses `using AB.Assignment;` and the static class `ABAssignment`.
- Legacy: `"com.metica.assignment"` (below 2.0.0, class `MeticaAssignment`). Tell the user to move to `com.abassignment.unity` first; the shapes below use the 2.x names.
- Version: `ReportCustomId`, `SetAssignmentMode` and `ReportClientAssignment` exist from 2.2.0. Check for the symbol in the installed package source, not the version string: the `package.json` at tag v2.2.0 still says 2.1.0, and an embedded or copied package has no manifest pin. A project whose source lacks the symbol and needs its own player id or client-managed mode moves to 2.2.0 or later first. 2.3.0 has the same API as 2.2.x, so moving to it changes no game code (see "Package versions").
- Mode: a `ABAssignment.SetAssignmentMode(AssignmentMode.ClientManaged)` call (the argument, not a comparison elsewhere) means **client-managed** mode; when the argument is a variable or a conditional, the code that sets it decides (the game decides the group and reports it). Otherwise the mode is **automatic** (the package decides from the Firebase Remote Config parameter `metica_assignment`).

## Package versions

What each 2.x release adds to the package's behaviour:

- **2.1.0:** with `"enabled": false` the kill switch wins over `SetDebugOverride(Group.Metica)` in development builds, with a warning that says so. After `ReportAdsInit(SkippedLowMemory)`, one later `Started` plus one outcome is sent as a second `upliftAdsInit` row (rule 7), so analysis takes the last `upliftAdsInit` row per `session_id`.
- **2.2.0 (2.2.1 has the same code and the corrected `package.json` version):** custom id mapping and client-managed assignment.
  - `ABAssignment.ReportCustomId(customId, source = null)` sends an `upliftCustomIdMapping` event that maps a game id to `ABAssignment.UserId` (carried as `assignment_user_id`). It works at any time, before or after `Initialize` and the group decision, and never decides the group.
  - `ABAssignment.SetAssignmentMode(AssignmentMode.ClientManaged)` and `ABAssignment.ReportClientAssignment(group, providerUserId, experimentId = null)` let a game that splits players itself report its group and the user id its ad stack used (`null` until known; reporting it later sends one more event). `upliftAssignment` then has `config_source = "client_managed"`, `assignment_user_id` and, once known, `provider_user_id`. The mode is per session and is set before the group is needed.
- **2.3.0:** every event carries the app version (below). The API is the same as 2.2.x.

### App version on every event (2.3.0)

- Every event the package sends (`upliftAssignment`, `upliftConfigFetch`, `upliftAdsInit`, `upliftCustomIdMapping`) has a top-level `appVersion` field right after `platform`: `eventType`, `eventId`, `appId`, `eventTime`, `userId`, `platform`, `appVersion`, `customPayload`. It is the same field MeticaSDK sends on its own events, and it fills the `appversion` column of the `uplift_assignment`, `uplift_config_fetch` and `uplift_ads_init` tables.
- The value is read once at session start: `Application.version` (the Version in Player Settings) in the Unity package, `PackageInfo.versionName` in the Android library.
- The version is stored with each queued event (key `app_version` in `metica_assignment_queue_v1`), so an event queued by one build and sent by the next keeps the version of the build that logged it. An event queued by 2.2.1 or earlier is sent without `appVersion`.
- An empty version leaves the field out. A version longer than 200 characters is cut like a payload string.
- `customPayload`, the request URL and the `EventLogged` payload are the same as in 2.2.x. The game needs no code for this.

## Rules

| # | Rule | Why |
|---|---|---|
| 1 | Both routes ship in one build and the route is picked at runtime from `ABAssignment.Current.RunMetica`. A compile-time split (`#if`) is not an AB test. | One build has to serve both groups, and the kill switch has to work without a release. |
| 2 | `ABAssignment.Initialize(new ABAssignmentOptions(appId, apiKey))` runs once at app start, before the first scene, with the same app id and API key MeticaSDK gets. A game on a dedicated cluster sets the same `CustomDomain` it gives MeticaSDK. | Events queue on the device until `Initialize` and are sent to Metica by the package itself, for both groups. |
| 3 | The group is decided by the first read of `ABAssignment.Current`, the first `TagPlacement`, or the first `ReportAdsInit`. None of them may run at app start: they run when the game starts ads, after the Remote Config result was reported. A first read reached only after the game's consent flow completes counts as ads start, even when the chain begins in a `RuntimeInitializeOnLoadMethod` and the consent step completes without a user action on later launches. Another asynchronous step alone (a frame wait, an awaited Firebase init) does not count. | A read before the Firebase value arrives leaves the whole session unassigned. Once decided, the group is fixed for the session, so later reads of `Current` are safe. `ABAssignment.UserId` and `TryGetCurrent` are safe at any time. |
| 4 | Automatic mode: the game reports every Remote Config outcome with `ReportRemoteConfig` (fetch failed, activation failed, success), passes the `metica_assignment` value only when its source is the server, and sets no in-app default for it. | The package has no Firebase dependency; it only learns the value from this call. An in-app default would assign players from a value nobody published. A failure before the fetch starts needs no report: the package records a timeout itself. |
| 5 | `RunMetica == true` starts the MeticaSDK ads init only (it sets the MAX user id and starts MAX itself). A game that keeps App Open on MAX may call `MaxSdk.InitializeSdk()` once on this route, in the MeticaSDK init callback or later. A timeout fallback to MAX is ADVISORY. `RunMetica == false` starts the game's own MAX code only. Unassigned players and a kill switch set to off also run the game's own MAX code. An analytics-only MeticaSDK init (`MeticaSdk.InitializeAnalytics`, or `MeticaSdk.Initialize` with a `null` `MeticaMediationInfo`) may run for every player before the decision: it does not start MAX. | Starting both double-initializes MAX. And when MAX is already initialised, MeticaSDK returns before it sets the MAX user id (`ApplovinInitializer`, native SDK 2.6.0, Android and iOS). |
| 6 | Every user id given to MeticaSDK or MAX is known to the package (see "The user id rule"). | Ad revenue is matched to a player's group through this id. |
| 7 | Each route reports `ReportAdsInit(AdsInitStage.Started)` just before it starts its ad SDK, then exactly one of `Succeeded` or `Failed`. A route that skips its ad SDK on a low-memory device reports `SkippedLowMemory` instead; one later `Started` plus one outcome may still follow. The Metica route passes MeticaSDK's own group and forced-holdout flag with `Succeeded`. | It tells Metica whether ads started on each route, and how long that took. |
| 8 | Every placement string that reaches an ad SDK goes through `ABAssignment.TagPlacement`, on both routes: interstitial and rewarded shows, and the banner / MRec placement right after the ad view is created, again after every re-create (a destroy drops it on both routes). A placement setter called before its create is dropped on both routes. A show call with no placement argument, and a banner / MRec the game creates with no placement setter, get `ABAssignment.TagPlacement(null)` (tagged `<group>\|none`). Tag at the call, and never keep a tagged string in PlayerPrefs or a save file: `TagPlacement` returns a tagged string unchanged, so it keeps an old group. A raw placement name never starts with `metica\|`, `baseline\|` or `unassigned\|`, and is best kept free of `\|`. | The tag (`metica\|`, `baseline\|`, `unassigned\|`) lets every revenue report be split by group. It is the only split that works without a user id. It comes back in the revenue callbacks as `adInfo.Placement` on the MAX route and `MeticaAd.placementTag` on the Metica route. |
| 9 | `Initialize`, `ReportRemoteConfig`, `ReportAdsInit`, `SetConsentStatus`, `ReportCustomId`, `SetAssignmentMode`, `ReportClientAssignment` and the first read of `Current` run on the Unity main thread. | Off the main thread the call is logged as an error and ignored. A MAX init callback can arrive off the main thread, so its result is reported after marshalling back. Reporting after an `await` that started on the main thread, on a task the callback completes, is one accepted way. |
| 10 | A game with its own GDPR prompt calls `ABAssignment.SetConsentStatus` with the player's answer. | The answer is sent with every event. It is not the TCF / UMP ad consent. |

Client-managed mode replaces rules 3 and 4: the game calls `SetAssignmentMode(AssignmentMode.ClientManaged)` on every launch before `Initialize`, and `ReportClientAssignment(group, providerUserId)` before it starts ads.
The agents leave the game's own split untouched in this mode.

## The user id rule

The package must know every user id the ad stack uses.

- **The game has its own stable player id:** keep it. Pass that same id to `MeticaInitConfig` on the Metica route and to `MaxSdk.SetUserId` (before `MaxSdk.InitializeSdk`) on the MAX route, and report it with `ABAssignment.ReportCustomId(id)` on every launch, with exactly the string the SDKs get. Revenue is then matched to the group through that mapping, and the package sends it once per session without storing it. The id qualifies only when it exists before the first MeticaSDK init of every launch (an analytics-only init included), a fresh install included, never changes, and is at most 200 characters.
- **The game has no stable player id of its own:** pass `ABAssignment.UserId` on both routes. `AssignmentResult.UserId` (for example `ABAssignment.Current.UserId`) is the same value.
- **The game's own id appears later, or can change:** both SDKs keep `ABAssignment.UserId`, and the game id is reported with `ReportCustomId` as a link once it exists. Never switch the SDK id on a later session: to MeticaSDK that is a new user.
- **Client-managed mode:** the id is reported with `ReportClientAssignment(group, providerUserId)` instead. On the Metica route a `null` user id is acceptable there only because `MeticaInitResponse.UserId` is reported once init returns.

Two more constraints apply to every case:

- MeticaSDK takes the user id from the first init of the process, `MeticaSdk.InitializeAnalytics` included; a later `MeticaInitConfig` with another id is ignored (Unity `MeticaSdk.cs`; Android `MeticaSdk.kt` and iOS `MeticaSdk.swift` at native 2.6.0). Every `MeticaInitConfig` in the game gets the same id.
- Metica assigns trial / holdout per user id: the backend picks the group from the id MeticaSDK sends, and the test ids `metica-force-test` and `metica-force-holdout` select a group by id alone. In a shipped game, a new id therefore makes every existing player a new Metica user with a new draw.
  This holds for a game that passes its own id today, and for one that passes `null`: MeticaSDK reuses the id it generated on the same device (Android 2.5.x derives it from `ANDROID_ID` and the app id, Android 2.6.0 also persists it in `MeticaInitConfig.kt`, iOS 2.6.0 keeps it in the Keychain in `UserIdManager.swift`).
  A shipped game that gives MeticaSDK its own id keeps it; switching needs agreement with Metica. A shipped game that passes `null` cannot keep the generated id in automatic mode, so any explicit id is a switch: the user's decision, never a default.

Observed on a device (MeticaSDK 2.45.6, AppLovin MAX Android SDK 13.6.4):

- With a `null` user id, MeticaSDK generates its own id and hands the same id to MAX. That id differs from `ABAssignment.UserId`, so the package does not know it.
- Without `MaxSdk.SetUserId`, MAX holds no user id at all.
- With an id passed, MeticaSDK and MAX both hold exactly that id.

## Code shapes

`<AdsUserId>` is the id both SDKs get: the game's own id expression when it is a stable id ("The user id rule"), otherwise `ABAssignment.UserId`.
`<GameId>` is the game's own id expression, stable or not.
All shapes need `using AB.Assignment;`. `MaxSdk` and `MaxSdkCallbacks` sit in the global namespace and need no `using`.

App start, before the first scene:

```csharp
[RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.BeforeSceneLoad)]
private static void InitializeAbAssignment()
{
    ABAssignment.Initialize(new ABAssignmentOptions("<METICA_APP_ID>", "<METICA_API_KEY>"));
}
```

The two constructors take their arguments in opposite order: `ABAssignmentOptions(appId, apiKey)` and `MeticaInitConfig(apiKey, appId, userId)`.

Remote Config (automatic mode), added to the game's existing fetch; report before the game's other handlers:

```csharp
// fetch faulted, cancelled, or LastFetchStatus != Success:
ABAssignment.ReportRemoteConfig(RemoteConfigStatus.FetchFailed, null, "fetch failed");
// ActivateAsync faulted or cancelled (returning false is not a failure):
ABAssignment.ReportRemoteConfig(RemoteConfigStatus.ActivationFailed, null, "activate failed");
// fetch and activation fine: pass the value only when it came from the server.
ConfigValue value = FirebaseRemoteConfig.DefaultInstance.GetValue("metica_assignment");
ABAssignment.ReportRemoteConfig(RemoteConfigStatus.Success,
    value.Source == ValueSource.RemoteValue ? value.StringValue : null, null);
```

Ads start: decide once, where the game starts ads (after its consent flow), never at app start. With the integrator's switchable gate, assign the switch; with a branch the studio wrote, branch on the stored value:

```csharp
MeticaAdService.UseMetica = ABAssignment.Current.RunMetica;   // integrator's switchable gate
bool runMetica = ABAssignment.Current.RunMetica;             // hand-written branch: if (runMetica) ... else ...
```

Metica route, in the class that owns the MeticaSDK init:

```csharp
var config = new MeticaInitConfig("<METICA_API_KEY>", "<METICA_APP_ID>", <AdsUserId>);
ABAssignment.ReportAdsInit(AdsInitStage.Started);          // just before MeticaSdk.Initialize
// in OnInitialized, or after an awaited InitializeAsync (MeticaSDK reports a failed init as a forced
// holdout, so this is Succeeded; report Failed only from a catch around an unexpected exception):
ABAssignment.ReportAdsInit(AdsInitStage.Succeeded, null,
    response.SmartFloors?.UserGroup.ToString(), response.SmartFloors?.IsForcedHoldout);
```

MAX route, the game's original bootstrap on the other branch:

```csharp
MaxSdk.SetUserId(<AdsUserId>);                              // before InitializeSdk
ABAssignment.ReportAdsInit(AdsInitStage.Started);
MaxSdk.InitializeSdk();
// in the game's OnSdkInitializedEvent handler, on the Unity main thread:
if (configuration.IsSuccessfullyInitialized) ABAssignment.ReportAdsInit(AdsInitStage.Succeeded);
else ABAssignment.ReportAdsInit(AdsInitStage.Failed, "MAX failed to initialize");
```

When a studio wrapper package (under `Packages/` or `Library/PackageCache/`) calls `MaxSdk.InitializeSdk()`, the same lines go in game code around the call into the wrapper, and the wrapper stays unchanged:

```csharp
MaxSdk.SetUserId(<AdsUserId>);                              // before the wrapper starts MAX
ABAssignment.ReportAdsInit(AdsInitStage.Started);
bool initialized = await StudioAds.InitMediation();         // the wrapper's method that calls MaxSdk.InitializeSdk()
```

When the wrapper starts MAX before any game code runs (from its own `RuntimeInitializeOnLoadMethod`), no game-code line can come first: the wrapper's owner changes the wrapper.

Placements, on both routes:

```csharp
string tagged = ABAssignment.TagPlacement(placement);
MeticaSdk.Ads.ShowInterstitial(adUnitId, tagged);           // Metica route (rewarded: ShowRewarded)
MaxSdk.ShowInterstitial(adUnitId, tagged);                  // MAX route (rewarded: ShowRewardedAd)
MeticaSdk.Ads.SetBannerPlacement(adUnitId, ABAssignment.TagPlacement("banner"));   // right after every CreateBanner
MaxSdk.SetBannerPlacement(adUnitId, ABAssignment.TagPlacement("banner"));          // right after every CreateBanner
// MRec: MeticaSdk.Ads.SetMrecPlacement after CreateMrec, MaxSdk.SetMRecPlacement after CreateMRec.
// The game passed no placement, or set none on a banner / MRec:
MeticaSdk.Ads.ShowInterstitial(adUnitId, ABAssignment.TagPlacement(null));
MaxSdk.SetBannerPlacement(adUnitId, ABAssignment.TagPlacement(null));             // after CreateBanner
```

The game's own id, when it has one (main thread; the label is optional):

```csharp
ABAssignment.ReportCustomId(<GameId>, "player_id");   // stable id: on every launch, next to the ads-start read
                                                      // id that appears later: where <GameId> first exists
```

## Scan verdicts

`scripts/ab-assignment-scan.sh <project>` lists every MeticaSDK init, `MeticaInitConfig`, `MaxSdk.InitializeSdk`, `MaxSdk.SetUserId`, `ABAssignment.*` call, `TagPlacement`, and banner / MRec create, show and placement setter in game code and studio wrappers, as JSON with `file:line`.
It reads `.cs` source one line at a time.
It sees no compiled plugin and no call split across two lines.
A hit with `definition: true` is a method declaration, not a call.
A hit with owner `sample` (code under `Assets/Samples/`) never decides a verdict: when a call exists only there, the scan asks in `for_the_model` whether game code calls into it.
A package that `Packages/manifest.json` lists with no source under `Packages/` or `Library/PackageCache/` is not read: the scan names it in `for_the_model`, unless it is an SDK or Unity package (`com.unity.*`, `com.applovin.*`, `com.google.*`, `com.metica.*`, `com.abassignment.unity`).

Its `verdicts` are final, because a text search proves them.
Neither the skill nor the validator turns one into PASS.
A verdict has one exit, the **scan exit**, and it leads to ADVISORY only.
Take the scan exit only after you read a `file:line` that shows one of these two things:

- **The flagged site is not live code:** it is test or editor code, a string, or inside a block comment.
- **The call the verdict reports as missing is out of the scan's sight:** it is in source the scan did not match (cite the call), or game code on that route calls into a compiled plugin or a package with no source in the project (cite that game-code call).

The row is then ADVISORY, and its `unresolved` names the cited `file:line` and what it shows.
With no such `file:line`, the verdict stays FAIL.

| Scan fact | Rule | Verdict |
|---|---|---|
| A `MaxSdk.InitializeSdk` call and no `MaxSdk.SetUserId` call anywhere | `ab_assignment_user_id_known` | FAIL. Fix: `MaxSdk.SetUserId(<id the Metica route gets>)` in game code, before the call that starts MAX. |
| A `MaxSdk` or `MeticaSdk.Ads` banner / MRec create or show, in game code or a studio wrapper, and no banner / MRec placement setter call anywhere | `ab_assignment_placements_tagged` | FAIL. Fix in game code: a placement setter after the create, with `ABAssignment.TagPlacement(...)` as the placement. When a studio wrapper creates the banner, pass the tagged placement to the wrapper call that takes one; when it takes none, say that the wrapper's owner adds the setter. |
| `ABAssignment` is used and `ABAssignment.Initialize` is never called | `ab_assignment_initialized` | FAIL |
| Automatic mode and no `ABAssignment.ReportRemoteConfig` call | `ab_assignment_remote_config_reported` | FAIL |
| No `ABAssignment.ReportAdsInit` call | `ab_assignment_ads_init_reported` | FAIL |

Any other banner-like call (a name such as `ShowBanner` or `Banner.Show` outside the `MaxSdk` / `MeticaSdk.Ads` API) is a question in `for_the_model`: the name alone does not prove an ad.
Answer it from the game-code call. When it is an ad banner with no `TagPlacement` argument and no placement setter, the rule is FAIL, also when the wrapper behind the call has no source in the project.

The scan's `for_the_model` list holds what text cannot decide.
Answer each question from the code, then judge its rule from the answer.
For call order across files, events and callbacks, use this decision rule:

- **PASS** when you can cite each step of a chain (≥2 evidence entries) that runs the call first on every path: earlier in the same method, an earlier step of an ordered boot sequence (an enum or list that fixes the order), or an `await` that completes before the other call starts.
- **FAIL** when the code shows the opposite order: the call sits in a completion callback of the other (`OnSdkInitializedEvent`, after the `await` that started it), or only on the other route.
- **FAIL** as well when all the code is in the project and no cited step fixes the order (for example the two calls in the `Start()` of two unrelated components).
- **ADVISORY** with `unresolved` only when a step of the chain is in code that is not in the project (a compiled plugin, a package whose source is absent).

## Examples

Each pair shows a FAIL and the fix.
`StudioAds` stands for a studio wrapper under `Packages/` or `Library/PackageCache/` that starts MAX; the fix stays in game code.

`ab_assignment_initialized`

```csharp
// FAIL: the package is used but never initialised, so events stay on the device
var placement = ABAssignment.TagPlacement("level_end");

// PASS
[RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.BeforeSceneLoad)]
static void InitAssignment() => ABAssignment.Initialize(new ABAssignmentOptions("<METICA_APP_ID>", "<METICA_API_KEY>"));
```

`ab_assignment_decision_timing`

```csharp
// FAIL: decided at app start, before Remote Config answers
[RuntimeInitializeOnLoadMethod] static void Boot() { if (ABAssignment.Current.RunMetica) StartMeticaAds(); else StartOwnAds(); }

// PASS: decided where ads start, after the Remote Config report
void OnRemoteConfigReady() { bool runMetica = ABAssignment.Current.RunMetica; if (runMetica) StartMeticaAds(); else StartOwnAds(); }
```

`ab_assignment_remote_config_reported`

```csharp
// FAIL: the outcome never reaches the package
await FirebaseRemoteConfig.DefaultInstance.FetchAndActivateAsync();

// PASS: the three outcomes, server value only (shapes under "Code shapes")
ABAssignment.ReportRemoteConfig(RemoteConfigStatus.Success,
    value.Source == ValueSource.RemoteValue ? value.StringValue : null, null);
```

`ab_assignment_single_route`

```csharp
// FAIL: MAX starts on the Metica route too, before MeticaSDK
MaxSdk.InitializeSdk();
if (ABAssignment.Current.RunMetica) await MeticaSdk.InitializeAsync(config, mediation);

// PASS
if (ABAssignment.Current.RunMetica) await MeticaSdk.InitializeAsync(config, mediation);
else MaxSdk.InitializeSdk();
```

`ab_assignment_user_id_known`

```csharp
// FAIL: the MAX route starts with no user id (the wrapper calls MaxSdk.InitializeSdk inside InitMediation)
else { ABAssignment.ReportAdsInit(AdsInitStage.Started); await StudioAds.InitMediation(); }

// PASS: the same id the Metica route gives MeticaInitConfig, before the wrapper starts MAX
else { MaxSdk.SetUserId(ABAssignment.UserId); ABAssignment.ReportAdsInit(AdsInitStage.Started); await StudioAds.InitMediation(); }
```

`ab_assignment_ads_init_reported`

```csharp
// FAIL: no Started before the MAX init, no outcome after
MaxSdk.InitializeSdk();

// PASS
ABAssignment.ReportAdsInit(AdsInitStage.Started);
MaxSdk.InitializeSdk();   // the outcome is reported from OnSdkInitializedEvent, back on the main thread
```

`ab_assignment_placements_tagged`

```csharp
// FAIL: no placement on the banner, and none on the interstitial
StudioAds.Banner.Show();
MaxSdk.ShowInterstitial(interstitialAdUnitId);

// PASS
StudioAds.Banner.Show(ABAssignment.TagPlacement(null));   // or the wrapper's banner placement setter
MaxSdk.ShowInterstitial(interstitialAdUnitId, ABAssignment.TagPlacement("level_end"));
```

## What stays with the user

- Publishing the `metica_assignment` Remote Config parameter (JSON, no conditions, no in-app default) and stopping any other test that decides Metica on or off.
- The kill switch: publishing the same value with `"enabled": false`.
- `SetConsentStatus`, when the game has its own GDPR prompt.
- The MAX SDK key for the MAX route stays where the game already configures it.
