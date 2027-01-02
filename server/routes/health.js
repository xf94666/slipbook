// 健康检查：不需要登录，放在所有鉴权判断之前。
import { sendJson } from '../../shared/http.mjs';

export function registerHealthRoutes(router, { version }) {
  router.get('/api/v1/health', ({ res }) =>
    sendJson(res, 200, {
      ok: true,
      version,
      time: new Date().toISOString(),
      uptimeSec: Math.floor(process.uptime()),
    }),
  { public: true });
}
