using AB.Assignment;
using UnityEngine;

public static class Boot
{
    [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.BeforeSceneLoad)]
    static void InitAssignment() => ABAssignment.Initialize(new ABAssignmentOptions("app", "key"));

    static void SetAdUserId(string id) => MaxSdk.SetUserId(id);

    static void ReportStart() { ABAssignment.ReportAdsInit(AdsInitStage.Started); }

    public static void StartAds()
    {
        ABAssignmentSample.ABAssignmentRemoteConfig.Fetch();
        if (ABAssignment.Current.RunMetica) return;
        SetAdUserId(ABAssignment.UserId);
        ReportStart();
        MaxSdk.InitializeSdk ();
    }

    public static void ShowBanner(Offer offer) {
        PromoBanner.Show(offer);
        shopUi.ShowBanner(offer);
        if (MeticaSdk.IsInitialized) shopUi.ShowBanner(offer);
        // MaxSdk.InitializeSdk(); comment only
    }
}
