using Microsoft.Xna.Framework.Input.Touch;
using Microsoft.Xna.Framework;
using System.Reflection;
using WPR.Models;
using WPR.Common;

using Microsoft.Phone.Shell;
using Microsoft.Xna.Framework.GamerServices;

using System;
using System.IO;
using System.Threading.Tasks;
using WPR.XnaCompability;

namespace WPR
{
    public static class ApplicationLaunch
    {
        private static string CurrentProductFolder => Path.Combine(Configuration.Current.DataPath(Application.DataStoreFolder),
            WindowsCompability.Application.Current!.ProductId!);

        static ApplicationLaunch()
        {
            // Mono 6.x on OHOS has no System.Runtime.Loader.AssemblyLoadContext;
            // use the classic AppDomain assembly resolve hook instead.
            AppDomain.CurrentDomain.AssemblyResolve += (sender, args) =>
            {
                string simpleName = new AssemblyName(args.Name).Name;
                string candidate = Path.Combine(CurrentProductFolder, simpleName + ".dll");
                if (File.Exists(candidate))
                {
                    return Assembly.LoadFrom(candidate);
                }
                candidate = Path.Combine(CurrentProductFolder, simpleName + ".exe");
                if (File.Exists(candidate))
                {
                    return Assembly.LoadFrom(candidate);
                }
                return null;
            };
        }

        public static Task Start(Application app, Action<DisplayOrientation>? requestOrientation = null)
        {
            if (app.ApplicationType != ApplicationType.XNA)
            {
                throw new NotSupportedException("Only XNA app is supported!");
            }

            // Setting game folder path
            WindowsCompability.Application.Current.ProductId = app.ProductId;
            string folderPath = CurrentProductFolder;

            FNAPlatform.TitleLocation = folderPath;
            string curDir = Directory.GetCurrentDirectory();

            Assembly assem = Assembly.LoadFrom(Path.Combine(folderPath, AssemblyNameStandardization.Process(app.Assembly)));

            Directory.SetCurrentDirectory(folderPath);

            // Instatiate
            Type? mainType = assem.GetType(app.EntryPoint);

            // OHOS: the host calls this from the dedicated SDL game thread; run inline so
            // SDL/FNA and the XComponent stay on that thread (no extra Task.Run thread).
            {
                using (Game? obj = Activator.CreateInstance(mainType!) as Game)
                {
                    obj!.IsMouseVisible = true;
                    obj!.Window.Title = $"{app.Name} - {app.Author} (Publisher: {app.Publisher})";

#if !__MOBILE__
                    TouchPanel.MouseAsTouch = true;
#endif
                    TouchPanel.EnabledGestures = GestureType.DoubleTap | GestureType.Tap | GestureType.Hold |
                        GestureType.HorizontalDrag | GestureType.VerticalDrag | GestureType.FreeDrag |
                        GestureType.Pinch | GestureType.Flick | GestureType.DragComplete | GestureType.PinchComplete;

                    // OHOS: when the host supplies no orientation handler, emulate the device
                    // rotation inside FNA so Window.CurrentOrientation / OrientationChanged fire
                    // (games like Bejeweled switch UI layout on this event).
                    GraphicsDeviceManager2.RequestOrientation = requestOrientation;
                    if (GraphicsDeviceManager2.RequestOrientation == null)
                    {
                        GraphicsDeviceManager2.RequestOrientation = (orientation) =>
                        {
                            FNAPlatform.RequestOrientationChange(obj!, orientation);
                        };
                    }
                    SignedInGamer.Reset();

                    obj.Activated += (obj, args) =>
                    {
                        PhoneApplicationService.Current!.HandleApplicationStart(true);
                    };

                    GraphicsDeviceManager? manager = obj.Services.GetService(typeof(IGraphicsDeviceManager)) as GraphicsDeviceManager;
                    if (manager != null)
                    {
                        manager.PreparingDeviceSettings += (obj, args) =>
                        {
                            GraphicsDeviceManager2.RequestOrientationChange(
                                args.GraphicsDeviceInformation.PresentationParameters.BackBufferWidth,
                                args.GraphicsDeviceInformation.PresentationParameters.BackBufferHeight
                            );
                        };
                    }

                    obj.Run();

                    try
                    {
                        PhoneApplicationService.Current!.HandleApplicationExit();
                    }
                    catch (Exception ex)
                    {
                        Log.Warn(LogCategory.AppList, $"Ignored clean-up exception:\n {ex}");
                    }

                    obj.Exit();
                }
            }
            return Task.CompletedTask;
        }
    }
}
