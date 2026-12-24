import wprCore from 'libentry.so';
import fileIo from '@ohos.file.fs';
import picker from '@ohos.file.picker';
import hilog from '@ohos.hilog';
import bundleManager from '@ohos.bundle.bundleManager';
import deviceInfo from '@ohos.deviceInfo';
import zlib from '@ohos.zlib';
import statvfs from '@ohos.file.statvfs';
import { BUILD_VERSION, BUILD_VERSION_CODE, BUILD_GIT_COMMIT, BUILD_TIME } from './BuildInfo';
import { RUNTIME_PAYLOAD_VERSION } from '../service/PayloadVersion';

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
  uncompressedBytes?: number;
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

export interface StorageStats {
  runtimeBytes: number;
  appsBytes: number;
  otherBytes: number;
  freeBytes: number;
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
  lastLaunchTime?: string;
}

export interface AchievementItem {
  key: string;
  name: string;
  description: string;
  howToEarn: string;
  gamerScore: number;
  isEarned: boolean;
  earnedTime: string;
}

export interface AchievementGroup {
  productId: string;
  title: string;
  earned: number;
  total: number;
  earnedScore: number;
  totalScore: number;
  items: AchievementItem[];
}

interface RawAchievement {
  Id?: number;
  Description?: string;
  EarnedDateTime?: string;
  GamerScore?: number;
  HowToEarn?: string;
  IsEarned?: boolean;
  Key?: string;
  Name?: string;
  OwnProductId?: string;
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

  static cancelInstall(): InstallState {
    return JSON.parse(wprCore.cancelInstall()) as InstallState;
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
      case 'E_ZIP_UNSAFE':
        return '压缩包包含不安全内容（路径穿越、重名/大小写冲突、异常条目数或 zip bomb 压缩比），已拒绝导入';
      case 'E_INSTALL_CANCELLED':
        return '已取消安装';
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

  // ------------------------------------------------------- storage & diagnostics

  static dirSize(dir: string): number {
    let total = 0;
    try {
      if (!fileIo.accessSync(dir)) return 0;
      const children = fileIo.listFileSync(dir);
      for (const child of children) {
        const full = dir + '/' + child;
        try {
          const st = fileIo.statSync(full);
          if (st.isDirectory()) {
            total += WprCore.dirSize(full);
          } else {
            total += st.size;
          }
        } catch (err) {
          // skip unreadable entry
        }
      }
    } catch (err) {
      // missing dir
    }
    return total;
  }

  static formatBytes(n: number): string {
    if (n >= 1024 * 1024 * 1024) return (n / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
    if (n >= 1024 * 1024) return (n / (1024 * 1024)).toFixed(1) + ' MB';
    if (n >= 1024) return (n / 1024).toFixed(1) + ' KB';
    return n + ' B';
  }

  static freeBytes(): number {
    try {
      return statvfs.getFreeSizeSync(WprCore.dataDir());
    } catch (err) {
      return -1;
    }
  }

  static storageStats(apps: InstalledApp[]): StorageStats {
    let appsBytes = 0;
    for (const app of apps) {
      appsBytes += WprCore.dirSize(app.installDir);
      appsBytes += WprCore.dirSize(WprCore.dataDir() + '/IsolatedStore/' + app.productId);
    }
    const runtimeBytes = WprCore.dirSize(WprCore.runtimeDir());
    const logsBytes = WprCore.dirSize(WprCore.dataDir() + '/logs');
    let free = WprCore.freeBytes();
    if (free < 0) free = -1;
    return {
      runtimeBytes: runtimeBytes,
      appsBytes: appsBytes,
      otherBytes: logsBytes,
      freeBytes: free
    };
  }

  // B3: delete rotated game logs (app-level + per-game) and return bytes freed.
  static clearGameLogs(apps: InstalledApp[]): number {
    let freed = 0;
    const data = WprCore.dataDir();
    const names: string[] = ['game.log', 'game.log.1', 'game.log.2', 'game.log.3'];
    const removeOne = (path: string): void => {
      try {
        if (!fileIo.accessSync(path)) return;
        const st = fileIo.statSync(path);
        fileIo.unlinkSync(path);
        freed += st.size;
      } catch (err) {
        // ignore
      }
    };
    for (const n of names) removeOne(data + '/' + n);
    for (const app of apps) {
      for (const n of names) removeOne(app.installDir + '/' + n);
    }
    return freed;
  }

  static diagnosticsSummary(apps: InstalledApp[]): string {
    const lines: string[] = [];
    lines.push('WPR Diagnostics');
    lines.push('generatedAt=' + new Date().toISOString());
    lines.push('version=' + BUILD_VERSION + ' (' + BUILD_VERSION_CODE + ')');
    lines.push('commit=' + BUILD_GIT_COMMIT + ' buildTime=' + BUILD_TIME);
    lines.push('payloadVersion=' + RUNTIME_PAYLOAD_VERSION);
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      lines.push('bundle=' + info.name + ' versionName=' + info.versionName + ' versionCode=' + info.versionCode);
    } catch (err) {
      lines.push('bundle=unavailable');
    }
    lines.push('device=' + deviceInfo.manufacture + ' ' + deviceInfo.marketName + ' (' + deviceInfo.productModel + ')');
    lines.push('os=' + deviceInfo.osFullName + ' api=' + deviceInfo.sdkApiVersion + ' abi=' + deviceInfo.abiList);
    let status = '';
    try {
      status = fileIo.accessSync(WprCore.runtimeStatusPath()) ? fileIo.readTextSync(WprCore.runtimeStatusPath()).trim() : '';
    } catch (err) {
      status = '';
    }
    lines.push('runtimeStatus=' + status);
    const stats = WprCore.storageStats(apps);
    lines.push('storage: runtime=' + WprCore.formatBytes(stats.runtimeBytes) + ' apps=' + WprCore.formatBytes(stats.appsBytes) +
      ' free=' + (stats.freeBytes >= 0 ? WprCore.formatBytes(stats.freeBytes) : 'unknown'));
    lines.push('installedApps=' + apps.length);
    for (const app of apps) {
      let appStatus = '';
      try {
        appStatus = fileIo.accessSync(app.installDir) ? 'present' : 'missing';
      } catch (err) {
        appStatus = 'missing';
      }
      lines.push('- ' + app.productId + ' | ' + app.title + ' | v' + app.version + ' | ' + app.runtimeType +
        ' | ' + appStatus + ' | dir=' + WprCore.formatBytes(WprCore.dirSize(app.installDir)) +
        ' | save=' + WprCore.formatBytes(WprCore.dirSize(WprCore.dataDir() + '/IsolatedStore/' + app.productId)) +
        ' | wma=' + app.wmaCount + ' | installed=' + app.installedTime);
    }
    lines.push('attach: summary.txt, build_info.txt, logs/*, crash.log, crash_last.log, diagnostics.zip');
    return lines.join('\n') + '\n';
  }

  private static copyIfExists(src: string, dst: string): void {
    try {
      if (!fileIo.accessSync(src)) return;
      fileIo.copyFileSync(src, dst);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'diag copy failed: %{public}s', src);
    }
  }

  // E5: build a diagnostics zip (summary + logs + crash logs) and save it through the
  // system document picker (no storage permission required).
  static async exportDiagnostics(apps: InstalledApp[]): Promise<boolean> {
    const data = WprCore.dataDir();
    const stage = data + '/diag_stage';
    const zipPath = data + '/diagnostics.zip';
    try {
      WprCore.removeRecursive(stage);
      fileIo.mkdirSync(stage, true);
      fileIo.mkdirSync(stage + '/logs', true);
      const summary = WprCore.diagnosticsSummary(apps);
      const fd = fileIo.openSync(stage + '/summary.txt',
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
      try {
        fileIo.writeSync(fd.fd, summary);
      } finally {
        fileIo.closeSync(fd);
      }
      WprCore.copyIfExists(data + '/build_info.txt', stage + '/build_info.txt');
      WprCore.copyIfExists(data + '/crash.log', stage + '/crash.log');
      WprCore.copyIfExists(data + '/crash_last.log', stage + '/crash_last.log');
      WprCore.copyIfExists(data + '/game.log', stage + '/logs/app.game.log');
      for (const suffix of ['1', '2', '3']) {
        WprCore.copyIfExists(data + '/game.log.' + suffix, stage + '/logs/app.game.log.' + suffix);
      }
      WprCore.copyIfExists(data + '/notifications.jsonl', stage + '/notifications.jsonl');
      WprCore.copyIfExists(data + '/wma_convert.json', stage + '/wma_convert.json');
      for (const app of apps) {
        WprCore.copyIfExists(app.installDir + '/game.log', stage + '/logs/' + app.productId + '.game.log');
      }
      try {
        if (fileIo.accessSync(zipPath)) fileIo.unlinkSync(zipPath);
      } catch (err) {
        // ignore
      }
      const zopts: zlib.Options = { level: zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION };
      await zlib.compressFile(stage, zipPath, zopts);
      if (!fileIo.accessSync(zipPath)) return false;
      const d = new Date();
      const pad = (n: number): string => (n < 10 ? '0' + n : '' + n);
      const name = 'wpr-diagnostics-' + d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate()) + '-' +
        pad(d.getHours()) + pad(d.getMinutes()) + pad(d.getSeconds()) + '.zip';
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [name];
      const documentPicker = new picker.DocumentViewPicker();
      const uris = await documentPicker.save(options);
      if (uris.length === 0) return false;
      const src = fileIo.openSync(zipPath, fileIo.OpenMode.READ_ONLY);
      const dst = fileIo.openSync(uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        const buf = new ArrayBuffer(64 * 1024);
        let pos = 0;
        while (true) {
          const n = fileIo.readSync(src.fd, buf, { offset: pos, length: buf.byteLength });
          if (n <= 0) break;
          fileIo.writeSync(dst.fd, buf, { offset: pos, length: n });
          pos += n;
        }
      } finally {
        fileIo.closeSync(src);
        fileIo.closeSync(dst);
      }
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'exportDiagnostics failed: %{public}s', String(err));
      return false;
    } finally {
      WprCore.removeRecursive(stage);
      try {
        if (fileIo.accessSync(zipPath)) fileIo.unlinkSync(zipPath);
      } catch (err) {
        // ignore
      }
    }
  }

  // ------------------------------------------------------- C8: achievements

  // E2: persisted appearance preference ('system' | 'light' | 'dark')
  static themePath(): string {
    return WprCore.dataDir() + '/theme.txt';
  }

  static readTheme(): string {
    try {
      if (fileIo.accessSync(WprCore.themePath())) {
        const v = fileIo.readTextSync(WprCore.themePath()).trim();
        if (v === 'light' || v === 'dark') return v;
      }
    } catch (err) {
      // fall back to system default
    }
    return 'system';
  }

  static writeTheme(mode: string): void {
    try {
      WprCore.writeTextAtomic(WprCore.themePath(), mode);
    } catch (err) {
      // ignore persistence failure; the in-memory choice still applies
    }
  }

  static achievementsPath(): string {
    return WprCore.dataDir() + '/Database/achievements.json';
  }

  private static writeTextAtomic(path: string, text: string): void {
    const tmp = path + '.tmp';
    const fd = fileIo.openSync(tmp, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
    try {
      fileIo.writeSync(fd.fd, text);
    } finally {
      fileIo.closeSync(fd);
    }
    try {
      if (fileIo.accessSync(path)) fileIo.unlinkSync(path);
    } catch (err) {
      // ignore
    }
    fileIo.renameSync(tmp, path);
  }

  static readAchievementRows(): RawAchievement[] {
    try {
      const p = WprCore.achievementsPath();
      if (!fileIo.accessSync(p)) return [];
      const parsed = JSON.parse(fileIo.readTextSync(p)) as RawAchievement[];
      return parsed !== null && parsed !== undefined ? parsed : [];
    } catch (err) {
      return [];
    }
  }

  // C8: durable local achievements grouped per game (name, description, G, unlock time).
  static loadAchievements(apps: InstalledApp[]): AchievementGroup[] {
    const rows = WprCore.readAchievementRows();
    const groups: AchievementGroup[] = [];
    const titleOf = (pid: string): string => {
      for (const a of apps) {
        if (a.productId === pid) return a.title;
      }
      return pid;
    };
    const order: string[] = [];
    for (const a of apps) order.push(a.productId);
    for (const r of rows) {
      const pid = r.OwnProductId ?? '';
      if (pid.length === 0) continue;
      if (order.indexOf(pid) < 0) order.push(pid);
    }
    for (const pid of order) {
      const items: AchievementItem[] = [];
      let earned = 0;
      let total = 0;
      let earnedScore = 0;
      let totalScore = 0;
      let matched = false;
      for (const r of rows) {
        if ((r.OwnProductId ?? '') !== pid) continue;
        matched = true;
        const isEarned = r.IsEarned === true;
        const score = typeof r.GamerScore === 'number' ? r.GamerScore : 0;
        const time = (r.EarnedDateTime !== undefined && r.EarnedDateTime !== null) ? r.EarnedDateTime : '';
        const key = r.Key ?? '';
        const name = (r.Name !== undefined && r.Name.length > 0) ? r.Name : key;
        items.push({
          key: key,
          name: name,
          description: (r.Description !== undefined && r.Description !== null) ? r.Description : '',
          howToEarn: (r.HowToEarn !== undefined && r.HowToEarn !== null) ? r.HowToEarn : '',
          gamerScore: score,
          isEarned: isEarned,
          earnedTime: time
        });
        total += 1;
        totalScore += score;
        if (isEarned) {
          earned += 1;
          earnedScore += score;
        }
      }
      if (!matched) continue;
      groups.push({
        productId: pid,
        title: titleOf(pid),
        earned: earned,
        total: total,
        earnedScore: earnedScore,
        totalScore: totalScore,
        items: items
      });
    }
    return groups;
  }

  // Remove all achievements of one game (used by uninstall "delete save & achievements").
  static deleteAchievementsFor(productId: string): void {
    try {
      const rows = WprCore.readAchievementRows();
      const kept = rows.filter((r: RawAchievement) => (r.OwnProductId ?? '') !== productId);
      if (kept.length !== rows.length) {
        WprCore.writeTextAtomic(WprCore.achievementsPath(), JSON.stringify(kept));
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'deleteAchievementsFor failed: %{public}s', String(err));
    }
    try {
      const legacy = WprCore.dataDir() + '/achievements/' + productId + '.json';
      if (fileIo.accessSync(legacy)) fileIo.unlinkSync(legacy);
    } catch (err) {
      // ignore
    }
  }

  // Settings: clear every game's achievement data (and legacy per-game files).
  static clearAllAchievements(): void {
    try {
      WprCore.writeTextAtomic(WprCore.achievementsPath(), '[]');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'clearAllAchievements failed: %{public}s', String(err));
    }
    try {
      const dir = WprCore.dataDir() + '/achievements';
      if (fileIo.accessSync(dir)) {
        for (const f of fileIo.listFileSync(dir)) {
          try {
            fileIo.unlinkSync(dir + '/' + f);
          } catch (err) {
            // ignore
          }
        }
      }
    } catch (err) {
      // ignore
    }
  }

  // E4: latest FPS value written by FNA (fps.txt in data root), -1 when unavailable.
  static readFps(): number {
    try {
      const p = WprCore.dataDir() + '/fps.txt';
      if (!fileIo.accessSync(p)) return -1;
      const txt = fileIo.readTextSync(p);
      const m = txt.match(/"fps"\s*:\s*([0-9.]+)/);
      if (m !== null && m.length > 1) {
        return Number.parseFloat(m[1]);
      }
    } catch (err) {
      // ignore
    }
    return -1;
  }
}
