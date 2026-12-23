using System;
using System.Collections.Generic;
using System.IO;

namespace WPR.Common
{
    public static class ImageUtils
    {
        // OHOS: bitmap tiling is not required for core XNA execution; returns empty list.
        public static List<String> SplitAndSave(string storePath, string filenameFormat, Stream originalImageStream,
            int rowCount, int columnCount)
        {
            Log.Warn(LogCategory.Common, "ImageUtils.SplitAndSave is not implemented on OHOS");
            return new List<String>();
        }
    }
}
