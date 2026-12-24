import UIAbility from '@ohos.app.ability.UIAbility';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import Want from '@ohos.app.ability.Want';
import window from '@ohos.window';
import hilog from '@ohos.hilog';
import { WprCore } from '../common/WprCore';
import { RuntimeUnpacker } from '../service/RuntimeUnpacker';

const DOMAIN: number = 0x5B2B;
const TAG: string = 'WprAbility';

// Managed runtime payloads (rawfile/wpr_runtime/) are unpacked asynchronously
// by RuntimeUnpacker after onCreate so the home page renders immediately (B1).

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate<string>('filesDir', this.context.filesDir);
    hilog.info(DOMAIN, TAG, 'onCreate, filesDir=%{public}s', this.context.filesDir);
    AppStorage.setOrCreate<string>('rtUnpackState', 'checking');
    AppStorage.setOrCreate<string>('wprLifecycleState', 'foreground');
    RuntimeUnpacker.start(this.context);
    WprCore.writeBuildInfo();
  }

  // A2: publish ability lifecycle to AppStorage so Index and SDL pause/resume
  // together with the ability (background stops frames/audio, foreground restores).
  onForeground(): void {
    AppStorage.setOrCreate<string>('wprLifecycleState', 'foreground');
    hilog.info(DOMAIN, TAG, 'onForeground');
  }

  onBackground(): void {
    AppStorage.setOrCreate<string>('wprLifecycleState', 'background');
    hilog.info(DOMAIN, TAG, 'onBackground');
  }

  onDestroy(): void {
    AppStorage.setOrCreate<string>('wprLifecycleState', 'destroyed');
    hilog.info(DOMAIN, TAG, 'onDestroy');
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
