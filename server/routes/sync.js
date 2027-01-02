// 同步指针路由：只存数据指纹/版本/设备指针，不传输笔记正文或文件。
import { sendJson } from '../../shared/http.mjs';
import { checkSync, commitSync, getSyncState } from '../lib/sync.js';

export function registerSyncRoutes(router, ctx) {
  const dataDir = ctx.dataDir;

  router.get('/api/v1/sync/state', ({ res, user }) =>
    sendJson(res, 200, getSyncState(dataDir, user)),
  );

  router.post('/api/v1/sync/check', ({ res, user, body }) =>
    sendJson(res, 200, checkSync(dataDir, user, body)),
  );

  router.post('/api/v1/sync/commit', ({ res, user, body }) => {
    const r = commitSync(dataDir, user, body);
    return sendJson(res, r.ok ? 200 : 409, r);
  });
}
