public class AdsBoot
{
    void Start()
    {
        if (mode == AssignmentMode.ClientManaged) return;
        if (ABAssignment.Current.RunMetica) return;
        MaxSdk.SetUserId(playerId);
        MaxSdk.InitializeSdk();
        MaxSdk.CreateBanner(bannerAdUnitId, bannerConfiguration);
        MaxSdk.ShowBanner(bannerAdUnitId);
    }
}
