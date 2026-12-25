import { Menu, type MenuItemConstructorOptions, app } from 'electron';
import { IDLE_SLEEP_TIMEOUT_OPTIONS } from '../shared/idleSleepPolicy';
import type { IdleSleepTimeoutMinutes } from '../shared/types';
import type { ShortcutAction } from './channelManager';

export interface AppMenuOptions {
  autoPauseInactiveMedia?: boolean;
  idleAutoSleepEnabled?: boolean;
  idleSleepTimeoutMinutes?: IdleSleepTimeoutMinutes;
}

export function buildApplicationMenu(
  onAction: (action: ShortcutAction) => void,
  options: AppMenuOptions = {}
): Menu {
  const isMac = process.platform === 'darwin';
  const idleAutoSleepEnabled = options.idleAutoSleepEnabled !== false;
  const idleSleepTimeoutMinutes = options.idleSleepTimeoutMinutes ?? 10;

  const accountSwitchItems: MenuItemConstructorOptions[] = Array.from({ length: 9 }, (_, idx) => {
    const num = idx + 1;
    return {
      label: `Channel ${num}`,
      accelerator: `CommandOrControl+${num}`,
      click: () => onAction({ type: 'selectIndex', index: num })
    };
  });

  const timeoutMenuItems: MenuItemConstructorOptions[] = IDLE_SLEEP_TIMEOUT_OPTIONS.map((minutes) => ({
    label: `${minutes} minutes`,
    type: 'radio',
    checked: idleSleepTimeoutMinutes === minutes,
    enabled: idleAutoSleepEnabled,
    click: () => onAction({ type: 'setIdleSleepTimeoutMinutes', minutes })
  }));

  const template: MenuItemConstructorOptions[] = [
    ...(isMac
      ? [
          {
            label: app.name,
            submenu: [
              { role: 'about' as const },
              { type: 'separator' as const },
              { role: 'hide' as const },
              { role: 'hideOthers' as const },
              { role: 'unhide' as const },
              { type: 'separator' as const },
              { role: 'quit' as const }
            ]
          }
        ]
      : []),
    {
      label: 'File',
      submenu: [
        {
          label: 'Add Account...',
          accelerator: 'CommandOrControl+N',
          click: () => onAction({ type: 'addAccount' })
        },
        { type: 'separator' },
        isMac ? { role: 'close' } : { role: 'quit' }
      ]
    },
    {
      label: 'Edit',
      submenu: [
        { role: 'undo' },
        { role: 'redo' },
        { type: 'separator' },
        { role: 'cut' },
        { role: 'copy' },
        { role: 'paste' },
        { role: 'selectAll' }
      ]
    },
    {
      label: 'View',
      submenu: [
        {
          label: 'Toggle Compact Sidebar',
          accelerator: 'CommandOrControl+\\',
          click: () => onAction({ type: 'toggleSidebar' })
        },
        { type: 'separator' },
        {
          label: 'Reload Active Channel',
          accelerator: 'CommandOrControl+R',
          click: () => onAction({ type: 'reload', bypassCache: false })
        },
        {
          label: 'Hard Reload Active Channel',
          accelerator: 'CommandOrControl+Shift+R',
          click: () => onAction({ type: 'reload', bypassCache: true })
        },
        { type: 'separator' },
        {
          label: 'Back',
          accelerator: 'CommandOrControl+[',
          click: () => onAction({ type: 'goBack' })
        },
        {
          label: 'Forward',
          accelerator: 'CommandOrControl+]',
          click: () => onAction({ type: 'goForward' })
        },
        { type: 'separator' },
        {
          label: 'Toggle Channel DevTools',
          accelerator: 'CommandOrControl+Shift+I',
          click: () => onAction({ type: 'toggleChannelDevTools' })
        },
        { type: 'separator' },
        { role: 'togglefullscreen' }
      ]
    },
    {
      label: 'Channels',
      submenu: [
        {
          label: 'Mute / Unmute Active Channel',
          accelerator: 'CommandOrControl+Shift+M',
          click: () => onAction({ type: 'toggleMute' })
        },
        {
          label: 'Auto-Pause Inactive Media',
          type: 'checkbox',
          checked: options.autoPauseInactiveMedia !== false,
          accelerator: 'CommandOrControl+Shift+P',
          click: () => onAction({ type: 'toggleAutoPauseInactiveMedia' })
        },
        { type: 'separator' },
        {
          label: 'Sleep All Idle Tabs',
          accelerator: 'CommandOrControl+Shift+Z',
          click: () => onAction({ type: 'sleepAllIdleTabs' })
        },
        {
          label: 'Idle Auto-Sleep',
          type: 'checkbox',
          checked: idleAutoSleepEnabled,
          click: () => onAction({ type: 'toggleIdleAutoSleep' })
        },
        {
          label: `Idle Sleep Timeout (${idleSleepTimeoutMinutes}m)`,
          submenu: timeoutMenuItems
        },
        { type: 'separator' },
        ...accountSwitchItems
      ]
    }
  ];

  return Menu.buildFromTemplate(template);
}
