using System;
using System.IO;
using System.Threading;
using WPR.Common;

namespace WPR.WindowsCompability
{
    // File-system backed replacement for System.IO.IsolatedStorage.IsolatedStorageFile.
    // Per-game isolation (adapted from Bubbleshum/WPR PerGameIsolatedStorage to WPR's file-backed store):
    // every game gets its own <DataStore>/IsolatedStore/<ProductId>/AppFiles/ root so two titles
    // sharing filenames (e.g. DLCFramework state files) never overwrite each other's saves.
    // Layout keeps a per-game parent folder above AppFiles so Remove() only affects that game.
    public sealed class IsolatedStorageFile : IDisposable
    {
        private static IsolatedStorageFile? _Instance;
        private static readonly object Gate = new object();
        private readonly string _root;
        private readonly string _storeRoot;

        private IsolatedStorageFile()
        {
            string baseDir = Configuration.Current?.DataStorePath ?? ".";
            string productId = ResolveProductId();
            string storeRoot = Path.Combine(Path.Combine(baseDir, "IsolatedStore"), productId);
            _storeRoot = storeRoot;
            _root = Path.Combine(storeRoot, "AppFiles");
            Directory.CreateDirectory(_root);
            MigrateLegacyPool(baseDir, storeRoot, _root);
        }

        private static string ResolveProductId()
        {
            string? pid = null;
            try { pid = Application.Current?.ProductId; } catch { }
            if (string.IsNullOrEmpty(pid))
            {
                try { pid = Environment.GetEnvironmentVariable("WPR_PRODUCT_ID"); } catch { }
            }
            if (string.IsNullOrWhiteSpace(pid)) return "_default";
            pid = pid!.Trim();
            foreach (char c in Path.GetInvalidFileNameChars()) { if (pid.IndexOf(c) >= 0) return "_default"; }
            if (pid == "." || pid == ".." || pid.IndexOf('/') >= 0 || pid.IndexOf('\\') >= 0) return "_default";
            return pid;
        }

        private static void MigrateLegacyPool(string baseDir, string storeRoot, string gameRoot)
        {
            try
            {
                string marker = Path.Combine(storeRoot, ".legacy_migrated");
                if (File.Exists(marker)) return;
                string legacy = Path.Combine(baseDir, "IsolatedStorage");
                if (Directory.Exists(legacy) && !string.Equals(Path.GetFullPath(legacy), Path.GetFullPath(gameRoot), StringComparison.Ordinal))
                {
                    CopyMissing(legacy, gameRoot);
                }
                File.WriteAllText(marker, DateTime.UtcNow.ToString("o"));
            }
            catch (Exception ex)
            {
                Log.Warn(LogCategory.Common, "Legacy IsolatedStorage migration skipped: " + ex.Message);
            }
        }

        private static void CopyMissing(string srcDir, string dstDir)
        {
            if (!Directory.Exists(dstDir)) Directory.CreateDirectory(dstDir);
            foreach (string f in Directory.GetFiles(srcDir))
            {
                string dst = Path.Combine(dstDir, Path.GetFileName(f));
                if (!File.Exists(dst)) File.Copy(f, dst, false);
            }
            foreach (string d in Directory.GetDirectories(srcDir))
            {
                CopyMissing(d, Path.Combine(dstDir, Path.GetFileName(d)));
            }
        }

        public static IsolatedStorageFile GetUserStoreForApplication()
        {
            if (_Instance == null)
            {
                lock (Gate)
                {
                    if (_Instance == null) _Instance = new IsolatedStorageFile();
                }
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
            string rootFull = Path.GetFullPath(_root).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                + Path.DirectorySeparatorChar;
            if (!full.StartsWith(rootFull, StringComparison.Ordinal))
            {
                throw new ArgumentException("path escapes isolated storage");
            }
            return full;
        }

        public bool FileExists(string path) => File.Exists(GetFullPath(path));
        public bool DirectoryExists(string path) => Directory.Exists(GetFullPath(path));
        public void CreateDirectory(string path) => Directory.CreateDirectory(GetFullPath(path));
        public void DeleteDirectory(string path) { string p = GetFullPath(path); if (Directory.Exists(p)) Directory.Delete(p, true); }
        public void DeleteFile(string path) { string p = GetFullPath(path); if (File.Exists(p)) File.Delete(p); }

        public string[] GetFileNames()
        {
            if (!Directory.Exists(_root)) return new string[0];
            string[] files = Directory.GetFiles(_root);
            for (int i = 0; i < files.Length; i++) files[i] = Path.GetFileName(files[i]);
            return files;
        }

        public string[] GetFileNames(string searchPattern)
        {
            if (!Directory.Exists(_root)) return new string[0];
            string[] files = Directory.GetFiles(_root, searchPattern);
            for (int i = 0; i < files.Length; i++) files[i] = Path.GetFileName(files[i]);
            return files;
        }

        public string[] GetDirectoryNames()
        {
            if (!Directory.Exists(_root)) return new string[0];
            string[] dirs = Directory.GetDirectories(_root);
            for (int i = 0; i < dirs.Length; i++) dirs[i] = Path.GetFileName(dirs[i]);
            return dirs;
        }

        public string[] GetDirectoryNames(string searchPattern)
        {
            if (!Directory.Exists(_root)) return new string[0];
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
            Directory.CreateDirectory(_root);
        }

        public void Dispose() { }
        public void Close() { }
    }
}
