// SlipBook 服务端：只负责启动、TLS、静态文件与把请求交给 app.js / 桌面桥。
// 用法：node server/server.js（默认只监听 127.0.0.1:8730）
import http from 'node:http';
import https from 'node:https';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { startAuthCenterOrConnect, authFetch } from './lib/auth-client.js';
import { openDb, dbPathOf } from './lib/db.js';
import { migrateIfNeeded } from './lib/migrate.js';
import { createDesktopBridge } from './lib/desktop-bridge.js';
import { createDesktopUpdater } from './lib/desktop-update.js';
import { createApi } from './app.js';
import { handleDesktopLocal } from './routes/desktop.js';
import { send, isLoopback } from '../shared/http.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.join(__dirname, '..');
const WEB = path.join(ROOT, 'web');
const DATA = process.env.SLIPBOOK_DATA ? path.resolve(process.env.SLIPBOOK_DATA) : path.join(ROOT, 'data');
const PORT = Number(process.env.SLIPBOOK_PORT || 8730);
const HOST = String(process.env.SLIPBOOK_HOST || '127.0.0.1');

// 健康检查用的版本号：旧 WebView 版已移除，服务端固定返回其最后版本号。
export function appVersion() {
  return '0.7.2';
}

fs.mkdirSync(DATA, { recursive: true });
openDb(DATA);
const migration = migrateIfNeeded(DATA);
// 先把旧 data.json 账号落进 slipbook.db，供 auth-center 首次启动时迁入 auth.db。
const authCenter = await startAuthCenterOrConnect({ dataDir: DATA });
const DESKTOP = process.env.SLIPBOOK_DESKTOP === '1';
const desktopBridge = DESKTOP ? createDesktopBridge({
  dataDir: DATA,
  localPort: PORT,
  certPaths: [
    process.env.SLIPBOOK_DESKTOP_CERT,
    path.join(ROOT, 'server-cert.cer'),
    path.join(ROOT, 'android', 'server-cert.cer'),
  ],
}) : null;
const desktopUpdater = DESKTOP ? createDesktopUpdater({ root: ROOT }) : null;
const api = createApi({
  dataDir: DATA,
  version: appVersion(),
  authFetch,
  desktopBridge,
  desktopUpdater,
});

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.webmanifest': 'application/manifest+json',
  '.txt': 'text/plain; charset=utf-8',
};

function serveStatic(req, res, pathname) {
  let p = pathname === '/' ? '/index.html' : pathname;
  p = decodeURIComponent(p);
  if (p.includes('..')) return send(res, 400, 'bad path', 'text/plain');
  const file = path.join(WEB, p);
  if (!fs.existsSync(file) || fs.statSync(file).isDirectory()) {
    return send(res, 404, 'not found', 'text/plain');
  }
  res.writeHead(200, {
    'Content-Type': MIME[path.extname(file)] || 'application/octet-stream',
    'Cache-Control': 'no-cache',
    'X-Content-Type-Options': 'nosniff',
    'X-Frame-Options': 'DENY',
    'Referrer-Policy': 'no-referrer',
    'Strict-Transport-Security': 'max-age=15552000',
  });
  fs.createReadStream(file).pipe(res);
}

function desktopConfigScript() {
  const cfg = { desktop: true };
  if (desktopBridge) {
    cfg.server = desktopBridge.getServer();
    cfg.hasCert = desktopBridge.hasPinnedCert();
  }
  if (desktopUpdater) {
    const upd = desktopUpdater.config();
    cfg.version = upd.version;
    cfg.canUpdate = upd.canUpdate;
  }
  return 'window.__QB_DESKTOP = ' + JSON.stringify(cfg) + ';';
}

const handler = async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const pathname = url.pathname;
  try {
    if (desktopBridge || desktopUpdater) {
      if (pathname === '/desktop-config.js') {
        res.writeHead(200, {
          'Content-Type': 'application/javascript; charset=utf-8',
          'Cache-Control': 'no-store',
          'X-Content-Type-Options': 'nosniff',
        });
        res.end(desktopConfigScript());
        return;
      }
      if (desktopBridge) {
        if (!pathname.startsWith('/api/v1/desktop/update/')
            && await handleDesktopLocal(req, res, pathname, desktopBridge)) return;
        if (isLoopback(req.socket.remoteAddress) && pathname.startsWith('/api/')
            && !pathname.startsWith('/api/v1/desktop/') && desktopBridge.getServer()) {
          if (desktopBridge.forward(req, res, url)) return;
        }
      }
    }
    if (pathname.startsWith('/api/')) return await api(req, res, pathname);
    return serveStatic(req, res, pathname);
  } catch (e) {
    console.error('[api]', e);
    if (!res.headersSent) send(res, 500, JSON.stringify({ ok: false, error: String(e.message || e) }));
  }
};

// 有证书就走 HTTPS（自签也可以）：浏览器会警告，手机 App 里走内置证书固定，不需要 CA。
const TLS_CERT = process.env.SLIPBOOK_TLS_CERT
  ? path.resolve(process.env.SLIPBOOK_TLS_CERT) : path.join(__dirname, 'certs', 'server-cert.pem');
const TLS_KEY = process.env.SLIPBOOK_TLS_KEY
  ? path.resolve(process.env.SLIPBOOK_TLS_KEY) : path.join(__dirname, 'certs', 'server-key.pem');
// 测试或由反向代理终结 TLS 时用 SLIPBOOK_NO_TLS=1 强制走 http
const useTls = !process.env.SLIPBOOK_NO_TLS && fs.existsSync(TLS_CERT) && fs.existsSync(TLS_KEY);
const server = useTls
  ? https.createServer({ cert: fs.readFileSync(TLS_CERT), key: fs.readFileSync(TLS_KEY) }, handler)
  : http.createServer(handler);

server.listen(PORT, HOST, async () => {
  const scheme = useTls ? 'https' : 'http';
  const ips = Object.values(os.networkInterfaces()).flat()
    .filter((n) => n && n.family === 'IPv4' && !n.internal)
    .map((n) => n.address);
  console.log(`SlipBook server: ${scheme}://localhost:${PORT}`);
  if (HOST === '0.0.0.0') {
    ips.forEach((ip) => console.log(`  局域网: ${scheme}://${ip}:${PORT}`));
  } else {
    console.log(`  只监听 ${HOST}:${PORT}；本机或反向代理才能访问`);
    console.log(`  要直接局域网/公网访问：$env:SLIPBOOK_HOST='0.0.0.0'`);
    console.log(`  反向代理示例：deploy/Caddyfile`);
  }
  if (useTls) console.log(`  TLS: ${TLS_CERT}（自签证书需在 App 里内置 server-cert.cer）`);
  console.log(`  data: ${DATA}`);
  console.log(`  数据库: ${dbPathOf(DATA)}（SQLite；备份时复制这个文件）`);
  if (migration && !migration.skipped) {
    console.log(`  已把旧数据迁进 SQLite：账号 ${migration.users} · 同步 ${migration.sync}`);
  }
  // 只通过账号中心 HTTP 接口读取状态，不直接打开 auth.db。
  const status = await authFetch('/api/v1/auth/status', { method: 'GET', ip: '127.0.0.1' });
  const inviteRequired = !!(status.json && status.json.inviteRequired);
  console.log(inviteRequired
    ? '  群组邀请码: 需要（注册要填邀请码）'
    : '  群组邀请码: 已关闭（注册不用填邀请码）');
  console.log('  管理员: 注册一律是普通成员；还没有管理员时用 tools/admin.mjs role <账号> admin 提升，之后可在网页「我的 → 管理」里调整');
});
