using System;
using System.IO;

namespace Microsoft.Devices
{
    // C7: WP VibrateController on HarmonyOS.
    // Managed game code cannot call @ohos.vibrator directly, so Start/Stop append a small JSON
    // event to <dataRoot>/notifications.jsonl (HOME is set to the app sandbox data root by
    // libwprhost). The ArkTS shell polls the file during a session and drives @ohos.vibrator
    // (ohos.permission.VIBRATE is declared in module.json5).
    public class VibrateController
    {
        private static VibrateController? _Default;
        private static readonly object Gate = new object();

        public static VibrateController Default
        {
            get
            {
                if (_Default == null)
                {
                    _Default = new VibrateController();
                }

                return _Default;
            }
        }

        private static void Append(string json)
        {
            try
            {
                string home = System.Environment.GetEnvironmentVariable("HOME") ?? string.Empty;
                if (home.Length == 0)
                {
                    return;
                }
                string path = Path.Combine(home, "notifications.jsonl");
                lock (Gate)
                {
                    File.AppendAllText(path, json + "\n");
                }
            }
            catch
            {
                // Haptics are best-effort; never let a vibration request break the game.
            }
        }

        public void Start(TimeSpan duration)
        {
            double ms = duration.TotalMilliseconds;
            if (ms <= 0)
            {
                return;
            }
            if (ms > 10000)
            {
                ms = 10000;
            }
            Append("{\"type\":\"vibrate\",\"action\":\"start\",\"ms\":" +
                ((int)ms).ToString(System.Globalization.CultureInfo.InvariantCulture) +
                ",\"time\":\"" + DateTime.Now.ToString("o") + "\"}");
        }

        public void Stop()
        {
            Append("{\"type\":\"vibrate\",\"action\":\"stop\",\"time\":\"" + DateTime.Now.ToString("o") + "\"}");
        }
    }
}
