import wprCore from 'libentry.so';
import fileIo from '@ohos.file.fs';
import picker from '@ohos.file.picker';
import hilog from '@ohos.hilog';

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

  // Classifies native/launch error codes into actionable Chinese messages.
  static describeError(code: string | undefined, fallback: string): string {
    switch (code ?? '') {
      case 'E_OPEN':
        return '无法打开文件：文件可能已被移动、删除或没有读取权限';
      case 'E_ZIP':
        return '不是有效的 XAP 压缩包：文件损坏或未下载完整';
      case 'E_NO_WMAPP':
        return '缺少 WMAppManifest.xml：这不是 WP7/8 应用包';
      case 'E_NO_APPMANIFEST':
        return '缺少 AppManifest.xaml：这不是 XNA 游戏包';
      case 'E_NO_PRODUCTID':
        return '应用清单缺少 ProductID，无法安装';
      case 'E_NO_ENTRY':
        return '应用清单缺少入口点 EntryPointType';
      case 'E_RUNTIME_UNSUPPORTED':
        return '不支持该应用类型：仅支持 RuntimeType="XNA" 的游戏（' + fallback + '）';
      case 'E_EXTRACT':
        return '解包失败：存储空间不足或压缩包损坏';
      case 'RUNTIME_MISSING':
        return '运行时组件缺失，请重新安装应用';
      case 'E_ENTRY_MISSING':
        return fallback.length > 0 ? fallback : '游戏入口程序集缺失，安装可能不完整，请重新导入';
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

  static monoSmoke(): LaunchResult {
    return JSON.parse(wprCore.monoSmoke(WprCore.runtimeDir())) as LaunchResult;
  }

  static monoAudit(): string {
    return wprCore.monoAudit();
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
