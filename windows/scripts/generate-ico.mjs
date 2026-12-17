import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pngToIco from 'png-to-ico';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const windowsDir = path.resolve(__dirname, '..');
const pngPath = path.join(windowsDir, 'assets', 'icon.png');
const icoPath = path.join(windowsDir, 'assets', 'icon.ico');

if (!fs.existsSync(pngPath)) {
  throw new Error(`Base icon PNG not found at ${pngPath}`);
}

const icoBuffer = await pngToIco(pngPath);
fs.writeFileSync(icoPath, icoBuffer);
console.log(`Generated Windows ICO (${icoBuffer.length} bytes) at ${icoPath}`);
