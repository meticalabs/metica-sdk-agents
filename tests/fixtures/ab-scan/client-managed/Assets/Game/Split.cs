public static class Split
{
    static void Init()
    {
        ABAssignment.SetAssignmentMode(
            AssignmentMode.ClientManaged);
        ABAssignment.Initialize(new ABAssignmentOptions("app", "key"));
        ABAssignment.ReportAdsInit(AdsInitStage.Started);
    }
}
