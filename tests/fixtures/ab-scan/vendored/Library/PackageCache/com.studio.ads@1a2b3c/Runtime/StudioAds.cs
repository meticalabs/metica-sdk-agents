public static class StudioAds
{
    public static void Start()
    {
        MaxSdk.InitializeSdk();
        MaxSdk.CreateBanner("banner-unit", MaxSdkBase.BannerPosition.BottomCenter);
    }
}
