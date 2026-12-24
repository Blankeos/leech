// Renders the promo: drives headless Chrome over its debugging socket, one screenshot a frame,
// piped straight into ffmpeg so no frames are kept on disk.
//   node promo/render.mjs ASSETS_DIR OUT.mp4 [SOUND.wav] [FROM TO]
// With STILLS=12,300,900 it writes those frames as OUT-00012.jpg and so on instead, for a look before the full render.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const [assets, out, sound, fromArg, toArg] = process.argv.slice(2);
if (!assets || !out) { console.error('usage: node promo/render.mjs ASSETS_DIR OUT.mp4 [SOUND.wav] [FROM TO]'); process.exit(2); }
const page = pathToFileURL(join(dirname(fileURLToPath(import.meta.url)), 'index.html')).href + '?assets=' + encodeURIComponent(pathToFileURL(resolve(assets)).href);
const profile = mkdtempSync(join(tmpdir(), 'leech-promo-'));
const chrome = spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', [
  '--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--window-size=1920,1080', '--hide-scrollbars',
  '--force-device-scale-factor=1', '--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--enable-unsafe-swiftshader', '--allow-file-access-from-files', '--no-first-run', '--disable-extensions', 'about:blank',
], { stdio: ['ignore', 'ignore', 'pipe'] });

const wsUrl = await new Promise((done, fail) => {
  let seen = '';
  chrome.stderr.on('data', (d) => { seen += d; const m = seen.match(/DevTools listening on (ws:\/\/\S+)/); if (m) done(m[1]); });
  setTimeout(() => fail(new Error('Chrome did not start')), 60000);
});
const port = new URL(wsUrl).port;
const target = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find((t) => t.type === 'page');
const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise((done) => ws.addEventListener('open', done));
let next = 1; const waiting = new Map();
ws.addEventListener('message', (e) => { const m = JSON.parse(e.data); if (m.id && waiting.has(m.id)) { waiting.get(m.id)(m); waiting.delete(m.id); } });
const send = (method, params = {}) => new Promise((done) => { const id = next++; waiting.set(id, done); ws.send(JSON.stringify({ id, method, params })); });

await send('Emulation.setDeviceMetricsOverride', { width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false });
await send('Page.navigate', { url: page });
for (let i = 0; i < 200; i++) {
  const r = await send('Runtime.evaluate', { expression: 'typeof window.draw === "function"' });
  if (r.result?.result?.value) break;
  await new Promise((d) => setTimeout(d, 100));
}
await send('Runtime.evaluate', { expression: 'window.ready', awaitPromise: true });
const number = async (expression) => (await send('Runtime.evaluate', { expression })).result.result.value;
const FPS = await number('window.FPS'), from = Number(fromArg ?? 0), to = Number(toArg ?? await number('window.TOTAL'));
const frame = async (f) => {
  const r = await send('Runtime.evaluate', { expression: `window.draw(${f})`, awaitPromise: true });
  if (r.result?.exceptionDetails) throw new Error(JSON.stringify(r.result.exceptionDetails.exception ?? r.result.exceptionDetails));
  return Buffer.from((await send('Page.captureScreenshot', { format: 'jpeg', quality: 96 })).result.data, 'base64');
};
const finish = async () => { ws.close(); chrome.kill(); await new Promise((d) => setTimeout(d, 500)); rmSync(profile, { recursive: true, force: true }); };
if (process.env.STILLS) {
  for (const f of process.env.STILLS.split(',').map(Number)) writeFileSync(`${out}-${String(f).padStart(5, '0')}.jpg`, await frame(f));
  await finish();
  process.exit(0);
}

const args = ['-v', 'error', '-y', '-f', 'image2pipe', '-framerate', String(FPS), '-c:v', 'mjpeg', '-i', '-'];
if (sound) args.push('-i', sound);
args.push('-vf', 'scale=in_range=full:out_range=tv,format=yuv420p', '-color_range', 'tv', '-c:v', 'libx264', '-preset', 'slow', '-crf', '17', '-r', String(FPS));
if (sound) args.push('-c:a', 'aac', '-b:a', '192k', '-shortest');
args.push('-movflags', '+faststart', out);
const ffmpeg = spawn('ffmpeg', args, { stdio: ['pipe', 'inherit', 'inherit'] });

for (let f = from; f < to; f++) {
  const ok = ffmpeg.stdin.write(await frame(f));
  if (!ok) await new Promise((d) => ffmpeg.stdin.once('drain', d));
  if (f % 120 === 0) console.error(`frame ${f} of ${to}`);
}
ffmpeg.stdin.end();
await new Promise((done) => ffmpeg.on('close', done));
await finish();
console.log(out);
