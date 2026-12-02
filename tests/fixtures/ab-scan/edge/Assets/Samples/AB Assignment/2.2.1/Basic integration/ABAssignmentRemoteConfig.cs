namespace ABAssignmentSample
{
    public static class ABAssignmentRemoteConfig
    {
        public static void Fetch() {
            ABAssignment.ReportRemoteConfig(RemoteConfigStatus.Success, null, null);
        }
    }
}
