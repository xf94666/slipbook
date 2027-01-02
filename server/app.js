// API 入口：只做路由分发、鉴权与 JSON 解析；各业务路由在同级 routes/ 目录按职责拆分。
import { sendJson, send, readJsonBody, bearer, queryParams, isLoopback } from '../shared/http.mjs';
import { createRouter } from '../shared/router.mjs';
import { authenticate } from './lib/auth-client.js';
import { registerHealthRoutes } from './routes/health.js';
import { registerAuthRoutes } from './routes/auth.js';
import { registerFeedbackRoutes } from './routes/feedback.js';
import { registerSyncRoutes } from './routes/sync.js';
import { registerAdminRoutes } from './routes/admin.js';
import { registerDesktopRoutes } from './routes/desktop.js';

// 经过 Tailscale Serve 时按身份头限流；只在回环连接信任，避免局域网直连伪造。
export function authIp(req) {
  const remote = String(req.socket.remoteAddress || 'unknown');
  if (isLoopback(remote)) {
    const who = String(req.headers['tailscale-user-login'] || '').trim();
    if (who) return 'ts:' + who.slice(0, 80);
  }
  return remote;
}

export function createApi({
  dataDir,
  version,
  authFetch,
  desktopBridge = null,
  desktopUpdater = null,
}) {
  const router = createRouter();
  const ctx = { dataDir, authFetch, authIp };
  registerHealthRoutes(router, { version });
  registerAuthRoutes(router, ctx);
  registerFeedbackRoutes(router, ctx);
  registerSyncRoutes(router, ctx);
  registerAdminRoutes(router, ctx);
  registerDesktopRoutes(router, { desktopUpdater });

  return async function api(req, res, pathname) {
    if (req.method === 'OPTIONS') return send(res, 204, '');
    const override = String(req.headers['x-http-method-override'] || '').toUpperCase();
    const method = ['PATCH', 'DELETE', 'PUT'].includes(override) ? override : req.method;

    const matched = router.match(method, pathname);
    if (!matched) return sendJson(res, 404, { ok: false, error: 'no route', path: pathname });
    const { route, params } = matched;
    const meta = route.meta || {};

    if (meta.loopbackOnly && !isLoopback(req.socket.remoteAddress)) {
      return sendJson(res, 403, { ok: false, error: '仅本机可用' });
    }

    let body = {};
    if (['POST', 'PUT', 'PATCH', 'DELETE'].includes(method)) {
      try {
        body = await readJsonBody(req);
      } catch {
        if (!meta.tolerantJson) return sendJson(res, 400, { ok: false, error: 'bad json' });
        body = {};
      }
    }

    let user = null;
    let authToken = '';
    if (!meta.public) {
      authToken = bearer(req);
      user = await authenticate(authToken, authIp(req), req);
      if (!user) return sendJson(res, 401, { ok: false, error: '请先登录' });
      if (user.mustChangePassword && !meta.allowMustChangePassword) {
        return sendJson(res, 403, { ok: false, error: '请先修改初始密码', code: 'must_change_password' });
      }
    }

    try {
      await route.handler({
        req,
        res,
        params,
        body,
        user,
        authToken,
        query: queryParams(req),
      });
    } catch (e) {
      if (!res.headersSent) {
        sendJson(res, e && e.status ? e.status : 500, { ok: false, error: String((e && e.message) || e) });
      }
    }
  };
}
