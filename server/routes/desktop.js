// 桌面版本地更新接口与桌面桥配置读取。
import { sendJson, isLoopback, readJsonBody } from '../../shared/http.mjs';

export function registerDesktopRoutes(router, { desktopUpdater }) {
  if (!desktopUpdater) return;
  router.get('/api/v1/desktop/update/check', async ({ res }) => {
    sendJson(res, 200, await desktopUpdater.check());
  }, { public: true, loopbackOnly: true });

  router.post('/api/v1/desktop/update/start', async ({ res, body }) => {
    const r = await desktopUpdater.start(body && body.tag);
    sendJson(res, r.ok ? 200 : 400, r);
  }, { public: true, loopbackOnly: true, tolerantJson: true });

  router.get('/api/v1/desktop/update/status', ({ res }) => {
    sendJson(res, 200, desktopUpdater.status());
  }, { public: true, loopbackOnly: true });
}

// 返回 true 表示已经处理（或明确 404），调用方不再进入普通 API 路由。
export async function handleDesktopLocal(req, res, pathname, desktopBridge) {
  if (!desktopBridge || !isLoopback(req.socket.remoteAddress)) return false;
  if (pathname === '/api/v1/desktop/config' && req.method === 'GET') {
    sendJson(res, 200, {
      ok: true,
      desktop: true,
      server: desktopBridge.getServer(),
      hasCert: desktopBridge.hasPinnedCert(),
    });
    return true;
  }
  if (pathname === '/api/v1/desktop/server' && req.method === 'POST') {
    let body = {};
    try { body = await readJsonBody(req); }
    catch { sendJson(res, 400, { ok: false, error: 'bad json' }); return true; }
    try {
      const server = desktopBridge.setServer(body && body.server);
      sendJson(res, 200, { ok: true, server, hasCert: desktopBridge.hasPinnedCert() });
    } catch (e) {
      sendJson(res, 400, { ok: false, error: String(e.message || e) });
    }
    return true;
  }
  if (pathname.startsWith('/api/v1/desktop/update/')) return false;
  if (pathname.startsWith('/api/v1/desktop/')) {
    sendJson(res, 404, { ok: false, error: 'no route' });
    return true;
  }
  return false;
}
