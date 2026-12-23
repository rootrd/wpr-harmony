using Newtonsoft.Json;
using WPR.Common;

using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;

namespace Microsoft.Xna.Framework.GamerServices
{
    public class AchievementTable : List<Achievement>
    {
    }

    // Lightweight replacement for the EF Core SQLite context (Mono/OHOS).
    public class AchievementContext
    {
        private static AchievementContext? _Current;
        private const string DatabaseFolder = "Database";
        private const string DatabaseFile = "achievements.json";

        public AchievementTable Achievements { get; private set; } = new AchievementTable();

        public static AchievementContext Current
        {
            get
            {
                if (_Current == null)
                {
                    _Current = new AchievementContext();
                }
                return _Current;
            }
        }

        private string StorePath => Configuration.Current!.DataPath(DatabaseFolder + "/" + DatabaseFile);

        public AchievementContext()
        {
            try
            {
                if (Configuration.Current != null)
                {
                    Directory.CreateDirectory(Configuration.Current.DataPath(DatabaseFolder));
                    if (File.Exists(StorePath))
                    {
                        var loaded = JsonConvert.DeserializeObject<List<Achievement>>(File.ReadAllText(StorePath));
                        if (loaded != null)
                        {
                            Achievements.AddRange(loaded);
                        }
                    }
                }
            }
            catch
            {
            }
        }

        public int SaveChanges()
        {
            try
            {
                if (Configuration.Current != null)
                {
                    Directory.CreateDirectory(Configuration.Current.DataPath(DatabaseFolder));
                    File.WriteAllText(StorePath, JsonConvert.SerializeObject(Achievements));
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
