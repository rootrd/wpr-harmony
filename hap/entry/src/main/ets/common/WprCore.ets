import wprCore from 'libentry.so';
import fileIo from '@ohos.file.fs';
import picker from '@ohos.file.picker';
import hilog from '@ohos.hilog';
import bundleManager from '@ohos.bundle.bundleManager';
import deviceInfo from '@ohos.deviceInfo';

const DOMAIN: number = 0x5B2B;
const TAG: string = 'WprCore';

export interface AssemblyPart {
  name: string;
  source: string;
}

export interface Manifest {
  title: string;
  productId: string;
  runtimeType: string;
  version: string;
  author: string;
  publisher: string;
  description: string;
  iconPath: string;
  entryPointAssembly: string;
  entryPointType: string;
  hasWmaManifest: boolean;
  hasAppManifest: boolean;
  assemblyParts: AssemblyPart[];
}

export interface ParseResult {
  ok: boolean;
  code?: string;
  error: string;
  entryCount: number;
  manifest: Manifest;
}

export interface InstallResult {
  ok: boolean;
  code?: string;
  error?: string;
  extracted?: number;
  skipped?: number;
  wmaCount?: number;
  manifest?: Manifest;
}

export interface InstallState {
  running: boolean;
  done: boolean;
  ok: boolean;
  current: number;
  total: number;
  phase: string;
  result?: InstallResult;
}

export interface RuntimeReport {
  ready: boolean;
  jitAvailable: boolean;
  libs: Record<string, boolean>;
  assemblies: Record<string, boolean>;
  missing: string[];
}

export interface LaunchResult {
  ok: boolean;
  code: string;
  message?: string;
  exitCode?: number;
  runtime?: RuntimeReport;
}

export interface SessionMetrics {
  pssKb: number;
  rssKb: number;
  threads: number;
  fds: number;
}

export interface WmaConvertErrorItem {
  file: string;
  code: number;
}

export interface WmaConvertStatus {
  running: boolean;
  mode?: string;
  installDir?: string;
  total: number;
  done: number;
  ok: number;
  failed: number;
  cancelled?: boolean;
  current?: string[];
  errors?: WmaConvertErrorItem[];
}

export interface StatusError {
  code: string;
  message: string;
}

export interface InstalledApp {
  productId: string;
  title: string;
  version: string;
  author: string;
  publisher: string;
  description: string;
  runtimeType: string;
  iconPath: string;
  entryPointAssembly: string;
  entryPointType: string;
  installDir: string;
  installedTime: string;
  patchedVersion: number;
  wmaCount: number;
  assemblyParts: AssemblyPart[];
}

export class WprCore {
  static dataDir(): string {
    const base = AppStorage.get<string>('filesDir') ?? '';
    return base + '/wpr';
  }

  static appsDir(): string {
    return WprCore.dataDir() + '/apps';
  }

  static runtimeDir(): string {
    return WprCore.dataDir() + '/runtime';
  }

  static dbPath(): string {
    return WprCore.dataDir() + '/apps.json';
  }

  static ensureDirs(): void {
    const dirs: string[] = [WprCore.dataDir(), WprCore.appsDir(), WprCore.runtimeDir()];
    for (const dir of dirs) {
      try {
        if (!fileIo.accessSync(dir)) {
          fileIo.mkdirSync(dir, true);
        }
      } catch (err) {
        // Directory may already exist (13900015).
      }
    }
  }

  static loadApps(): InstalledApp[] {
    try {
      if (!fileIo.accessSync(WprCore.dbPath())) return [];
      const text = fileIo.readTextSync(WprCore.dbPath());
      const parsed = JSON.parse(text) as InstalledApp[];
      return Array.isArray(parsed) ? parsed : [];
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'loadApps failed');
      return [];
    }
  }

  static saveApps(apps: InstalledApp[]): void {
    try {
      const fd = fileIo.openSync(WprCore.dbPath(),
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
      fileIo.writeSync(fd.fd, JSON.stringify(apps));
      fileIo.closeSync(fd);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'saveApps failed');
    }
  }

  static async pickXap(): Promise<string> {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['XAP 游戏包|.xap'];
    const documentPicker = new picker.DocumentViewPicker();
    const uris = await documentPicker.select(options);
    if (uris.length === 0) return '';
    return uris[0];
  }

  static parseXap(path: string): ParseResult {
    return JSON.parse(wprCore.parseXap(path)) as ParseResult;
  }

  static installXap(xapPath: string, productId: string): InstallResult {
    const destDir = WprCore.appsDir() + '/' + productId;
    return JSON.parse(wprCore.installXap(xapPath, destDir)) as InstallResult;
  }

  static startInstall(xapPath: string, productId: string): InstallState {
    const destDir = WprCore.appsDir() + '/' + productId;
    return JSON.parse(wprCore.startInstall(xapPath, destDir)) as InstallState;
  }

  static installState(): InstallState {
    return JSON.parse(wprCore.getInstallState()) as InstallState;
  }

  static notificationsPath(): string {
    return WprCore.dataDir() + '/notifications.jsonl';
  }

  static runtimeStatusPath(): string {
    return WprCore.dataDir() + '/runtime_status.txt';
  }

  static sessionMetrics(): SessionMetrics {
    return JSON.parse(wprCore.sessionMetrics()) as SessionMetrics;
  }

  static wmaProgressPath(): string {
    return WprCore.dataDir() + '/wma_convert.json';
  }

  static countPendingWma(installDir: string): number {
    try {
      return parseInt(wprCore.countPendingWma(installDir), 10) || 0;
    } catch (err) {
      return 0;
    }
  }

  static startWmaConvert(installDir: string): WmaConvertStatus {
    return JSON.parse(wprCore.startWmaConvert(installDir, WprCore.wmaProgressPath())) as WmaConvertStatus;
  }

  static cancelWmaConvert(): WmaConvertStatus {
    return JSON.parse(wprCore.cancelWmaConvert()) as WmaConvertStatus;
  }

  static getWmaConvertState(): WmaConvertStatus {
    return JSON.parse(wprCore.getWmaConvertState()) as WmaConvertStatus;
  }

  // Reads progress written by either background preconvert (libentry) or
  // launch-time remaining conversion (libwprhost).
  static readWmaConvertProgress(): WmaConvertStatus | null {
    try {
      const p = WprCore.wmaProgressPath();
      if (!fileIo.accessSync(p)) return null;
      const raw = fileIo.readTextSync(p);
      if (raw.length === 0) return null;
      return JSON.parse(raw) as WmaConvertStatus;
    } catch (err) {
      return null;
    }
  }

  static crashLogPath(): string {
    return WprCore.dataDir() + '/crash.log';
  }

  static crashLastPath(): string {
    return WprCore.dataDir() + '/crash_last.log';
  }

  // Removes a stale crash log before a fresh launch so crash.log always reflects
  // the current game session (faults are appended by the native host).
  static clearCrashLog(): void {
    try {
      if (fileIo.accessSync(WprCore.crashLogPath())) {
        fileIo.unlinkSync(WprCore.crashLogPath());
      }
    } catch (err) {
      // ignore
    }
  }

  // Called once on the home page: returns the crash log written by the previous
  // session (if any) and archives it as crash_last.log so it is reported once.
  static consumeCrashLog(): string {
    try {
      const path = WprCore.crashLogPath();
      if (!fileIo.accessSync(path)) return '';
      const text = fileIo.readTextSync(path);
      try {
        if (fileIo.accessSync(WprCore.crashLastPath())) {
          fileIo.unlinkSync(WprCore.crashLastPath());
        }
        fileIo.renameSync(path, WprCore.crashLastPath());
      } catch (err) {
        // keep crash.log for the next attempt
      }
      return text;
    } catch (err) {
      return '';
    }
  }

  // Parses runtime_status.txt content: "ERROR:<CODE>:<detail>".
  // Legacy lines written without a code ("ERROR:<chinese message>") map to GAME_ERROR.
  static parseStatusError(status: string): StatusError | null {
    if (!status.startsWith('ERROR:')) return null;
    const rest = status.substring(6).trim();
    const idx = rest.indexOf(':');
    if (idx > 0) {
      const code = rest.substring(0, idx);
      if (WprCore.isErrorCodeToken(code)) {
        return { code: code, message: rest.substring(idx + 1).trim() };
      }
    }
    return { code: 'GAME_ERROR', message: rest };
  }

  private static isErrorCodeToken(token: string): boolean {
    if (token.length < 3 || token.length > 40) return false;
    if (token.charAt(0) !== 'E' || token.charAt(1) !== '_') return false;
    for (let i = 2; i < token.length; i++) {
      const c = token.charAt(i);
      const upper = c >= 'A' && c <= 'Z';
      const digit = c >= '0' && c <= '9';
      if (!upper && !digit && c !== '_') return false;
    }
    return true;
  }

  // Writes app/device/build metadata next to runtime files; the native crash
  // handler embeds this file in crash.log (it cannot call ArkTS APIs).
  static writeBuildInfo(): void {
    try {
      WprCore.ensureDirs();
      let version = 'unknown';
      let code = 0;
      try {
        const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
        version = info.versionName;
        code = info.versionCode;
      } catch (err) {
        // keep defaults
      }
      const lines: string[] = [
        'app=' + version + ' (' + code + ')',
        'device=' + deviceInfo.manufacture + ' ' + deviceInfo.marketName + ' (' + deviceInfo.productModel + ')',
        'os=' + deviceInfo.osFullName + ' api=' + deviceInfo.sdkApiVersion,
        'abi=' + deviceInfo.abiList,
        'writtenAt=' + new Date().toISOString()
      ];
      const path = WprCore.dataDir() + '/build_info.txt';
      const fd = fileIo.openSync(path,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
      try {
        fileIo.writeSync(fd.fd, lines.join('\n') + '\n');
      } finally {
        fileIo.closeSync(fd);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'writeBuildInfo failed');
    }
  }

  // Saves the given crash log through the system document picker (no storage permission).
  static async exportCrash(text: string): Promise<boolean> {
    try {
      const d = new Date();
      const pad = (n: number): string => (n < 10 ? '0' + n : '' + n);
      const name = 'wpr-crash-' + d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate()) + '-' +
        pad(d.getHours()) + pad(d.getMinutes()) + pad(d.getSeconds()) + '.log';
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [name];
      const documentPicker = new picker.DocumentViewPicker();
      const uris = await documentPicker.save(options);
      if (uris.length === 0) return false;
      const fd = fileIo.openSync(uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(fd.fd, text);
      } finally {
        fileIo.closeSync(fd);
      }
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'exportCrash failed');
      return false;
    }
  }

  // Classifies native/launch error codes into actionable Chinese messages.
  // Keep in sync with docs/error-codes.md.
  static describeError(code: string | undefined, fallback: string): string {
    switch (code ?? '') {
      case 'E_OPEN':
        return '无法打开文件：文件可能已被移动、删除或没有读取权限';
      case 'E_ZIP':
        return '不是有效的 XAP 压缩包：文件损坏、为空或未下载完整';
      case 'E_ZIP_ENCRYPTED':
        return '压缩包条目已加密（密码保护的 ZIP），无法安装';
      case 'E_DRM':
        return '检测到 DRM / 加密的 XAP（商店 PlayReady 封装，或带 WMAppPRHeader.xml 的签名包）。请使用已购并解密的 XAP';
      case 'E_MANIFEST_UNREADABLE':
        return '清单文件无法读取或已损坏，请重新获取 XAP';
      case 'E_NO_WMAPP':
        return '缺少 WMAppManifest.xml：这不是 WP7/8 应用包';
      case 'E_NO_APPMANIFEST':
        return '缺少 AppManifest.xaml：这不是 XNA 游戏包';
      case 'E_NO_PRODUCTID':
        return '应用清单缺少 ProductID，无法安装';
      case 'E_BAD_PRODUCTID':
        return '应用清单中的 ProductID 非法，无法安全安装';
      case 'E_NO_TITLE':
        return '应用清单缺少 Title（应用标题），无法导入';
      case 'E_NO_RUNTIME_TYPE':
        return '应用清单缺少 RuntimeType，无法判断应用类型';
      case 'E_RUNTIME_SILVERLIGHT':
        return '这是 Silverlight 应用，不是 XNA 游戏：本运行器仅支持 RuntimeType="XNA" 的 WP7/8 游戏';
      case 'E_RUNTIME_UNSUPPORTED':
        return '不支持该应用类型：仅支持 RuntimeType="XNA" 的游戏（' + fallback + '）';
      case 'E_NO_ENTRY':
        return '应用清单缺少入口点 EntryPointType';
      case 'E_NO_ENTRY_ASSEMBLY':
        return 'AppManifest.xaml 缺少 EntryPointAssembly（入口程序集名）';
      case 'E_NO_ASSEMBLIES':
        return 'AppManifest.xaml 未列出任何程序集（AssemblyPart）';
      case 'E_ENTRY_MISSING':
        return fallback.length > 0 ? '入口程序集缺失：' + fallback : '游戏入口程序集缺失，请重新导入 XAP';
      case 'E_EXTRACT':
        return '解包失败：存储空间不足或压缩包损坏';
      case 'RUNTIME_MISSING':
        return '运行时组件缺失，请重新安装应用';
      case 'GAME_ERROR':
        return fallback.length > 0 ? fallback : '游戏启动失败';
      case 'E_OOM':
        return '内存不足，游戏无法继续运行。请关闭后台应用后重试，或重启设备释放内存';
      case 'E_GLES_UNSUPPORTED':
        return '图形初始化失败：设备 GPU 驱动不支持游戏所需的 OpenGL ES 特性（需要 GLES 3.0+）或图形上下文创建失败';
      case 'E_GAME_LOAD_FAILED':
        return fallback.length > 0 ? '游戏程序集加载失败（缺少依赖 DLL 或版本不匹配）：' + fallback
          : '游戏程序集加载失败（缺少依赖 DLL 或版本不匹配）';
      case 'E_GAME_EXCEPTION':
        return fallback.length > 0 ? '游戏运行异常：' + fallback : '游戏运行异常，详情见崩溃日志';
      case 'E_RUNTIME_INIT':
        return 'Mono 运行时初始化失败，请重启设备后重试，仍失败请重新安装应用';
      case 'E_LAUNCHER_MISSING':
        return fallback.length > 0 ? fallback : '启动组件缺失或版本不匹配（WPR.Launcher.dll），请重新安装应用';
      case 'E_LAUNCH_CFG':
        return fallback.length > 0 ? fallback : '启动配置缺失，请返回应用重新点击启动';
      default:
        return fallback.length > 0 ? fallback : '未知错误';
    }
  }

  static runtimeReport(): RuntimeReport {
    return JSON.parse(wprCore.checkRuntime(WprCore.runtimeDir())) as RuntimeReport;
  }

  static launch(app: InstalledApp): LaunchResult {
    return JSON.parse(wprCore.launchApp(app.installDir, app.entryPointType, WprCore.runtimeDir())) as LaunchResult;
  }

  static writeLaunchConfig(app: InstalledApp, asmFile: string): void {
    const cfg = app.installDir + '\n' + asmFile + '|' + app.entryPointType + '\n';
    const fd = fileIo.openSync(WprCore.dataDir() + '/launch.cfg',
      fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
    fileIo.writeSync(fd.fd, cfg);
    fileIo.closeSync(fd);
  }

  static removeRecursive(dir: string): void {
    try {
      if (!fileIo.accessSync(dir)) return;
      const children = fileIo.listFileSync(dir);
      for (const child of children) {
        const full = dir + '/' + child;
        const st = fileIo.statSync(full);
        if (st.isDirectory()) {
          WprCore.removeRecursive(full);
        } else {
          fileIo.unlinkSync(full);
        }
      }
      fileIo.rmdirSync(dir);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'removeRecursive failed: %{public}s', dir);
    }
  }
}
