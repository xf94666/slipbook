// 管理路由：账号/角色/邀请码由 auth-center 判定，SlipBook 只补充本地同步指针统计。
import { sendJson } from '../../shared/http.mjs';
import { openDb } from '../lib/db.js';

export function registerAdminRoutes(router, ctx) {
  const { dataDir, authFetch, authIp } = ctx;

  router.get('/api/v1/admin/state', async ({ req, res, authToken }) => {
    const r = await authFetch('/api/v1/admin/state', { method: 'GET', token: authToken, ip: authIp(req) }, req);
    if (r.status !== 200) return sendJson(res, r.status, r.json || { ok: false, error: String(r.text || 'no route') });
    const st = r.json || {};
    const local = openDb(dataDir);
    const syncs = new Map(local.prepare('SELECT user_id, seq, latest_at FROM sync_state').all()
      .map((x) => [x.user_id, x]));
    const users = (st.users || []).map((u) => {
      const s = syncs.get(u.id);
      return { ...u, seq: s ? Number(s.seq) || 0 : 0, lastSyncAt: (s && s.latest_at) || '' };
    });
    return sendJson(res, 200, { ok: true, me: st.me, users, admins: st.admins, invite: st.invite });
  });

  router.post('/api/v1/admin/role', async ({ req, res, body, authToken }) => {
    const r = await authFetch('/api/v1/admin/role', { method: 'POST', body, token: authToken, ip: authIp(req) }, req);
    return sendJson(res, r.status, r.json || { ok: false, error: String(r.text || 'bad request') });
  });

  router.post('/api/v1/admin/invite', async ({ req, res, body, authToken }) => {
    const r = await authFetch('/api/v1/admin/invite', { method: 'POST', body, token: authToken, ip: authIp(req) }, req);
    return sendJson(res, r.status, r.json || { ok: false, error: String(r.text || 'bad request') });
  });
}
