using System;
using System.IO;
using System.Threading;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace WPR.Common
{
    // C7: file-based dialog bridge between managed game code (Guide / MessageBox) and the
    // ArkTS shell. The shell polls ui_request.json while a game session is active, shows an
    // overlay dialog and answers with ui_response.json. All writes are tmp + rename so the
    // other side never observes a partial file.
    public static class UiBridge
    {
        private static readonly object Gate = new object();

        private static string? TryDataRoot()
        {
            try
            {
                Configuration? cfg = Configuration.Current;
                if (cfg == null)
                {
                    return null;
                }
                string? root = cfg.DataStorePath;
                if (string.IsNullOrEmpty(root))
                {
                    return null;
                }
                return root;
            }
            catch
            {
                return null;
            }
        }

        private static void WriteAtomic(string path, string content)
        {
            string tmp = path + ".tmp";
            File.WriteAllText(tmp, content);
            if (File.Exists(path))
            {
                File.Delete(path);
            }
            File.Move(tmp, path);
        }

        private static void SafeDelete(string path)
        {
            try
            {
                if (File.Exists(path))
                {
                    File.Delete(path);
                }
            }
            catch
            {
            }
        }

        // Returns the selected button index. On timeout / missing bridge returns focusButton.
        public static int ShowMessageBox(string title, string text, string[] buttons, int focusButton, int icon, int timeoutMs = 120000)
        {
            if (buttons == null || buttons.Length == 0)
            {
                buttons = new[] { "确定" };
            }
            int fallback = Math.Max(0, Math.Min(focusButton, buttons.Length - 1));
            string? root = TryDataRoot();
            if (root == null)
            {
                return fallback;
            }
            string reqPath = Path.Combine(root, "ui_request.json");
            string respPath = Path.Combine(root, "ui_response.json");
            lock (Gate)
            {
                try
                {
                    string id = Guid.NewGuid().ToString("N");
                    string payload = JsonConvert.SerializeObject(new
                    {
                        id,
                        kind = "messagebox",
                        title = title ?? string.Empty,
                        text = text ?? string.Empty,
                        buttons,
                        focusButton = fallback,
                        icon
                    });
                    SafeDelete(respPath);
                    WriteAtomic(reqPath, payload);
                    DateTime deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs);
                    while (DateTime.UtcNow < deadline)
                    {
                        if (File.Exists(respPath))
                        {
                            try
                            {
                                JObject jo = JObject.Parse(File.ReadAllText(respPath));
                                if ((string?)jo["id"] == id)
                                {
                                    int idx = (int?)jo["button"] ?? fallback;
                                    SafeDelete(respPath);
                                    return Math.Max(0, Math.Min(idx, buttons.Length - 1));
                                }
                            }
                            catch
                            {
                            }
                        }
                        Thread.Sleep(120);
                    }
                    return fallback;
                }
                catch
                {
                    return fallback;
                }
                finally
                {
                    SafeDelete(reqPath);
                }
            }
        }

        // Returns the entered text; on timeout / missing bridge returns defaultText.
        public static string? ShowInputBox(string title, string text, string defaultText, int timeoutMs = 300000)
        {
            string fallback = defaultText ?? string.Empty;
            string? root = TryDataRoot();
            if (root == null)
            {
                return fallback;
            }
            string reqPath = Path.Combine(root, "ui_request.json");
            string respPath = Path.Combine(root, "ui_response.json");
            lock (Gate)
            {
                try
                {
                    string id = Guid.NewGuid().ToString("N");
                    string payload = JsonConvert.SerializeObject(new
                    {
                        id,
                        kind = "inputbox",
                        title = title ?? string.Empty,
                        text = text ?? string.Empty,
                        defaultText = fallback
                    });
                    SafeDelete(respPath);
                    WriteAtomic(reqPath, payload);
                    DateTime deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs);
                    while (DateTime.UtcNow < deadline)
                    {
                        if (File.Exists(respPath))
                        {
                            try
                            {
                                JObject jo = JObject.Parse(File.ReadAllText(respPath));
                                if ((string?)jo["id"] == id)
                                {
                                    string? value = (string?)jo["text"];
                                    SafeDelete(respPath);
                                    return value ?? fallback;
                                }
                            }
                            catch
                            {
                            }
                        }
                        Thread.Sleep(120);
                    }
                    return fallback;
                }
                catch
                {
                    return fallback;
                }
                finally
                {
                    SafeDelete(reqPath);
                }
            }
        }
    }
}
