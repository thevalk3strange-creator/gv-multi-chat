import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const windowsDir = path.resolve(__dirname, '..');
const repoRoot = path.resolve(windowsDir, '..');
const sourceDir = path.join(repoRoot, 'Sources', 'GVMultiChatCore', 'Resources', 'ChannelIcons');
const targetDir = path.join(windowsDir, 'assets', 'icons');

const EXPECTED_ICONS = [
  'discord.png',
  'facebook.png',
  'gmail.png',
  'instagram.png',
  'lark.png',
  'lazadaSeller.png',
  'messenger.png',
  'metaBusiness.png',
  'muse.png',
  'pancake.png',
  'shopeeSeller.png',
  'slack.png',
  'soundcloud.png',
  'teams.png',
  'telegram.png',
  'threads.png',
  'tiktok.png',
  'tiktokShop.png',
  'whatsapp.png',
  'x.png',
  'youtube.png',
  'youtubemusic.png',
  'zalo.png',
  'zaloOA.png'
];

fs.mkdirSync(targetDir, { recursive: true });

if (fs.existsSync(sourceDir)) {
  for (const filename of EXPECTED_ICONS) {
    const src = path.join(sourceDir, filename);
    if (!fs.existsSync(src)) {
      throw new Error(`Missing expected channel icon in source catalog: ${src}`);
    }
    const dst = path.join(targetDir, filename);
    fs.copyFileSync(src, dst);
  }
  console.log(`Synced ${EXPECTED_ICONS.length} channel icons to ${targetDir}`);
} else {
  const missing = EXPECTED_ICONS.filter((name) => !fs.existsSync(path.join(targetDir, name)));
  if (missing.length > 0) {
    throw new Error(
      `Source icon directory not found (${sourceDir}) and target icons missing: ${missing.join(', ')}`
    );
  }
  console.log(`Verified ${EXPECTED_ICONS.length} pre-synced channel icons in ${targetDir}`);
}
