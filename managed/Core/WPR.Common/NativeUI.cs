using System;

namespace WPR.Common
{
    // OHOS: notifications are surfaced via hilog / ArkTS shell instead of native desktop toasts.
    public static class NativeUI
    {
        public static object? NotificationManager { get; set; }

        public static void Initialize(object hostControl = null)
        {
        }
    }
}
