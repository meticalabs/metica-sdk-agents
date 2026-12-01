using System;
using System.Threading.Tasks;
using AB.Assignment;
using Metica;
using Northwind.AdKit;

namespace SampleGame
{
    public static class AdsManager
    {
        public static bool Ready { get; private set; }

        public static async Task StartAds()
        {
            if (ABAssignment.Current.RunMetica)
            {
                await StartMeticaRoute();
            }
            else
            {
                await StartMaxRoute();
            }
        }

        private static async Task StartMeticaRoute()
        {
            ABAssignment.ReportAdsInit(AdsInitStage.Started);
            MeticaInitResponse response;
            try
            {
                response = await AdKit.StartMetica(GameConfig.MeticaApiKey, GameConfig.MeticaAppId,
                    ABAssignment.UserId, GameConfig.MaxSdkKey);
            }
            catch (Exception e)
            {
                ABAssignment.ReportAdsInit(AdsInitStage.Failed, e.Message);
                return;
            }
            ABAssignment.ReportAdsInit(AdsInitStage.Succeeded, null,
                response.SmartFloors?.UserGroup.ToString(), response.SmartFloors?.IsForcedHoldout);
            Ready = true;
        }

        private static async Task StartMaxRoute()
        {
            MaxSdk.SetUserId(ABAssignment.UserId);
            ABAssignment.ReportAdsInit(AdsInitStage.Started);
            bool initialized = await AdKit.StartMax();
            if (initialized)
            {
                ABAssignment.ReportAdsInit(AdsInitStage.Succeeded);
                Ready = true;
            }
            else
            {
                ABAssignment.ReportAdsInit(AdsInitStage.Failed, "MAX failed to initialize");
            }
        }

        public static void ShowInterstitial(string placement)
        {
            if (!Ready)
            {
                return;
            }
            AdKit.ShowInterstitial(GameConfig.InterstitialAdUnitId, ABAssignment.TagPlacement(placement));
        }

        public static void ShowRewarded(string placement)
        {
            if (!Ready)
            {
                return;
            }
            AdKit.ShowRewarded(GameConfig.RewardedAdUnitId, ABAssignment.TagPlacement(placement));
        }
    }
}
