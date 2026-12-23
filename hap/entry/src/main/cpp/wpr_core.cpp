// WPR HarmonyOS native core (NAPI)
// Ported installer / manifest logic from 8212369/WPR (C#) to C++ for OHOS API 26.
// Provides XAP package inspection, extraction, WMA scanning, runtime readiness,
// and the launch ABI contract for a future OHOS Mono/FNA runtime host.

#include "zip_reader.h"
#include "mono_und_syms.h"

#include <node_api.h>
#include <hilog/log.h>
#include <dlfcn.h>
#include <dirent.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <setjmp.h>
#include <signal.h>
#include <ucontext.h>
#include <cerrno>
#include <unistd.h>
#include <fcntl.h>
#include <sys/syscall.h>
#include <sys/prctl.h>
#ifndef MFD_CLOEXEC
#define MFD_CLOEXEC 1
#endif

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <functional>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x5B2B
#define LOG_TAG "WprCore"

namespace wpr {

struct Manifest {
  std::string title;
  std::string productId;
  std::string runtimeType;
  std::string version;
  std::string author;
  std::string publisher;
  std::string description;
  std::string iconPath;
  std::string entryPointAssembly;
  std::string entryPointType;
  std::vector<std::pair<std::string, std::string>> assemblyParts;
  bool hasWmaManifest = false;
  bool hasAppManifest = false;
};

static std::string XmlUnescape(const std::string &s) {
  std::string out;
  out.reserve(s.size());
  for (size_t i = 0; i < s.size(); ++i) {
    if (s[i] == '&') {
      size_t semi = s.find(';', i);
      if (semi != std::string::npos && semi - i <= 10) {
        std::string ent = s.substr(i + 1, semi - i - 1);
        if (ent == "amp") { out.push_back('&'); i = semi; continue; }
        if (ent == "lt") { out.push_back('<'); i = semi; continue; }
        if (ent == "gt") { out.push_back('>'); i = semi; continue; }
        if (ent == "quot") { out.push_back('"'); i = semi; continue; }
        if (ent == "apos") { out.push_back('\''); i = semi; continue; }
      }
    }
    out.push_back(s[i]);
  }
  return out;
}

static std::string Trim(const std::string &s) {
  size_t a = s.find_first_not_of(" \t\r\n");
  if (a == std::string::npos) return "";
  size_t b = s.find_last_not_of(" \t\r\n");
  return s.substr(a, b - a + 1);
}

static std::string Lower(std::string s) {
  for (char &c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  return s;
}

// Extracts attributes from the first occurrence of <tag ...> (self-closing or opening).
static std::map<std::string, std::string> TagAttrs(const std::string &xml, const std::string &tag) {
  std::map<std::string, std::string> result;
  size_t pos = 0;
  while ((pos = xml.find('<', pos)) != std::string::npos) {
    size_t nameStart = pos + 1;
    if (xml.compare(nameStart, tag.size(), tag) == 0) {
      size_t after = nameStart + tag.size();
      if (after < xml.size() && (std::isspace(static_cast<unsigned char>(xml[after])) || xml[after] == '>' || xml[after] == '/')) {
        size_t end = xml.find('>', after);
        if (end == std::string::npos) end = xml.size();
        std::string attrs = xml.substr(after, end - after);
        size_t i = 0;
        while (i < attrs.size()) {
          size_t eq = attrs.find('=', i);
          if (eq == std::string::npos) break;
          std::string key = Trim(attrs.substr(i, eq - i));
          char q = 0;
          size_t valStart = eq + 1;
          while (valStart < attrs.size() && std::isspace(static_cast<unsigned char>(attrs[valStart]))) ++valStart;
          if (valStart < attrs.size() && (attrs[valStart] == '"' || attrs[valStart] == '\'')) {
            q = attrs[valStart];
            size_t valEnd = attrs.find(q, valStart + 1);
            if (valEnd == std::string::npos) break;
            result[key] = XmlUnescape(attrs.substr(valStart + 1, valEnd - valStart - 1));
            i = valEnd + 1;
          } else {
            i = eq + 1;
          }
        }
        return result;
      }
    }
    pos = nameStart;
  }
  return result;
}

static std::string TagText(const std::string &xml, const std::string &tag) {
  size_t open = xml.find("<" + tag);
  if (open == std::string::npos) return "";
  size_t gt = xml.find('>', open);
  if (gt == std::string::npos) return "";
  size_t close = xml.find("</" + tag, gt);
  if (close == std::string::npos) return "";
  return XmlUnescape(Trim(xml.substr(gt + 1, close - gt - 1)));
}

static std::string JsonEscape(const std::string &s) {
  std::string out;
  out.reserve(s.size() + 8);
  for (unsigned char c : s) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  return out;
}

static std::string Js(const std::string &s) { return "\"" + JsonEscape(s) + "\""; }

static const ZipEntry *FindEntry(const std::vector<ZipEntry> &entries, const std::string &fileNameLower) {
  for (const auto &e : entries) {
    std::string base = e.name;
    size_t slash = base.rfind('/');
    if (slash != std::string::npos) base = base.substr(slash + 1);
    if (Lower(base) == fileNameLower) return &e;
  }
  return nullptr;
}

static Manifest ParseManifest(const std::string &wmaXml, const std::string &appXml) {
  Manifest m;
  m.hasWmaManifest = !wmaXml.empty();
  m.hasAppManifest = !appXml.empty();

  if (m.hasWmaManifest) {
    auto app = TagAttrs(wmaXml, "App");
    auto get = [&](const std::string &k) {
      auto it = app.find(k);
      return it == app.end() ? std::string() : it->second;
    };
    m.title = get("Title");
    m.runtimeType = get("RuntimeType");
    m.version = get("Version");
    m.productId = get("ProductID");
    m.author = get("Author");
    m.publisher = get("Publisher");
    m.description = get("Description");
    m.iconPath = TagText(wmaXml, "IconPath");
    // Normalize product id: WPR trims '{' and '}'.
    m.productId.erase(std::remove(m.productId.begin(), m.productId.end(), '{'), m.productId.end());
    m.productId.erase(std::remove(m.productId.begin(), m.productId.end(), '}'), m.productId.end());
  }
  if (m.hasAppManifest) {
    auto dep = TagAttrs(appXml, "Deployment");
    auto get = [&](const std::string &k) {
      auto it = dep.find(k);
      return it == dep.end() ? std::string() : it->second;
    };
    m.entryPointAssembly = get("EntryPointAssembly");
    m.entryPointType = get("EntryPointType");
    // Parse <AssemblyPart x:Name="..." Source="..." />
    size_t pos = 0;
    while ((pos = appXml.find("<AssemblyPart", pos)) != std::string::npos) {
      size_t end = appXml.find('>', pos);
      if (end == std::string::npos) break;
      std::string chunk = appXml.substr(pos, end - pos + 1);
      auto attrs = TagAttrs(chunk, "AssemblyPart");
      std::string name;
      for (const auto &kv : attrs) {
        std::string key = kv.first;
        size_t colon = key.find(':');
        if (colon != std::string::npos) key = key.substr(colon + 1);
        if (Lower(key) == "name") name = kv.second;
      }
      auto src = attrs.find("Source");
      if (src == attrs.end()) src = attrs.find("source");
      if (!name.empty() || (src != attrs.end() && !src->second.empty())) {
        m.assemblyParts.emplace_back(name, src == attrs.end() ? "" : src->second);
      }
      pos = end + 1;
    }
  }
  return m;
}

static std::string ManifestJson(const Manifest &m) {
  std::string out = "{";
  out += "\"title\":" + Js(m.title) + ",";
  out += "\"productId\":" + Js(m.productId) + ",";
  out += "\"runtimeType\":" + Js(m.runtimeType) + ",";
  out += "\"version\":" + Js(m.version) + ",";
  out += "\"author\":" + Js(m.author) + ",";
  out += "\"publisher\":" + Js(m.publisher) + ",";
  out += "\"description\":" + Js(m.description) + ",";
  out += "\"iconPath\":" + Js(m.iconPath) + ",";
  out += "\"entryPointAssembly\":" + Js(m.entryPointAssembly) + ",";
  out += "\"entryPointType\":" + Js(m.entryPointType) + ",";
  out += "\"hasWmaManifest\":" + std::string(m.hasWmaManifest ? "true" : "false") + ",";
  out += "\"hasAppManifest\":" + std::string(m.hasAppManifest ? "true" : "false") + ",";
  out += "\"assemblyParts\":[";
  for (size_t i = 0; i < m.assemblyParts.size(); ++i) {
    if (i) out += ",";
    out += "{\"name\":" + Js(m.assemblyParts[i].first) + ",\"source\":" + Js(m.assemblyParts[i].second) + "}";
  }
  out += "]}";
  return out;
}

static bool HasWmaHeader(const std::string &path) {
  static const uint8_t kAsfGuid[16] = {
      0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11,
      0xA6, 0xD9, 0x00, 0xAA, 0x00, 0x62, 0xCE, 0x6C};
  FILE *fp = fopen(path.c_str(), "rb");
  if (!fp) return false;
  uint8_t head[16];
  bool ok = fread(head, 1, 16, fp) == 16 && std::memcmp(head, kAsfGuid, 16) == 0;
  fclose(fp);
  return ok;
}

static void ScanWmaRecursive(const std::string &dir, std::vector<std::string> &found, int depth = 0) {
  if (depth > 16) return;
  DIR *dp = opendir(dir.c_str());
  if (!dp) return;
  struct dirent *ent;
  while ((ent = readdir(dp)) != nullptr) {
    std::string name = ent->d_name;
    if (name == "." || name == "..") continue;
    std::string full = dir + "/" + name;
    struct stat st;
    if (stat(full.c_str(), &st) != 0) continue;
    if (S_ISDIR(st.st_mode)) {
      ScanWmaRecursive(full, found, depth + 1);
    } else if (S_ISREG(st.st_mode) && Lower(name).size() >= 4 &&
               Lower(name).substr(Lower(name).size() - 4) == ".wma") {
      if (HasWmaHeader(full)) found.push_back(full);
    }
  }
  closedir(dp);
}

static bool FileExists(const std::string &path) {
  struct stat st;
  return stat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode);
}

// Runtime components required to actually execute WP7/8 XNA IL + FNA on HarmonyOS.
struct RuntimeCheck {
  bool ready = false;
  std::vector<std::pair<std::string, bool>> libs;
  std::vector<std::pair<std::string, bool>> assemblies;
  std::vector<std::string> missing;
};

static std::string SelfLibDir() {
  Dl_info info;
  if (dladdr(reinterpret_cast<void *>(&SelfLibDir), &info) && info.dli_fname) {
    std::string p(info.dli_fname);
    size_t slash = p.find_last_of('/');
    if (slash != std::string::npos) return p.substr(0, slash);
  }
  return "";
}

static RuntimeCheck CheckRuntime(const std::string &runtimeDir) {
  RuntimeCheck rc;
  static const char *kLibs[] = {
      "libmonosgen-2.0.so", // Mono CLR built for OHOS (or libcoreclr.so)
      "libSDL2.so",         // SDL2 for OHOS (NDK / native_window)
      "libFNA3D.so",        // FNA3D for OHOS
      "libFAudio.so",       // FAudio for OHOS
      "libtheorafile.so",   // Theora video decoder
      "libwprhost.so",      // JNI-free host implementing wpr_launch()
  };
  std::string libDir = SelfLibDir();
  for (const char *lib : kLibs) {
    // Avoid dlopen() here: probing a library by loading it would run Mono's
    // runtime initialisers on the UI thread. Check runtimeDir and the HAP's
    // native library dir (wpr-harmony/entry/libs/arm64-v8a) instead.
    bool ok = access((runtimeDir + "/" + lib).c_str(), R_OK) == 0;
    if (!ok && !libDir.empty()) ok = access((libDir + "/" + lib).c_str(), R_OK) == 0;
    rc.libs.emplace_back(lib, ok);
    if (!ok) rc.missing.push_back(lib);
  }
  static const char *kAssemblies[] = {
      "FNA.dll",
      "WPR.XnaCompability.dll",
      "WPR.WindowsCompability.dll",
      "WPR.StandardCompability.dll",
      "Microsoft.Phone.dll",
      "Microsoft.Xna.Framework.GamerServices.dll",
      "Microsoft.Devices.Sensors.dll",
      "System.Device.dll",
      "Mono.Cecil.dll",
  };
  for (const char *asmName : kAssemblies) {
    bool ok = FileExists(runtimeDir + "/" + asmName);
    rc.assemblies.emplace_back(asmName, ok);
    if (!ok) rc.missing.push_back(asmName);
  }
  rc.ready = rc.missing.empty();
  return rc;
}

// M1 prerequisite probe: can this device execute dynamically generated code (JIT)?
// Tries RWX mmap first, then RW -> mprotect(RX) (W^X friendly, used by Mono).
// Signal-guarded so a blocked execute never crashes the app.
static sigjmp_buf gJitJump;
static volatile int gJitSignal = 0;
static void JitFaultHandler(int sig) { gJitSignal = sig; siglongjmp(gJitJump, 1); }

static volatile int gJitResult = -1;
static bool JitExecGuarded(void *p) {
  struct sigaction sa{};
  struct sigaction oldSegv{};
  struct sigaction oldIll{};
  sa.sa_handler = JitFaultHandler;
  sigemptyset(&sa.sa_mask);
  bool installed = sigaction(SIGSEGV, &sa, &oldSegv) == 0;
  if (installed) sigaction(SIGILL, &sa, &oldIll);
  bool ok = false;
  gJitSignal = 0;
  if (sigsetjmp(gJitJump, 1) == 0) {
    gJitResult = reinterpret_cast<int (*)()>(p)();
    ok = (gJitResult == 42);
  }
  if (installed) {
    sigaction(SIGSEGV, &oldSegv, nullptr);
    sigaction(SIGILL, &oldIll, nullptr);
  }
  if (!ok) OH_LOG_INFO(LOG_APP, "JIT exec result=%{public}d signal=%{public}d", gJitResult, gJitSignal);
  return ok;
}

static bool JitProbe() {
  // bti c; mov w0,#42; ret  (BTI landing pad for ARM64 BTI-enabled processes)
  unsigned char code[] = {0x5f, 0x24, 0x03, 0xd5,
                          0x40, 0x05, 0x80, 0x52,
                          0xc0, 0x03, 0x5f, 0xd6};
  // OHOS JIT capability request (0x6a6974 == "jit"), as used by HSL / CoreCLR.
  errno = 0;
  int pr = prctl(0x6a6974, 0UL, 0UL, 0UL, 0UL);
  int prErrno = errno;
  OH_LOG_INFO(LOG_APP, "JIT prctl(0x6a6974): ret=%{public}d errno=%{public}d", pr, prErrno);
  void *p = mmap(nullptr, 4096, PROT_READ | PROT_WRITE | PROT_EXEC,
                 MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (p != MAP_FAILED) {
    std::memcpy(p, code, sizeof(code));
    bool ok = JitExecGuarded(p);
    munmap(p, 4096);
    OH_LOG_INFO(LOG_APP, "JIT probe RWX: %{public}s", ok ? "OK" : "FAULT");
    return ok;
  }
  int rwxErrno = errno;
  p = mmap(nullptr, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (p == MAP_FAILED) {
    OH_LOG_INFO(LOG_APP, "JIT probe RW failed errno=%{public}d, RWX errno=%{public}d", errno, rwxErrno);
    return false;
  }
  std::memcpy(p, code, sizeof(code));
  bool ok = false;
  if (mprotect(p, 4096, PROT_READ | PROT_EXEC) != 0) {
    int mpErrno = errno;
    munmap(p, 4096);
    OH_LOG_INFO(LOG_APP, "JIT probe mprotect RX failed errno=%{public}d, RWX errno=%{public}d", mpErrno, rwxErrno);
    // Fall through to memfd strategy.
  } else {
    ok = JitExecGuarded(p);
  munmap(p, 4096);
  OH_LOG_INFO(LOG_APP, "JIT probe mprotect RX: %{public}s, RWX errno=%{public}d", ok ? "OK" : "FAULT", rwxErrno);
  if (ok) return true;
  }

  // Strategy 3: memfd_create + MAP_SHARED + mprotect(RX) (Mono W^X fallback).
  int fd = static_cast<int>(syscall(__NR_memfd_create, "wpr_jit", MFD_CLOEXEC));
  if (fd < 0) {
    OH_LOG_INFO(LOG_APP, "JIT probe memfd_create failed errno=%{public}d", errno);
    return false;
  }
  if (ftruncate(fd, 4096) != 0) { close(fd); return false; }
  p = mmap(nullptr, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (p == MAP_FAILED) {
    OH_LOG_INFO(LOG_APP, "JIT probe memfd mmap failed errno=%{public}d", errno);
    close(fd);
    return false;
  }
  std::memcpy(p, code, sizeof(code));
  int mpRet = mprotect(p, 4096, PROT_READ | PROT_EXEC);
  int mpErrno = errno;
  ok = (mpRet == 0) && JitExecGuarded(p);
  munmap(p, 4096);
  close(fd);
  OH_LOG_INFO(LOG_APP, "JIT probe memfd RX: %{public}s, mprotect errno=%{public}d", ok ? "OK" : "FAULT", mpErrno);
  return ok;
}

static std::string RuntimeJson(const RuntimeCheck &rc) {
  std::string out = "{\"ready\":" + std::string(rc.ready ? "true" : "false") +
                    ",\"jitAvailable\":" + (JitProbe() ? "true" : "false") + ",\"libs\":{";
  for (size_t i = 0; i < rc.libs.size(); ++i) {
    if (i) out += ",";
    out += Js(rc.libs[i].first) + ":" + (rc.libs[i].second ? "true" : "false");
  }
  out += "},\"assemblies\":{";
  for (size_t i = 0; i < rc.assemblies.size(); ++i) {
    if (i) out += ",";
    out += Js(rc.assemblies[i].first) + ":" + (rc.assemblies[i].second ? "true" : "false");
  }
  out += "},\"missing\":[";
  for (size_t i = 0; i < rc.missing.size(); ++i) {
    if (i) out += ",";
    out += Js(rc.missing[i]);
  }
  out += "]}";
  return out;
}

// ------------------------------------------------------------- NAPI helpers

static std::string GetStringArg(napi_env env, napi_callback_info info, size_t index, const char *fallback = "") {
  size_t argc = 8;
  napi_value argv[8];
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (index >= argc) return fallback;
  napi_valuetype type;
  if (napi_typeof(env, argv[index], &type) != napi_ok || type != napi_string) return fallback;
  size_t len = 0;
  if (napi_get_value_string_utf8(env, argv[index], nullptr, 0, &len) != napi_ok) return fallback;
  std::string out(len, '\0');
  if (napi_get_value_string_utf8(env, argv[index], &out[0], len + 1, &len) != napi_ok) return "";
  out.resize(len);
  return out;
}

static napi_value ReturnJson(napi_env env, const std::string &json) {
  napi_value result;
  napi_create_string_utf8(env, json.c_str(), json.size(), &result);
  return result;
}

static napi_value JitProbeFn(napi_env env, napi_callback_info info) {
  bool ok = JitProbe();
  OH_LOG_INFO(LOG_APP, "JIT probe: %{public}s", ok ? "SUPPORTED" : "BLOCKED");
  return ReturnJson(env, std::string("{\"jitAvailable\":") + (ok ? "true" : "false") + "}");
}

static std::string ErrorJson(const std::string &code, const std::string &msg) {
  return "{\"ok\":false,\"code\":" + Js(code) + ",\"error\":" + Js(msg) + "}";
}

static std::string InstallResultJson(const Manifest &m, int extracted, int skipped, int wmaCount) {
  return "{\"ok\":true,\"code\":\"OK\",\"extracted\":" + std::to_string(extracted) +
         ",\"skipped\":" + std::to_string(skipped) +
         ",\"wmaCount\":" + std::to_string(wmaCount) +
         ",\"manifest\":" + ManifestJson(m) + "}";
}

struct XapInfo {
  Manifest manifest;
  std::vector<ZipEntry> entries;
};

// Opens the XAP, reads both manifests and classifies any incompatibility with a stable
// error code (E_*), so the ArkTS shell can present actionable diagnostics.
static bool ValidateXapFile(const std::string &path, XapInfo &info, std::string &code, std::string &msg) {
  FILE *fp = fopen(path.c_str(), "rb");
  if (!fp) {
    code = "E_OPEN";
    msg = "cannot open xap file (moved, deleted or no permission)";
    return false;
  }
  if (!OpenZip(fp, info.entries)) {
    fclose(fp);
    code = "E_ZIP";
    msg = "invalid zip/xap archive (corrupted or truncated download)";
    return false;
  }
  const ZipEntry *wmaEntry = FindEntry(info.entries, "wmappmanifest.xml");
  const ZipEntry *appEntry = FindEntry(info.entries, "appmanifest.xaml");
  std::string wmaXml, appXml;
  if (wmaEntry) ReadEntry(fp, *wmaEntry, wmaXml);
  if (appEntry) ReadEntry(fp, *appEntry, appXml);
  fclose(fp);

  info.manifest = ParseManifest(wmaXml, appXml);
  if (!info.manifest.hasWmaManifest) {
    code = "E_NO_WMAPP";
    msg = "missing WMAppManifest.xml";
    return false;
  }
  if (!info.manifest.hasAppManifest) {
    code = "E_NO_APPMANIFEST";
    msg = "missing AppManifest.xaml";
    return false;
  }
  if (info.manifest.productId.empty()) {
    code = "E_NO_PRODUCTID";
    msg = "missing ProductID in WMAppManifest.xml";
    return false;
  }
  if (info.manifest.entryPointType.empty()) {
    code = "E_NO_ENTRY";
    msg = "missing EntryPointType in AppManifest.xaml";
    return false;
  }
  if (info.manifest.runtimeType != "XNA") {
    code = "E_RUNTIME_UNSUPPORTED";
    msg = "unsupported RuntimeType: " + (info.manifest.runtimeType.empty() ? std::string("(empty)") : info.manifest.runtimeType);
    return false;
  }
  return true;
}

// --------------------------------------------------- background install state

struct InstallRuntime {
  std::mutex mu;
  bool running = false;
  bool done = false;
  bool ok = false;
  int current = 0;
  int total = 0;
  std::string phase = "idle";
  std::string result = "null"; // raw JSON InstallResult once done
};

static InstallRuntime gInstall;

static std::string InstallStateJson() {
  std::lock_guard<std::mutex> lock(gInstall.mu);
  return "{\"running\":" + std::string(gInstall.running ? "true" : "false") +
         ",\"done\":" + (gInstall.done ? "true" : "false") +
         ",\"ok\":" + (gInstall.ok ? "true" : "false") +
         ",\"current\":" + std::to_string(gInstall.current) +
         ",\"total\":" + std::to_string(gInstall.total) +
         ",\"phase\":" + Js(gInstall.phase) +
         ",\"result\":" + gInstall.result + "}";
}

static napi_value ParseXap(napi_env env, napi_callback_info info) {
  std::string path = GetStringArg(env, info, 0);
  XapInfo xi;
  std::string code, msg;
  if (!ValidateXapFile(path, xi, code, msg)) {
    return ReturnJson(env, ErrorJson(code, msg));
  }
  std::string out = "{\"ok\":true,\"code\":\"OK\",\"error\":\"\",\"entryCount\":" +
                    std::to_string(xi.entries.size()) + ",\"manifest\":" + ManifestJson(xi.manifest) + "}";
  return ReturnJson(env, out);
}

static napi_value InstallXap(napi_env env, napi_callback_info info) {
  std::string xapPath = GetStringArg(env, info, 0);
  std::string destDir = GetStringArg(env, info, 1);
  XapInfo xi;
  std::string code, msg;
  if (!ValidateXapFile(xapPath, xi, code, msg)) {
    return ReturnJson(env, ErrorJson(code, msg));
  }
  FILE *fp = fopen(xapPath.c_str(), "rb");
  if (!fp) return ReturnJson(env, ErrorJson("E_OPEN", "cannot open xap file"));
  int extracted = 0, skipped = 0;
  bool ok = ExtractAll(fp, xi.entries, destDir, extracted, skipped);
  fclose(fp);
  if (!ok) return ReturnJson(env, ErrorJson("E_EXTRACT", "extraction failed (storage full or I/O error)"));

  std::vector<std::string> wmaFiles;
  ScanWmaRecursive(destDir, wmaFiles);
  return ReturnJson(env, InstallResultJson(xi.manifest, extracted, skipped, static_cast<int>(wmaFiles.size())));
}

static napi_value StartInstall(napi_env env, napi_callback_info info) {
  std::string xapPath = GetStringArg(env, info, 0);
  std::string destDir = GetStringArg(env, info, 1);
  {
    std::lock_guard<std::mutex> lock(gInstall.mu);
    if (gInstall.running) {
      // Already installing: report the live state instead of starting a second job.
      std::string cur = "{\"running\":true,\"done\":false,\"ok\":false,\"current\":" +
                        std::to_string(gInstall.current) + ",\"total\":" + std::to_string(gInstall.total) +
                        ",\"phase\":" + Js(gInstall.phase) + ",\"result\":null}";
      return ReturnJson(env, cur);
    }
  }
  XapInfo xi;
  std::string code, msg;
  if (!ValidateXapFile(xapPath, xi, code, msg)) {
    std::string err = ErrorJson(code, msg);
    {
      std::lock_guard<std::mutex> lock(gInstall.mu);
      gInstall.running = false;
      gInstall.done = true;
      gInstall.ok = false;
      gInstall.current = 0;
      gInstall.total = 0;
      gInstall.phase = "failed";
      gInstall.result = err;
    }
    return ReturnJson(env, InstallStateJson());
  }
  int total = static_cast<int>(xi.entries.size());
  Manifest manifest = xi.manifest;
  {
    std::lock_guard<std::mutex> lock(gInstall.mu);
    gInstall.running = true;
    gInstall.done = false;
    gInstall.ok = false;
    gInstall.current = 0;
    gInstall.total = total;
    gInstall.phase = "extract";
    gInstall.result = "null";
  }
  // Detached worker: extraction never blocks the ArkUI thread, ArkTS polls getInstallState().
  std::thread([xapPath, destDir, manifest, total]() {
    FILE *fp = fopen(xapPath.c_str(), "rb");
    std::vector<ZipEntry> entries;
    bool ok = false;
    int extracted = 0, skipped = 0;
    if (fp && OpenZip(fp, entries)) {
      ok = ExtractAll(fp, entries, destDir, extracted, skipped, [total](int cur, int tot) {
        std::lock_guard<std::mutex> lock(gInstall.mu);
        gInstall.current = cur;
        gInstall.total = tot > 0 ? tot : total;
      });
      fclose(fp);
    } else if (fp) {
      fclose(fp);
    }
    std::vector<std::string> wmaFiles;
    if (ok) {
      {
        std::lock_guard<std::mutex> lock(gInstall.mu);
        gInstall.phase = "scan";
      }
      ScanWmaRecursive(destDir, wmaFiles);
    }
    std::string result = ok
        ? InstallResultJson(manifest, extracted, skipped, static_cast<int>(wmaFiles.size()))
        : ErrorJson("E_EXTRACT", "extraction failed (archive changed, storage full or I/O error)");
    std::lock_guard<std::mutex> lock(gInstall.mu);
    gInstall.running = false;
    gInstall.done = true;
    gInstall.ok = ok;
    gInstall.phase = ok ? "done" : "failed";
    gInstall.result = result;
    if (ok) gInstall.current = gInstall.total;
  }).detach();
  return ReturnJson(env, InstallStateJson());
}

static napi_value GetInstallState(napi_env env, napi_callback_info info) {
  return ReturnJson(env, InstallStateJson());
}

static napi_value ScanWma(napi_env env, napi_callback_info info) {
  std::string root = GetStringArg(env, info, 0);
  std::vector<std::string> found;
  ScanWmaRecursive(root, found);
  std::string out = "[";
  for (size_t i = 0; i < found.size(); ++i) {
    if (i) out += ",";
    out += Js(found[i]);
  }
  out += "]";
  return ReturnJson(env, out);
}

static napi_value CheckRuntime(napi_env env, napi_callback_info info) {
  std::string runtimeDir = GetStringArg(env, info, 0);
  return ReturnJson(env, RuntimeJson(CheckRuntime(runtimeDir)));
}

using LaunchFn = int (*)(const char *installDir, const char *entryPoint, const char *runtimeDir);

static napi_value LaunchApp(napi_env env, napi_callback_info info) {
  std::string installDir = GetStringArg(env, info, 0);
  std::string entryPoint = GetStringArg(env, info, 1);
  std::string runtimeDir = GetStringArg(env, info, 2);

  RuntimeCheck rc = CheckRuntime(runtimeDir);
  if (!rc.ready) {
    return ReturnJson(env,
        "{\"ok\":false,\"code\":\"RUNTIME_MISSING\",\"message\":\"OHOS Mono/FNA runtime not installed\","
        "\"runtime\":" + RuntimeJson(rc) + "}");
  }
  std::string hostPath = runtimeDir + "/libwprhost.so";
  void *handle = dlopen(hostPath.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (!handle) {
    return ReturnJson(env, "{\"ok\":false,\"code\":\"HOST_LOAD_FAILED\",\"message\":\"dlopen libwprhost.so failed\"}");
  }
  LaunchFn fn = reinterpret_cast<LaunchFn>(dlsym(handle, "wpr_launch"));
  if (!fn) {
    dlclose(handle);
    return ReturnJson(env, "{\"ok\":false,\"code\":\"ABI_MISMATCH\",\"message\":\"wpr_launch symbol not found\"}");
  }
  int ret = fn(installDir.c_str(), entryPoint.c_str(), runtimeDir.c_str());
  dlclose(handle);
  return ReturnJson(env, "{\"ok\":" + std::string(ret == 0 ? "true" : "false") +
                         ",\"code\":\"LAUNCHED\",\"exitCode\":" + std::to_string(ret) + "}");
}

static sigjmp_buf gMonoJump;
static volatile int gMonoSignal = 0;
static volatile unsigned long long gMonoPc = 0;
static volatile unsigned long long gMonoAddr = 0;
static volatile unsigned long long gMonoX19 = 0;
static void MonoFaultHandler(int sig, siginfo_t *si, void *ctx) {
  gMonoSignal = sig;
  gMonoAddr = reinterpret_cast<unsigned long long>(si ? si->si_addr : nullptr);
  ucontext_t *uc = reinterpret_cast<ucontext_t *>(ctx);
  gMonoPc = uc ? static_cast<unsigned long long>(uc->uc_mcontext.pc) : 0ULL;
  gMonoX19 = uc ? static_cast<unsigned long long>(uc->uc_mcontext.regs[19]) : 0ULL;
  siglongjmp(gMonoJump, 1);
}

static napi_value MonoSmoke(napi_env env, napi_callback_info info) {
  std::string runtimeDir = GetStringArg(env, info, 0);
  OH_LOG_INFO(LOG_APP, "monoSmoke: runtimeDir=%{public}s", runtimeDir.c_str());

  struct sigaction sa{};
  struct sigaction oldSegv{}, oldBus{}, oldIll{};
  sa.sa_sigaction = MonoFaultHandler;
  sa.sa_flags = SA_SIGINFO | SA_NODEFER;
  sigemptyset(&sa.sa_mask);
  sigaction(SIGSEGV, &sa, &oldSegv);
  sigaction(SIGBUS, &sa, &oldBus);
  sigaction(SIGILL, &sa, &oldIll);
  gMonoSignal = 0; gMonoPc = 0; gMonoAddr = 0;

  std::string stage = "dlopen-mono";
  std::string err;
  int ret = -999;
  bool crashed = false;
  if (sigsetjmp(gMonoJump, 1) == 0) {
    OH_LOG_INFO(LOG_APP, "monoSmoke: stage=%{public}s", stage.c_str());
    void *mono = dlopen((runtimeDir + "/libmonosgen-2.0.so").c_str(), RTLD_NOW | RTLD_GLOBAL);
    if (!mono) mono = dlopen("libmonosgen-2.0.so", RTLD_NOW | RTLD_GLOBAL);
    if (!mono) {
      const char *e = dlerror();
      err = std::string("dlopen mono: ") + (e ? e : "(null)");
      OH_LOG_ERROR(LOG_APP, "monoSmoke: %{public}s", err.c_str());
    } else {
      stage = "dlopen-host";
      OH_LOG_INFO(LOG_APP, "monoSmoke: stage=%{public}s", stage.c_str());
      void *handle = dlopen((runtimeDir + "/libwprhost.so").c_str(), RTLD_NOW | RTLD_LOCAL);
      if (!handle) handle = dlopen("libwprhost.so", RTLD_NOW | RTLD_LOCAL);
      if (!handle) {
        const char *e = dlerror();
        err = std::string("dlopen host: ") + (e ? e : "(null)");
        OH_LOG_ERROR(LOG_APP, "monoSmoke: %{public}s", err.c_str());
      } else {
        stage = "wpr_hello";
        using HelloFn = int (*)(const char *);
        HelloFn fn = reinterpret_cast<HelloFn>(dlsym(handle, "wpr_hello"));
        if (!fn) {
          err = "wpr_hello symbol not found";
        } else {
          OH_LOG_INFO(LOG_APP, "monoSmoke: invoking wpr_hello");
          ret = fn(runtimeDir.c_str());
          OH_LOG_INFO(LOG_APP, "monoSmoke: wpr_hello returned %{public}d", ret);
        }
      }
    }
  } else {
    crashed = true;
  }
  sigaction(SIGSEGV, &oldSegv, nullptr);
  sigaction(SIGBUS, &oldBus, nullptr);
  sigaction(SIGILL, &oldIll, nullptr);

  if (crashed) {
    char buf[320];
    Dl_info di;
    const char *sym = "?";
    if (gMonoPc && dladdr(reinterpret_cast<void *>(gMonoPc), &di) && di.dli_sname) sym = di.dli_sname;
    snprintf(buf, sizeof(buf), "signal=%d pc=0x%llx addr=0x%llx sym=%s stage=%s",
             gMonoSignal, gMonoPc, gMonoAddr, sym, stage.c_str());
    OH_LOG_ERROR(LOG_APP, "monoSmoke: CRASH %{public}s", buf);
    return ReturnJson(env, "{\"ok\":false,\"code\":\"NATIVE_CRASH\",\"message\":" + Js(buf) + "}");
  }
  if (!err.empty()) {
    return ReturnJson(env, "{\"ok\":false,\"code\":\"LOAD_FAILED\",\"message\":" + Js(err) + "}");
  }
  return ReturnJson(env, "{\"ok\":" + std::string(ret == 42 ? "true" : "false") +
                         ",\"code\":\"MONO_HELLO\",\"exitCode\":" + std::to_string(ret) + "}");
}

static napi_value MonoAudit(napi_env env, napi_callback_info info) {
  void *z = dlopen("libz.so", RTLD_NOW | RTLD_GLOBAL);
  const char *ze = z ? "" : dlerror();
  OH_LOG_INFO(LOG_APP, "monoAudit: dlopen(libz.so)=%{public}s err=%{public}s", z ? "OK" : "FAIL", ze ? ze : "");
  std::string missing;
  int cnt = 0;
  for (const char *s : kMonoUndefSyms) {
    if (!dlsym(RTLD_DEFAULT, s)) {
      if (cnt < 40) { missing += s; missing += " "; }
      cnt++;
    }
  }
  OH_LOG_INFO(LOG_APP, "monoAudit: undef=%{public}d missingInDefault=%{public}d list=%{public}s",
              (int)(sizeof(kMonoUndefSyms) / sizeof(kMonoUndefSyms[0])), cnt, missing.c_str());

  struct sigaction sa{};
  struct sigaction oldSegv{}, oldBus{}, oldIll{};
  sa.sa_sigaction = MonoFaultHandler;
  sa.sa_flags = SA_SIGINFO | SA_NODEFER;
  sigemptyset(&sa.sa_mask);
  sigaction(SIGSEGV, &sa, &oldSegv);
  sigaction(SIGBUS, &sa, &oldBus);
  sigaction(SIGILL, &sa, &oldIll);
  gMonoSignal = 0; gMonoPc = 0; gMonoAddr = 0;
  void *lazy = nullptr;
  bool crashed = false;
  if (sigsetjmp(gMonoJump, 1) == 0) {
    lazy = dlopen("libmonosgen-2.0.so", RTLD_LAZY | RTLD_GLOBAL);
  } else {
    crashed = true;
  }
  sigaction(SIGSEGV, &oldSegv, nullptr);
  sigaction(SIGBUS, &oldBus, nullptr);
  sigaction(SIGILL, &oldIll, nullptr);
  if (crashed) {
    char info[256];
    snprintf(info, sizeof(info), "signal=%d pc=0x%llx addr=0x%llx", gMonoSignal, gMonoPc, gMonoAddr);
    // Read /proc/self/maps without malloc / dladdr (the loader lock may be held by the faulting dlopen).
    char line[300] = "";
    int mfd = open("/proc/self/maps", O_RDONLY);
    int mfdRes = mfd;
    size_t total = 0;
    int hits = 0;
    if (mfd >= 0) {
      char chunk[2048];
      char cur[300];
      size_t curLen = 0;
      for (;;) {
        ssize_t n = read(mfd, chunk, sizeof(chunk));
        if (n <= 0) break;
        total += static_cast<size_t>(n);
        for (ssize_t i = 0; i < n; ++i) {
          char c = chunk[i];
          if (c == '\n') {
            cur[curLen] = '\0';
            // Parse "start-end perms offset dev inode path" and test whether start <= pc < end.
            unsigned long long rs = 0, re = 0;
            size_t k = 0;
            while (k < curLen && cur[k] != '-' && k < 16) {
              char h = cur[k++];
              rs = rs * 16 + (h >= '0' && h <= '9' ? h - '0' : (h | 32) - 'a' + 10);
            }
            if (k < curLen && cur[k] == '-') {
              ++k;
              while (k < curLen && cur[k] != ' ' && k < 32) {
                char h = cur[k++];
                re = re * 16 + (h >= '0' && h <= '9' ? h - '0' : (h | 32) - 'a' + 10);
              }
              if (rs <= gMonoPc && gMonoPc < re && line[0] == '\0') {
                size_t copy = curLen < sizeof(line) - 1 ? curLen : sizeof(line) - 1;
                memcpy(line, cur, copy);
                line[copy] = '\0';
              }
            }
            curLen = 0;
          } else if (curLen < sizeof(cur) - 1) {
            cur[curLen++] = c;
          }
        }
      }
      close(mfd);
    }
    OH_LOG_ERROR(LOG_APP, "monoAudit: dlopen(libmonosgen) CRASH %{public}s mfd=%{public}d mapsBytes=%{public}d hits=%{public}d map=%{public}s",
                 info, mfdRes, (int)total, hits, line);
    // Inspect the dso struct that the loader tripped over (x19).
    unsigned long long x19 = gMonoX19;
    if (x19 > 0x10000) {
      unsigned long long *p = reinterpret_cast<unsigned long long *>(x19);
      char nameBuf[120];
      nameBuf[0] = '\0';
      unsigned long long namePtr = p[1];
      if (namePtr > 0x10000) {
        const char *nm = reinterpret_cast<const char *>(namePtr);
        size_t k = 0;
        while (k < sizeof(nameBuf) - 1 && nm[k]) { nameBuf[k] = nm[k]; ++k; }
        nameBuf[k] = '\0';
      }
      OH_LOG_ERROR(LOG_APP, "monoAudit: dso x19=0x%{public}llx base=0x%{public}llx name=0x%{public}llx[%{public}s] hash=0x%{public}llx ghash=0x%{public}llx next=0x%{public}llx",
                   x19, p[0], namePtr, nameBuf, p[13], p[14], p[19]);
    }
    return ReturnJson(env, "{\"missing\":" + std::to_string(cnt) + ",\"crash\":true}");
  }
  const char *le = lazy ? "" : dlerror();
  OH_LOG_INFO(LOG_APP, "monoAudit: dlopen(libmonosgen,LAZY)=%{public}s err=%{public}s", lazy ? "OK" : "FAIL", le ? le : "");
  return ReturnJson(env, "{\"missing\":" + std::to_string(cnt) + ",\"lazy\":" + (lazy ? "true" : "false") + "}");
}

static napi_value Init(napi_env env, napi_value exports) {
  struct FnDef { const char *name; napi_callback fn; };
  static const FnDef defs[] = {
      {"parseXap", ParseXap},
      {"installXap", InstallXap},
      {"startInstall", StartInstall},
      {"getInstallState", GetInstallState},
      {"scanWma", ScanWma},
      {"checkRuntime", CheckRuntime},
      {"jitProbe", JitProbeFn},
      {"launchApp", LaunchApp},
      {"monoSmoke", MonoSmoke},
      {"monoAudit", MonoAudit},
  };
  for (const auto &d : defs) {
    napi_value func;
    napi_create_function(env, d.name, NAPI_AUTO_LENGTH, d.fn, nullptr, &func);
    napi_set_named_property(env, exports, d.name, func);
  }
  OH_LOG_INFO(LOG_APP, "WPR native core loaded");
  return exports;
}

} // namespace wpr

NAPI_MODULE(NODE_GYP_MODULE_NAME, wpr::Init)
