public static class StudioMeticaRoute
{
    public static async void Start(MeticaInitConfig config, MeticaMediationInfo mediation) { await MeticaSdk.InitializeAsync(config, mediation); }
}
