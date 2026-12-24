using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Linq;
using Microsoft.Xna.Framework.Storage;

namespace Microsoft.Xna.Framework.GamerServices
{
    public static class Guide
    {
        public static bool _SimulateTrialMode = false;

        public static Func<string, string, IEnumerable<string>, int, MessageBoxIcon, Task<int>> ShowMessageBoxFunc;
        public static Func<string, string, string, Task<string?>> ShowInputBoxFunc;

        static Guide() {
            IsVisible = false;
            // C7: route Guide dialogs to the ArkTS overlay via the file bridge when the host
            // (or a test) has not installed its own handlers.
            if (ShowMessageBoxFunc == null) {
                ShowMessageBoxFunc = GuideDialogs.ShowMessageBox;
            }
            if (ShowInputBoxFunc == null) {
                ShowInputBoxFunc = GuideDialogs.ShowInputBox;
            }
        }

        public static IAsyncResult BeginShowKeyboardInput(PlayerIndex player, string title, string description, string defaultText, AsyncCallback callback, object state)
        {
            return Task.Run(async () =>
            {
                IsVisible = true;

                string? result = await ShowInputBoxFunc(title, description, defaultText);
                if (result == null)
                {
                    result = defaultText;
                }

                IsVisible = false;

                if (callback != null)
                {
                    TaskCompletionSource<string> compSource = new TaskCompletionSource<string>(state);
                    compSource.SetResult(result);

                    callback.Invoke(compSource.Task);
                }

                return result;
            });
        }

        public static IAsyncResult BeginShowMessageBox(string title, string text, IEnumerable<string> buttons, int focusButton, MessageBoxIcon icon, AsyncCallback callback, object state)
        {
            if (buttons.Count() > 2)
            {
                throw new ArgumentException("Show message box can't handle more than two buttons!");
            }

            return Task.Run(async () =>
            {
                IsVisible = true;

                int result = await ShowMessageBoxFunc(title, text, buttons, focusButton, icon);

                IsVisible = false;

                if (callback != null)
                {
                    TaskCompletionSource<int> compSource = new TaskCompletionSource<int>(state);
                    compSource.SetResult(result);

                    callback.Invoke(compSource.Task);
                }

                return result;
            });
        }

        public static IAsyncResult BeginShowMessageBox(PlayerIndex player, string title, string text, IEnumerable<string> buttons, int focusButton, MessageBoxIcon icon, AsyncCallback callback, object state)
        {
            return BeginShowMessageBox(title, text, buttons, focusButton, icon, callback, state);
        }

        public static IAsyncResult BeginShowStorageDeviceSelector(AsyncCallback callback, object state)
        {
            return Task.FromResult<StorageDevice?>(null); // C7: explicit degrade (no storage picker on OHOS)
        }

        public static IAsyncResult BeginShowStorageDeviceSelector(PlayerIndex player, AsyncCallback callback, object state)
        {
            return Task.FromResult<StorageDevice?>(null); // C7: explicit degrade (no storage picker on OHOS)
        }

        public static IAsyncResult BeginShowStorageDeviceSelector(int sizeInBytes, int directoryCount, AsyncCallback callback, object state)
        {
            return Task.FromResult<StorageDevice?>(null); // C7: explicit degrade (no storage picker on OHOS)
        }

        public static IAsyncResult BeginShowStorageDeviceSelector(PlayerIndex player, int sizeInBytes, int directoryCount, AsyncCallback callback, object state)
        {
            return Task.FromResult<StorageDevice?>(null); // C7: explicit degrade (no storage picker on OHOS)
        }

        public static void DelayNotifications(TimeSpan delay)
        {
            // C7: explicit no-op degrade.
        }

        public static StorageDevice? EndShowStorageDeviceSelector(IAsyncResult result)
        {
            // C7: explicit degrade; storage selector always yields null.
            return null;
        }

        public static string EndShowKeyboardInput(IAsyncResult result)
        {
            return (result as Task<string>)!.Result;
        }

        public static int? EndShowMessageBox(IAsyncResult result)
        {
            return (result as Task<int>)!.Result;
        }

        public static void ShowComposeMessage(PlayerIndex player, string text, IEnumerable<Gamer> recipients)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowFriendRequest(PlayerIndex player, Gamer gamer)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowFriends(PlayerIndex player)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowGameInvite(PlayerIndex player, IEnumerable<Gamer> recipients)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowGamerCard(PlayerIndex player, Gamer gamer)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowMarketplace(PlayerIndex player)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowMessages(PlayerIndex player)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowParty(PlayerIndex player)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowPartySessions(PlayerIndex player)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowPlayerReview(PlayerIndex player, Gamer gamer)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowPlayers(PlayerIndex player)
        {
            // C7: Xbox LIVE / shell UI entry points are explicit no-ops on OHOS.
        }

        public static void ShowSignIn(int paneCount, bool onlineOnly)
        {
        }

        public static bool IsScreenSaverEnabled
        {
            get
            {
                return true;
            }
            set
            {
            }
        }

        public static bool IsTrialMode
        {
            get
            {
                return false;
            }
        }

        public static bool IsVisible
        {
            get;
            private set;
        }

        public static NotificationPosition NotificationPosition
        {
            get
            {
                // C7: explicit degrade; notifications are drawn by the ArkTS shell.
                return NotificationPosition.TopCenter;
            }
            set
            {
            }
        }

        public static bool SimulateTrialMode
        {
            get => _SimulateTrialMode;
            set => _SimulateTrialMode = value;
        }

    }
}
