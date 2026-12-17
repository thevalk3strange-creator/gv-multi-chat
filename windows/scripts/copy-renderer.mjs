import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const windowsDir = path.resolve(__dirname, '..');
const srcRendererDir = path.join(windowsDir, 'src', 'renderer');
const distRendererDir = path.join(windowsDir, 'dist', 'renderer');

fs.mkdirSync(distRendererDir, { recursive: true });
for (const filename of ['index.html', 'styles.css']) {
  fs.copyFileSync(
    path.join(srcRendererDir, filename),
    path.join(distRendererDir, filename)
  );
}
console.log('Copied renderer static assets to dist/renderer');
