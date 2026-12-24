import promptAction from '@ohos.promptAction';
import vibrator from '@ohos.vibrator';
import audio from '@ohos.multimedia.audio';
import {
  WprCore, InstalledApp, Manifest, ParseResult, InstallResult, InstallState,
  RuntimeReport, LaunchResult, WmaConvertStatus, AchievementGroup, AchievementItem
} from '../common/WprCore';
import common from '@ohos.app.ability.common';
import fileIo from '@ohos.file.fs';
import image from '@ohos.multimedia.image';
import window from '@ohos.window';
import ConfigurationConstant from '@ohos.app.ability.ConfigurationConstant';
import { UIContext } from '@ohos.arkui.UIContext';
import { addRootNode, removeRootNode } from '../service/adapter_c/utils/AdapterTs';
import { NodeParams, NodeType, ViewNodeController } from '../service/adapter_c/common/Node';
import { XComponentModel } from '../service/adapter_c/common/ComponentModel';
import {
  notifySdlAboutToAppear, notifySdlPageShow, notifySdlPageHide,
  requestSdlQuit, sdlRunningThreads, releaseSdlSession
} from '../service/SdlModule';
import { RuntimeUnpacker, RUNTIME_PAYLOAD_VERSION, RUNTIME_PAYLOAD_FILES } from '../service/RuntimeUnpacker';
import { BUILD_VERSION, BUILD_VERSION_CODE, BUILD_GIT_COMMIT, BUILD_TIME } from '../common/BuildInfo';

interface NotifPayload {
  type?: string;
  key?: string;
  name?: string;
  score?: number;
  description?: string;
  action?: string;
  ms?: number;
}

interface DialogResponse {
  id: string;
  button: number;
  text: string;
}

interface DialogRequest {
  id: string;
  kind: string;
  title: string;
  text: string;
  buttons: string[];
  defaultText: string;
}

interface AchToastItem {
  name: string;
  score: number;
  description: string;
}

// G5: lazy data source for the installed-game list (LazyForEach). Only the
// items inside the viewport are built; reload notifies the framework when the
// filtered/sorted snapshot changes.
class AppListSource implements IDataSource {
  private listeners: DataChangeListener[] = [];
  private items: InstalledApp[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): InstalledApp {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const i = this.listeners.indexOf(listener);
    if (i >= 0) {
      this.listeners.splice(i, 1);
    }
  }

  update(items: InstalledApp[]): void {
    this.items = items;
    this.listeners.forEach((l: DataChangeListener) => {
      l.onDataReloaded();
    });
  }
}

@Entry
@Component
struct Index {
  @State private apps: InstalledApp[] = [];
  @State private runtime: RuntimeReport | null = null;
  @State private pending: ParseResult | null = null;
  @State private pendingPath: string = '';
  @State private showRuntime: boolean = false;
  @State private showLaunchInfo: LaunchResult | null = null;
  @State private busy: boolean = false;
  @State private message: string = '';
  @State @Watch('onListStateChange') private sdlActive: boolean = false;
  @State private rootNodeController: ViewNodeController | null = null;
  @State @Watch('onListStateChange') private iconMap: Map<string, image.PixelMap> = new Map();
  @State private installing: boolean = false;
  @State private installCur: number = 0;
  @State private installTotal: number = 0;
  @State private installPhase: string = '';
  @State private achToast: AchToastItem | null = null;
  @State private crashBanner: string = '';
  @State private crashText: string = '';
  @State private showCrash: boolean = false;
  @StorageLink('wprLifecycleState') @Watch('onLifecycleChange') private lifecycleState: string = 'foreground';
  @StorageLink('rtUnpackState') @Watch('onRtUnpackChange') private rtUnpackState: string = 'checking';
  @StorageLink('rtUnpackDone') private rtUnpackDone: number = 0;
  @StorageLink('rtUnpackTotal') private rtUnpackTotal: number = RUNTIME_PAYLOAD_FILES;
  @StorageLink('rtUnpackError') private rtUnpackError: string = '';
  @State private showAbout: boolean = false;
  @State private diagExporting: boolean = false;
  @State private pendingUninstall: InstalledApp | null = null;
  @State private uninstallDeleteSave: boolean = false;
  @State private showStorage: boolean = false;
  @State private storageText: string = '';
  @State private installCancelling: boolean = false;
  @State private wmaBanner: string = '';
  @State private wmaCancelable: boolean = false;
  @State private launchMusicText: string = '';
  @State @Watch('onListStateChange') private sessionPhase: string = 'idle'; // idle | starting | running | stopping
  @State private exitConfirmVisible: boolean = false;
  @State private pageVisible: boolean = true;
  @State private topInset: number = 0;
  @State private gameMenuVisible: boolean = false;
  @State private fpsEnabled: boolean = false;
  @State private fpsText: string = '';
  @State private volumePct: number = 100;
  @State private dialogReq: DialogRequest | null = null;
  @State private dialogInput: string = '';
  @State private searchText: string = '';
  @State private sortRecent: boolean = false;
  @State private showAchievements: boolean = false;
  @State private achGroups: AchievementGroup[] = [];
  @State private achClearArmed: boolean = false;
  @State @Watch('onListStateChange') private sizeMap: Map<string, string> = new Map();
  private appSource: AppListSource = new AppListSource();
  @State private listCount: number = 0;
  @State private themeMode: string = 'system'; // E2: system | light | dark
  @State private winWidth: number = 0; // vp, drives the two-column wide layout
  private sdlPausedByLifecycle: boolean = false;
  private activeProductId: string = '';
  private releaseInProgress: boolean = false;
  private stopDeadline: number = 0;
  private wmaTimer: number = -1;
  private idlePreTimer: number = -1;
  private wmaCancelledByUser: boolean = false;
  private launchFailNotified: boolean = false;
  private sdlWindowId: number = 0;
  private installTimer: number = -1;
  private gameTimer: number = -1;
  private achTimer: number = -1;
  private notifLinesSeen: number = 0;
  private achQueue: AchToastItem[] = [];
  private fpsTimer: number = -1;
  private dialogShownId: string = '';
  private volBase: number = -1;
  private mainWindow: window.Window | null = null;

  aboutToAppear(): void {
    WprCore.ensureDirs();
    this.apps = WprCore.loadApps();
    this.syncAppSource();
    this.themeMode = WprCore.readTheme();
    this.applyTheme();
    this.refreshRuntime();
    this.loadAllIcons();
    const crash = WprCore.consumeCrashLog();
    if (crash.length > 0) {
      this.crashText = crash;
      this.crashBanner = this.crashHeadline(crash);
    }
    this.scheduleIdlePreconvert(1200);
    this.updateSafeArea();
  }

  aboutToDisappear(): void {
    this.stopFpsTimer();
    this.unwatchWindow();
  }

  // A2: unify ability lifecycle (AppStorage) and page visibility so the native
  // game thread pauses rendering/audio on background and resumes on foreground.
  onPageShow(): void {
    this.pageVisible = true;
    this.syncSdlVisibility();
    this.updateSafeArea();
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.syncSdlVisibility();
  }

  private onLifecycleChange(): void {
    this.syncSdlVisibility();
  }

  private syncSdlVisibility(): void {
    const active = this.lifecycleState === 'foreground' && this.pageVisible;
    const sessionActive = this.sdlActive &&
      (this.sessionPhase === 'running' || this.sessionPhase === 'starting');
    if (!sessionActive) {
      return;
    }
    if (active) {
      if (this.sdlPausedByLifecycle) {
        this.sdlPausedByLifecycle = false;
        notifySdlPageShow();
      }
    } else if (!this.sdlPausedByLifecycle) {
      this.sdlPausedByLifecycle = true;
      notifySdlPageHide();
    }
  }

  // Builds a one-line summary from crash.log (native signal block or managed exception).
  private crashHeadline(text: string): string {
    const lines = text.split('\n');
    let signal = '';
    let managed = false;
    for (const line of lines) {
      if (signal.length === 0 && line.startsWith('signal: ')) {
        signal = line.substring(8).trim();
      }
      if (line.indexOf('managed unhandled exception') >= 0 || line.indexOf('managed exception') >= 0) {
        managed = true;
      }
    }
    if (signal.length > 32) signal = signal.substring(0, 32);
    if (signal.length > 0) return '上次运行异常崩溃（' + signal + '）';
    if (managed) return '上次运行因未处理异常退出';
    return '上次运行异常退出';
  }

  private async exportCrash(): Promise<void> {
    if (this.crashText.length === 0) return;
    const ok = await WprCore.exportCrash(this.crashText);
    this.message = ok ? '崩溃日志已导出' : '未导出崩溃日志';
  }

  private onRtUnpackChange(): void {
    this.syncAppSource();
    if (this.rtUnpackState === 'ready') {
      this.refreshRuntime();
      this.scheduleIdlePreconvert(1500);
    }
  }

  // B4: idle-time WMA pre-conversion. Runs 3 concurrent native transcoders in the
  // background after install or while idle; cancellable and chained per app until
  // every installed game has zero pending songs (already-converted tracks are skipped).
  private scheduleIdlePreconvert(delayMs: number): void {
    if (this.idlePreTimer >= 0) {
      clearTimeout(this.idlePreTimer);
      this.idlePreTimer = -1;
    }
    this.idlePreTimer = setTimeout(() => {
      this.idlePreTimer = -1;
      this.startNextIdlePreconvert();
    }, delayMs);
  }

  private startNextIdlePreconvert(): void {
    if (this.sdlActive || this.installing || this.rtUnpackState !== 'ready' || this.wmaCancelable) return;
    for (const app of this.apps) {
      if (app.wmaCount > 0 && WprCore.countPendingWma(app.installDir) > 0) {
        try {
          const st: WmaConvertStatus = WprCore.startWmaConvert(app.installDir);
          if (st.running) {
            this.wmaCancelledByUser = false;
            this.wmaCancelable = true;
            this.wmaBanner = '正在预转换音乐 0/' + st.total;
            this.startWmaTimer();
          }
        } catch (err) {
          // non-fatal: launch-time conversion remains as fallback
        }
        return;
      }
    }
    this.wmaBanner = '';
    this.wmaCancelable = false;
  }

  private startWmaTimer(): void {
    if (this.wmaTimer >= 0) clearInterval(this.wmaTimer);
    this.wmaTimer = setInterval(() => this.pollWmaProgress(), 300);
  }

  private pollWmaProgress(): void {
    if (this.sdlActive) {
      if (this.wmaTimer >= 0) clearInterval(this.wmaTimer);
      this.wmaTimer = -1;
      this.wmaBanner = '';
      this.wmaCancelable = false;
      return;
    }
    let st: WmaConvertStatus;
    try {
      st = WprCore.getWmaConvertState();
    } catch (err) {
      return;
    }
    if (st.running) {
      const cur = st.current && st.current.length > 0 ? ' · ' + st.current[0] : '';
      this.wmaBanner = '正在预转换音乐 ' + st.done + '/' + st.total + cur;
      return;
    }
    if (this.wmaTimer >= 0) clearInterval(this.wmaTimer);
    this.wmaTimer = -1;
    this.wmaCancelable = false;
    this.wmaBanner = '';
    if (this.wmaCancelledByUser) {
      this.wmaCancelledByUser = false;
      this.message = '已取消音乐预转换（已转换部分保留，未转曲目将在下次空闲或启动时继续）';
      return;
    }
    if (st.failed > 0) {
      this.message = '音乐预转换完成：成功 ' + st.ok + ' 首，' + st.failed + ' 首转换失败已回退静音';
    }
    this.scheduleIdlePreconvert(800);
  }

  private cancelWmaPre(): void {
    if (!this.wmaCancelable) return;
    this.wmaCancelledByUser = true;
    try {
      WprCore.cancelWmaConvert();
      this.wmaBanner = '正在停止音乐预转换（当前曲目完成后停止）…';
    } catch (err) {
      // ignore
    }
  }

  private retryUnpack(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    RuntimeUnpacker.retry();
  }

  private refreshRuntime(): void {
    try {
      this.runtime = WprCore.runtimeReport();
    } catch (err) {
      this.message = '原生核心加载失败: libentry.so';
    }
  }

  private async importXap(): Promise<void> {
    if (this.busy) return;
    if (this.installing) {
      this.message = '正在安装，请先等待完成或取消当前安装';
      return;
    }
    if (this.sessionPhase !== 'idle' || this.sdlActive) {
      this.message = '游戏正在运行或收尾中，请先退出游戏再导入';
      return;
    }
    this.busy = true;
    try {
      const path = await WprCore.pickXap();
      if (path.length === 0) {
        this.busy = false;
        return;
      }
      const parsed = WprCore.parseXap(path);
      if (!parsed.ok) {
        this.message = '无法导入：' + WprCore.describeError(parsed.code, parsed.error);
        this.busy = false;
        return;
      }
      this.pendingPath = path;
      this.pending = parsed;
    } catch (err) {
      this.message = '导入失败: ' + String(err);
    }
    this.busy = false;
  }

  private isInstalledProductId(pid: string): boolean {
    for (const a of this.apps) {
      if (a.productId === pid) return true;
    }
    return false;
  }

  private phaseLabel(phase: string): string {
    if (phase === 'extract') return '正在解压游戏文件';
    if (phase === 'scan') return '正在扫描音频资源';
    return '正在完成安装';
  }

  private confirmInstall(): void {
    if (!this.pending || this.installing) return;
    const m: Manifest = this.pending.manifest;
    const xapPath = this.pendingPath;
    // B5: pre-flight free-space check (uncompressed payload + small margin).
    const need = (this.pending.uncompressedBytes ?? 0) + 8 * 1024 * 1024;
    const free = WprCore.freeBytes();
    if (free >= 0 && need > free) {
      this.message = '存储空间不足：需要约 ' + WprCore.formatBytes(need) + '，可用 ' + WprCore.formatBytes(free);
      return;
    }
    this.pending = null;
    // B5: re-installing the same ProductID replaces the old directory cleanly.
    const existing = this.apps.find((a: InstalledApp) => a.productId === m.productId);
    if (existing) {
      WprCore.removeRecursive(existing.installDir);
    }
    let st: InstallState;
    try {
      st = WprCore.startInstall(xapPath, m.productId);
    } catch (err) {
      this.message = '安装失败: ' + String(err);
      return;
    }
    if (st.done && !st.ok) {
      const r = st.result;
      this.message = r?.code === 'E_INSTALL_CANCELLED' ? '已取消安装' :
        '安装失败: ' + WprCore.describeError(r?.code, r?.error ?? '未知错误');
      return;
    }
    this.installing = true;
    this.installCancelling = false;
    this.installCur = st.current;
    this.installTotal = st.total;
    this.installPhase = this.phaseLabel(st.phase);
    if (this.installTimer >= 0) {
      clearInterval(this.installTimer);
    }
    this.installTimer = setInterval(() => {
      this.pollInstall();
    }, 120);
  }

  // B5: cancel an in-flight install; the native worker stops between chunks and
  // removes the partial directory, then state reports E_INSTALL_CANCELLED.
  private cancelInstall(): void {
    if (!this.installing || this.installCancelling) return;
    this.installCancelling = true;
    this.installPhase = '正在取消安装…';
    try {
      WprCore.cancelInstall();
    } catch (err) {
      // ignore
    }
  }

  private pollInstall(): void {
    let st: InstallState;
    try {
      st = WprCore.installState();
    } catch (err) {
      return;
    }
    this.installCur = st.current;
    if (st.total > 0) {
      this.installTotal = st.total;
    }
    this.installPhase = this.phaseLabel(st.phase);
    if (!st.done) return;
    if (this.installTimer >= 0) {
      clearInterval(this.installTimer);
      this.installTimer = -1;
    }
    this.installing = false;
    this.installCancelling = false;
    const r = st.result;
    if (!st.ok || !r || !r.ok || !r.manifest) {
      this.message = r?.code === 'E_INSTALL_CANCELLED' ? '已取消安装' :
        '安装失败: ' + WprCore.describeError(r?.code, r?.error ?? '未知错误');
      return;
    }
    this.finalizeInstall(r.manifest, r.extracted ?? 0, r.wmaCount ?? 0);
  }

  private finalizeInstall(im: Manifest, extracted: number, wmaCount: number): void {
    const entry: InstalledApp = {
      productId: im.productId,
      title: im.title || '未命名应用',
      version: im.version,
      author: im.author,
      publisher: im.publisher,
      description: im.description,
      runtimeType: im.runtimeType,
      iconPath: im.iconPath,
      entryPointAssembly: im.entryPointAssembly,
      entryPointType: im.entryPointType,
      installDir: WprCore.appsDir() + '/' + im.productId,
      installedTime: new Date().toISOString(),
      patchedVersion: 0,
      wmaCount: wmaCount,
      assemblyParts: im.assemblyParts
    };
    const next = this.apps.filter((a: InstalledApp) => a.productId !== entry.productId);
    next.unshift(entry);
    this.apps = next;
    WprCore.saveApps(next);
    this.syncAppSource();
    this.message = `已安装 ${entry.title}（${extracted} 个文件${wmaCount > 0 ? '，' + wmaCount + ' 个 WMA' : ''}）`;
    this.loadIcon(entry);
    if (wmaCount > 0) this.scheduleIdlePreconvert(600);
  }

  // B6: uninstall requires a second confirmation and offers optional save removal.
  private askUninstall(app: InstalledApp): void {
    if (this.sessionPhase !== 'idle' || this.sdlActive || this.safeRunningThreads() > 0) {
      this.message = '游戏正在运行或启动中，不能卸载（请先退出游戏）';
      return;
    }
    this.uninstallDeleteSave = false;
    this.pendingUninstall = app;
  }

  private uninstallSaveDir(app: InstalledApp): string {
    return WprCore.dataDir() + '/IsolatedStore/' + app.productId;
  }

  private doUninstall(app: InstalledApp, deleteSave: boolean): void {
    if (this.sessionPhase !== 'idle' || this.sdlActive || this.safeRunningThreads() > 0) {
      this.message = '游戏正在运行或启动中，不能卸载（请先退出游戏）';
      return;
    }
    this.pendingUninstall = null;
    WprCore.removeRecursive(app.installDir);
    if (deleteSave) {
      WprCore.removeRecursive(this.uninstallSaveDir(app));
      WprCore.deleteAchievementsFor(app.productId);
    }
    const next = this.apps.filter((a: InstalledApp) => a.productId !== app.productId);
    this.apps = next;
    WprCore.saveApps(next);
    this.syncAppSource();
    if (this.iconMap.has(app.productId)) {
      const old = this.iconMap.get(app.productId);
      const map = new Map<string, image.PixelMap>();
      this.iconMap.forEach((v: image.PixelMap, k: string) => {
        if (k !== app.productId) map.set(k, v);
      });
      this.iconMap = map;
      if (old != null) {
        old.release();
      }
    }
    this.message = '已卸载 ' + app.title + (deleteSave ? '（已同时删除存档与成就）' : '（存档与成就已保留）');
  }

  // E5: export diagnostics.zip through the system document picker.
  private async exportDiagnostics(): Promise<void> {
    if (this.diagExporting) return;
    this.diagExporting = true;
    this.message = '正在生成诊断包…';
    const ok = await WprCore.exportDiagnostics(this.apps);
    this.diagExporting = false;
    this.message = ok ? '诊断包已导出（summary.txt + 日志 + 崩溃记录）' : '未导出诊断包';
  }

  // B3: storage usage panel, log cleanup and runtime re-extract.
  private refreshStorageText(): void {
    const s = WprCore.storageStats(this.apps);
    this.storageText = '运行时副本：' + WprCore.formatBytes(s.runtimeBytes) + '\n' +
      '游戏与存档：' + WprCore.formatBytes(s.appsBytes) + '\n' +
      '游戏日志：' + WprCore.formatBytes(s.otherBytes) + '\n' +
      '可用空间：' + (s.freeBytes >= 0 ? WprCore.formatBytes(s.freeBytes) : '未知');
  }

  private openStorage(): void {
    this.refreshStorageText();
    this.showStorage = true;
  }

  private clearGameLogs(): void {
    const freed = WprCore.clearGameLogs(this.apps);
    this.refreshStorageText();
    this.message = '已清理游戏日志，释放 ' + WprCore.formatBytes(freed);
  }

  private rebuildRuntimeCopy(): void {
    if (this.sessionPhase !== 'idle' || this.sdlActive || this.installing) {
      this.message = '游戏运行、收尾或安装中，暂不能重建运行时';
      return;
    }
    this.showStorage = false;
    this.message = '正在重建运行时副本…';
    RuntimeUnpacker.rebuild();
  }

  // ---------------------------------------------------------------- icons

  private iconFile(app: InstalledApp): string {
    const raw = (app.iconPath ?? '').replace(/\\/g, '/').replace(/^\/+/, '');
    if (raw.length === 0) return '';
    return app.installDir + '/' + raw;
  }

  private loadIcon(app: InstalledApp): void {
    try {
      const full = this.iconFile(app);
      if (full.length === 0 || !fileIo.accessSync(full)) return;
      const file = fileIo.openSync(full, fileIo.OpenMode.READ_ONLY);
      let src: image.ImageSource | null = null;
      try {
        src = image.createImageSource(file.fd);
        const opts: image.DecodingOptions = { desiredSize: { width: 128, height: 128 } };
        const pm = src.createPixelMapSync(opts);
        const old = this.iconMap.get(app.productId);
        const next = new Map<string, image.PixelMap>();
        this.iconMap.forEach((v: image.PixelMap, k: string) => {
          if (k !== app.productId) next.set(k, v);
        });
        next.set(app.productId, pm);
        this.iconMap = next;
        if (old != null && old !== pm) {
          try { old.release(); } catch (e) {}
        }
      } finally {
        if (src != null) {
          src.release();
        }
        fileIo.closeSync(file);
      }
    } catch (err) {
      // keep the initial-letter placeholder when the icon cannot be decoded
    }
  }

  private loadAllIcons(): void {
    for (const app of this.apps) {
      this.loadIcon(app);
    }
  }

  // ------------------------------------------------- runtime status / notifications

  private readTextFile(path: string): string {
    try {
      if (!fileIo.accessSync(path)) return '';
      return fileIo.readTextSync(path);
    } catch (err) {
      return '';
    }
  }

  private writeTextFile(path: string, text: string): void {
    const fd = fileIo.openSync(path,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
    try {
      fileIo.writeSync(fd.fd, text);
    } finally {
      fileIo.closeSync(fd);
    }
  }

  private stopGamePolling(): void {
    if (this.gameTimer >= 0) {
      clearInterval(this.gameTimer);
      this.gameTimer = -1;
    }
  }

  private resetLaunchState(): void {
    this.stopGamePolling();
    this.notifLinesSeen = 0;
    this.achQueue = [];
    this.achToast = null;
    this.exitConfirmVisible = false;
    if (this.achTimer >= 0) {
      clearTimeout(this.achTimer);
      this.achTimer = -1;
    }
    try {
      WprCore.clearCrashLog();
      this.writeTextFile(WprCore.runtimeStatusPath(), 'STARTING');
      this.writeTextFile(WprCore.notificationsPath(), '');
    } catch (err) {
      // non-fatal: host/managed side rewrites both files
    }
  }

  private startGamePolling(): void {
    this.stopGamePolling();
    this.gameTimer = setInterval(() => {
      this.pollGame();
    }, 400);
  }

  private pollGame(): void {
    if (this.sessionPhase === 'idle' && !this.sdlActive) return;
    const status = this.readTextFile(WprCore.runtimeStatusPath()).trim();
    const threads = this.safeRunningThreads();
    if (this.sessionPhase === 'stopping') {
      if (threads === 0) {
        this.finishSessionRelease('游戏已退出');
        return;
      }
      if (this.stopDeadline > 0 && Date.now() > this.stopDeadline) {
        this.stopDeadline = Date.now() + 30000;
        this.message = '游戏退出较慢，正在等待后台线程清理…';
      }
      return;
    }
    if (status.startsWith('ERROR:')) {
      const err = WprCore.parseStatusError(status);
      this.handleGameExit();
      this.message = '';
      const code = err !== null ? err.code : 'GAME_ERROR';
      const detail = err !== null ? err.message : status.substring(6).trim();
      this.showLaunchInfo = {
        ok: false,
        code: code,
        message: WprCore.describeError(code, detail)
      };
      return;
    }
    if (status.startsWith('EXITED') || (threads === 0 && status.length > 0)) {
      this.finishSessionRelease('游戏已退出');
      return;
    }
    if (this.sessionPhase === 'starting' && (status.startsWith('STARTING') || status.startsWith('RUNNING'))) {
      this.sessionPhase = 'running';
    }
    const mp = WprCore.readWmaConvertProgress();
    if (mp && mp.mode === 'launch') {
      if (mp.running) {
        this.launchMusicText = '正在转换剩余音乐 ' + mp.done + '/' + mp.total + '（仅首次启动）';
      } else {
        this.launchMusicText = '';
        if (mp.failed > 0 && !this.launchFailNotified) {
          this.launchFailNotified = true;
          this.message = '有 ' + mp.failed + ' 首曲目转换失败，已回退静音播放';
        }
      }
    } else if (this.launchMusicText.length > 0) {
      this.launchMusicText = '';
    }
    this.pollNotifications();
  }

  private pollNotifications(): void {
    const raw = this.readTextFile(WprCore.notificationsPath());
    if (raw.length === 0) return;
    const lines = raw.split('\n');
    for (let i = this.notifLinesSeen; i < lines.length; i++) {
      const line = lines[i].trim();
      if (line.length === 0) continue;
      // Wait for the trailing newline so a partially flushed JSON line is never parsed.
      if (i === lines.length - 1 && !raw.endsWith('\n')) break;
      this.notifLinesSeen = i + 1;
      try {
        const obj = JSON.parse(line) as NotifPayload;
        if (obj.type === 'vibrate') {
          this.handleVibrate(obj.action ?? '', typeof obj.ms === 'number' ? obj.ms : 0);
          continue;
        }
        if (obj.type !== undefined && obj.type !== 'achievement') continue;
        const name = (obj.name !== undefined && obj.name.length > 0) ? obj.name
          : ((obj.key !== undefined && obj.key.length > 0) ? obj.key : '成就');
        this.achQueue.push({
          name: name,
          score: typeof obj.score === 'number' ? obj.score : 0,
          description: obj.description ?? ''
        });
      } catch (err) {
        // ignore malformed line
      }
    }
    this.pumpAchievementToast();
    this.pollUiRequest();
  }

  // ---------------------------------------------------------------- C7: vibrate & dialogs

  private handleVibrate(action: string, ms: number): void {
    try {
      if (action === 'stop') {
        vibrator.stopVibration().catch(() => {});
      } else if (action === 'start' && ms > 0) {
        const effect: vibrator.VibrateTime = { type: 'time', duration: Math.min(ms, 10000) };
        const attr: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };
        vibrator.startVibration(effect, attr).then(() => {}).catch(() => {});
      }
    } catch (err) {
      // vibration is best-effort
    }
  }

  private pollUiRequest(): void {
    if (this.dialogReq !== null) return;
    const path = WprCore.dataDir() + '/ui_request.json';
    try {
      if (!fileIo.accessSync(path)) return;
      const raw = fileIo.readTextSync(path);
      if (raw.length === 0) return;
      const req = JSON.parse(raw) as DialogRequest;
      if (req === null || req === undefined || req.id === undefined || req.id.length === 0) return;
      if (req.id === this.dialogShownId) return;
      this.dialogShownId = req.id;
      req.kind = req.kind !== undefined && req.kind !== null ? req.kind : 'messagebox';
      req.buttons = req.buttons !== undefined && req.buttons !== null ? req.buttons : [];
      req.defaultText = req.defaultText !== undefined && req.defaultText !== null ? req.defaultText : '';
      req.title = req.title !== undefined && req.title !== null ? req.title : '';
      req.text = req.text !== undefined && req.text !== null ? req.text : '';
      this.dialogInput = req.defaultText;
      this.dialogReq = req;
    } catch (err) {
      // partial/invalid file: retry on next poll
    }
  }

  private dialogButtons(): string[] {
    const d = this.dialogReq;
    if (d === null) return [];
    if (d.kind === 'inputbox') return ['取消', '确定'];
    return d.buttons.length > 0 ? d.buttons : ['确定'];
  }

  private dialogPrimaryIndex(): number {
    const d = this.dialogReq;
    if (d === null) return 0;
    if (d.kind === 'inputbox') return 1;
    return 0;
  }

  private respondDialog(buttonIndex: number): void {
    const d = this.dialogReq;
    if (d === null) return;
    const text = this.dialogInput;
    this.dialogReq = null;
    try {
      const resp: DialogResponse = { 'id': d.id, 'button': buttonIndex, 'text': text };
      const path = WprCore.dataDir() + '/ui_response.json';
      const tmp = path + '.tmp';
      const fd = fileIo.openSync(tmp, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
      try {
        fileIo.writeSync(fd.fd, JSON.stringify(resp));
      } finally {
        fileIo.closeSync(fd);
      }
      try {
        if (fileIo.accessSync(path)) fileIo.unlinkSync(path);
      } catch (err) {
        // ignore
      }
      fileIo.renameSync(tmp, path);
    } catch (err) {
      // managed side falls back after timeout
    }
    try {
      const rp = WprCore.dataDir() + '/ui_request.json';
      if (fileIo.accessSync(rp)) fileIo.unlinkSync(rp);
    } catch (err) {
      // ignore
    }
  }

  // ---------------------------------------------------------------- E4: in-game overlay

  private toggleGameMenu(): void {
    const next = !this.gameMenuVisible;
    this.gameMenuVisible = next;
    if (next) {
      this.refreshVolume();
    }
  }

  private refreshVolume(): void {
    try {
      audio.getAudioManager().getVolumeManager().getAppVolumePercentage().then((v: number) => {
        // App-level volume (0-100) owned by this process; does not touch system streams.
        this.volumePct = Math.max(0, Math.min(100, Math.round(v)));
      }).catch(() => {});
    } catch (err) {
      // volume control unavailable on this device
    }
  }

  private adjustVolume(delta: number): void {
    let v = this.volumePct + delta;
    if (v < 0) v = 0;
    if (v > 100) v = 100;
    this.volumePct = v;
    try {
      audio.getAudioManager().getVolumeManager().setAppVolumePercentage(v).then(() => {}).catch(() => {});
    } catch (err) {
      // ignore
    }
  }

  private toggleFps(): void {
    this.fpsEnabled = !this.fpsEnabled;
    if (this.fpsEnabled) {
      const v = WprCore.readFps();
      this.fpsText = v >= 0 ? v.toFixed(1) + ' FPS' : 'FPS 统计中…';
      this.startFpsTimer();
    } else {
      this.stopFpsTimer();
      this.fpsText = '';
    }
  }

  private startFpsTimer(): void {
    this.stopFpsTimer();
    this.fpsTimer = setInterval(() => {
      const v = WprCore.readFps();
      this.fpsText = v >= 0 ? v.toFixed(1) + ' FPS' : 'FPS 统计中…';
    }, 500);
  }

  private stopFpsTimer(): void {
    if (this.fpsTimer >= 0) {
      clearInterval(this.fpsTimer);
      this.fpsTimer = -1;
    }
  }

  // ---------------------------------------------------------------- E2: appearance, layout & accessibility

  // Applies the persisted appearance preference on top of the system colour mode.
  // Resource-qualified colours (resources/base = light, resources/dark = dark) switch
  // together with the application colour mode, so no component needs manual repaint.
  private applyTheme(): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const mode = this.themeMode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
        : (this.themeMode === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
          : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
      ctx.getApplicationContext().setColorMode(mode);
    } catch (err) {
      // keep current colours if the runtime rejects the mode
    }
  }

  private themeLabel(): string {
    if (this.themeMode === 'dark') return '深色';
    if (this.themeMode === 'light') return '浅色';
    return '跟随系统';
  }

  private cycleTheme(): void {
    this.themeMode = this.themeMode === 'system' ? 'light' : (this.themeMode === 'light' ? 'dark' : 'system');
    WprCore.writeTheme(this.themeMode);
    this.applyTheme();
  }

  // ---------------------------------------------------------------- D3/A3: safe area & window

  private updateSafeArea(): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      window.getLastWindow(ctx).then((win: window.Window) => {
        try {
          const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
          const top = area.topRect.height;
          this.topInset = top > 0 ? Math.round(this.getUIContext().px2vp(top)) : 0;
          const rect = win.getWindowProperties().windowRect;
          this.winWidth = Math.round(this.getUIContext().px2vp(rect.width));
        } catch (err) {
          // keep previous inset
        }
      }).catch(() => {});
    } catch (err) {
      // ignore
    }
  }

  private watchWindow(win: window.Window): void {
    this.unwatchWindow();
    this.mainWindow = win;
    try {
      win.on('windowSizeChange', (size: window.Size) => {
        // A3: split-screen / free window / foldable resize. The XComponent + SDL surface
        // follow the new size; FNA3D rebuilds its faux backbuffer on surface change.
        this.updateSafeArea();
      });
    } catch (err) {
      // window events unavailable
    }
  }

  private unwatchWindow(): void {
    const w = this.mainWindow;
    this.mainWindow = null;
    if (w !== null) {
      try {
        w.off('windowSizeChange');
      } catch (err) {
        // ignore
      }
    }
  }

  // ---------------------------------------------------------------- E3: list management

  // G5: LazyForEach items read session/icon/size state from the component; reload the
  // data source whenever one of those states changes so an item rebuilt mid-transition
  // (e.g. while sessionPhase is 'stopping') can never keep a stale disabled button.
  private onListStateChange(): void {
    this.syncAppSource();
  }

  private syncAppSource(): void {
    const list = this.visibleApps();
    this.appSource.update(list);
    this.listCount = list.length;
  }

  private visibleApps(): InstalledApp[] {
    const q = this.searchText.trim().toLowerCase();
    const list = this.apps.filter((a: InstalledApp) => {
      if (q.length === 0) return true;
      return a.title.toLowerCase().indexOf(q) >= 0 || a.publisher.toLowerCase().indexOf(q) >= 0 ||
        a.author.toLowerCase().indexOf(q) >= 0 || a.productId.toLowerCase().indexOf(q) >= 0;
    });
    const out = list.slice();
    if (this.sortRecent) {
      const ts = (a: InstalledApp): number => {
        const s = (a.lastLaunchTime !== undefined && a.lastLaunchTime.length > 0) ? a.lastLaunchTime : a.installedTime;
        const ms = Date.parse(s);
        return isNaN(ms) ? 0 : ms;
      };
      out.sort((a: InstalledApp, b: InstalledApp) => ts(b) - ts(a));
    } else {
      out.sort((a: InstalledApp, b: InstalledApp) => a.title.localeCompare(b.title));
    }
    return out;
  }

  private appStateText(app: InstalledApp): string {
    if (this.activeProductId === app.productId &&
      (this.sessionPhase === 'starting' || this.sessionPhase === 'running' || this.sessionPhase === 'stopping')) {
      return '运行中';
    }
    return '已就绪';
  }

  private cardSizeText(app: InstalledApp): string {
    const cached = this.sizeMap.get(app.productId);
    if (cached !== undefined) return cached;
    setTimeout(() => {
      try {
        const m = new Map<string, string>();
        this.sizeMap.forEach((v: string, k: string) => m.set(k, v));
        m.set(app.productId, WprCore.formatBytes(WprCore.dirSize(app.installDir)));
        this.sizeMap = m;
      } catch (err) {
        // ignore
      }
    }, 0);
    return '计算中…';
  }

  private withLastLaunch(app: InstalledApp, time: string): InstalledApp {
    return {
      productId: app.productId,
      title: app.title,
      version: app.version,
      author: app.author,
      publisher: app.publisher,
      description: app.description,
      runtimeType: app.runtimeType,
      iconPath: app.iconPath,
      entryPointAssembly: app.entryPointAssembly,
      entryPointType: app.entryPointType,
      installDir: app.installDir,
      installedTime: app.installedTime,
      patchedVersion: app.patchedVersion,
      wmaCount: app.wmaCount,
      assemblyParts: app.assemblyParts,
      lastLaunchTime: time
    };
  }

  private formatTime(iso: string): string {
    try {
      const d = new Date(iso);
      if (isNaN(d.getTime())) return iso;
      const pad = (n: number): string => (n < 10 ? '0' + n : '' + n);
      return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
    } catch (err) {
      return iso;
    }
  }

  // ---------------------------------------------------------------- C8: achievements center

  private openAchievements(): void {
    this.achGroups = WprCore.loadAchievements(this.apps);
    this.achClearArmed = false;
    this.showAchievements = true;
  }

  private clearAllAchievements(): void {
    if (!this.achClearArmed) {
      this.achClearArmed = true;
      return;
    }
    WprCore.clearAllAchievements();
    this.achGroups = WprCore.loadAchievements(this.apps);
    this.achClearArmed = false;
    this.message = '已清除全部成就数据';
  }

  private pumpAchievementToast(): void {
    if (this.achToast != null || this.achQueue.length === 0) return;
    this.achToast = this.achQueue.shift() ?? null;
    if (this.achToast == null) return;
    if (this.achTimer >= 0) clearTimeout(this.achTimer);
    this.achTimer = setTimeout(() => {
      this.achToast = null;
      this.achTimer = -1;
      this.pumpAchievementToast();
    }, 3600);
  }

  private safeRunningThreads(): number {
    try {
      return sdlRunningThreads();
    } catch (err) {
      return 0;
    }
  }

  // A1: system Back shows a bounded exit confirmation while a session is active;
  // never lets Back tear down the page / game process directly.
  onBackPress(): boolean {
    if (this.exitConfirmVisible) {
      this.exitConfirmVisible = false;
      return true;
    }
    if (this.gameMenuVisible) {
      this.gameMenuVisible = false;
      return true;
    }
    if (this.dialogReq !== null) {
      // Treat Back as the primary action so a game waiting on Guide never deadlocks.
      this.respondDialog(0);
      return true;
    }
    if (this.sessionPhase !== 'idle' || this.sdlActive) {
      if (this.sessionPhase === 'running') {
        this.exitConfirmVisible = true;
      }
      return true;
    }
    return false;
  }

  private confirmExitToLibrary(): void {
    this.exitConfirmVisible = false;
    this.stopGameSession();
  }

  // A4: unified exit protocol. Never touches SDL/Mono state on ArkUI beyond a
  // non-blocking SDL_QUIT; waits for game thread to finish + SDL_Quit, then joins
  // handles and releases tsfn/ref once, and finally unmounts XComponent.
  private stopGameSession(): void {
    if (this.sessionPhase === 'idle' || this.sessionPhase === 'stopping') return;
    this.sessionPhase = 'stopping';
    this.stopDeadline = Date.now() + 15000;
    this.exitConfirmVisible = false;
    // A2: never push SDL_QUIT while the SDL thread is blocked on resumeSem.
    this.sdlPausedByLifecycle = false;
    notifySdlPageShow();
    try {
      this.writeTextFile(WprCore.dataDir() + '/quit_requested', String(Date.now()));
    } catch (err) {
      // best-effort marker for host exit tolerance
    }
    try {
      requestSdlQuit();
    } catch (err) {
      this.message = '发送退出请求异常';
    }
  }

  private finishSessionRelease(msg: string): void {
    if (this.safeRunningThreads() > 0) {
      this.sessionPhase = 'stopping';
      return;
    }
    if (!this.releaseInProgress) {
      this.releaseInProgress = true;
      try {
        releaseSdlSession();
      } catch (err) {
        // ignore
      }
      this.releaseInProgress = false;
    }
    this.handleGameExit();
    if (msg.length > 0) this.message = msg;
  }

  private handleGameExit(): void {
    this.stopGamePolling();
    if (this.achTimer >= 0) {
      clearTimeout(this.achTimer);
      this.achTimer = -1;
    }
    this.achToast = null;
    this.achQueue = [];
    this.exitConfirmVisible = false;
    this.gameMenuVisible = false;
    this.dialogReq = null;
    this.dialogShownId = '';
    this.stopFpsTimer();
    this.fpsEnabled = false;
    this.fpsText = '';
    this.sdlActive = false;
    this.sdlPausedByLifecycle = false;
    removeRootNode(this.sdlWindowId);
    this.rootNodeController = null;
    this.sessionPhase = 'idle';
    this.activeProductId = '';
    this.stopDeadline = 0;
    this.launchMusicText = '';
    this.refreshRuntime();
    this.scheduleIdlePreconvert(2500);
  }

  private startSdlSession(entryFn: string): boolean {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      window.getLastWindow(ctx).then((win: window.Window) => {
        const wid = win.getWindowProperties().id;
        this.sdlWindowId = wid;
        this.watchWindow(win);
        const model = new XComponentModel(wid.toString(), XComponentType.SURFACE, 'SDL2');
        const nodeParams = new NodeParams(0, 0, '100%', '100%', NodeType.XComponent, model);
        this.rootNodeController = addRootNode(wid, this.getUIContext() as UIContext, nodeParams);
        this.sdlActive = true;
        setTimeout(() => {
          try {
            notifySdlAboutToAppear(ctx, wid, 'libwprhost.so', entryFn);
          } catch (e) {
            this.message = 'SDL 启动异常: ' + String(e);
          }
        }, 150);
      }).catch((e: object) => {
        this.message = '获取窗口失败: ' + JSON.stringify(e);
      });
      return true;
    } catch (err) {
      this.message = 'SDL 启动异常: ' + String(err);
      return false;
    }
  }

  private launch(app: InstalledApp): void {
    if (this.sessionPhase !== 'idle' || this.sdlActive || this.safeRunningThreads() > 0) {
      this.message = '游戏正在启动、运行或收尾中，请先退出当前游戏';
      return;
    }
    if (this.installing) {
      this.message = '正在安装，请稍候';
      return;
    }
    try {
      let asmFile: string = app.entryPointAssembly;
      if (asmFile.length === 0) {
        asmFile = app.productId + '.dll';
      } else if (!asmFile.toLowerCase().endsWith('.dll')) {
        asmFile = asmFile + '.dll';
      }
      let installed = false;
      try {
        installed = fileIo.accessSync(app.installDir);
      } catch (err) {
        installed = false;
      }
      if (!installed) {
        this.showLaunchInfo = {
          ok: false,
          code: 'E_NOT_INSTALLED',
          message: '游戏安装目录缺失，请卸载后重新导入 XAP。'
        };
        return;
      }
      if (this.rtUnpackState !== 'ready') {
        this.message = this.rtUnpackState === 'error'
          ? '运行环境准备失败，请重试：' + this.rtUnpackError
          : '正在准备运行环境 ' + this.rtUnpackDone + '/' + this.rtUnpackTotal + '，请稍候';
        return;
      }
      const report: RuntimeReport = WprCore.runtimeReport();
      if (!report.ready) {
        this.showLaunchInfo = {
          ok: false,
          code: 'RUNTIME_MISSING',
          message: '运行时组件缺失，无法启动游戏：\n' + report.missing.join('\n'),
          runtime: report
        };
        return;
      }
      let hasEntry = false;
      try {
        hasEntry = fileIo.accessSync(app.installDir + '/' + asmFile);
      } catch (err) {
        hasEntry = false;
      }
      if (!hasEntry) {
        this.showLaunchInfo = {
          ok: false,
          code: 'E_ENTRY_MISSING',
          message: '游戏入口程序集缺失：' + asmFile + '\n安装可能不完整，请卸载后重新导入 XAP。'
        };
        return;
      }
      // Hand off to launch-time conversion for any remaining tracks; per-song locks
      // make cancelling pre-conversion safe without blocking the UI thread.
      try {
        if (WprCore.getWmaConvertState().running) WprCore.cancelWmaConvert();
      } catch (err) {
        // ignore
      }
      this.launchFailNotified = false;
      this.launchMusicText = '';
      WprCore.writeLaunchConfig(app, asmFile);
      this.showLaunchInfo = null;
      this.sessionPhase = 'starting';
      this.activeProductId = app.productId;
      const launched: InstalledApp = this.withLastLaunch(app, new Date().toISOString());
      const nextApps: InstalledApp[] = this.apps.map((a: InstalledApp) => a.productId === app.productId ? launched : a);
      this.apps = nextApps;
      this.syncAppSource();
      try {
        WprCore.saveApps(nextApps);
      } catch (err) {
        // ignore: last-run timestamp is best-effort
      }
      this.resetLaunchState();
      this.message = '正在启动 ' + app.title + ' ...';
      if (!this.startSdlSession('wpr_sdl_main')) {
        this.sessionPhase = 'idle';
        this.activeProductId = '';
        return;
      }
      this.startGamePolling();
    } catch (err) {
      this.message = '启动异常: ' + String(err);
    }
  }

  @Builder
  private AppCard(app: InstalledApp) {
    Row() {
      if (this.iconMap.has(app.productId)) {
        Image(this.iconMap.get(app.productId))
          .width(56)
          .height(56)
          .borderRadius(12)
          .objectFit(ImageFit.Cover)
          .backgroundColor($r('app.color.bg_icon'))
      } else {
        Column() {
          Text(app.title.slice(0, 1).toUpperCase())
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_strong'))
        }
        .width(56)
        .height(56)
        .borderRadius(12)
        .backgroundColor($r('app.color.bg_icon'))
        .justifyContent(FlexAlign.Center)
      }

      Column() {
        Text(app.title)
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${app.publisher} · v${app.version || '?'} · ${app.runtimeType}`)
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .margin({ top: 4 })
        Text(`${app.entryPointAssembly}.dll · ${app.assemblyParts.length} 个程序集 · ${app.wmaCount} 个 WMA`)
          .fontSize(11)
          .fontColor($r('app.color.text_faint'))
          .margin({ top: 4 })
        Row() {
          Text(this.appStateText(app))
            .fontSize(11)
            .fontColor(this.appStateText(app) === '运行中' ? $r('app.color.ok_text') : $r('app.color.text_muted'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor($r('app.color.bg_chip'))
          Text(this.cardSizeText(app))
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
            .margin({ left: 8 })
          if (app.lastLaunchTime !== undefined && app.lastLaunchTime.length > 0) {
            Text('上次运行 ' + this.formatTime(app.lastLaunchTime))
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
              .margin({ left: 8 })
          }
        }
        .margin({ top: 6 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 14 })

      Button('启动')
        .fontSize(14)
        .height(36)
        .enabled(this.rtUnpackState === 'ready' && this.sessionPhase === 'idle')
        .backgroundColor(this.rtUnpackState === 'ready' && this.sessionPhase === 'idle' ? $r('app.color.accent') : $r('app.color.bg_disabled'))
        .onClick(() => this.launch(app))
      Button('卸载')
        .fontSize(13)
        .height(36)
        .enabled(this.sessionPhase === 'idle' && !this.sdlActive)
        .backgroundColor(this.sessionPhase === 'idle' && !this.sdlActive ? $r('app.color.bg_danger_dim') : $r('app.color.bg_off'))
        .fontColor($r('app.color.danger_soft'))
        .margin({ left: 8 })
        .onClick(() => this.askUninstall(app))
    }
    .width('100%')
    .padding(14)
    .borderRadius(14)
    .backgroundColor($r('app.color.bg_card'))
    .border({ width: 1, color: $r('app.color.border_card') })
  }

  build() {
    Stack() {
      Column() {
        // Header
        Row() {
          Column() {
            Text('WPR · WP7/8 XNA 运行器')
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text('在鸿蒙设备上运行 Windows Phone 7/8 XNA 游戏')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)

          Blank()
          Button('成就')
            .fontSize(13)
            .height(36)
            .backgroundColor($r('app.color.bg_input'))
            .margin({ right: 8 })
            .onClick(() => { this.openAchievements(); })
          Button('存储')
            .fontSize(13)
            .height(36)
            .backgroundColor($r('app.color.bg_input'))
            .margin({ right: 8 })
            .onClick(() => { this.openStorage(); })
          Button('关于')
            .fontSize(13)
            .height(36)
            .backgroundColor($r('app.color.bg_input'))
            .onClick(() => { this.showAbout = true; })
          Button('运行时状态')
            .fontSize(13)
            .height(36)
            .backgroundColor($r('app.color.bg_input'))
            .onClick(() => { this.refreshRuntime(); this.showRuntime = true; })
          Button('导入 XAP')
            .fontSize(13)
            .height(36)
            .backgroundColor($r('app.color.accent'))
            .margin({ left: 10 })
            .onClick(() => this.importXap())
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 20 + this.topInset, bottom: 12 })

        if (this.message.length > 0) {
          Row() {
            Text(this.message)
              .fontSize(13)
              .fontColor($r('app.color.text_link'))
            Blank()
            Text('×')
              .fontSize(16)
              .fontColor($r('app.color.text_muted'))
              .onClick(() => this.message = '')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor($r('app.color.bg_elev'))
          .margin({ bottom: 10 })
        }

        // Background WMA pre-conversion progress (B4)
        if (this.wmaBanner.length > 0) {
          Row() {
            Text(this.wmaBanner)
              .fontSize(12)
              .fontColor($r('app.color.text_link'))
              .layoutWeight(1)
              .maxLines(2)
            if (this.wmaCancelable) {
              Button('取消')
                .fontSize(12)
                .height(30)
                .backgroundColor($r('app.color.bg_button'))
                .margin({ left: 8 })
                .onClick(() => this.cancelWmaPre())
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor($r('app.color.bg_deep_sel'))
          .margin({ bottom: 10 })
        }

        // Runtime payload unpacking progress (B1)
        if (this.rtUnpackState !== 'ready') {
          Column() {
            Row() {
              Text(this.rtUnpackState === 'error' ? '● 运行环境准备失败' : '● 正在准备运行环境 ' + this.rtUnpackDone + '/' + this.rtUnpackTotal)
                .fontSize(13)
                .fontColor(this.rtUnpackState === 'error' ? $r('app.color.danger_text') : $r('app.color.text_link'))
              Blank()
              if (this.rtUnpackState === 'error') {
                Button('重试')
                  .fontSize(12)
                  .height(30)
                  .backgroundColor($r('app.color.bg_button'))
                  .onClick(() => this.retryUnpack())
              }
            }
            .width('100%')
            if (this.rtUnpackState !== 'error') {
              Progress({ value: this.rtUnpackDone, total: this.rtUnpackTotal > 0 ? this.rtUnpackTotal : 1, type: ProgressType.Linear })
                .width('100%')
                .margin({ top: 8 })
              Text('首次启动正在解压 Mono/FNA 运行时，期间可浏览列表，解包完成后自动开放启动')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .margin({ top: 6 })
            } else {
              Text(this.rtUnpackError + '（已完成 ' + this.rtUnpackDone + '/' + this.rtUnpackTotal + '）')
                .fontSize(12)
                .fontColor($r('app.color.warn_text'))
                .margin({ top: 6 })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .borderRadius(10)
          .backgroundColor(this.rtUnpackState === 'error' ? $r('app.color.bg_err_dim') : $r('app.color.bg_elev'))
          .margin({ bottom: 12 })
        }

        // Runtime readiness banner
        if (this.runtime && this.rtUnpackState === 'ready') {
          Row() {
            Text(this.runtime.ready ? '● 运行时就绪' : '● 缺少 OHOS Mono/FNA 运行时')
              .fontSize(12)
              .fontColor(this.runtime.ready ? $r('app.color.ok_text') : $r('app.color.warn_text'))
            Blank()
            Text(`缺失 ${this.runtime.missing.length} 项 · 查看详情`)
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .onClick(() => this.showRuntime = true)
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor(this.runtime.ready ? $r('app.color.bg_ok_dim') : $r('app.color.bg_warn_dim2'))
          .margin({ bottom: 12 })
        }

        // Last-session crash banner (native signal / managed exception captured in crash.log)
        if (this.crashBanner.length > 0) {
          Row() {
            Column() {
              Text(this.crashBanner)
                .fontSize(13)
                .fontColor($r('app.color.warn_text'))
              Text('可查看详情，或导出日志后反馈')
                .fontSize(11)
                .fontColor($r('app.color.text_tan'))
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Button('查看')
              .fontSize(12)
              .height(30)
              .backgroundColor($r('app.color.bg_warn_dim'))
              .fontColor($r('app.color.warn_text'))
              .onClick(() => this.showCrash = true)
            Button('导出')
              .fontSize(12)
              .height(30)
              .backgroundColor($r('app.color.bg_warn_dim'))
              .fontColor($r('app.color.warn_text'))
              .margin({ left: 8 })
              .onClick(() => this.exportCrash())
            Button('忽略')
              .fontSize(12)
              .height(30)
              .backgroundColor($r('app.color.bg_input'))
              .fontColor($r('app.color.text_muted'))
              .margin({ left: 8 })
              .onClick(() => {
                this.crashBanner = '';
                this.crashText = '';
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor($r('app.color.bg_warn_dim2'))
          .margin({ bottom: 12 })
        }

        // E3: search & sort
        if (this.apps.length > 0) {
          Row() {
            TextInput({ placeholder: '搜索名称 / 发行商 / ProductID', text: this.searchText })
              .height(36)
              .fontSize(13)
              .backgroundColor($r('app.color.bg_card'))
              .fontColor($r('app.color.text_strong'))
              .placeholderColor($r('app.color.text_faint'))
              .layoutWeight(1)
              .onChange((v: string) => { this.searchText = v; this.syncAppSource(); })
            Button(this.sortRecent ? '按最近运行' : '按名称')
              .fontSize(12)
              .height(36)
              .backgroundColor($r('app.color.bg_input'))
              .margin({ left: 10 })
              .onClick(() => { this.sortRecent = !this.sortRecent; this.syncAppSource(); })
          }
          .width('100%')
          .padding({ left: 20, right: 20, bottom: 10 })
        }

        List({ space: 10 }) {
          if (this.apps.length === 0) {
            ListItem() {
              Column() {
                Text('尚未安装 XAP 游戏')
                  .fontSize(18)
                  .fontColor($r('app.color.text_soft'))
                Text('点击右上角「导入 XAP」选择已解密的 WP7/8 XNA 游戏包')
                  .fontSize(13)
                  .fontColor($r('app.color.text_dim'))
                  .margin({ top: 10 })
                  .textAlign(TextAlign.Center)
              }
              .width('100%')
              .padding({ top: 80 })
            }
          } else if (this.listCount === 0) {
            ListItem() {
              Column() {
                Text('没有匹配「' + this.searchText + '」的游戏')
                  .fontSize(15)
                  .fontColor($r('app.color.text_muted'))
              }
              .width('100%')
              .padding({ top: 60 })
            }
          } else {
            LazyForEach(this.appSource, (app: InstalledApp) => {
              ListItem() {
                this.AppCard(app)
              }
            }, (app: InstalledApp) =>
              app.productId + '|' + app.title + '|' + (app.lastLaunchTime ?? '') + '|' +
              this.appStateText(app) + '|' + (this.sizeMap.get(app.productId) ?? '') + '|' +
              (this.iconMap.has(app.productId) ? '1' : '0') + '|' +
              this.sessionPhase + '|' + this.rtUnpackState + '|' + (this.sdlActive ? '1' : '0'))
          }
        }
        .lanes(this.winWidth >= 840 ? 2 : 1, 12)
        .width('100%')
        .padding({ left: 20, right: 20, bottom: 24 })
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_page'))

      // Import review overlay
      if (this.pending) {
        Column() {
          Column() {
            Text('XAP 包信息')
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text(`标题: ${this.pending.manifest.title}`).fontSize(14).fontColor($r('app.color.text_soft')).margin({ top: 14 })
            Text(`ProductID: ${this.pending.manifest.productId}`).fontSize(13).fontColor($r('app.color.text_secondary')).margin({ top: 6 })
            Text(`RuntimeType: ${this.pending.manifest.runtimeType} · 版本: ${this.pending.manifest.version}`)
              .fontSize(13).fontColor($r('app.color.text_secondary')).margin({ top: 6 })
            Text(`入口: ${this.pending.manifest.entryPointAssembly}.dll → ${this.pending.manifest.entryPointType}`)
              .fontSize(13).fontColor($r('app.color.text_secondary')).margin({ top: 6 })
            Text(`ZIP 条目: ${this.pending.entryCount} · 程序集: ${this.pending.manifest.assemblyParts.length} · 解压后约 ${WprCore.formatBytes(this.pending.uncompressedBytes ?? 0)}`)
              .fontSize(13).fontColor($r('app.color.text_secondary')).margin({ top: 6 })
            if (this.isInstalledProductId(this.pending!.manifest.productId)) {
              Text('已安装同 ProductID 的应用，继续将覆盖旧版本（存档与成就保留）')
                .fontSize(12).fontColor($r('app.color.warn_text')).margin({ top: 8 })
            }
            Row() {
              Button('取消').backgroundColor($r('app.color.bg_button')).onClick(() => this.pending = null)
              Button('安装').backgroundColor($r('app.color.accent')).margin({ left: 12 }).onClick(() => this.confirmInstall())
            }
            .margin({ top: 20 })
          }
          .width('86%')
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
      }

      // Install progress overlay (async extraction polled from native worker)
      if (this.installing) {
        Column() {
          Column() {
            Text('正在安装游戏').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            Text(this.installPhase)
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .margin({ top: 12 })
            Progress({
              value: this.installCur,
              total: this.installTotal > 0 ? this.installTotal : 1,
              type: ProgressType.Linear
            })
              .width('100%')
              .color($r('app.color.accent'))
              .backgroundColor($r('app.color.bg_button'))
              .margin({ top: 14 })
            Row() {
              Text(`${this.installCur} / ${this.installTotal}`).fontSize(12).fontColor($r('app.color.text_muted'))
              Blank()
              Text(`${this.installTotal > 0 ? Math.min(100, Math.round(this.installCur * 100 / this.installTotal)) : 0}%`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
            }
            .width('100%')
            .margin({ top: 8 })
            Button(this.installCancelling ? '正在取消…' : '取消安装')
              .width('100%')
              .height(38)
              .fontSize(14)
              .backgroundColor($r('app.color.bg_button'))
              .enabled(!this.installCancelling)
              .margin({ top: 16 })
              .onClick(() => this.cancelInstall())
          }
          .width('72%')
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
      }

      // Runtime detail overlay
      if (this.showRuntime && this.runtime) {
        Column() {
          Column() {
            Row() {
              Text('OHOS 运行时组件')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Blank()
              Text('×').fontSize(20).fontColor($r('app.color.text_muted')).onClick(() => this.showRuntime = false)
            }
            .width('100%')

            Text('执行 XNA 游戏需要为鸿蒙编译的 Mono/FNA 原生栈，\n放到 filesDir/wpr/runtime/ 后即可启动游戏。\nJIT 动态代码执行: ' +
              (this.runtime!.jitAvailable ? '支持' : '不支持'))
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .margin({ top: 8 })

            Scroll() {
              Column() {
                ForEach(Object.keys(this.runtime!.libs), (lib: string) => {
                  Row() {
                    Text(this.runtime!.libs[lib] ? '✓' : '✗')
                      .fontColor(this.runtime!.libs[lib] ? $r('app.color.ok_text') : $r('app.color.danger_text'))
                      .fontSize(14)
                    Text(lib).fontSize(13).fontColor($r('app.color.text_soft')).margin({ left: 8 })
                  }
                  .width('100%')
                  .padding({ top: 5, bottom: 5 })
                })
                ForEach(Object.keys(this.runtime!.assemblies), (asm: string) => {
                  Row() {
                    Text(this.runtime!.assemblies[asm] ? '✓' : '✗')
                      .fontColor(this.runtime!.assemblies[asm] ? $r('app.color.ok_text') : $r('app.color.danger_text'))
                      .fontSize(14)
                    Text(asm).fontSize(13).fontColor($r('app.color.text_soft')).margin({ left: 8 })
                  }
                  .width('100%')
                  .padding({ top: 5, bottom: 5 })
                })
              }
              .alignItems(HorizontalAlign.Start)
            }
            .height(280)
            .margin({ top: 10 })

            Button('关闭')
              .width('100%')
              .backgroundColor($r('app.color.accent'))
              .margin({ top: 12 })
              .onClick(() => this.showRuntime = false)
          }
          .width('82%')
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
      }

      // Launch diagnostics overlay
      if (this.showLaunchInfo) {
        Column() {
          Column() {
            Text('无法启动游戏')
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.warn_text'))
            Text(this.showLaunchInfo.message ?? this.showLaunchInfo.code)
              .fontSize(14)
              .fontColor($r('app.color.text_soft'))
              .margin({ top: 12 })
            if (this.showLaunchInfo.runtime) {
              Text('缺失组件:\n' + this.showLaunchInfo.runtime.missing.join('\n'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .margin({ top: 10 })
            }
            Button('知道了')
              .backgroundColor($r('app.color.accent'))
              .margin({ top: 16 })
              .onClick(() => this.showLaunchInfo = null)
          }
          .width('82%')
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
      }

      // Crash log viewer overlay
      if (this.showCrash) {
        Column() {
          Column() {
            Row() {
              Text('崩溃日志')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Blank()
              Text('×')
                .fontSize(20)
                .fontColor($r('app.color.text_muted'))
                .onClick(() => this.showCrash = false)
            }
            .width('100%')

            Scroll() {
              Text(this.crashText)
                .fontSize(11)
                .fontColor($r('app.color.text_soft'))
                .width('100%')
            }
            .height('62%')
            .width('100%')
            .margin({ top: 10 })
            .padding(10)
            .borderRadius(8)
            .backgroundColor($r('app.color.bg_deepest'))

            Row() {
              Button('导出')
                .backgroundColor($r('app.color.bg_button'))
                .onClick(() => this.exportCrash())
              Button('关闭')
                .backgroundColor($r('app.color.accent'))
                .margin({ left: 12 })
                .onClick(() => this.showCrash = false)
            }
            .margin({ top: 14 })
          }
          .width('86%')
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
      }

      if (this.sdlActive && this.rootNodeController) {
        NodeContainer(this.rootNodeController)
          .width('100%')
          .height('100%')
      }

      // Launch-time remaining WMA conversion progress (above SDL surface, pass-through touch)
      if (this.sdlActive && this.launchMusicText.length > 0) {
        Column() {
          Row() {
            LoadingProgress()
              .width(20)
              .height(20)
              .color($r('app.color.text_info'))
            Text(this.launchMusicText)
              .fontSize(13)
              .fontColor($r('app.color.text_strong'))
              .margin({ left: 10 })
          }
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .borderRadius(10)
          .backgroundColor($r('app.color.sheet_strong'))
        }
        .width('100%')
        .padding({ top: 48 + this.topInset })
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
      }

      // Achievement unlock toast (drawn above the SDL surface)
      if (this.achToast) {
        Column() {
          Row() {
            Text('🏆')
              .fontSize(24)
              .margin({ right: 10 })
            Column() {
              Text('成就解锁')
                .fontSize(11)
                .fontColor($r('app.color.warn_strong'))
              Text(this.achToast!.name)
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.on_accent'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: 2 })
              if (this.achToast!.score > 0) {
                Text(`${this.achToast!.score} G`)
                  .fontSize(12)
                  .fontColor($r('app.color.warn_strong'))
                  .margin({ top: 2 })
              }
            }
            .alignItems(HorizontalAlign.Start)
            .constraintSize({ maxWidth: 420 })
          }
          .padding({ left: 16, right: 20, top: 10, bottom: 10 })
          .borderRadius(14)
          .backgroundColor($r('app.color.sheet_card'))
          .border({ width: 1, color: $r('app.color.warn_strong') })
          .shadow({ radius: 14, color: $r('app.color.scrim_soft') })
        }
        .width('100%')
        .position({ y: 24 + this.topInset })
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }

      // B3: storage usage & cleanup overlay
      if (this.showStorage) {
        Column() {
          Column() {
            Row() {
              Text('存储与清理')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Blank()
              Text('×').fontSize(20).fontColor($r('app.color.text_muted')).onClick(() => this.showStorage = false)
            }
            .width('100%')
            Text(this.storageText)
              .fontSize(14)
              .fontColor($r('app.color.text_soft'))
              .lineHeight(24)
              .margin({ top: 14 })
              .width('100%')
            Text('「重建运行时」会删除已解包的运行时副本并从内置负载重新解压（不影响游戏与存档）；「清理日志」删除轮转的游戏日志文件。')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
              .margin({ top: 10 })
            Row() {
              Button('重建运行时')
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .backgroundColor($r('app.color.bg_input'))
                .onClick(() => this.rebuildRuntimeCopy())
              Button('清理日志')
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .backgroundColor($r('app.color.bg_input'))
                .margin({ left: 10 })
                .onClick(() => this.clearGameLogs())
            }
            .width('100%')
            .margin({ top: 18 })
            Button('关闭')
              .width('100%')
              .height(38)
              .fontSize(13)
              .backgroundColor($r('app.color.accent'))
              .margin({ top: 12 })
              .onClick(() => this.showStorage = false)
          }
          .width('82%')
          .constraintSize({ maxWidth: 520 })
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .zIndex(40)
      }

      // E1/G6: About overlay (version / build / payload / diagnostics)
      if (this.showAbout) {
        Column() {
          Column() {
            Row() {
              Text('关于 WPR')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Blank()
              Text('×').fontSize(20).fontColor($r('app.color.text_muted')).onClick(() => this.showAbout = false)
            }
            .width('100%')

            Column() {
              Text(`版本  ${BUILD_VERSION}（${BUILD_VERSION_CODE}）`).fontSize(14).fontColor($r('app.color.text_primary'))
              Text(`构建  ${BUILD_GIT_COMMIT} · ${BUILD_TIME}`).fontSize(12).fontColor($r('app.color.text_secondary')).margin({ top: 6 })
              Text(`运行时负载  ${RUNTIME_PAYLOAD_VERSION}（${RUNTIME_PAYLOAD_FILES} 个文件）`)
                .fontSize(12).fontColor($r('app.color.text_secondary')).margin({ top: 6 })
              Text(`运行时状态  ${this.runtime && this.runtime.ready ? '就绪' : '缺少组件'}`)
                .fontSize(12).fontColor($r('app.color.text_secondary')).margin({ top: 6 })
              Text(`运行环境解包  ${this.rtUnpackState === 'ready' ? '已完成' : this.rtUnpackDone + '/' + this.rtUnpackTotal}`)
                .fontSize(12).fontColor($r('app.color.text_secondary')).margin({ top: 6 })
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .margin({ top: 14 })

            Text('更新日志 0.2.0')
              .fontSize(13)
              .fontColor($r('app.color.text_soft'))
              .margin({ top: 14 })
            Text('· 前后台生命周期：切后台停帧并释放音频焦点，回前台恢复并重置计时\n· 退出确认与按游戏隔离存档；错误码、崩溃收集、异步解包、WMA 后台预转换\n· 运行时负载版本自动按内容哈希生成；关于页与诊断包导出')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
              .margin({ top: 4 })

            Text('第三方组件：Mono、SDL2、FNA、FNA3D、FAudio、MojoShader、theorafile、FFmpeg、zlib、Mono.Cecil、Newtonsoft.Json 等，许可与源码来源见仓库 THIRD-PARTY-NOTICES.md 与 LICENSES/。')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
              .margin({ top: 10 })

            Row() {
              Text('外观')
                .fontSize(13)
                .fontColor($r('app.color.text_soft'))
              Blank()
              Button(this.themeLabel() + ' ›')
                .fontSize(13)
                .height(34)
                .backgroundColor($r('app.color.bg_input'))
                .accessibilityText('外观主题：' + this.themeLabel() + '，点击切换')
                .onClick(() => this.cycleTheme())
            }
            .width('100%')
            .margin({ top: 16 })

            Row() {
              Button(this.diagExporting ? '正在导出…' : '导出诊断')
                .layoutWeight(1)
                .height(38)
                .fontSize(14)
                .backgroundColor($r('app.color.bg_input'))
                .enabled(!this.diagExporting)
                .onClick(() => this.exportDiagnostics())
              Button('关闭')
                .layoutWeight(1)
                .height(38)
                .fontSize(14)
                .backgroundColor($r('app.color.accent'))
                .margin({ left: 12 })
                .onClick(() => this.showAbout = false)
            }
            .width('100%')
            .margin({ top: 18 })
          }
          .width('86%')
          .constraintSize({ maxWidth: 560 })
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .zIndex(40)
      }

      // B6: uninstall confirmation overlay
      if (this.pendingUninstall) {
        Column() {
          Column() {
            Text('卸载游戏')
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text(`${this.pendingUninstall.title}（${this.pendingUninstall.productId}）`)
              .fontSize(14)
              .fontColor($r('app.color.text_soft'))
              .margin({ top: 12 })
            Text(`将释放约 ${WprCore.formatBytes(WprCore.dirSize(this.pendingUninstall.installDir))} 空间`)
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .margin({ top: 6 })
            Row() {
              Text(this.uninstallDeleteSave ? '☑' : '☐')
                .fontSize(18)
                .fontColor(this.uninstallDeleteSave ? $r('app.color.danger_soft') : $r('app.color.text_muted'))
              Text('同时删除存档与成就')
                .fontSize(13)
                .fontColor($r('app.color.text_soft'))
                .margin({ left: 8 })
            }
            .margin({ top: 16 })
            .onClick(() => { this.uninstallDeleteSave = !this.uninstallDeleteSave; })
            Row() {
              Button('取消')
                .layoutWeight(1)
                .height(40)
                .backgroundColor($r('app.color.bg_button'))
                .onClick(() => { this.pendingUninstall = null; })
              Button('卸载')
                .layoutWeight(1)
                .height(40)
                .backgroundColor($r('app.color.danger_deep'))
                .margin({ left: 12 })
                .onClick(() => {
                  const app = this.pendingUninstall;
                  if (app) this.doUninstall(app, this.uninstallDeleteSave);
                })
            }
            .width('100%')
            .margin({ top: 20 })
          }
          .width('80%')
          .constraintSize({ maxWidth: 460 })
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .zIndex(40)
      }

      // A1/E4: in-game handle (top-left, translucent). Opens the in-game overlay menu
      // (continue / volume / FPS toggle / exit) without blocking game touches elsewhere.
      if (this.sdlActive && this.sessionPhase === 'running' && !this.exitConfirmVisible && this.dialogReq === null) {
        Row() {
          Text(this.gameMenuVisible ? '收起' : '菜单')
            .fontSize(13)
            .fontColor($r('app.color.on_accent'))
            .fontWeight(FontWeight.Medium)
        }
        .width(64)
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor($r('app.color.toast_bg_soft'))
        .border({ width: 1, color: $r('app.color.hairline_light') })
        .opacity(0.7)
        .position({ x: 12, y: 8 + this.topInset })
        .zIndex(22)
        .accessibilityText('游戏菜单')
        .onClick(() => {
          if (this.sessionPhase === 'running') {
            this.toggleGameMenu();
          }
        })
      }

      // E4: in-game overlay menu (pause/volume/FPS/exit)
      if (this.sdlActive && this.sessionPhase === 'running' && this.gameMenuVisible && this.dialogReq === null) {
        Column() {
          Text('游戏菜单')
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
            .margin({ bottom: 8 })
            .width('100%')
          Button('继续游戏')
            .width('100%')
            .height(38)
            .fontSize(14)
            .backgroundColor($r('app.color.accent'))
            .onClick(() => { this.gameMenuVisible = false; })
          Row() {
            Text('音量')
              .fontSize(13)
              .fontColor($r('app.color.text_soft'))
              .layoutWeight(1)
            Button('－')
              .width(38)
              .height(34)
              .fontSize(15)
              .backgroundColor($r('app.color.bg_button'))
              .onClick(() => this.adjustVolume(-10))
            Text(this.volumePct + '%')
              .fontSize(13)
              .fontColor($r('app.color.text_strong'))
              .width(52)
              .textAlign(TextAlign.Center)
            Button('＋')
              .width(38)
              .height(34)
              .fontSize(15)
              .backgroundColor($r('app.color.bg_button'))
              .onClick(() => this.adjustVolume(10))
          }
          .width('100%')
          .margin({ top: 10 })
          Button(this.fpsEnabled ? '关闭 FPS 显示' : '显示 FPS')
            .width('100%')
            .height(38)
            .fontSize(14)
            .backgroundColor($r('app.color.bg_input'))
            .margin({ top: 10 })
            .onClick(() => this.toggleFps())
          Button('退出游戏')
            .width('100%')
            .height(38)
            .fontSize(14)
            .backgroundColor($r('app.color.danger_deep'))
            .margin({ top: 10 })
            .onClick(() => {
              this.gameMenuVisible = false;
              this.exitConfirmVisible = true;
            })
        }
        .width(240)
        .padding(14)
        .borderRadius(14)
        .backgroundColor($r('app.color.sheet_deep'))
        .border({ width: 1, color: $r('app.color.hairline_soft') })
        .position({ x: 12, y: 48 + this.topInset })
        .zIndex(24)
      }

      // E4: FPS chip (top-right, pass-through touch)
      if (this.sdlActive && this.sessionPhase === 'running' && this.fpsEnabled) {
        Column() {
          Text(this.fpsText)
            .fontSize(13)
            .fontColor($r('app.color.warn_strong'))
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(8)
            .backgroundColor($r('app.color.toast_bg'))
        }
        .width('100%')
        .padding({ right: 16, top: 8 + this.topInset })
        .alignItems(HorizontalAlign.End)
        .hitTestBehavior(HitTestMode.None)
        .zIndex(21)
      }

      // C7: game-requested dialog (Guide.BeginShowMessageBox / BeginShowKeyboardInput / MessageBox.Show)
      if (this.dialogReq) {
        Column() {
          Column() {
            Text(this.dialogReq!.title.length > 0 ? this.dialogReq!.title : (this.dialogReq!.kind === 'inputbox' ? '输入' : '提示'))
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            if (this.dialogReq!.text.length > 0) {
              Text(this.dialogReq!.text)
                .fontSize(14)
                .fontColor($r('app.color.text_soft'))
                .lineHeight(22)
                .margin({ top: 12 })
                .width('100%')
            }
            if (this.dialogReq!.kind === 'inputbox') {
              TextInput({ text: this.dialogInput })
                .height(42)
                .fontSize(15)
                .backgroundColor($r('app.color.bg_page'))
                .fontColor($r('app.color.text_primary'))
                .margin({ top: 14 })
                .onChange((v: string) => { this.dialogInput = v; })
            }
            Row({ space: 10 }) {
              ForEach(this.dialogButtons(), (label: string, idx: number) => {
                Button(label)
                  .layoutWeight(1)
                  .height(40)
                  .fontSize(14)
                  .backgroundColor(idx === this.dialogPrimaryIndex() ? $r('app.color.accent') : $r('app.color.bg_button'))
                  .onClick(() => this.respondDialog(idx))
              }, (label: string, idx: number) => label + '_' + idx)
            }
            .width('100%')
            .margin({ top: 18 })
          }
          .width('80%')
          .constraintSize({ maxWidth: 480 })
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .zIndex(35)
      }

      // C8: achievements centre (per-game list with unlock state, G score, unlock time)
      if (this.showAchievements) {
        Column() {
          Column() {
            Row() {
              Text('成就')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Blank()
              Text('×').fontSize(20).fontColor($r('app.color.text_muted')).onClick(() => { this.showAchievements = false; })
            }
            .width('100%')
            if (this.achGroups.length === 0) {
              Text('暂无成就数据。游戏解锁成就后会显示在这里。')
                .fontSize(13)
                .fontColor($r('app.color.text_muted'))
                .margin({ top: 18 })
                .width('100%')
            } else {
              Scroll() {
                Column() {
                  ForEach(this.achGroups, (g: AchievementGroup) => {
                    Row() {
                      Text(g.title)
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                        .layoutWeight(1)
                      Text(`已解锁 ${g.earned}/${g.total} · ${g.earnedScore}/${g.totalScore} G`)
                        .fontSize(12)
                        .fontColor($r('app.color.warn_strong'))
                    }
                    .width('100%')
                    .margin({ top: 14, bottom: 6 })
                    ForEach(g.items, (it: AchievementItem) => {
                      Column() {
                        Row() {
                          Text(it.isEarned ? '🏆' : '○')
                            .fontSize(14)
                            .margin({ right: 8 })
                          Text(it.name)
                            .fontSize(13)
                            .fontColor(it.isEarned ? $r('app.color.text_primary') : $r('app.color.text_muted'))
                            .layoutWeight(1)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(it.gamerScore + ' G')
                            .fontSize(12)
                            .fontColor(it.isEarned ? $r('app.color.warn_strong') : $r('app.color.text_faint'))
                        }
                        .width('100%')
                        if (it.description.length > 0) {
                          Text(it.description)
                            .fontSize(11)
                            .fontColor($r('app.color.text_muted'))
                            .margin({ top: 2, left: 22 })
                            .width('100%')
                        }
                        if (it.isEarned && it.earnedTime.length > 0) {
                          Text('解锁于 ' + this.formatTime(it.earnedTime))
                            .fontSize(11)
                            .fontColor($r('app.color.text_faint'))
                            .margin({ top: 2, left: 22 })
                        }
                      }
                      .width('100%')
                      .alignItems(HorizontalAlign.Start)
                      .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                      .borderRadius(8)
                      .backgroundColor($r('app.color.bg_deep'))
                      .margin({ bottom: 6 })
                    }, (it: AchievementItem) => g.productId + '_' + it.key + '_' + it.isEarned)
                  }, (g: AchievementGroup) => g.productId + '_' + g.earned + '_' + g.total)
                }
                .width('100%')
              }
              .width('100%')
              .height(280)
              .margin({ top: 8 })
            }
            Row() {
              Button(this.achClearArmed ? '再点一次确认清除' : '清除成就数据')
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .backgroundColor(this.achClearArmed ? $r('app.color.danger_deep') : $r('app.color.bg_input'))
                .enabled(this.achGroups.length > 0)
                .onClick(() => this.clearAllAchievements())
              Button('关闭')
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .backgroundColor($r('app.color.accent'))
                .margin({ left: 10 })
                .onClick(() => { this.showAchievements = false; })
            }
            .width('100%')
            .margin({ top: 16 })
          }
          .width('84%')
          .constraintSize({ maxWidth: 560 })
          .padding(22)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_card'))
          .border({ width: 1, color: $r('app.color.border_dialog') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .zIndex(40)
      }

      // A1: exit confirmation modal ('继续游戏' / '退出')
      if (this.sdlActive && this.exitConfirmVisible) {
        Column() {
          Column() {
            Text('退出游戏')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_accent'))
            Text('退出后将返回游戏列表，已保存的进度与设置会保留。')
              .fontSize(13)
              .fontColor($r('app.color.text_alt'))
              .textAlign(TextAlign.Center)
              .margin({ top: 12, bottom: 24 })
            Row({ space: 16 }) {
              Button('继续游戏')
                .layoutWeight(1)
                .height(42)
                .fontSize(16)
                .fontColor($r('app.color.on_accent'))
                .backgroundColor($r('app.color.accent_bright'))
                .onClick(() => {
                  this.exitConfirmVisible = false;
                })
              Button('退出')
                .layoutWeight(1)
                .height(42)
                .fontSize(16)
                .fontColor($r('app.color.on_accent'))
                .backgroundColor($r('app.color.danger_solid'))
                .onClick(() => {
                  this.confirmExitToLibrary();
                })
            }
            .width('100%')
          }
          .width('84%')
          .constraintSize({ maxWidth: 420 })
          .padding(24)
          .borderRadius(16)
          .backgroundColor($r('app.color.sheet_bg'))
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor($r('app.color.scrim_dark'))
        .zIndex(30)
      }
    }
  }
}