import { ConfigurationConstant, UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  onCreate(): void {
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    } catch (_) {
      // Ignore if unsupported.
    }
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    try {
      const mainWindow = stage.getMainWindowSync();
      mainWindow.setWindowBackgroundColor('#090A0D');
      mainWindow.setWindowSystemBarProperties({
        statusBarColor: '#090A0D',
        navigationBarColor: '#090A0D',
        statusBarContentColor: '#F5F7FA',
        navigationBarContentColor: '#F5F7FA'
      }).catch(() => {
        // Ignore bar styling errors on unsupported window modes.
      });
    } catch (_) {
      // Fall back to default window properties.
    }
    stage.loadContent('pages/Index').catch(() => {
      // Ignore load errors handled by system.
    });
  }
}
