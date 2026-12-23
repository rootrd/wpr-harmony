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
    RuntimeUnpacker.start(this.context);
    WprCore.writeBuildInfo();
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
