using System.Text;
using Newtonsoft.Json.Linq;
using System;
using System.Collections;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using Newtonsoft.Json;

using WPR.Common;

namespace WPR.WindowsCompability
{
    public sealed class IsolatedStorageSettings : IDictionary<string, object>, IDictionary,
        ICollection<KeyValuePair<string, object>>, ICollection,
        IEnumerable<KeyValuePair<string, object>>, IEnumerable
    {
        private static IsolatedStorageSettings _ApplicationSettings;
        private const string LocalSettingsName = "__LocalSettings";

        private IsolatedStorageFile _Holder;
        private Dictionary<string, object> _Settings;
        private readonly object _Sync = new object();

        internal IsolatedStorageSettings(IsolatedStorageFile file)
        {
            _Holder = file;
            if (!file.FileExists(LocalSettingsName))
            {
                _Settings = new Dictionary<string, object>();
            } else
            {
                _Settings = new Dictionary<string, object>();
                try
                {
                    using (IsolatedStorageFileStream fs = file.OpenFile(LocalSettingsName, FileMode.Open, FileAccess.Read, FileShare.Read))
                    using (StreamReader sr = new StreamReader(fs, Encoding.UTF8))
                    {
                        string json = sr.ReadToEnd();
                        if (!string.IsNullOrWhiteSpace(json))
                        {
                            var loaded = JsonConvert.DeserializeObject<Dictionary<string, object>>(json);
                            if (loaded != null)
                            {
                                foreach (var kv in loaded)
                                {
                                    _Settings[kv.Key] = NormalizeValue(kv.Value);
                                }
                            }
                        }
                    }
                }
                catch (Exception ex)
                {
                    Log.Error(LogCategory.Common, $"Failed to deserialize isolated settings, falling back to empty store. Error\n {ex}");
                    _Settings = new Dictionary<string, object>();
                }
            }
        }

        // JSON integers deserialize as Int64; WP7 games typically cast settings back to Int32.
        private static object NormalizeValue(object v)
        {
            if (v is long l && l >= int.MinValue && l <= int.MaxValue) return (int)l;
            if (v is JValue jv) return jv.Value;
            return v!;
        }

        public void Save()
        {
            try
            {
                lock (_Sync)
                {
                    string dst = _Holder.GetFullPath(LocalSettingsName);
                    string tmp = dst + ".tmp";
                    string json = JsonConvert.SerializeObject(_Settings, Formatting.None);
                    File.WriteAllBytes(tmp, new UTF8Encoding(false).GetBytes(json));
                    File.Copy(tmp, dst, true);
                    try { File.Delete(tmp); } catch { }
                }
            }
            catch (Exception ex)
            {
                Log.Error(LogCategory.Common, $"Failed to save isolated settings: {ex}");
            }
        }

        private void MutateAndSave(Action mutate)
        {
            lock (_Sync)
            {
                mutate();
                Save();
            }
        }

        public static IsolatedStorageSettings ApplicationSettings
        {
            get
            {
                if (_ApplicationSettings == null)
                {
                    _ApplicationSettings = new IsolatedStorageSettings(IsolatedStorageFile.GetUserStoreForApplication());
                }

                return _ApplicationSettings;
            }
        }

        public object this[string key] {
            get { lock (_Sync) { return _Settings[key]; } }
            set { MutateAndSave(() => _Settings[key] = value); }
        }

        public object? this[object key]
        {
            get
            {
                string? keyString = key as string;
                if (keyString == null) return null;
                lock (_Sync) { return _Settings.ContainsKey(keyString) ? _Settings[keyString] : null; }
            }
            set
            {
                string? keyString = key as string;
                if (keyString == null || value == null) return;
                MutateAndSave(() => _Settings[keyString] = value);
            }
        }

        public ICollection<string> Keys { get { lock (_Sync) { return new List<string>(_Settings.Keys); } } }

        public ICollection<object> Values { get { lock (_Sync) { return new List<object>(_Settings.Values); } } }

        public int Count { get { lock (_Sync) { return _Settings.Count; } } }

        public bool IsReadOnly => false;

        public bool IsSynchronized => (_Settings as ICollection).IsSynchronized;

        public object SyncRoot => (_Settings as ICollection).SyncRoot;

        public bool IsFixedSize => false;

        ICollection IDictionary.Keys => _Settings.Keys;

        ICollection IDictionary.Values => _Settings.Values;

        public void Add(string key, object value) => MutateAndSave(() => _Settings.Add(key, value));
        public void Add(KeyValuePair<string, object> item) => Add(item.Key, item.Value);
        public void Add(object key, object? value) => Add((key as string)!, value!);
        public void Clear() => MutateAndSave(() => _Settings.Clear());

        public bool Contains(KeyValuePair<string, object> item) => Contains(item.Key);
        public bool Contains(object key) => Contains((key as string)!);
        public bool Contains(string key) { lock (_Sync) { return _Settings.ContainsKey(key); } }

        public bool Remove(string key)
        {
            lock (_Sync)
            {
                if (!_Settings.Remove(key)) return false;
                Save();
                return true;
            }
        }

        public bool Remove(KeyValuePair<string, object> item) => Remove(item.Key);
        public void Remove(object key) { Remove((key as string)!); }

        public bool ContainsKey(string key)
        {
            lock (_Sync) { return _Settings.ContainsKey(key); }
        }

        public void CopyTo(KeyValuePair<string, object>[] array, int arrayIndex)
        {
            throw new System.NotImplementedException();
        }

        public void CopyTo(Array array, int index)
        {
            throw new NotImplementedException();
        }

        public IEnumerator<KeyValuePair<string, object>> GetEnumerator()
        {
            return _Settings.GetEnumerator();
        }

        public bool TryGetValue(string key, out object value)
        {
            lock (_Sync) { return _Settings.TryGetValue(key, out value); }
        }

        IEnumerator IEnumerable.GetEnumerator()
        {
            return _Settings.GetEnumerator();
        }

        IDictionaryEnumerator IDictionary.GetEnumerator()
        {
            return _Settings.GetEnumerator();
        }
    }
}