using AB.Assignment;

interface IAds { void SetBannerPlacement(string adUnitId, string placement); }

public class Ads
{
    void Boot()
    {
        ABAssignment.Initialize(new ABAssignmentOptions("studio-app", "0123456789abcdef0123456789abcdef"));
        ABAssignment.SetAssignmentMode(AssignmentMode.Automatic);
        if (Config.Mode == AssignmentMode.ClientManaged) return;
        ABAssignment.ReportRemoteConfig(RemoteConfigStatus.FetchFailed, null, "fetch failed");
    }

    void StartAds()
    {
        MaxSdk.SetUserId(ABAssignment.UserId);
        ABAssignment.ReportAdsInit(AdsInitStage.Started);
        StudioAds.Start();
    }
}
