using Newtonsoft.Json;
using WPR.Common;

using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;

namespace WPR.Models
{
    public class ApplicationTable : List<Application>
    {
    }

    // Lightweight replacement for the EF Core SQLite context (Mono/OHOS).
    public class ApplicationContext
    {
        private static ApplicationContext? _Current;
        private const string DatabaseFolder = "Database";
        private const string DatabaseFile = "applications.json";

        public ApplicationTable Applications { get; private set; } = new ApplicationTable();

        public static ApplicationContext Current
        {
            get
            {
                if (_Current == null)
                {
                    _Current = new ApplicationContext();
                }
                return _Current;
            }
        }

        private string StorePath => Configuration.Current!.DataPath(DatabaseFolder + "/" + DatabaseFile);

        public ApplicationContext()
        {
            try
            {
                if (Configuration.Current != null)
                {
                    Directory.CreateDirectory(Configuration.Current.DataPath(DatabaseFolder));
                    if (File.Exists(StorePath))
                    {
                        var loaded = JsonConvert.DeserializeObject<List<Application>>(File.ReadAllText(StorePath));
                        if (loaded != null)
                        {
                            Applications.AddRange(loaded);
                        }
                    }
                }
            }
            catch
            {
                // start with empty store
            }
        }

        public void Add(Application app)
        {
            app.Id = Applications.Count == 0 ? 1 : Applications.Max(a => a.Id) + 1;
            Applications.Add(app);
        }

        public void Remove(Application app)
        {
            Applications.RemoveAll(a => a.ProductId == app.ProductId);
        }

        public int SaveChanges()
        {
            try
            {
                if (Configuration.Current != null)
                {
                    Directory.CreateDirectory(Configuration.Current.DataPath(DatabaseFolder));
                    File.WriteAllText(StorePath, JsonConvert.SerializeObject(Applications));
                }
            }
            catch
            {
            }
            return 0;
        }

        public Task<int> SaveChangesAsync() => Task.FromResult(SaveChanges());
    }
}
