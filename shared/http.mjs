// 通用 HTTP 小工具：server 与 auth-center 共用，零第三方依赖。
const DEFAULT_SECURITY_HEADERS = Object.freeze({
  'Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
  'X-Frame-Options': 'DENY',
  'Referrer-Policy': 'no-referrer',
  'Strict-Transport-Security': 'max-age=15552000',
});

export function send(res, code, body, type = 'application/json; charset=utf-8', extraHeaders = {}) {
  res.writeHead(code, {
    ...DEFAULT_SECURITY_HEADERS,
    'Content-Type': type,
    ...extraHeaders,
  });
  res.end(body);
}

export function sendJson(res, code, obj, extraHeaders = {}) {
  send(res, code, JSON.stringify(obj), 'application/json; charset=utf-8', extraHeaders);
}

export function errorJson(res, e, fallback = 400) {
  sendJson(res, e && e.status ? e.status : fallback, {
    ok: false,
    error: String((e && e.message) || e),
  });
}

export function readBody(req, maxBytes = 2 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > maxBytes) {
        reject(new Error('body too large'));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

export async function readJsonBody(req, maxBytes = 2 * 1024 * 1024) {
  const raw = await readBody(req, maxBytes);
  if (!raw.trim()) return {};
  return JSON.parse(raw) || {};
}

export function isLoopback(addr) {
  const a = String(addr || '');
  return a === '127.0.0.1' || a === '::1' || a === '::ffff:127.0.0.1';
}

// 只信任回环连接上的代理头，避免局域网直连伪造。
export function forwardedIp(req, header = 'x-forwarded-for') {
  const remote = String(req.socket.remoteAddress || 'unknown');
  if (!isLoopback(remote)) return remote;
  const raw = String(req.headers[header] || '').split(',')[0].trim();
  return raw || remote;
}

export function bearer(req) {
  const h = String(req.headers.authorization || '');
  const m = h.match(/^Bearer\s+(.+)$/i);
  return m ? m[1].trim() : '';
}

export function queryParams(req) {
  const u = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const out = {};
  u.searchParams.forEach((v, k) => { out[k] = v; });
  return out;
}
