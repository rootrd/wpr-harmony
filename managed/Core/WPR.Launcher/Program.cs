using System;
using System.IO;
using System.Reflection;
using System.Threading;
using WPR;
using WPR.Common;
using WPR.Models;

namespace WPR.Launcher
{
    public static class Program
    {
        // Entry point invoked by libwprhost.so (Mono embed) on the SDL game thread.
        // entryPoint: "<AssemblyFile.dll>|<Namespace.Type>" (from AppManifest.xaml)
        // Mono's desktop mscorlib IsolatedStorage requires AppDomain.ApplicationIdentity (no public setter).
        // XNA/WP games rely on IsolatedStorageFile.GetUserStoreForApplication(); inject an identity via reflection.
        private static void EnsureApplicationIdentity()
        {
            try
            {
                FieldInfo? f = typeof(AppDomain).GetField("_applicationIdentity", BindingFlags.Instance | BindingFlags.NonPublic);
                if (f == null || f.GetValue(AppDomain.CurrentDomain) != null)
                {
                    return;
                }
                Type? idType = Type.GetType("System.ApplicationIdentity");
                if (idType == null)
                {
                    return;
                }
                object id = Activator.CreateInstance(idType, new object[] { "WPR" })!;
                f.SetValue(AppDomain.CurrentDomain, id);
                Console.WriteLine("[WPR.Launcher] ApplicationIdentity injected: " + id);
            }
            catch (Exception ex)
            {
                Console.WriteLine("[WPR.Launcher] ApplicationIdentity inject failed: " + ex.Message);
            }
        }

        private static void WriteStatus(string dataRoot, string text)
        {
            try
            {
                if (string.IsNullOrEmpty(dataRoot)) return;
                string path = Path.Combine(dataRoot, "runtime_status.txt");
                string tmp = path + ".tmp";
                File.WriteAllText(tmp, text);
                if (File.Exists(path)) File.Delete(path);
                File.Move(tmp, path);
            }
            catch
            {
            }
        }

        private static string OneLine(string text, int maxLen)
        {
            if (string.IsNullOrEmpty(text)) return "";
            text = text.Replace('\r', ' ').Replace('\n', ' ');
            return text.Length > maxLen ? text.Substring(0, maxLen) + "..." : text;
        }

        public static int Main(string installDir, string entryPoint, string runtimeDir)
        {
            string dataRootForStatus = "";
            try
            {
                // C7: fixed culture policy. Number/date parsing and formatting in game code must not
                // depend on the device locale (e.g. decimal comma); UI resources still follow the system.
                try
                {
                    System.Globalization.CultureInfo.DefaultThreadCurrentCulture = System.Globalization.CultureInfo.InvariantCulture;
                    System.Threading.Thread.CurrentThread.CurrentCulture = System.Globalization.CultureInfo.InvariantCulture;
                }
                catch
                {
                }
                EnsureApplicationIdentity();
                installDir = installDir.TrimEnd('/');
                Console.WriteLine("[WPR.Launcher] installDir=" + installDir + " entry=" + entryPoint + " runtime=" + runtimeDir);

                // <filesDir>/wpr/apps/<productId> -> data root <filesDir>/wpr
                string appsDir = Path.GetDirectoryName(installDir);
                string dataRoot = Path.GetDirectoryName(appsDir);
                dataRootForStatus = dataRoot;
                if (!Directory.Exists(installDir))
                {
                    Console.WriteLine("[WPR.Launcher] install dir missing");
                    WriteStatus(dataRoot, "ERROR:游戏安装目录缺失，请重新导入 XAP");
                    return -10;
                }

                string productId = Path.GetFileName(installDir);
                WPR.WindowsCompability.Application.Current.ProductId = productId;
                try { Environment.SetEnvironmentVariable("WPR_PRODUCT_ID", productId); } catch { }
                string quitFlag = Path.Combine(dataRoot, "quit_requested");
                try { if (File.Exists(quitFlag)) File.Delete(quitFlag); } catch { }
                Configuration.Current = new Configuration(dataRoot);
                Configuration.Current.DataStorePath = dataRoot;
                Directory.CreateDirectory(Configuration.Current.DataPath("Database"));
                Console.WriteLine("[WPR.Launcher] dataRoot=" + dataRoot + " product=" + productId);
                // Fresh per-launch achievement notification stream consumed by the ArkTS shell.
                try
                {
                    File.WriteAllText(Configuration.Current.DataPath("notifications.jsonl"), "");
                }
                catch
                {
                }
                WriteStatus(dataRoot, "STARTING");

                string asmFile = productId + ".dll";
                string entryType = entryPoint;
                int bar = entryPoint.IndexOf('|');
                if (bar > 0)
                {
                    asmFile = entryPoint.Substring(0, bar);
                    entryType = entryPoint.Substring(bar + 1);
                }
                if (!asmFile.ToLowerInvariant().EndsWith(".dll"))
                {
                    asmFile += ".dll";
                }

                // First-launch IL patching (Mono.Cecil): redirect XNA/WP types to WPR compat assemblies.
                string marker = Path.Combine(installDir, ".wpr_patched");
                if (!File.Exists(marker))
                {
                    Console.WriteLine("[WPR.Launcher] patching assemblies in " + installDir);
                    try
                    {
                        ApplicationPatcher patcher = new ApplicationPatcher();
                        patcher.Patch(installDir, p => { }, CancellationToken.None);
                        File.WriteAllText(marker, DateTime.Now.ToString("o"));
                        Console.WriteLine("[WPR.Launcher] patch done");
                    }
                    catch (Exception pex)
                    {
                        Console.WriteLine("[WPR.Launcher] patch exception: " + pex);
                        WriteStatus(dataRoot, "ERROR:游戏程序集兼容处理失败，安装包可能不完整");
                        return -11;
                    }
                }

                WPR.Models.Application app = new WPR.Models.Application
                {
                    Name = productId,
                    ProductId = productId,
                    ApplicationType = ApplicationType.XNA,
                    Assembly = asmFile,
                    EntryPoint = entryType,
                    InstalledTime = DateTime.Now,
                    PatchedVersion = ApplicationPatcher.Version
                };

                Console.WriteLine("[WPR.Launcher] ApplicationLaunch.Start asm=" + asmFile + " type=" + entryType);
                WriteStatus(dataRoot, "RUNNING");
                try
                {
                    ApplicationLaunch.Start(app).GetAwaiter().GetResult();
                }
                catch (Exception runEx)
                {
                    // Borrowed from Bubbleshum/WPR exit-tolerance: a title that trips over its own
                    // teardown after the user asked to exit should not land on an error screen.
                    bool userQuit = false;
                    try { userQuit = File.Exists(quitFlag); } catch { }
                    if (!userQuit) throw;
                    Console.WriteLine("[WPR.Launcher] user-requested exit: ignored teardown exception: " + OneLine(runEx.ToString(), 300));
                    try { if (File.Exists(quitFlag)) File.Delete(quitFlag); } catch { }
                }
                Console.WriteLine("[WPR.Launcher] game exited normally");
                WriteStatus(dataRoot, "EXITED");
                return 0;
            }
            catch (Exception ex)
            {
                Console.WriteLine("[WPR.Launcher] EXCEPTION: " + ex);
                WriteStatus(dataRootForStatus, "ERROR:游戏运行异常: " + OneLine(ex.Message, 160));
                return -1;
            }
        }
    }
}
