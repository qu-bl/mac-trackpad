import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    const win = stage.getMainWindowSync();
    try {
      await win.setWindowLayoutFullScreen(true);
      await win.setWindowSystemBarEnable([]);
    } catch {
      // In a floating window the layout uses the smaller content bounds instead.
    }
    await stage.loadContent('pages/Index');
  }

  onForeground(): void {
    this.context.eventHub.emit('padVisibility', true);
  }

  onBackground(): void {
    this.context.eventHub.emit('padVisibility', false);
  }

  onWindowStageDestroy(): void {
    this.context.eventHub.emit('padVisibility', false);
  }
}
