import { Menu, type MenuItemConstructorOptions, app } from 'electron';
import type { ShortcutAction } from './channelManager';

export function buildApplicationMenu(
  onAction: (action: ShortcutAction) => void,
  options: { autoPauseInactiveMedia?: boolean } = {}
): Menu {
  const isMac = process.platform === 'darwin';

  const accountSwitchItems: MenuItemConstructorOptions[] = Array.from({ length: 9 }, (_, idx) => {
    const num = idx + 1;
    return {
      label: `Channel ${num}`,
      accelerator: `CommandOrControl+${num}`,
      click: () => onAction({ type: 'selectIndex', index: num })
    };
  });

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
        ...accountSwitchItems
      ]
    }
  ];

  return Menu.buildFromTemplate(template);
}
