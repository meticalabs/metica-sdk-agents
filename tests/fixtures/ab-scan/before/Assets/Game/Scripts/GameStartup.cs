using AB.Assignment;
using UnityEngine;

namespace SampleGame
{
    public static class GameStartup
    {
        [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.BeforeSceneLoad)]
        private static void InitializeAbAssignment()
        {
            ABAssignment.Initialize(new ABAssignmentOptions(GameConfig.MeticaAppId, GameConfig.MeticaApiKey));
        }
    }
}
