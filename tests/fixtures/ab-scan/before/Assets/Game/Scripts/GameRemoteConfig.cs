using System;
using AB.Assignment;
using Firebase.Extensions;
using Firebase.RemoteConfig;

namespace SampleGame
{
    public static class GameRemoteConfig
    {
        public static event Action Updated;

        public static void Fetch()
        {
            FirebaseRemoteConfig rc = FirebaseRemoteConfig.DefaultInstance;
            rc.FetchAsync(TimeSpan.Zero).ContinueWithOnMainThread(fetchTask =>
            {
                if (fetchTask.IsFaulted || fetchTask.IsCanceled || rc.Info.LastFetchStatus != LastFetchStatus.Success)
                {
                    ABAssignment.ReportRemoteConfig(RemoteConfigStatus.FetchFailed, null, "fetch failed");
                    return;
                }
                rc.ActivateAsync().ContinueWithOnMainThread(activateTask =>
                {
                    if (activateTask.IsFaulted || activateTask.IsCanceled)
                    {
                        ABAssignment.ReportRemoteConfig(RemoteConfigStatus.ActivationFailed, null, "activate failed");
                        return;
                    }
                    ConfigValue value = rc.GetValue("metica_assignment");
                    ABAssignment.ReportRemoteConfig(RemoteConfigStatus.Success,
                        value.Source == ValueSource.RemoteValue ? value.StringValue : null, null);
                    Updated?.Invoke();
                });
            });
        }
    }
}
