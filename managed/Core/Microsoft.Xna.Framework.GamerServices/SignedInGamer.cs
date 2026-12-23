using WPR.WindowsCompability;
using WPR.Common;


using System.Linq;
using System.Threading.Tasks;
using System.Collections.Generic;
using System.Threading;
using System;
using System.IO;
using Newtonsoft.Json;

namespace Microsoft.Xna.Framework.GamerServices
{
    public sealed class SignedInGamer : Gamer
    {
        private const int DelaySignedInMillis = 2000;
        private static bool FirstSignInSessionDone = false;

        private PlayerIndex _PlayerIndex;

        public event EventHandler<EventArgs> AvatarChanged;
        
        public static void Reset()
        {
            FirstSignInSessionDone = false;
        }

        public static event EventHandler<SignedInEventArgs> SignedIn
        {
            add
            {
                if (value != null)
                {
                    if (FirstSignInSessionDone)
                    {
                        value.Invoke(null, new SignedInEventArgs(_SignedInGamers[0]));
                    } else
                    {
                        Task.Delay(DelaySignedInMillis).ContinueWith(previous =>
                        {
                            FirstSignInSessionDone = true;
                            value.Invoke(null, new SignedInEventArgs(_SignedInGamers[0]));
                        });
                    }
                }
            }
            remove
            {
            }
        }

        public static event EventHandler<SignedOutEventArgs> SignedOut;

        internal SignedInGamer()
        {
        }

        public IAsyncResult BeginGetAchievements(AsyncCallback? callback, Object? asyncState)
        {
            return Task.Run(async () =>
            {
                List<Achievement> achievementStored = AchievementContext.Current!.Achievements!
                    .Where(x => x.OwnProductId == Application.Current.ProductId)
                    .ToList();

                if (achievementStored.Count == 0)
                {
                    // OHOS: online achievement scraping (TrueAchievements) is disabled.
                    AchievementCollection collection = new AchievementCollection();
                    if (callback != null)
                    {
                        var compSource = new TaskCompletionSource<AchievementCollection>(asyncState);
                        compSource.SetResult(collection);

                        callback(compSource.Task);
                    }

                    return collection;
                }

                AchievementCollection coll = new AchievementCollection();
                foreach (Achievement achiQueried in achievementStored)
                {
                    coll.Add(achiQueried);
                }

                var completeSource = new TaskCompletionSource<AchievementCollection>(asyncState);
                completeSource.SetResult(coll);

                if (callback != null)
                {
                    callback(completeSource.Task);
                }

                return coll;
            });
        }

        public AchievementCollection EndGetAchievements(IAsyncResult result)
        {
            Log.Error(LogCategory.GamerServices, "Result!");
            Task<AchievementCollection>? collectResult = result as Task<AchievementCollection>;
            return collectResult!.GetAwaiter().GetResult();
        }

        public AchievementCollection GetAchievements() => this.EndGetAchievements(this.BeginGetAchievements(null, null));

        // OHOS: queue an achievement-unlocked event for the ArkTS shell (polls notifications.jsonl).
        private static void NotifyUnlocked(Achievement achievement)
        {
            if (Configuration.Current == null)
            {
                return;
            }
            try
            {
                var payload = JsonConvert.SerializeObject(new
                {
                    type = "achievement",
                    key = achievement.Key ?? string.Empty,
                    name = string.IsNullOrEmpty(achievement.Name) ? achievement.Key : achievement.Name,
                    score = achievement.GamerScore,
                    description = achievement.Description ?? string.Empty,
                    time = DateTime.Now.ToString("o")
                });
                File.AppendAllText(Configuration.Current.DataPath("notifications.jsonl"), payload + "\n");
            }
            catch (Exception ex)
            {
                Log.Error(LogCategory.GamerServices, "Fail to queue achievement notification: " + ex.Message);
            }
        }

        public IAsyncResult BeginAwardAchievement(string achievementKey, AsyncCallback callback,
            object state)
        {
            return Task.Run(async () =>
            {
                List<Achievement> achievements = AchievementContext.Current!.Achievements!
                    .Where(x => (x.OwnProductId == Application.Current.ProductId) && (x.Key == achievementKey))
                    .ToList();

                if (achievements.Count > 1)
                {
                    Log.Warn(LogCategory.GamerServices, $"More then two achievements with key {achievementKey} exists!");
                }

                Achievement? newlyEarned = null;
                if (achievements.Count == 0)
                {
                    // OHOS: achievements are stored locally only. If the game awards a key that has
                    // no catalogue definition yet, record it as a local achievement so it is
                    // persisted and the UI can show an unlock toast.
                    Achievement local = new Achievement
                    {
                        Key = achievementKey,
                        Name = achievementKey,
                        OwnProductId = Application.Current != null ? Application.Current.ProductId : string.Empty,
                        IsEarned = true,
                        EarnedOnline = false,
                        EarnedDateTime = DateTime.Now
                    };
                    AchievementContext.Current!.Achievements.Add(local);
                    newlyEarned = local;
                    Log.Warn(LogCategory.GamerServices, $"Achievement unlocked (local key): {achievementKey}");
                }
                else
                {
                    foreach (Achievement achievement in achievements)
                    {
                        if (achievement.IsEarned)
                        {
                            continue;
                        }

                        achievement.IsEarned = true;
                        achievement.EarnedOnline = false;
                        achievement.EarnedDateTime = DateTime.Now;
                        if (newlyEarned == null)
                        {
                            newlyEarned = achievement;
                        }
                    }

                    if (newlyEarned != null)
                    {
                        Log.Warn(LogCategory.GamerServices, $"Achievement unlocked: {newlyEarned.GamerScore}G - {newlyEarned.Name}");
                    }
                }

                if (newlyEarned != null)
                {
                    NotifyUnlocked(newlyEarned);
                }

                await AchievementContext.Current!.SaveChangesAsync();

                if (callback != null)
                {
                    TaskCompletionSource<bool> source = new TaskCompletionSource<bool>(state);
                    source.SetResult(true);

                    callback(source.Task);
                }

                return Task.CompletedTask;
            });
        }

        public void EndAwardAchievement(IAsyncResult result)
        {
        }

        public void AwardAchievement(string achievementKey) => EndAwardAchievement(BeginAwardAchievement(achievementKey, null, null));

        public FriendCollection GetFriends()
        {
            throw new NotImplementedException();
        }

        public bool IsFriend(Gamer gamer)
        {
            throw new NotImplementedException();
        }
        public AvatarDescription Avatar
        {
            get
            {
                throw new NotImplementedException();
            }
        }

        public GameDefaults GameDefaults
        {
            get
            {
                throw new NotImplementedException();
            }
        }

        public bool IsGuest => false;

        public bool IsSignedInToLive
        {
            get
            {
                return true;
            }
        }

        public int PartySize
        {
            get
            {
                throw new NotImplementedException();
            }
        }

        public PlayerIndex PlayerIndex
        {
            get => _PlayerIndex;
            set => _PlayerIndex = value;
        }

        public GamerPresence Presence
        {
            get
            {
                throw new NotImplementedException();
            }
        }

        public GamerPrivileges Privileges
        {
            get
            {
                throw new NotImplementedException();
            }
        }

    }
}
