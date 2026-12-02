using Firebase;
using Firebase.Extensions;
using UnityEngine;

namespace SampleGame
{
    public class LoadingScreen : MonoBehaviour
    {
        [SerializeField] private GameObject privacyPopup;

        private void Start()
        {
            FirebaseApp.CheckAndFixDependenciesAsync().ContinueWithOnMainThread(task =>
            {
                if (task.Result == DependencyStatus.Available)
                {
                    GameRemoteConfig.Fetch();
                }
            });
            privacyPopup.SetActive(true);
        }

        public async void OnPrivacyAccepted()
        {
            privacyPopup.SetActive(false);
            await AdsManager.StartAds();
        }
    }
}
