// WPR HarmonyOS runtime host
// Exports:
//   int wpr_launch(installDir, entryPoint, runtimeDir)  -- launch a game (called by libentry)
//   int wpr_sdl_main(argc, argv)                        -- SDL game-thread entry (called by SDL2 OHOS fork)
//
// Responsibilities:
//   1. Request OHOS JIT capability via prctl(0x6a6974) BEFORE mono_init.
//   2. Initialise embedded Mono with MONO_PATH pointing to runtimeDir.
//   3. Load WPR managed entry assembly and invoke WPR.ApplicationLaunch.Start.
//   4. Forward hilog diagnostics and return 0 on success.

#include <mono/jit/jit.h>
#include <mono/metadata/assembly.h>
#include <mono/metadata/mono-config.h>
#include <mono/metadata/debug-helpers.h>
#include <mono/utils/mono-logger.h>
#include <mono/metadata/exception.h>
#include <mono/metadata/appdomain.h>
#include <mono/metadata/mono-gc.h>
#include <mono/metadata/object.h>
#include <mono/metadata/class.h>
#include <mono/metadata/threads.h>
#include <cstdio>
#include <unistd.h>
#include <fcntl.h>
#include <thread>
#include <sys/stat.h>
#include <dirent.h>
#include <cctype>
#include <hilog/log.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <signal.h>
#include <ucontext.h>
#include <unwind.h>
#include <time.h>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <string>
#include <atomic>
#include <chrono>
#include "wma_convert_common.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x5B2B
#define LOG_TAG "WprHost"

// ============================================================================
// A5: crash capture
//   - Fatal signal handlers (SIGSEGV/SIGBUS/SIGABRT/SIGILL/SIGFPE/SIGTRAP) on an
//     alternate stack. The handler only uses async-signal-safe primitives,
//     appends a block to <dataRoot>/crash.log (signal, fault address, key
//     registers, build info, last runtime status, raw backtrace), then restores
//     the default action and re-raises so the system still records its tombstone
//     and crash statistics (crashes are never swallowed).
//   - Mono unhandled-exception hook (type, message, managed stack trace).
//   - Managed launch exceptions caught by the embedder (classified to codes).
// ArkTS consumes crash.log at the next startup and shows it on the home page.
// ============================================================================
static char gCrashDataRoot[512];
static volatile sig_atomic_t gInCrashHandler = 0;
static std::string ReadTextFile(const std::string &path);

struct CrashBuf {
  char data[1024];
  size_t len;
  int fd;
};

static void CbFlush(CrashBuf *b) {
  if (b->len && b->fd >= 0) {
    size_t off = 0;
    while (off < b->len) {
      ssize_t w = write(b->fd, b->data + off, b->len - off);
      if (w <= 0) break;
      off += (size_t)w;
    }
  }
  b->len = 0;
}

static void CbChar(CrashBuf *b, char c) {
  if (b->len >= sizeof(b->data)) CbFlush(b);
  b->data[b->len++] = c;
}

static void CbStr(CrashBuf *b, const char *s) {
  if (!s) return;
  while (*s) CbChar(b, *s++);
}

static void CbNStr(CrashBuf *b, const char *s, size_t n) {
  if (!s) return;
  for (size_t i = 0; i < n && s[i]; i++) CbChar(b, s[i]);
}

static void CbHex(CrashBuf *b, uintptr_t v) {
  static const char digits[] = "0123456789abcdef";
  CbStr(b, "0x");
  bool started = false;
  for (int i = (int)(sizeof(uintptr_t) * 2) - 1; i >= 0; i--) {
    unsigned d = (unsigned)((v >> (i * 4)) & 0xf);
    if (d != 0) started = true;
    if (started || i == 0) CbChar(b, digits[d]);
  }
}

static void CbDec(CrashBuf *b, long long v) {
  char tmp[24];
  int n = 0;
  unsigned long long u;
  if (v < 0) { CbChar(b, '-'); u = (unsigned long long)(-(v + 1)) + 1ULL; } else { u = (unsigned long long)v; }
  if (u == 0) tmp[n++] = '0';
  while (u > 0) { tmp[n++] = (char)('0' + (u % 10)); u /= 10; }
  while (n > 0) CbChar(b, tmp[--n]);
}

static void CbTime(CrashBuf *b) {
  time_t t = time(nullptr);
  struct tm tmv;
  gmtime_r(&t, &tmv);
  char buf[32];
  int n = 0;
  auto put2 = [&](int v) { buf[n++] = (char)('0' + (v / 10) % 10); buf[n++] = (char)('0' + v % 10); };
  int y = tmv.tm_year + 1900;
  buf[n++] = (char)('0' + (y / 1000) % 10);
  buf[n++] = (char)('0' + (y / 100) % 10);
  buf[n++] = (char)('0' + (y / 10) % 10);
  buf[n++] = (char)('0' + y % 10);
  buf[n++] = '-'; put2(tmv.tm_mon + 1); buf[n++] = '-'; put2(tmv.tm_mday);
  buf[n++] = 'T'; put2(tmv.tm_hour); buf[n++] = ':'; put2(tmv.tm_min); buf[n++] = ':'; put2(tmv.tm_sec);
  buf[n++] = 'Z';
  buf[n] = 0;
  CbNStr(b, buf, (size_t)n);
  CbStr(b, " (epoch ");
  CbDec(b, (long long)t);
  CbChar(b, ')');
}

// Appends the contents of <dataRoot>/<name> on one line (newlines -> spaces).
static void CbDataFile(CrashBuf *b, const char *name, size_t maxLen) {
  char path[640];
  size_t rl = strlen(gCrashDataRoot);
  size_t nl = strlen(name);
  if (rl == 0 || rl + 1 + nl + 1 >= sizeof(path)) return;
  memcpy(path, gCrashDataRoot, rl);
  path[rl] = '/';
  memcpy(path + rl + 1, name, nl + 1);
  int fd = open(path, O_RDONLY);
  if (fd < 0) return;
  char tmp[256];
  size_t total = 0;
  for (;;) {
    ssize_t r = read(fd, tmp, sizeof(tmp));
    if (r <= 0) break;
    for (ssize_t i = 0; i < r && total < maxLen; i++) {
      char c = tmp[i];
      if (c == '\r') continue;
      if (c == '\n' || c == '\t') c = ' ';
      CbChar(b, c);
      total++;
    }
    if (total >= maxLen) break;
  }
  close(fd);
}

static void CbOpenCrashLog(CrashBuf *b) {
  b->len = 0;
  b->fd = -1;
  size_t rl = strlen(gCrashDataRoot);
  if (rl == 0 || rl + 11 >= 640) return;
  char path[640];
  memcpy(path, gCrashDataRoot, rl);
  memcpy(path + rl, "/crash.log", 11);
  b->fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0600);
}

struct CrashUnwind {
  CrashBuf *b;
  int frame;
};

static _Unwind_Reason_Code CrashUnwindCb(struct _Unwind_Context *ctx, void *arg) {
  CrashUnwind *st = (CrashUnwind *)arg;
  uintptr_t ip = (uintptr_t)_Unwind_GetIP(ctx);
  if (ip == 0) return _URC_NO_REASON;
  CbStr(st->b, "  #");
  CbDec(st->b, st->frame);
  CbStr(st->b, " ");
  CbHex(st->b, ip);
  Dl_info info;
  if (dladdr((void *)ip, &info) && info.dli_fname) {
    CbStr(st->b, "  ");
    CbStr(st->b, info.dli_fname);
    if (info.dli_sname) {
      CbStr(st->b, " (");
      CbStr(st->b, info.dli_sname);
      CbChar(st->b, ')');
    }
    if (info.dli_fbase) {
      CbStr(st->b, " +");
      CbHex(st->b, ip - (uintptr_t)info.dli_fbase);
    }
  }
  CbChar(st->b, '\n');
  st->frame++;
  return st->frame >= 40 ? _URC_END_OF_STACK : _URC_NO_REASON;
}

static void CrashReraiseDefault(int sig) {
  struct sigaction dfl;
  memset(&dfl, 0, sizeof(dfl));
  dfl.sa_handler = SIG_DFL;
  sigemptyset(&dfl.sa_mask);
  sigaction(sig, &dfl, nullptr);
  sigset_t set;
  sigemptyset(&set);
  sigaddset(&set, sig);
  sigprocmask(SIG_UNBLOCK, &set, nullptr);
  syscall(SYS_tgkill, (pid_t)getpid(), (pid_t)syscall(SYS_gettid), sig);
  _exit(128 + sig);
}

static struct sigaction gPrevSigs[6];
static volatile bool gPrevSigsValid[6];

static int CrashSigIndex(int sig) {
  switch (sig) {
    case SIGSEGV: return 0;
    case SIGBUS: return 1;
    case SIGABRT: return 2;
    case SIGILL: return 3;
    case SIGFPE: return 4;
    case SIGTRAP: return 5;
    default: return 0;
  }
}

static bool PrevHandlerIsDefault(const struct sigaction &sa) {
  if (sa.sa_flags & SA_SIGINFO) {
    return (sa.sa_sigaction == nullptr || reinterpret_cast<void *>(sa.sa_sigaction) == reinterpret_cast<void *>(SIG_DFL) ||
            reinterpret_cast<void *>(sa.sa_sigaction) == reinterpret_cast<void *>(SIG_IGN));
  }
  return (sa.sa_handler == SIG_DFL || sa.sa_handler == SIG_IGN);
}

static void CrashSignalHandler(int sig, siginfo_t *info, void *uctx) {
  int idx = CrashSigIndex(sig);
  if (gInCrashHandler) {
    CrashReraiseDefault(sig);
  }
  // Chain first: Mono's JIT relies on SIGSEGV / SIGTRAP for implicit null checks and
  // soft breakpoints. If the previously installed handler (e.g. Mono) handles the
  // signal and returns, simply return with its updated ucontext so execution resumes.
  if (gPrevSigsValid[idx] && !PrevHandlerIsDefault(gPrevSigs[idx])) {
    struct sigaction prev = gPrevSigs[idx];
    gInCrashHandler = 1;
    if (prev.sa_flags & SA_SIGINFO) {
      prev.sa_sigaction(sig, info, uctx);
    } else if (prev.sa_handler) {
      prev.sa_handler(sig);
    }
    gInCrashHandler = 0;
    return;
  }
  gInCrashHandler = 1;

  CrashBuf b;
  CbOpenCrashLog(&b);
  if (b.fd >= 0) {
    CbStr(&b, "\n=== WPR crash (native signal) ===\ntime: ");
    CbTime(&b);
    CbStr(&b, "\nsignal: ");
    const char *sname = "SIG?";
    switch (sig) {
      case SIGSEGV: sname = "SIGSEGV"; break;
      case SIGBUS: sname = "SIGBUS"; break;
      case SIGABRT: sname = "SIGABRT"; break;
      case SIGILL: sname = "SIGILL"; break;
      case SIGFPE: sname = "SIGFPE"; break;
      case SIGTRAP: sname = "SIGTRAP"; break;
      default: break;
    }
    CbStr(&b, sname);
    CbStr(&b, " (");
    CbDec(&b, sig);
    CbStr(&b, ") code=");
    CbDec(&b, info ? (long long)info->si_code : 0);
    CbStr(&b, "\nfault: ");
    CbHex(&b, info ? (uintptr_t)info->si_addr : 0);
    CbStr(&b, "\nthread: pid=");
    CbDec(&b, (long long)getpid());
    CbStr(&b, " tid=");
    CbDec(&b, (long long)syscall(SYS_gettid));
#if defined(__aarch64__)
    if (uctx) {
      ucontext_t *uc = (ucontext_t *)uctx;
      CbStr(&b, "\nregs: pc=");
      CbHex(&b, (uintptr_t)uc->uc_mcontext.pc);
      CbStr(&b, " lr=");
      CbHex(&b, (uintptr_t)uc->uc_mcontext.regs[30]);
      CbStr(&b, " sp=");
      CbHex(&b, (uintptr_t)uc->uc_mcontext.sp);
      CbStr(&b, " fp=");
      CbHex(&b, (uintptr_t)uc->uc_mcontext.regs[29]);
    }
#else
    (void)uctx;
#endif
    CbStr(&b, "\nlast_status: ");
    CbDataFile(&b, "runtime_status.txt", 200);
    CbStr(&b, "\nbuild_info: ");
    CbDataFile(&b, "build_info.txt", 400);
    CbStr(&b, "\nbacktrace (raw):\n");
    CrashUnwind st = { &b, 0 };
    _Unwind_Backtrace(CrashUnwindCb, &st);
    CbStr(&b, "=== end ===\n");
    CbFlush(&b);
    close(b.fd);
  }
  CrashReraiseDefault(sig);
}

static void InstallCrashHandlers(const std::string &dataRoot) {
  size_t n = dataRoot.size();
  if (n >= sizeof(gCrashDataRoot)) n = sizeof(gCrashDataRoot) - 1;
  memcpy(gCrashDataRoot, dataRoot.data(), n);
  gCrashDataRoot[n] = 0;

  static __thread uint8_t altStack[64 * 1024];
  stack_t ss;
  memset(&ss, 0, sizeof(ss));
  ss.ss_sp = altStack;
  ss.ss_size = sizeof(altStack);
  ss.ss_flags = 0;
  sigaltstack(&ss, nullptr);

  const int sigs[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP };
  for (int s : sigs) {
    struct sigaction cur;
    memset(&cur, 0, sizeof(cur));
    sigaction(s, nullptr, &cur);
    int idx = CrashSigIndex(s);
    // Record the underlying handler (Mono's after JIT init); never self-chain.
    if (cur.sa_flags & SA_SIGINFO) {
      if (cur.sa_sigaction != CrashSignalHandler) {
        gPrevSigs[idx] = cur;
        gPrevSigsValid[idx] = true;
      }
    } else {
      // Plain (non-SA_SIGINFO) previous handler such as SIG_DFL / SIG_IGN or a
      // legacy handler: record it for chaining. Our own handler is always
      // installed with SA_SIGINFO, so a plain handler is never ourselves.
      gPrevSigs[idx] = cur;
      gPrevSigsValid[idx] = true;
    }
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = CrashSignalHandler;
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&sa.sa_mask);
    sigaction(s, &sa, nullptr);
  }
}

// Regular-context append used by managed exception paths (not the signal handler).
static void AppendCrashLog(const char *header, const std::string &body) {
  if (gCrashDataRoot[0] == 0) return;
  std::string path = std::string(gCrashDataRoot) + "/crash.log";
  int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_APPEND, 0600);
  if (fd < 0) return;
  std::string block = std::string("\n=== WPR crash (") + header + ") ===\ntime: ";
  time_t t = time(nullptr);
  struct tm tmv;
  gmtime_r(&t, &tmv);
  char ts[40];
  strftime(ts, sizeof(ts), "%Y-%m-%dT%H:%M:%SZ", &tmv);
  block += ts;
  block += " (epoch " + std::to_string((long long)t) + ")\n";
  block += body;
  if (block.empty() || block.back() != '\n') block += "\n";
  block += "=== end ===\n";
  size_t off = 0;
  while (off < block.size()) {
    ssize_t w = write(fd, block.data() + off, block.size() - off);
    if (w <= 0) break;
    off += (size_t)w;
  }
  close(fd);
}

static std::string ToLowerAscii(std::string s) {
  for (char &c : s) c = (char)tolower((unsigned char)c);
  return s;
}

static std::string MonoExceptionToString(MonoObject *exc) {
  if (!exc) return "(null)";
  MonoObject *nested = nullptr;
  MonoString *s = mono_object_to_string(exc, &nested);
  if (!s) return "(unprintable exception)";
  const char *u = mono_string_to_utf8(s);
  std::string out = u ? u : "(unprintable exception)";
  if (u) mono_free((void *)u);
  return out;
}

static std::string MonoObjectClassName(MonoObject *obj) {
  if (!obj) return "";
  MonoClass *k = mono_object_get_class(obj);
  if (!k) return "";
  const char *ns = mono_class_get_namespace(k);
  const char *nm = mono_class_get_name(k);
  std::string out;
  if (ns && *ns) {
    out += ns;
    out += ".";
  }
  if (nm) out += nm;
  return out;
}

static std::string FirstLine(const std::string &s, size_t maxLen) {
  std::string out;
  for (char c : s) {
    if (c == '\r') continue;
    if (c == '\n') break;
    out.push_back(c);
    if (out.size() >= maxLen) break;
  }
  return out;
}

// Maps a managed exception to structured runtime error codes (docs/error-codes.md).
static const char *ClassifyManagedException(MonoObject *exc, const std::string &text) {
  std::string cls = ToLowerAscii(MonoObjectClassName(exc));
  std::string hay = ToLowerAscii(cls + " " + text);
  if (hay.find("outofmemory") != std::string::npos || hay.find("out of memory") != std::string::npos ||
      hay.find("memorypointers") != std::string::npos) {
    return "E_OOM";
  }
  if (hay.find("nosuitablegraphicsdevice") != std::string::npos || hay.find("opengl") != std::string::npos ||
      hay.find("gles") != std::string::npos || hay.find("egl") != std::string::npos ||
      hay.find("gl context") != std::string::npos || hay.find("graphics device") != std::string::npos ||
      hay.find("gl_context") != std::string::npos) {
    return "E_GLES_UNSUPPORTED";
  }
  if (cls == "system.dllnotfoundexception" || cls == "system.io.filenotfoundexception" ||
      cls == "system.typeloadexception" || cls == "system.badimageformatexception" ||
      cls == "system.entrypointnotfoundexception" || cls == "system.missingmethodexception") {
    return "E_GAME_LOAD_FAILED";
  }
  return "E_GAME_EXCEPTION";
}

// Called by Mono for exceptions that escape every managed handler (including
// background threads). Mono then terminates the process (SIGABRT via assert).
static std::atomic<int> gSessionTearingDown{0};
extern "C" void mono_thread_exit(void);
static void MonoUnhandledExceptionHook(MonoObject *exc, void *user_data) {
  (void)user_data;
  std::string text = MonoExceptionToString(exc);
  std::string st = ReadTextFile(std::string(gCrashDataRoot) + "/runtime_status.txt");
  bool teardown = gSessionTearingDown.load() != 0 || st.find("EXITED") == 0;
  if (!teardown) {
    char qpath[512];
    snprintf(qpath, sizeof(qpath), "%s/quit_requested", gCrashDataRoot);
    if (access(qpath, F_OK) == 0) teardown = true;
  }
  if (teardown) {
    /* WP7-style background threads often have no catch for ObjectDisposedException
     * once Game/GraphicsDevice is disposed on exit. During session teardown an
     * escaping exception on a worker thread must terminate ONLY that thread, never
     * abort the host process via Mono's g_assert_not_reached after this hook. */
    OH_LOG_WARN(LOG_APP, "WprGame: ending background thread on teardown exception: %{public}s", FirstLine(text, 200).c_str());
    mono_thread_exit();
    return;
  }
  OH_LOG_ERROR(LOG_APP, "WprGame: unhandled managed exception: %{public}s", FirstLine(text, 400).c_str());
  std::string body = "managed unhandled exception:\n" + text + "\nlast_status: ";
  body += FirstLine(st, 200);
  body += "\n";
  AppendCrashLog("managed unhandled exception", body);
}

static void RequestOhosJit() {
  int ret = prctl(0x6a6974, 0UL, 0UL, 0UL, 0UL); // 0x6a6974 == "jit"
  OH_LOG_INFO(LOG_APP, "OHOS JIT capability request: ret=%{public}d", ret);
}

extern "C" __attribute__((visibility("default"))) int wpr_launch(const char *installDir, const char *entryPoint,
                          const char *runtimeDir) {
  if (!installDir || !entryPoint || !runtimeDir) return -1;

  RequestOhosJit();

  std::string monoPath = std::string("MONO_PATH=") + runtimeDir;
  putenv(const_cast<char *>(monoPath.c_str()));
  mono_config_parse(nullptr);

  MonoDomain *domain = mono_jit_init_version("WPR", "v4.0.30319");
  if (!domain) {
    OH_LOG_ERROR(LOG_APP, "mono_jit_init_version failed");
    return -2;
  }

  std::string runner = std::string(runtimeDir) + "/WPR.Launcher.dll";
  MonoAssembly *assembly = mono_domain_assembly_open(domain, runner.c_str());
  if (!assembly) {
    OH_LOG_ERROR(LOG_APP, "cannot open %{public}s", runner.c_str());
    mono_jit_cleanup(domain);
    return -3;
  }

  MonoImage *image = mono_assembly_get_image(assembly);
  MonoMethodDesc *desc = mono_method_desc_new("WPR.Launcher:Main(string,string,string)", 0);
  MonoMethod *method = mono_method_desc_search_in_image(desc, image);
  mono_method_desc_free(desc);
  if (!method) {
    OH_LOG_ERROR(LOG_APP, "WPR.Launcher:Main not found");
    mono_jit_cleanup(domain);
    return -4;
  }

  MonoString *arg0 = mono_string_new(domain, installDir);
  MonoString *arg1 = mono_string_new(domain, entryPoint);
  MonoString *arg2 = mono_string_new(domain, runtimeDir);
  void *args[3] = {arg0, arg1, arg2};
  MonoObject *exception = nullptr;
  MonoObject *result = mono_runtime_invoke(method, nullptr, args, &exception);
  if (exception) {
    MonoString *msg = mono_object_to_string(exception, nullptr);
    OH_LOG_ERROR(LOG_APP, "WPR managed exception: %{public}s",
                 msg ? mono_string_to_utf8(msg) : "(null)");
    mono_jit_cleanup(domain);
    return -5;
  }

  int code = result ? *(reinterpret_cast<int *>(mono_object_unbox(result))) : 0;
  OH_LOG_INFO(LOG_APP, "wpr_launch finished, code=%{public}d", code);
  mono_jit_cleanup(domain);
  return code;
}

// ============================================================================
// M3: real game launch on the SDL game thread
// Reads <dataRoot>/launch.cfg (line1 = installDir, line2 = "Assembly.dll|Type"),
// initialises Mono, loads WPR.Launcher.dll and calls Program.Main(...) which
// runs WPR.ApplicationLaunch.Start -> FNA Game.Run().
// ============================================================================
static void MonoPrintCb(const char *str, mono_bool is_stdout) {
  (void)is_stdout;
  if (!str) return;
  size_t len = strlen(str);
  size_t start = 0;
  char chunk[900];
  while (start < len) {
    size_t n = len - start;
    if (n > 880) n = 880;
    memcpy(chunk, str + start, n);
    chunk[n] = 0;
    OH_LOG_INFO(LOG_APP, "%{public}s", chunk);
    start += n;
  }
}

static std::string ReadTextFile(const std::string &path) {
  FILE *f = fopen(path.c_str(), "rb");
  if (!f) return "";
  std::string out;
  char buf[1024];
  size_t n;
  while ((n = fread(buf, 1, sizeof(buf), f)) > 0) out.append(buf, n);
  fclose(f);
  return out;
}

// Launch lifecycle visible to ArkTS: STARTING -> RUNNING -> EXITED, or ERROR:<message>.
// Written atomically (tmp + rename) so the UI never polls a half-written file.
static void WriteStatusFile(const std::string &dataRoot, const std::string &text) {
  std::string path = dataRoot + "/runtime_status.txt";
  std::string tmp = path + ".tmp";
  FILE *f = fopen(tmp.c_str(), "wb");
  if (!f) return;
  fwrite(text.data(), 1, text.size(), f);
  fclose(f);
  rename(tmp.c_str(), path.c_str());
}

// Convert remaining WMA songs (ASF) to OGG Vorbis in place (keeping .wma names),
// mirroring WPR's AudioCompabilityConverter. Already-converted tracks (OggS magic)
// cost one 4-byte read each and return immediately (zero wait on second launch).
// Remaining tracks convert in parallel (up to 3 threads) with per-song O_EXCL locks
// shared with background pre-conversion, atomic .wpr_ogg_tmp rename, and per-track
// silent OGG fallback on failure. Progress is published to <dataRoot>/wma_convert.json
// (mode="launch") for the in-game progress overlay.
static void ConvertWmaInDir(const std::string &dir, const std::string &dataRoot) {
  std::vector<std::string> all, pending;
  wprconv::CollectSongWma(dir, all);
  for (const auto &f : all) {
    if (!wprconv::IsOggFile(f)) pending.push_back(f);
  }
  if (pending.empty()) {
    if (!all.empty()) {
      OH_LOG_INFO(LOG_APP, "WprAudio: %{public}d tracks already converted, skip", (int)all.size());
    }
    return;
  }
  const std::string progressPath = dataRoot + "/wma_convert.json";
  const int total = static_cast<int>(pending.size());
  struct Shared {
    std::mutex mu;
    int done = 0, ok = 0, failed = 0;
    bool finished = false;
    std::vector<std::string> current;
    std::vector<std::pair<std::string, int>> errors;
    std::chrono::steady_clock::time_point last = std::chrono::steady_clock::now() - std::chrono::milliseconds(1000);
  } sh;
  auto writeProg = [&]() {
    std::string json = wprconv::BuildProgressJson(!sh.finished, "launch", dir, total, sh.done,
        sh.ok, sh.failed, false, sh.current, sh.errors);
    wprconv::WriteProgressAtomic(progressPath, json);
  };
  writeProg();

  if (wprconv::GetConvFn() == nullptr) {
    OH_LOG_ERROR(LOG_APP, "WprAudio: libwprconv.so unavailable; tracks left untouched");
  } else {
    std::atomic<size_t> next(0);
    int nWorkers = total < 3 ? total : 3;
    std::vector<std::thread> pool;
    for (int w = 0; w < nWorkers; ++w) {
      pool.emplace_back([&]() {
        for (;;) {
          size_t idx = next.fetch_add(1);
          if (idx >= pending.size()) return;
          const std::string file = pending[idx];
          {
            std::lock_guard<std::mutex> lock(sh.mu);
            sh.current.push_back(file);
          }
          int r = wprconv::ConvertOneSong(file);
          bool force = false;
          {
            std::lock_guard<std::mutex> lock(sh.mu);
            for (auto it = sh.current.begin(); it != sh.current.end(); ++it) {
              if (*it == file) { sh.current.erase(it); break; }
            }
            sh.done++;
            if (r == 1) sh.ok++;
            else if (r < 0) {
              sh.failed++;
              sh.errors.push_back({file, r});
              OH_LOG_ERROR(LOG_APP, "WprAudio: convert failed %{public}s (%{public}d), using silent fallback", file.c_str(), r);
            } else if (r == 0) {
              OH_LOG_INFO(LOG_APP, "WprAudio: converted %{public}s", wprconv::BaseNameOf(file).c_str());
            }
            auto now = std::chrono::steady_clock::now();
            if (std::chrono::duration_cast<std::chrono::milliseconds>(now - sh.last).count() >= 150) {
              sh.last = now;
              force = true;
            }
          }
          if (force) {
            std::lock_guard<std::mutex> lock(sh.mu);
            writeProg();
          }
        }
      });
    }
    for (auto &t : pool) t.join();
  }
  {
    std::lock_guard<std::mutex> lock(sh.mu);
    sh.finished = true;
    writeProg();
  }
  OH_LOG_INFO(LOG_APP, "WprAudio: launch conversion done ok=%{public}d failed=%{public}d", sh.ok, sh.failed);
}

// E5: rotate a log file when it would exceed kLogMaxBytes, keeping kLogBackups
// older files (game.log -> game.log.1 -> ... -> game.log.3).
static const long kLogMaxBytes = 2L * 1024L * 1024L;
static const int kLogBackups = 3;

static void RotateLogFiles(const std::string &logPath) {
  std::string oldest = logPath + "." + std::to_string(kLogBackups);
  remove(oldest.c_str());
  for (int i = kLogBackups - 1; i >= 1; --i) {
    std::string from = logPath + "." + std::to_string(i);
    std::string to = logPath + "." + std::to_string(i + 1);
    rename(from.c_str(), to.c_str());
  }
  // Rotate the active file only when it already has content.
  struct stat st;
  if (stat(logPath.c_str(), &st) == 0 && st.st_size > 0) {
    rename(logPath.c_str(), (logPath + ".1").c_str());
  }
}

struct StdioTeeGuard {
  int savedOut = -1;
  int savedErr = -1;
  bool active = false;
  std::thread worker;

  void Start(const std::string &dataRoot) {
    std::string logPath = dataRoot + "/game.log";
    int fds[2];
    if (pipe(fds) != 0) {
      OH_LOG_ERROR(LOG_APP, "WprGame: pipe() failed for stdio tee");
      return;
    }
    savedOut = dup(1);
    savedErr = dup(2);
    dup2(fds[1], 1);
    dup2(fds[1], 2);
    close(fds[1]);
    setvbuf(stdout, nullptr, _IONBF, 0);
    setvbuf(stderr, nullptr, _IONBF, 0);
    active = true;
    int rfd = fds[0];
    worker = std::thread([rfd, logPath]() {
      struct stat st;
      if (stat(logPath.c_str(), &st) == 0 && st.st_size >= kLogMaxBytes) {
        RotateLogFiles(logPath);
      }
      FILE *lf = fopen(logPath.c_str(), "ab");
      long written = 0;
      char buf[1024];
      ssize_t n;
      while ((n = read(rfd, buf, sizeof(buf))) > 0) {
        if (lf && written > 0 && written + (long)n > kLogMaxBytes) {
          fclose(lf);
          lf = nullptr;
          RotateLogFiles(logPath);
          lf = fopen(logPath.c_str(), "ab");
          written = 0;
        }
        if (lf) { fwrite(buf, 1, (size_t)n, lf); fflush(lf); written += (long)n; }
        buf[n] = 0;
        char *line = buf;
        while (*line) {
          char *nl = strchr(line, '\n');
          if (nl) *nl = 0;
          if (*line) OH_LOG_INFO(LOG_APP, "[out] %{public}s", line);
          if (!nl) break;
          line = nl + 1;
        }
      }
      close(rfd);
      if (lf) fclose(lf);
    });
    OH_LOG_INFO(LOG_APP, "WprGame: stdout/stderr tee -> %{public}s (rotate at %{public}ld bytes, %{public}d backups)",
                logPath.c_str(), kLogMaxBytes, kLogBackups);
  }

  ~StdioTeeGuard() {
    if (!active) return;
    fflush(stdout);
    fflush(stderr);
    if (savedOut >= 0) { dup2(savedOut, 1); close(savedOut); savedOut = -1; }
    if (savedErr >= 0) { dup2(savedErr, 2); close(savedErr); savedErr = -1; }
    if (worker.joinable()) worker.join();
    active = false;
  }
};

// A4: keep one process-wide Mono root runtime (never mono_jit_cleanup the root between
// sessions -- Mono cannot cleanly re-init after root cleanup and background threads
// still executing JIT pages crash when domain pages are unmapped). Each game session
// runs in its own child AppDomain which is synchronously unloaded on exit.
static MonoDomain *EnsureWprMonoRoot(const std::string &runtimeDir) {
  static MonoDomain *root = nullptr;
  static std::mutex mu;
  std::lock_guard<std::mutex> lock(mu);
  if (root) return root;
  static void *monoPin = dlopen("libmonosgen-2.0.so", RTLD_NOW | RTLD_GLOBAL);
  (void)monoPin;
  mono_trace_set_print_handler(MonoPrintCb);
  mono_trace_set_printerr_handler(MonoPrintCb);
  mono_config_parse(nullptr);
  std::string asmPath = runtimeDir + ":" + runtimeDir + "/Facades";
  mono_set_assemblies_path(asmPath.c_str());
  mono_dllmap_insert(nullptr, "SDL2", nullptr, "libSDL2.so", nullptr);
  mono_dllmap_insert(nullptr, "FAudio", nullptr, "libFAudio.so", nullptr);
  mono_dllmap_insert(nullptr, "FNA3D", nullptr, "libFNA3D.so", nullptr);
  mono_dllmap_insert(nullptr, "libtheorafile", nullptr, "libtheorafile.so", nullptr);
  mono_dllmap_insert(nullptr, "theorafile", nullptr, "libtheorafile.so", nullptr);
  mono_dllmap_insert(nullptr, "System.Native", nullptr, "libmono-native.so", nullptr);
  mono_dllmap_insert(nullptr, "System.Net.Security.Native", nullptr, "libmono-native.so", nullptr);
  mono_dllmap_insert(nullptr, "System.Security.Cryptography.Native.OpenSsl", nullptr, "libmono-native.so", nullptr);
  root = mono_jit_init_version("WPR", "v4.0.30319");
  if (root) {
    mono_install_unhandled_exception_hook(MonoUnhandledExceptionHook, nullptr);
    OH_LOG_INFO(LOG_APP, "WprGame: Mono root domain initialized once for process");
  }
  return root;
}

static void ShutdownSdlAudioForDomainUnload() {
  // WP7/XNA titles typically leave SDL/FAudio audio devices open when Game.Exit()
  // returns (WP7 terminates the process right after). The SDL audio thread
  // (SDL_RunAudio -> OHOSAUDIO_NATIVE_GetAudioBuf) then sits in native SDL_CondWait
  // on a full ring buffer with isShutDown==false. Even though it previously called
  // the managed C# audio callback (attaching it to the session AppDomain), Mono's
  // abort signal only interrupts condwait briefly and GetAudioBuf loops straight
  // back into SDL_CondWait because nobody set isShutDown. That stalls
  // mono_domain_try_unload inside mono_threads_abort_appdomain_threads forever.
  // Closing SDL's audio subsystem first (on the SDL game thread) runs PrepareClose
  // (sets isShutDown=TRUE + broadcasts `empty`) and joins the audio thread before
  // Mono unloads the AppDomain. SDL_QuitSubSystem is looked up dynamically to keep
  // libwprhost.so free of a direct libSDL2 NEEDED dependency.
  static void *sdlLib = dlopen("libSDL2.so", RTLD_NOW);
  if (!sdlLib) return;
  typedef unsigned int (*WasInitFn)(unsigned int);
  typedef void (*QuitSubFn)(unsigned int);
  static WasInitFn wasInit = reinterpret_cast<WasInitFn>(dlsym(sdlLib, "SDL_WasInit"));
  static QuitSubFn quitSub = reinterpret_cast<QuitSubFn>(dlsym(sdlLib, "SDL_QuitSubSystem"));
  const unsigned int SDL_INIT_AUDIO_FLAG = 0x00000010u;
  if (wasInit && quitSub && (wasInit(SDL_INIT_AUDIO_FLAG) & SDL_INIT_AUDIO_FLAG) != 0) {
    OH_LOG_INFO(LOG_APP, "WprGame: closing SDL audio subsystem before domain unload");
    quitSub(SDL_INIT_AUDIO_FLAG);
    OH_LOG_INFO(LOG_APP, "WprGame: SDL audio subsystem closed");
  }
}

static void DrainFNA3DCommandsBeforeUnload() {
  static void *fnaLib = dlopen("libFNA3D.so", RTLD_NOW);
  if (!fnaLib) {
    OH_LOG_WARN(LOG_APP, "WprGame: libFNA3D.so not loaded for command drain: %{public}s", dlerror());
    return;
  }
  typedef void (*DrainFn)(void);
  static DrainFn drainFn = reinterpret_cast<DrainFn>(dlsym(fnaLib, "FNA3D_OHOS_DrainCommands"));
  if (drainFn) {
    drainFn();
    OH_LOG_INFO(LOG_APP, "WprGame: drained FNA3D queued commands before domain unload");
  } else {
    OH_LOG_WARN(LOG_APP, "WprGame: FNA3D_OHOS_DrainCommands symbol missing");
  }
}

static void UnloadSessionDomain(MonoDomain *session, MonoDomain *root) {
  gSessionTearingDown.store(1);
  DrainFNA3DCommandsBeforeUnload();
  if (!session) return;
  ShutdownSdlAudioForDomainUnload();
  if (root) mono_domain_set(root, 1);
  MonoObject *uexc = nullptr;
  mono_domain_try_unload(session, &uexc);
  gSessionTearingDown.store(0);
  if (uexc) {
    OH_LOG_ERROR(LOG_APP, "WprGame: domain unload reported exception");
  }
  mono_gc_collect(mono_gc_max_generation());
}

static int WprRunGameOnSdlThread(const std::string &dataRoot, const std::string &cfg) {
  RequestOhosJit();
  InstallCrashHandlers(dataRoot);
  WriteStatusFile(dataRoot, "STARTING");
  std::string runtimeDir = dataRoot + "/runtime";
  // Give Mono/mcs a writable HOME so IsolatedStorage (XDG dirs) stays inside the app sandbox.
  setenv("HOME", dataRoot.c_str(), 1);
  setenv("XDG_CONFIG_HOME", (dataRoot + "/.config").c_str(), 1);
  setenv("XDG_DATA_HOME", (dataRoot + "/.local/share").c_str(), 1);
  mkdir((dataRoot + "/.config").c_str(), 0777);
  mkdir((dataRoot + "/.local").c_str(), 0777);
  mkdir((dataRoot + "/.local/share").c_str(), 0777);
  if (cfg.empty()) {
    OH_LOG_ERROR(LOG_APP, "WprGame: launch.cfg missing/empty");
    WriteStatusFile(dataRoot, "ERROR:E_LAUNCH_CFG:缺少启动配置（launch.cfg），请返回应用重新点击启动");
    return -20;
  }
  size_t p = cfg.find('\n');
  if (p == std::string::npos) {
    WriteStatusFile(dataRoot, "ERROR:E_LAUNCH_CFG:启动配置格式无效，请返回应用重新点击启动");
    return -21;
  }
  std::string installDir = cfg.substr(0, p);
  std::string rest = cfg.substr(p + 1);
  size_t q = rest.find('\n');
  std::string entry = (q == std::string::npos) ? rest : rest.substr(0, q);
  auto trim = [](std::string &v) {
    while (!v.empty() && (v.back() == '\r' || v.back() == ' ' || v.back() == '\t')) v.pop_back();
  };
  trim(installDir);
  trim(entry);
  OH_LOG_INFO(LOG_APP, "WprGame: installDir=%{public}s entry=%{public}s", installDir.c_str(), entry.c_str());

  mono_trace_set_print_handler(MonoPrintCb);
  mono_trace_set_printerr_handler(MonoPrintCb);

  // Stdio tee with deterministic teardown: restoring fd 1/2 closes the pipe write
  // ends, joining the tee thread drains game.log and closes rfd, leaving no lingering
  // threads/fds or pointers into host code after the session exits (A4).
  StdioTeeGuard teeGuard;
  teeGuard.Start(dataRoot);
  // WMA music -> OGG Vorbis (in place) before the game starts; skipped once already OggS.
  ConvertWmaInDir(installDir, dataRoot);

  setenv("MONO_PATH", runtimeDir.c_str(), 1);
  void *sdl = dlopen("libSDL2.so", RTLD_NOW | RTLD_GLOBAL);
  if (!sdl) {
    OH_LOG_ERROR(LOG_APP, "WprGame: dlopen(libSDL2.so) failed: %{public}s", dlerror());
  } else {
    OH_LOG_INFO(LOG_APP, "WprGame: libSDL2.so ready");
  }

  MonoDomain *rootDomain = EnsureWprMonoRoot(runtimeDir);
  if (!rootDomain) {
    OH_LOG_ERROR(LOG_APP, "WprGame: mono_jit_init_version failed");
    WriteStatusFile(dataRoot, "ERROR:E_RUNTIME_INIT:Mono 运行时初始化失败");
    return -22;
  }
  // Install (or refresh) A5 signal handlers AFTER Mono runtime init so we chain to
  // Mono's own SIGSEGV/SIGTRAP handlers rather than clobbering them on later sessions.
  InstallCrashHandlers(dataRoot);
  struct MonoSessionThreadGuard {
    ~MonoSessionThreadGuard() { mono_thread_detach_if_exiting(); }
  } detachGuard;
  // Every SDL game session runs on a fresh native thread: attach it to Mono before
  // calling any domain API (mono_domain_create_appdomain asserts if TLS info missing).
  mono_thread_attach(rootDomain);
  MonoDomain *domain = mono_domain_create_appdomain(const_cast<char *>("WPRGameSession"), nullptr);
  if (!domain) {
    WriteStatusFile(dataRoot, "ERROR:E_RUNTIME_INIT:无法创建游戏运行域");
    return -22;
  }
  mono_domain_set(domain, 1);
  std::string launcher = runtimeDir + "/WPR.Launcher.dll";
  MonoAssembly *assembly = mono_domain_assembly_open(domain, launcher.c_str());
  if (!assembly) {
    OH_LOG_ERROR(LOG_APP, "WprGame: cannot open %{public}s", launcher.c_str());
    UnloadSessionDomain(domain, rootDomain);
    WriteStatusFile(dataRoot, "ERROR:E_LAUNCHER_MISSING:缺少 WPR.Launcher.dll，请重新安装应用");
    return -23;
  }
  MonoImage *image = mono_assembly_get_image(assembly);
  MonoMethodDesc *desc = mono_method_desc_new("WPR.Launcher.Program:Main(string,string,string)", 0);
  MonoMethod *method = mono_method_desc_search_in_image(desc, image);
  mono_method_desc_free(desc);
  if (!method) {
    OH_LOG_ERROR(LOG_APP, "WprGame: WPR.Launcher.Program:Main not found");
    UnloadSessionDomain(domain, rootDomain);
    WriteStatusFile(dataRoot, "ERROR:E_LAUNCHER_MISSING:启动入口方法缺失（WPR.Launcher.dll 版本不匹配）");
    return -24;
  }
  MonoString *arg0 = mono_string_new(domain, installDir.c_str());
  MonoString *arg1 = mono_string_new(domain, entry.c_str());
  MonoString *arg2 = mono_string_new(domain, runtimeDir.c_str());
  void *args[3] = {arg0, arg1, arg2};
  MonoObject *exception = nullptr;
  OH_LOG_INFO(LOG_APP, "WprGame: invoking managed launcher (JIT) in session domain %p", (void *)domain);
  MonoObject *result = mono_runtime_invoke(method, nullptr, args, &exception);
  if (exception) {
    std::string text = MonoExceptionToString(exception);
    const char *code = ClassifyManagedException(exception, text);
    std::string first = FirstLine(text, 400);
    OH_LOG_ERROR(LOG_APP, "WprGame: managed exception [%{public}s]: %{public}s", code, first.c_str());
    std::string body = "managed exception during launch (code " + std::string(code) + "):\n" + text + "\n";
    mono_domain_set(rootDomain, 1);
    AppendCrashLog("managed exception during launch", body);
    UnloadSessionDomain(domain, rootDomain);
    WriteStatusFile(dataRoot, std::string("ERROR:") + code + ":" + first);
    return -25;
  }
  int code = result ? *(reinterpret_cast<int *>(mono_object_unbox(result))) : 0;
  OH_LOG_INFO(LOG_APP, "WprGame: managed launcher returned %{public}d, unloading session domain", code);
  UnloadSessionDomain(domain, rootDomain);
  // Managed side already reports specific ERROR:... reasons; keep it if present.
  std::string cur = ReadTextFile(dataRoot + "/runtime_status.txt");
  if (cur.find("ERROR:") != 0) {
    if (code == 0) WriteStatusFile(dataRoot, "EXITED");
    else WriteStatusFile(dataRoot, "ERROR:E_GAME_EXCEPTION:游戏异常退出（错误码 " + std::to_string(code) + "）");
  }
  return code;
}

extern "C" __attribute__((visibility("default"))) int wpr_sdl_main(int argc, char **argv) {
  (void)argc;
  (void)argv;
  std::string dataRoot = "/data/storage/el2/base/haps/entry/files/wpr";
  const char *envRoot = getenv("WPR_DATA_ROOT");
  if (envRoot && *envRoot) dataRoot = envRoot;
  InstallCrashHandlers(dataRoot);
  std::string cfgPath = dataRoot + "/launch.cfg";
  std::string cfg = ReadTextFile(cfgPath);
  if (!cfg.empty()) {
    unlink(cfgPath.c_str());  // one-shot: never let a stale config hijack a later launch
    OH_LOG_INFO(LOG_APP, "wpr_sdl_main: game mode (launch.cfg present)");
    return WprRunGameOnSdlThread(dataRoot, cfg);
  }
  OH_LOG_ERROR(LOG_APP, "wpr_sdl_main: launch.cfg missing, nothing to run");
  WriteStatusFile(dataRoot, "ERROR:E_LAUNCH_CFG:缺少启动配置（launch.cfg）");
  return -1;
}
