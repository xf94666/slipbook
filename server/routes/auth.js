// 账号相关路由：统一走账号中心 HTTP 接口；SlipBook 只做转发和影子账号映射。
import { sendJson } from '../../shared/http.mjs';
import { ensureShadowAccount, findShadowAccount, markShadowPasswordSet } from '../lib/shadow.js';

export function registerAuthRoutes(router, ctx) {
  const { dataDir, authFetch, authIp } = ctx;

  async function proxy(req, res, { path, method, body, token }) {
    const r = await authFetch(path, { method, body, token, ip: authIp(req) }, req);
    return sendJson(res, r.status, r.json || { ok: false, error: String(r.text || 'no route') });
  }

  router.get('/api/v1/auth/status', async ({ req, res }) => {
    const r = await authFetch('/api/v1/auth/status', { method: 'GET', ip: authIp(req) }, req);
    return sendJson(res, r.status, { ok: true, ...(r.json || {}) });
  }, { public: true });

  router.post('/api/v1/auth/register', async ({ req, res, body }) => {
    const r = await authFetch('/api/v1/auth/register', { method: 'POST', body, ip: authIp(req) }, req);
    if (r.status === 200) return sendJson(res, 200, { ok: true, ...(r.json || {}) });
    return sendJson(res, r.status || 400, r.json || { ok: false, error: String(r.text || 'bad request') });
  }, { public: true });

  router.post('/api/v1/auth/login', async ({ req, res, body }) => {
    const r = await authFetch('/api/v1/auth/login', { method: 'POST', body, ip: authIp(req) }, req);
    if (r.status === 200) return sendJson(res, 200, { ok: true, ...(r.json || {}) });
    return sendJson(res, r.status || 401, r.json || { ok: false, error: String(r.text || 'bad request') });
  }, { public: true });

  // 统一账号登录：前端用 PKCE 拿到授权码 code，这里换成 app=slipbook 的会话 token，
  // 并在本地 slipbook.db 建/取影子账号映射。放在鉴权之前，属于公开路由。
  router.post('/api/v1/auth/exchange', async ({ req, res, body }) => {
    const redirectUri = String(body.redirect_uri || 'slipbook://auth/callback');
    const r = await authFetch('/api/v1/oauth/token', {
      method: 'POST',
      body: {
        grant_type: 'authorization_code',
        code: body.code,
        client_id: 'slipbook',
        redirect_uri: redirectUri,
        code_verifier: body.code_verifier,
      },
      ip: authIp(req),
    }, req);
    if (r.status !== 200 || !r.json || !r.json.ok) {
      return sendJson(res, r.status || 400, r.json || { ok: false, error: String(r.text || 'bad request') });
    }
    const shadow = ensureShadowAccount(dataDir, r.json.user || {});
    const user = {
      ...r.json.user,
      name: shadow.localName,
      shadowId: shadow.localUid,
      shadowName: shadow.localName,
      isShadow: true,
      localPasswordSet: !!shadow.localPasswordSet,
    };
    return sendJson(res, 200, { ok: true, token: r.json.token, app: 'slipbook', user });
  }, { public: true });

  router.get('/api/v1/auth/me', ({ req, res, authToken }) =>
    proxy(req, res, { path: '/api/v1/auth/me', method: 'GET', token: authToken }),
  { allowMustChangePassword: true });

  router.post('/api/v1/auth/change-password', ({ req, res, body, authToken }) =>
    proxy(req, res, { path: '/api/v1/auth/change-password', method: 'POST', body, token: authToken }),
  { allowMustChangePassword: true });

  router.post('/api/v1/auth/change-name', ({ req, res, body, authToken }) =>
    proxy(req, res, { path: '/api/v1/auth/change-name', method: 'POST', body, token: authToken }),
  { allowMustChangePassword: true });

  // 影子账号设置本地密码：只有本地映射表里有的统一账号能调；成功后标记已设密码，
  // 之后即可用「账号 + 本地密码」走普通 /auth/login 登录。
  router.post('/api/v1/auth/set-local-password', async ({ req, res, body, user, authToken }) => {
    const shadow = findShadowAccount(dataDir, user.id);
    if (!shadow) return sendJson(res, 403, { ok: false, error: '这不是统一账号绑定的影子账号' });
    const r = await authFetch('/api/v1/auth/set-password', {
      method: 'POST',
      body: { newPassword: body.newPassword },
      token: authToken,
      ip: authIp(req),
    }, req);
    if (r.status !== 200 || !r.json || !r.json.ok) {
      return sendJson(res, r.status || 400, r.json || { ok: false, error: String(r.text || 'bad request') });
    }
    markShadowPasswordSet(dataDir, user.id);
    const merged = {
      ...(r.json.user || {}),
      name: shadow.localName,
      shadowId: shadow.localUid,
      shadowName: shadow.localName,
      isShadow: true,
      localPasswordSet: true,
    };
    return sendJson(res, 200, { ok: true, user: merged });
  });

  router.post('/api/v1/auth/logout', ({ req, res, authToken }) =>
    proxy(req, res, { path: '/api/v1/auth/logout', method: 'POST', body: {}, token: authToken }),
  );
}
