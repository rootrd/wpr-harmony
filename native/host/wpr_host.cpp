// WPR HarmonyOS runtime host (M1)
// Implements the ABI declared by libentry.so:
//   int wpr_launch(const char *installDir, const char *entryPoint, const char *runtimeDir)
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
#include <cstdio>
#include <unistd.h>
#include <fcntl.h>
#include <thread>
#include <sys/stat.h>
#include <dirent.h>
#include <cctype>
#include <hilog/log.h>
#include <sys/prctl.h>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <string>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x5B2B
#define LOG_TAG "WprHost"

static void RequestOhosJit() {
  int ret = prctl(0x6a6974, 0UL, 0UL, 0UL, 0UL); // 0x6a6974 == "jit"
  OH_LOG_INFO(LOG_APP, "OHOS JIT capability request: ret=%{public}d", ret);
}

extern "C" int wpr_launch(const char *installDir, const char *entryPoint,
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

// M1 smoke test: initialise Mono on OHOS, JIT-compile and run runtimeDir/Hello.exe.
// Returns the managed Main() result (42 expected), or a negative error code.
extern "C" int wpr_hello(const char *runtimeDir) {
  if (!runtimeDir) return -1;
  RequestOhosJit();

  setenv("MONO_PATH", runtimeDir, 1);
  mono_config_parse(nullptr);
  mono_set_assemblies_path(runtimeDir);

  MonoDomain *domain = mono_jit_init_version("WPRTest", "v4.0.30319");
  if (!domain) {
    OH_LOG_ERROR(LOG_APP, "wpr_hello: mono_jit_init_version failed");
    return -2;
  }

  std::string exe = std::string(runtimeDir) + "/Hello.exe";
  MonoAssembly *assembly = mono_domain_assembly_open(domain, exe.c_str());
  if (!assembly) {
    OH_LOG_ERROR(LOG_APP, "wpr_hello: cannot open %{public}s", exe.c_str());
    mono_jit_cleanup(domain);
    return -3;
  }

  MonoImage *image = mono_assembly_get_image(assembly);
  MonoMethodDesc *desc = mono_method_desc_new("Program:Main()", 0);
  MonoMethod *method = mono_method_desc_search_in_image(desc, image);
  mono_method_desc_free(desc);
  if (!method) {
    OH_LOG_ERROR(LOG_APP, "wpr_hello: Hello.Program:Main() not found");
    mono_jit_cleanup(domain);
    return -4;
  }

  MonoObject *exception = nullptr;
  MonoObject *result = mono_runtime_invoke(method, nullptr, nullptr, &exception);
  if (exception) {
    MonoString *msg = mono_object_to_string(exception, nullptr);
    OH_LOG_ERROR(LOG_APP, "wpr_hello managed exception: %{public}s",
                 msg ? mono_string_to_utf8(msg) : "(null)");
    mono_jit_cleanup(domain);
    return -5;
  }
  int code = result ? *(reinterpret_cast<int *>(mono_object_unbox(result))) : 0;
  OH_LOG_INFO(LOG_APP, "wpr_hello finished, code=%{public}d", code);
  mono_jit_cleanup(domain);
  return code;
}

// ============================================================================
// M2 step-1 smoke: SDL2 OHOS backend (video + GLES + present)
// Entry point expected by the SDL2 OHOS fork's sdlAppEntry(): int (int, char**),
// invoked on SDL's own game thread after ArkTS created the XComponent node.
// SDL functions are resolved lazily with dlopen/dlsym so libwprhost.so does NOT
// pull libSDL2.so in at load time (SDL2 must first be loaded by the ArkUI
// XComponent/N-API path so its plugin can attach to the native XComponent).
// ============================================================================
typedef int (*WprSdlInitFn)(unsigned int);
typedef void (*WprSdlQuitFn)(void);
typedef const char *(*WprSdlGetErrorFn)(void);
typedef int (*WprSdlGLSetAttrFn)(int, int);
typedef void *(*WprSdlCreateWindowFn)(const char *, int, int, int, int, unsigned int);
typedef void (*WprSdlDestroyWindowFn)(void *);
typedef void *(*WprSdlGLCreateContextFn)(void *);
typedef void (*WprSdlGLDeleteContextFn)(void *);
typedef int (*WprSdlGLSwapWindowFn)(void *);
typedef void *(*WprSdlGLGetProcAddressFn)(const char *);
typedef int (*WprSdlPollEventFn)(void *);
typedef void (*WprSdlDelayFn)(unsigned int);

extern "C" __attribute__((visibility("default"))) int wpr_sdl_smoke(int argc, char **argv) {
  (void)argc; (void)argv;
  OH_LOG_INFO(LOG_APP, "wpr_sdl_smoke enter");
  void *h = dlopen("libSDL2.so", RTLD_NOW | RTLD_GLOBAL);
  if (!h) {
    OH_LOG_ERROR(LOG_APP, "wpr_sdl_main: dlopen(libSDL2.so) failed: %{public}s", dlerror());
    return -10;
  }
  auto pInit = reinterpret_cast<WprSdlInitFn>(dlsym(h, "SDL_Init"));
  auto pQuit = reinterpret_cast<WprSdlQuitFn>(dlsym(h, "SDL_Quit"));
  auto pErr = reinterpret_cast<WprSdlGetErrorFn>(dlsym(h, "SDL_GetError"));
  auto pSetAttr = reinterpret_cast<WprSdlGLSetAttrFn>(dlsym(h, "SDL_GL_SetAttribute"));
  auto pCreateWin = reinterpret_cast<WprSdlCreateWindowFn>(dlsym(h, "SDL_CreateWindow"));
  auto pDestroyWin = reinterpret_cast<WprSdlDestroyWindowFn>(dlsym(h, "SDL_DestroyWindow"));
  auto pCreateCtx = reinterpret_cast<WprSdlGLCreateContextFn>(dlsym(h, "SDL_GL_CreateContext"));
  auto pDeleteCtx = reinterpret_cast<WprSdlGLDeleteContextFn>(dlsym(h, "SDL_GL_DeleteContext"));
  auto pSwap = reinterpret_cast<WprSdlGLSwapWindowFn>(dlsym(h, "SDL_GL_SwapWindow"));
  auto pGetProc = reinterpret_cast<WprSdlGLGetProcAddressFn>(dlsym(h, "SDL_GL_GetProcAddress"));
  auto pPoll = reinterpret_cast<WprSdlPollEventFn>(dlsym(h, "SDL_PollEvent"));
  auto pDelay = reinterpret_cast<WprSdlDelayFn>(dlsym(h, "SDL_Delay"));
  if (!pInit || !pQuit || !pErr || !pSetAttr || !pCreateWin || !pDestroyWin ||
      !pCreateCtx || !pDeleteCtx || !pSwap || !pGetProc || !pPoll || !pDelay) {
    OH_LOG_ERROR(LOG_APP, "wpr_sdl_main: missing SDL symbols in libSDL2.so");
    return -11;
  }
  if (pInit(0x20u /*SDL_INIT_VIDEO*/) != 0) {
    OH_LOG_ERROR(LOG_APP, "wpr_sdl_main: SDL_Init(VIDEO) failed: %{public}s", pErr());
    return -12;
  }
  OH_LOG_INFO(LOG_APP, "SDL_Init(VIDEO) OK");
  // Match FNA3D's forceES3 attribute set (RGBA8, depth24, stencil8, double buffer, ES 3.0)
  pSetAttr(0 /*RED_SIZE*/, 8);
  pSetAttr(1 /*GREEN_SIZE*/, 8);
  pSetAttr(2 /*BLUE_SIZE*/, 8);
  pSetAttr(3 /*ALPHA_SIZE*/, 8);
  pSetAttr(5 /*DOUBLEBUFFER*/, 1);
  pSetAttr(6 /*DEPTH_SIZE*/, 24);
  pSetAttr(7 /*STENCIL_SIZE*/, 8);
  pSetAttr(15 /*ACCELERATED_VISUAL*/, 1);
  pSetAttr(16 /*RETAINED_BACKING*/, 0);
  pSetAttr(17 /*CONTEXT_MAJOR_VERSION*/, 3);
  pSetAttr(18 /*CONTEXT_MINOR_VERSION*/, 0);
  pSetAttr(21 /*CONTEXT_PROFILE_MASK*/, 4 /*PROFILE_ES*/);

  const int kWinW = 800, kWinH = 480;
  void *win = pCreateWin("WPR SDL Test", 0, 0, kWinW, kWinH, 0x2u /*SDL_WINDOW_OPENGL*/);
  if (!win) {
    OH_LOG_ERROR(LOG_APP, "wpr_sdl_main: SDL_CreateWindow failed: %{public}s", pErr());
    pQuit();
    return -13;
  }
  void *ctx = pCreateCtx(win);
  if (!ctx) {
    OH_LOG_ERROR(LOG_APP, "wpr_sdl_main: SDL_GL_CreateContext failed: %{public}s", pErr());
    pDestroyWin(win);
    pQuit();
    return -14;
  }
  auto glClearColor = reinterpret_cast<void (*)(float, float, float, float)>(pGetProc("glClearColor"));
  auto glClear = reinterpret_cast<void (*)(unsigned int)>(pGetProc("glClear"));
  auto glViewport = reinterpret_cast<void (*)(int, int, int, int)>(pGetProc("glViewport"));
  auto glGetString = reinterpret_cast<const unsigned char *(*)(unsigned int)>(pGetProc("glGetString"));
  if (!glClearColor || !glClear || !glViewport) {
    OH_LOG_ERROR(LOG_APP, "wpr_sdl_main: GL proc lookup failed");
    pDeleteCtx(ctx);
    pDestroyWin(win);
    pQuit();
    return -15;
  }
  if (glGetString) {
    const unsigned char *ver = glGetString(0x1F02 /*GL_VERSION*/);
    const unsigned char *ren = glGetString(0x1F01 /*GL_RENDERER*/);
    OH_LOG_INFO(LOG_APP, "GL_VERSION=%{public}s GL_RENDERER=%{public}s",
                ver ? reinterpret_cast<const char *>(ver) : "(null)",
                ren ? reinterpret_cast<const char *>(ren) : "(null)");
  }
  glViewport(0, 0, kWinW, kWinH);
  char evbuf[128];
  for (int i = 0; i < 120; i++) {
    while (pPoll(evbuf)) {
    }
    float t = static_cast<float>(i % 60) / 60.0f;
    glClearColor(t, 0.25f, 1.0f - t, 1.0f);
    glClear(0x4000u /*GL_COLOR_BUFFER_BIT*/);
    pSwap(win);
    pDelay(33);
  }
  OH_LOG_INFO(LOG_APP, "wpr_sdl_main: 120 frames presented OK");
  {
    const char *libs[] = {"libFNA3D.so", "libFAudio.so", "libtheorafile.so"};
    for (const char *n : libs) {
      void *lh = dlopen(n, RTLD_NOW | RTLD_GLOBAL);
      if (lh) {
        OH_LOG_INFO(LOG_APP, "wpr_sdl_main: dlopen(%{public}s)=OK", n);
      } else {
        OH_LOG_ERROR(LOG_APP, "wpr_sdl_main: dlopen(%{public}s) FAILED: %{public}s", n, dlerror());
      }
    }
  }
  pDeleteCtx(ctx);
  pDestroyWin(win);
  pQuit();
  return 0;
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

// Convert WMA songs (ASF) to OGG Vorbis in place (keeping the .wma file name), mirroring
// WPR's AudioCompabilityConverter: only files that have a sibling .xnb Song asset are touched.
static bool CopyFileRaw(const std::string &src, const std::string &dst) {
  FILE *in = fopen(src.c_str(), "rb");
  if (!in) return false;
  FILE *out = fopen(dst.c_str(), "wb");
  if (!out) { fclose(in); return false; }
  char buf[65536];
  size_t n;
  bool ok = true;
  while ((n = fread(buf, 1, sizeof(buf), in)) > 0) {
    if (fwrite(buf, 1, n, out) != n) { ok = false; break; }
  }
  fclose(in);
  if (fclose(out) != 0) ok = false;
  if (!ok) unlink(dst.c_str());
  return ok;
}

static void ConvertWmaInDir(const std::string &dir) {
  static void *convLib = nullptr;
  static int (*convFn)(const char *, const char *) = nullptr;
  DIR *d = opendir(dir.c_str());
  if (!d) return;
  struct dirent *ent;
  while ((ent = readdir(d)) != nullptr) {
    std::string name = ent->d_name;
    if (name == "." || name == "..") continue;
    std::string full = dir + "/" + name;
    struct stat st;
    if (stat(full.c_str(), &st) != 0) continue;
    if (S_ISDIR(st.st_mode)) {
      ConvertWmaInDir(full);
      continue;
    }
    std::string lower = name;
    for (auto &c : lower) c = (char)tolower((unsigned char)c);
    if (lower.size() < 4 || lower.compare(lower.size() - 4, 4, ".wma") != 0) continue;
    std::string base = full.substr(0, full.size() - 4);
    if (access((full + ".xnb").c_str(), F_OK) != 0 && access((base + ".xnb").c_str(), F_OK) != 0) continue;
    FILE *f = fopen(full.c_str(), "rb");
    if (!f) continue;
    char magic[4] = {0, 0, 0, 0};
    size_t got = fread(magic, 1, 4, f);
    fclose(f);
    if (got == 4 && memcmp(magic, "OggS", 4) == 0) continue;  // already converted
    if (!convLib) {
      convLib = dlopen("libwprconv.so", RTLD_NOW | RTLD_LOCAL);
      if (convLib) convFn = (int (*)(const char *, const char *))dlsym(convLib, "wpr_convert_wma_to_ogg");
      if (!convFn) OH_LOG_ERROR(LOG_APP, "WprAudio: libwprconv.so unavailable: %{public}s", dlerror() ? dlerror() : "(null)");
    }
    if (!convFn) break;
    if (access((full + ".original").c_str(), F_OK) != 0) {
      CopyFileRaw(full, full + ".original");
    }
    std::string tmp = full + ".wpr_ogg_tmp";
    OH_LOG_INFO(LOG_APP, "WprAudio: converting %{public}s", full.c_str());
    int r = convFn(full.c_str(), tmp.c_str());
    if (r == 0 && rename(tmp.c_str(), full.c_str()) == 0) {
      OH_LOG_INFO(LOG_APP, "WprAudio: converted %{public}s", name.c_str());
    } else {
      unlink(tmp.c_str());
      OH_LOG_ERROR(LOG_APP, "WprAudio: convert failed %{public}s (%{public}d)", name.c_str(), r);
    }
  }
  closedir(d);
}

static int WprRunGameOnSdlThread(const std::string &dataRoot, const std::string &cfg) {
  RequestOhosJit();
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
    WriteStatusFile(dataRoot, "ERROR:启动配置缺失，请返回应用重新点击启动");
    return -20;
  }
  size_t p = cfg.find('\n');
  if (p == std::string::npos) {
    WriteStatusFile(dataRoot, "ERROR:启动配置格式无效，请重新点击启动");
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

  // Mono's Console.Out writes directly to fd 1/2, which OHOS does not forward to hilog.
  // Pipe stdout/stderr through a tee thread: append to <dataRoot>/game.log and echo to hilog.
  {
    std::string logPath = dataRoot + "/game.log";
    int fds[2];
    if (pipe(fds) == 0) {
      dup2(fds[1], 1);
      dup2(fds[1], 2);
      close(fds[1]);
      setvbuf(stdout, nullptr, _IONBF, 0);
      setvbuf(stderr, nullptr, _IONBF, 0);
      int rfd = fds[0];
      std::thread([rfd, logPath]() {
        FILE *lf = fopen(logPath.c_str(), "wb");
        char buf[512];
        ssize_t n;
        while ((n = read(rfd, buf, sizeof(buf) - 1)) > 0) {
          if (lf) { fwrite(buf, 1, (size_t)n, lf); fflush(lf); }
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
        if (lf) fclose(lf);
      }).detach();
      OH_LOG_INFO(LOG_APP, "WprGame: stdout/stderr tee -> %{public}s", logPath.c_str());
    } else {
      OH_LOG_ERROR(LOG_APP, "WprGame: pipe() failed for stdio tee");
    }
  }
  // WMA music -> OGG Vorbis (in place) before the game starts; skipped once already OggS.
  ConvertWmaInDir(installDir);

  setenv("MONO_PATH", runtimeDir.c_str(), 1);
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

  void *sdl = dlopen("libSDL2.so", RTLD_NOW | RTLD_GLOBAL);
  if (!sdl) {
    OH_LOG_ERROR(LOG_APP, "WprGame: dlopen(libSDL2.so) failed: %{public}s", dlerror());
  } else {
    OH_LOG_INFO(LOG_APP, "WprGame: libSDL2.so ready");
  }

  MonoDomain *domain = mono_jit_init_version("WPR", "v4.0.30319");
  if (!domain) {
    OH_LOG_ERROR(LOG_APP, "WprGame: mono_jit_init_version failed");
    WriteStatusFile(dataRoot, "ERROR:Mono 运行时初始化失败");
    return -22;
  }
  std::string launcher = runtimeDir + "/WPR.Launcher.dll";
  MonoAssembly *assembly = mono_domain_assembly_open(domain, launcher.c_str());
  if (!assembly) {
    OH_LOG_ERROR(LOG_APP, "WprGame: cannot open %{public}s", launcher.c_str());
    mono_jit_cleanup(domain);
    WriteStatusFile(dataRoot, "ERROR:缺少 WPR.Launcher.dll，请重新安装应用");
    return -23;
  }
  MonoImage *image = mono_assembly_get_image(assembly);
  MonoMethodDesc *desc = mono_method_desc_new("WPR.Launcher.Program:Main(string,string,string)", 0);
  MonoMethod *method = mono_method_desc_search_in_image(desc, image);
  mono_method_desc_free(desc);
  if (!method) {
    OH_LOG_ERROR(LOG_APP, "WprGame: WPR.Launcher.Program:Main not found");
    mono_jit_cleanup(domain);
    WriteStatusFile(dataRoot, "ERROR:启动入口方法缺失（WPR.Launcher.dll 版本不匹配）");
    return -24;
  }
  MonoString *arg0 = mono_string_new(domain, installDir.c_str());
  MonoString *arg1 = mono_string_new(domain, entry.c_str());
  MonoString *arg2 = mono_string_new(domain, runtimeDir.c_str());
  void *args[3] = {arg0, arg1, arg2};
  MonoObject *exception = nullptr;
  OH_LOG_INFO(LOG_APP, "WprGame: invoking managed launcher (JIT)");
  MonoObject *result = mono_runtime_invoke(method, nullptr, args, &exception);
  if (exception) {
    MonoObject *exc2 = nullptr;
    MonoString *msg = mono_object_to_string(exception, &exc2);
    OH_LOG_ERROR(LOG_APP, "WprGame: managed exception: %{public}s", msg ? mono_string_to_utf8(msg) : "(null)");
    mono_jit_cleanup(domain);
    WriteStatusFile(dataRoot, "ERROR:游戏启动异常，详情见运行日志");
    return -25;
  }
  int code = result ? *(reinterpret_cast<int *>(mono_object_unbox(result))) : 0;
  OH_LOG_INFO(LOG_APP, "WprGame: managed launcher returned %{public}d", code);
  mono_jit_cleanup(domain);
  if (code != 0) {
    // Managed side already reports specific ERROR:... reasons; keep it if present.
    std::string cur = ReadTextFile(dataRoot + "/runtime_status.txt");
    if (cur.find("ERROR:") != 0) {
      WriteStatusFile(dataRoot, "ERROR:游戏异常退出（错误码 " + std::to_string(code) + "）");
    }
  }
  return code;
}

extern "C" __attribute__((visibility("default"))) int wpr_sdl_main(int argc, char **argv) {
  std::string dataRoot = "/data/storage/el2/base/haps/entry/files/wpr";
  const char *envRoot = getenv("WPR_DATA_ROOT");
  if (envRoot && *envRoot) dataRoot = envRoot;
  std::string cfgPath = dataRoot + "/launch.cfg";
  std::string cfg = ReadTextFile(cfgPath);
  if (!cfg.empty()) {
    unlink(cfgPath.c_str());  // one-shot: never let a stale config hijack a later SDL smoke test
    OH_LOG_INFO(LOG_APP, "wpr_sdl_main: game mode (launch.cfg present)");
    return WprRunGameOnSdlThread(dataRoot, cfg);
  }
  OH_LOG_INFO(LOG_APP, "wpr_sdl_main: smoke mode (no launch.cfg)");
  return wpr_sdl_smoke(argc, argv);
}
