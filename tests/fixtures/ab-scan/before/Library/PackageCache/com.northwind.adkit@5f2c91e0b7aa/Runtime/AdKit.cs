using System.Threading.Tasks;
using Metica;
using Metica.Ads;

namespace Northwind.AdKit
{
    public static class AdKit
    {
        public static bool UseMetica { get; private set; }

        public static Task<MeticaInitResponse> StartMetica(string apiKey, string appId, string userId, string maxSdkKey)
        {
            UseMetica = true;
            var config = new MeticaInitConfig(apiKey, appId, userId);
            var mediation = new MeticaMediationInfo(MeticaMediationInfo.MeticaMediationType.MAX, maxSdkKey);
            return MeticaSdk.InitializeAsync(config, mediation);
        }

        public static Task<bool> StartMax()
        {
            UseMetica = false;
            var initialized = new TaskCompletionSource<bool>();
            MaxSdkCallbacks.OnSdkInitializedEvent += configuration =>
                initialized.TrySetResult(configuration.IsSuccessfullyInitialized);
            MaxSdk.InitializeSdk();
            return initialized.Task;
        }

        public static void ShowInterstitial(string adUnitId, string placement)
        {
            if (UseMetica)
            {
                MeticaSdk.Ads.ShowInterstitial(adUnitId, placement);
            }
            else
            {
                MaxSdk.ShowInterstitial(adUnitId, placement);
            }
        }

        public static void ShowRewarded(string adUnitId, string placement)
        {
            if (UseMetica)
            {
                MeticaSdk.Ads.ShowRewarded(adUnitId, placement);
            }
            else
            {
                MaxSdk.ShowRewardedAd(adUnitId, placement);
            }
        }
    }
}
