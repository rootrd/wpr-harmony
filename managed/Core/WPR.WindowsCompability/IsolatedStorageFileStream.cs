using System.IO;

namespace WPR.WindowsCompability
{
    public class IsolatedStorageFileStream : FileStream
    {
        public IsolatedStorageFileStream(string path, FileMode mode, IsolatedStorageFile isf)
            : base(isf.GetFullPath(path), mode)
        {
        }

        public IsolatedStorageFileStream(string path, FileMode mode, FileAccess access, IsolatedStorageFile isf)
            : base(isf.GetFullPath(path), mode, access)
        {
        }

        public IsolatedStorageFileStream(string path, FileMode mode, FileAccess access, FileShare share, IsolatedStorageFile isf)
            : base(isf.GetFullPath(path), mode, access, share)
        {
        }

        public IsolatedStorageFileStream(string path, FileMode mode, FileAccess access, FileShare share, int bufferSize, IsolatedStorageFile isf)
            : base(isf.GetFullPath(path), mode, access, share, bufferSize)
        {
        }

        public IsolatedStorageFileStream(string path, FileMode mode, FileAccess access, FileShare share, int bufferSize, FileOptions options, IsolatedStorageFile isf)
            : base(isf.GetFullPath(path), mode, access, share, bufferSize, options)
        {
        }
    }
}
