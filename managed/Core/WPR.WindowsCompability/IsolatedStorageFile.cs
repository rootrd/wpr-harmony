using System;
using System.IO;
using WPR.Common;

namespace WPR.WindowsCompability
{
    // File-system backed replacement for System.IO.IsolatedStorage.IsolatedStorageFile.
    // Mono's desktop mscorlib requires CAS ApplicationIdentity/evidence for IsolatedStorage,
    // which is unavailable in an embedded runtime; WPR games expect it to just work.
    public sealed class IsolatedStorageFile : IDisposable
    {
        private static IsolatedStorageFile? _Instance;
        private readonly string _root;

        private IsolatedStorageFile()
        {
            string baseDir = Configuration.Current?.DataStorePath ?? ".";
            _root = Path.Combine(baseDir, "IsolatedStorage");
            Directory.CreateDirectory(_root);
        }

        public static IsolatedStorageFile GetUserStoreForApplication()
        {
            if (_Instance == null)
            {
                _Instance = new IsolatedStorageFile();
            }
            return _Instance;
        }

        public static IsolatedStorageFile GetUserStoreForSite() => GetUserStoreForApplication();
        public static IsolatedStorageFile GetUserStoreForAssembly() => GetUserStoreForApplication();
        public static IsolatedStorageFile GetUserStoreForDomain() => GetUserStoreForApplication();

        internal string GetFullPath(string path)
        {
            if (path == null) throw new ArgumentNullException("path");
            string cleaned = path.Replace('\\', '/').TrimStart('/');
            string full = Path.GetFullPath(Path.Combine(_root, cleaned));
            string rootFull = Path.GetFullPath(_root);
            if (!full.StartsWith(rootFull, StringComparison.Ordinal))
            {
                throw new ArgumentException("path escapes isolated storage");
            }
            return full;
        }

        public bool FileExists(string path) => File.Exists(GetFullPath(path));
        public bool DirectoryExists(string path) => Directory.Exists(GetFullPath(path));
        public void CreateDirectory(string path) => Directory.CreateDirectory(GetFullPath(path));
        public void DeleteDirectory(string path) => Directory.Delete(GetFullPath(path), true);
        public void DeleteFile(string path) => File.Delete(GetFullPath(path));

        public string[] GetFileNames()
        {
            string[] files = Directory.GetFiles(_root);
            for (int i = 0; i < files.Length; i++) files[i] = Path.GetFileName(files[i]);
            return files;
        }

        public string[] GetFileNames(string searchPattern)
        {
            string[] files = Directory.GetFiles(_root, searchPattern);
            for (int i = 0; i < files.Length; i++) files[i] = Path.GetFileName(files[i]);
            return files;
        }

        public string[] GetDirectoryNames()
        {
            string[] dirs = Directory.GetDirectories(_root);
            for (int i = 0; i < dirs.Length; i++) dirs[i] = Path.GetFileName(dirs[i]);
            return dirs;
        }

        public string[] GetDirectoryNames(string searchPattern)
        {
            string[] dirs = Directory.GetDirectories(_root, searchPattern);
            for (int i = 0; i < dirs.Length; i++) dirs[i] = Path.GetFileName(dirs[i]);
            return dirs;
        }

        public IsolatedStorageFileStream CreateFile(string path)
        {
            return new IsolatedStorageFileStream(path, FileMode.Create, FileAccess.ReadWrite, FileShare.None, this);
        }

        public IsolatedStorageFileStream OpenFile(string path, FileMode mode)
        {
            return new IsolatedStorageFileStream(path, mode, this);
        }

        public IsolatedStorageFileStream OpenFile(string path, FileMode mode, FileAccess access)
        {
            return new IsolatedStorageFileStream(path, mode, access, this);
        }

        public IsolatedStorageFileStream OpenFile(string path, FileMode mode, FileAccess access, FileShare share)
        {
            return new IsolatedStorageFileStream(path, mode, access, share, this);
        }

        public void Remove()
        {
            if (Directory.Exists(_root))
            {
                Directory.Delete(_root, true);
            }
        }

        public void Dispose() { }
        public void Close() { }
    }
}
