import UIAbility from '@ohos.app.ability.UIAbility';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import Want from '@ohos.app.ability.Want';
import window from '@ohos.window';
import hilog from '@ohos.hilog';
import fs from '@ohos.file.fs';
import { WprCore } from '../common/WprCore';

const DOMAIN: number = 0x5B2B;
const TAG: string = 'WprAbility';

// Managed runtime payloads shipped inside the HAP (rawfile/wpr_runtime/).
// Bump RUNTIME_PAYLOAD_VERSION whenever the bundled payload changes.
const RUNTIME_PAYLOAD_VERSION = '2026-12-23-m5b';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate<string>('filesDir', this.context.filesDir);
    hilog.info(DOMAIN, TAG, 'onCreate, filesDir=%{public}s', this.context.filesDir);
    this.extractBundledRuntime();
    WprCore.writeBuildInfo();
  }

  private rawList(dir: string): string[] {
    try {
      return this.context.resourceManager.getRawFileListSync(dir) as string[];
    } catch (err) {
      return [];
    }
  }

  private extractRawFile(rawPath: string, dstPath: string): void {
    const data = this.context.resourceManager.getRawFileContentSync(rawPath);
    const fd = fs.openSync(dstPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    fs.writeSync(fd.fd, data.buffer as ArrayBuffer);
    fs.closeSync(fd);
  }

  private extractBundledRuntime(): void {
    const dir = this.context.filesDir + '/wpr/runtime';
    const stamp = this.context.filesDir + '/wpr/runtime/.payload_version';
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
    } catch (err) {
      // already exists
    }
    try {
      if (fs.accessSync(stamp)) {
        const cur = fs.readTextSync(stamp);
        if (cur === RUNTIME_PAYLOAD_VERSION) {
          hilog.info(DOMAIN, TAG, 'runtime payload up to date');
          return;
        }
      }
    } catch (err) {
      // no stamp
    }
    hilog.info(DOMAIN, TAG, 'extracting runtime payload %{public}s', RUNTIME_PAYLOAD_VERSION);
    let count = 0;
    const rootFiles = this.rawList('wpr_runtime');
    for (const name of rootFiles) {
      try {
        this.extractRawFile('wpr_runtime/' + name, dir + '/' + name);
        count++;
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'extract %{public}s failed', name);
      }
    }
    const subDir = dir + '/Facades';
    try {
      if (!fs.accessSync(subDir)) {
        fs.mkdirSync(subDir, true);
      }
    } catch (err) {
      // exists
    }
    const facades = this.rawList('wpr_runtime/Facades');
    for (const name of facades) {
      try {
        this.extractRawFile('wpr_runtime/Facades/' + name, subDir + '/' + name);
        count++;
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'extract Facades/%{public}s failed', name);
      }
    }
    try {
      const fd = fs.openSync(stamp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      fs.writeSync(fd.fd, RUNTIME_PAYLOAD_VERSION);
      fs.closeSync(fd);
    } catch (err) {
      // ignore
    }
    hilog.info(DOMAIN, TAG, 'runtime payload extracted: %{public}d files', count);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    const mainWindow = windowStage.getMainWindowSync();
    mainWindow.setWindowLayoutFullScreen(true).catch(() => {});
    mainWindow.setWindowSystemBarEnable([]).catch(() => {});
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'loadContent failed: %{public}d', err.code);
        return;
      }
      hilog.info(DOMAIN, TAG, 'loadContent success');
    });
  }
}
