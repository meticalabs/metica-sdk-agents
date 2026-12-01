using AB.Assignment;
using UnityEngine;

public static class Boot
{
    [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.BeforeSceneLoad)]
    static void InitAssignment() => ABAssignment.Initialize(new ABAssignmentOptions("app", "key"));

    static void SetAdUserId(string id) => MaxSdk.SetUserId(id);

    public static void StartAds()
    {
        ABAssignment.ReportRemoteConfig(RemoteConfigStatus.Success, null, null);
        if (ABAssignment.Current.RunMetica) return;
        SetAdUserId(ABAssignment.UserId);
        ABAssignment.ReportAdsInit(AdsInitStage.Started);
        MaxSdk.InitializeSdk ();
    }

    public static void ShowOffer(Offer offer)
    {
        PromoBanner.Show(offer);
        shopUi.ShowBanner(offer);
        // MaxSdk.InitializeSdk(); comment only
    }
}
