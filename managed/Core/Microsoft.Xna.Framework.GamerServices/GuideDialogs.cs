using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using WPR.Common;

namespace Microsoft.Xna.Framework.GamerServices
{
    // C7: default Guide dialog handlers backed by the ArkTS shell overlay (UiBridge).
    internal static class GuideDialogs
    {
        public static Task<int> ShowMessageBox(string title, string text, IEnumerable<string> buttons, int focusButton, MessageBoxIcon icon)
        {
            string[] labels = (buttons ?? Enumerable.Empty<string>()).ToArray();
            return Task.Run(() => UiBridge.ShowMessageBox(title ?? string.Empty, text ?? string.Empty, labels, focusButton, (int)icon));
        }

        public static Task<string?> ShowInputBox(string title, string description, string defaultText)
        {
            return Task.Run(() => UiBridge.ShowInputBox(title ?? string.Empty, description ?? string.Empty, defaultText ?? string.Empty));
        }
    }
}
