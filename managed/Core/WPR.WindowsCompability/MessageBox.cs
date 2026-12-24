using System;
using System.Threading.Tasks;

namespace System.Windows
{
    public static class MessageBox
    {
        public static Func<string, string, MessageBoxButton, Task<MessageBoxResult>> ShowSimpleImpl;

        static MessageBox()
        {
            // C7: default implementation routes WP MessageBox.Show to the ArkTS overlay dialog.
            if (ShowSimpleImpl == null)
            {
                ShowSimpleImpl = DefaultShow;
            }
        }

        private static Task<MessageBoxResult> DefaultShow(string title, string caption, MessageBoxButton buttons)
        {
            return Task.Run(() =>
            {
                string[] labels;
                MessageBoxResult[] results;
                switch (buttons)
                {
                    case MessageBoxButton.OKCancel:
                        labels = new[] { "确定", "取消" };
                        results = new[] { MessageBoxResult.OK, MessageBoxResult.Cancel };
                        break;
                    case MessageBoxButton.YesNo:
                        labels = new[] { "是", "否" };
                        results = new[] { MessageBoxResult.Yes, MessageBoxResult.No };
                        break;
                    case MessageBoxButton.YesNoCancel:
                        labels = new[] { "是", "否", "取消" };
                        results = new[] { MessageBoxResult.Yes, MessageBoxResult.No, MessageBoxResult.Cancel };
                        break;
                    default:
                        labels = new[] { "确定" };
                        results = new[] { MessageBoxResult.OK };
                        break;
                }
                int idx = WPR.Common.UiBridge.ShowMessageBox(title ?? string.Empty, caption ?? string.Empty, labels, 0, 0);
                return results[Math.Max(0, Math.Min(idx, results.Length - 1))];
            });
        }

        public static MessageBoxResult Show(string title, string caption, MessageBoxButton buttons)
        {
            return ShowSimpleImpl(title, caption, buttons).GetAwaiter().GetResult();
        }
    }

}
