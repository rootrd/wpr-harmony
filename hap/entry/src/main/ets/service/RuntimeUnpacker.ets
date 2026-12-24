import fs from '@ohos.file.fs';
import common from '@ohos.app.ability.common';
import hilog from '@ohos.hilog';
import { BusinessError } from '@ohos.base';
import { RUNTIME_PAYLOAD_VERSION, RUNTIME_PAYLOAD_FILES } from './PayloadVersion';

const DOMAIN: number = 0x5B2B;
const TAG: string = 'WprUnpack';

// B2: RUNTIME_PAYLOAD_VERSION is generated from the content hash of
// rawfile/wpr_runtime by scripts/gen_payload_version.py (no manual bumping).
export { RUNTIME_PAYLOAD_VERSION, RUNTIME_PAYLOAD_FILES };

// AppStorage keys (observed by pages/Index.ets via @StorageLink):
//   rtUnpackState : 'checking' | 'running' | 'ready' | 'error'
//   rtUnpackDone  : number of files extracted so far
//   rtUnpackTotal : total number of payload files
//   rtUnpackError : human-readable failure reason when state == 'error'
const CONCURRENCY: number = 4;

interface UnpackFileItem {
  rel: string;   // path under wpr_runtime/, e.g. "mscorlib.dll" or "Facades/netstandard.dll"
  raw: string;   // rawfile path, e.g. "wpr_runtime/Facades/netstandard.dll"
  dst: string;   // absolute destination path
}

/**
 * Asynchronous runtime payload unpacker (B1).
 *
 * - EntryAbility.onCreate only calls start() (fire-and-forget); home page opens immediately.
 * - Uses Promise-based getRawFileContent() and fs async write/rename so the UI thread never
 *   blocks on decompression or disk writes.
 * - Each file is written to "<dst>.tmp" then atomically renamed; ".payload_version" is written
 *   last via "<stamp>.tmp" + rename, so a kill mid-way triggers a clean re-extract next launch.
 * - On failure: state becomes 'error' with a concrete reason, stamp is not written, and retry()
 *   can be triggered from the home banner.
 */
export class RuntimeUnpacker {
  private static context: common.UIAbilityContext | null = null;
  private static running: boolean = false;
  private static cursor: number = 0;
  private static items: UnpackFileItem[] = [];
  private static errorReason: string = '';

  static start(context: common.UIAbilityContext): void {
    RuntimeUnpacker.context = context;
    if (RuntimeUnpacker.running) return;
    const filesDir = context.filesDir;
    const dir = filesDir + '/wpr/runtime';
    const stampPath = dir + '/.payload_version';
    try {
      if (fs.accessSync(stampPath)) {
        const cur = fs.readTextSync(stampPath).trim();
        if (cur === RUNTIME_PAYLOAD_VERSION) {
          const items = RuntimeUnpacker.buildItems(context, dir);
          AppStorage.setOrCreate<number>('rtUnpackTotal', items.length);
          AppStorage.setOrCreate<number>('rtUnpackDone', items.length);
          AppStorage.setOrCreate<string>('rtUnpackError', '');
          AppStorage.setOrCreate<string>('rtUnpackState', 'ready');
          hilog.info(DOMAIN, TAG, 'runtime payload up to date (%{public}d files)', items.length);
          return;
        }
      }
    } catch (err) {
      // stamp unreadable -> fall through to re-extract
    }
    // Version changed or no stamp yet: wipe the previous extracted copy so
    // files removed from the payload (D5 pruning / layout changes) do not
    // linger on devices that upgrade in place.
    RuntimeUnpacker.removeDir(dir);
    try {
      fs.mkdirSync(dir, true);
    } catch (err) {
      // exists
    }
    RuntimeUnpacker.run();
  }

  static retry(): void {
    if (RuntimeUnpacker.running || RuntimeUnpacker.context === null) return;
    const filesDir = RuntimeUnpacker.context.filesDir;
    const stampPath = filesDir + '/wpr/runtime/.payload_version';
    try {
      if (fs.accessSync(stampPath)) fs.unlinkSync(stampPath);
    } catch (err) {
      // ignore
    }
    RuntimeUnpacker.run();
  }

  // B3: wipe the extracted runtime copy and re-extract from the bundled rawfile payload.
  static rebuild(): void {
    if (RuntimeUnpacker.running || RuntimeUnpacker.context === null) return;
    const ctx = RuntimeUnpacker.context;
    const dir = ctx.filesDir + '/wpr/runtime';
    RuntimeUnpacker.removeDir(dir);
    try {
      fs.mkdirSync(dir, true);
    } catch (err) {
      // exists
    }
    RuntimeUnpacker.run();
  }

  private static removeDir(dir: string): void {
    try {
      if (!fs.accessSync(dir)) return;
      const children = fs.listFileSync(dir) as string[];
      for (const child of children) {
        const full = dir + '/' + child;
        try {
          const st = fs.statSync(full);
          if (st.isDirectory()) {
            RuntimeUnpacker.removeDir(full);
          } else {
            fs.unlinkSync(full);
          }
        } catch (err) {
          // skip unreadable entry
        }
      }
      fs.rmdirSync(dir);
    } catch (err) {
      // missing dir
    }
  }

  private static buildItems(context: common.UIAbilityContext, dir: string): UnpackFileItem[] {
    const list: UnpackFileItem[] = [];
    try {
      fs.mkdirSync(dir, true);
    } catch (err) {
      // exists
    }
    const rm = context.resourceManager;
    const roots = rm.getRawFileListSync('wpr_runtime') as string[];
    for (const name of roots) {
      if (name === 'Facades') continue;
      list.push({ rel: name, raw: 'wpr_runtime/' + name, dst: dir + '/' + name });
    }
    try {
      fs.mkdirSync(dir + '/Facades', true);
    } catch (err) {
      // exists
    }
    const facades = rm.getRawFileListSync('wpr_runtime/Facades') as string[];
    for (const name of facades) {
      list.push({ rel: 'Facades/' + name, raw: 'wpr_runtime/Facades/' + name, dst: dir + '/Facades/' + name });
    }
    return list;
  }

  private static run(): void {
    const ctx = RuntimeUnpacker.context;
    if (ctx === null) return;
    const dir = ctx.filesDir + '/wpr/runtime';
    const items = RuntimeUnpacker.buildItems(ctx, dir);
    RuntimeUnpacker.items = items;
    RuntimeUnpacker.cursor = 0;
    RuntimeUnpacker.errorReason = '';
    RuntimeUnpacker.running = true;
    AppStorage.setOrCreate<number>('rtUnpackTotal', items.length);
    AppStorage.setOrCreate<number>('rtUnpackDone', 0);
    AppStorage.setOrCreate<string>('rtUnpackError', '');
    AppStorage.setOrCreate<string>('rtUnpackState', 'running');
    RuntimeUnpacker.executeAll(ctx, dir).catch((err: BusinessError) => {
      RuntimeUnpacker.finishError('解包异常：' + (err?.message ?? String(err)));
    });
  }

  private static async executeAll(ctx: common.UIAbilityContext, dir: string): Promise<void> {
    const t0 = Date.now();
    const workers: Promise<void>[] = [];
    for (let i = 0; i < CONCURRENCY; i++) {
      workers.push(RuntimeUnpacker.workerLoop(ctx));
    }
    await Promise.all(workers);
    if (RuntimeUnpacker.errorReason.length > 0) {
      RuntimeUnpacker.finishError(RuntimeUnpacker.errorReason);
      return;
    }
    // All files present and renamed atomically; publish the version stamp last.
    const stampPath = dir + '/.payload_version';
    const tmpStamp = stampPath + '.tmp';
    const fd = await fs.open(tmpStamp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    try {
      await fs.write(fd.fd, RUNTIME_PAYLOAD_VERSION);
    } finally {
      await fs.close(fd);
    }
    await fs.rename(tmpStamp, stampPath);
    AppStorage.setOrCreate<number>('rtUnpackDone', RuntimeUnpacker.items.length);
    AppStorage.setOrCreate<string>('rtUnpackError', '');
    AppStorage.setOrCreate<string>('rtUnpackState', 'ready');
    RuntimeUnpacker.running = false;
    hilog.info(DOMAIN, TAG, 'runtime payload extracted: %{public}d files in %{public}d ms (version %{public}s)',
      RuntimeUnpacker.items.length, Date.now() - t0, RUNTIME_PAYLOAD_VERSION);
  }

  private static async workerLoop(ctx: common.UIAbilityContext): Promise<void> {
    while (RuntimeUnpacker.errorReason.length === 0) {
      const idx = RuntimeUnpacker.cursor;
      if (idx >= RuntimeUnpacker.items.length) return;
      RuntimeUnpacker.cursor = idx + 1;
      const item = RuntimeUnpacker.items[idx];
      try {
        await RuntimeUnpacker.extractOne(ctx, item);
        const done = (AppStorage.get<number>('rtUnpackDone') ?? 0) + 1;
        AppStorage.setOrCreate<number>('rtUnpackDone', done);
      } catch (err) {
        const be = err as BusinessError;
        const msg = be?.message ?? String(err);
        const code = be?.code !== undefined ? (' (' + be.code + ')') : '';
        RuntimeUnpacker.errorReason = '文件 ' + item.rel + ' 解包失败：' + msg + code;
        // Remove partial temp file if present so retry starts cleanly.
        try {
          const tmp = item.dst + '.tmp';
          if (fs.accessSync(tmp)) fs.unlinkSync(tmp);
        } catch (e) {
          // ignore
        }
        return;
      }
    }
  }

  private static async extractOne(ctx: common.UIAbilityContext, item: UnpackFileItem): Promise<void> {
    const data = await ctx.resourceManager.getRawFileContent(item.raw);
    const ab: ArrayBuffer = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength);
    const tmpPath = item.dst + '.tmp';
    const file = await fs.open(tmpPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    try {
      let written = 0;
      while (written < ab.byteLength) {
        const n = await fs.write(file.fd, ab, { offset: written, length: ab.byteLength - written });
        if (n <= 0) throw new Error('short write on ' + item.rel);
        written += n;
      }
    } finally {
      await fs.close(file);
    }
    await fs.rename(tmpPath, item.dst);
  }

  private static finishError(reason: string): void {
    RuntimeUnpacker.running = false;
    AppStorage.setOrCreate<string>('rtUnpackError', reason);
    AppStorage.setOrCreate<string>('rtUnpackState', 'error');
    hilog.error(DOMAIN, TAG, 'runtime extract failed: %{public}s', reason);
  }
}
