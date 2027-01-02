// 反馈工单路由：业务校验与存储都在 lib/feedback.js，这里只映射参数与返回值。
import { sendJson } from '../../shared/http.mjs';
import {
  createFeedback,
  listFeedback,
  listFeedbackHistory,
  listMyFeedback,
  getMyFeedback,
  getFeedback,
  setFeedbackStatus,
  addFeedbackUpdate,
} from '../lib/feedback.js';

export function registerFeedbackRoutes(router, ctx) {
  const dataDir = ctx.dataDir;

  router.post('/api/v1/feedback', ({ res, user, body }) =>
    sendJson(res, 200, { ok: true, ...createFeedback(dataDir, user, body) }),
  );

  router.get('/api/v1/feedback', ({ res, user }) =>
    sendJson(res, 200, { ok: true, ...listMyFeedback(dataDir, user) }),
  );

  router.get('/api/v1/feedback/:id', ({ res, user, params }) =>
    sendJson(res, 200, { ok: true, feedback: getMyFeedback(dataDir, user, params.id) }),
  );

  router.get('/api/v1/admin/feedback', ({ res, user, query }) =>
    sendJson(res, 200, {
      ok: true,
      ...listFeedback(dataDir, user, { status: query.status, q: query.q, category: query.category }),
    }),
  );

  // 必须放在 /api/v1/admin/feedback/:id 之前，避免 history 被当作工单 id。
  router.get('/api/v1/admin/feedback/history', ({ res, user, query }) =>
    sendJson(res, 200, {
      ok: true,
      ...listFeedbackHistory(dataDir, user, { status: query.status, q: query.q, category: query.category }),
    }),
  );

  router.post('/api/v1/admin/feedback/:id/updates', ({ res, user, params, body }) =>
    sendJson(res, 200, { ok: true, ...addFeedbackUpdate(dataDir, user, params.id, body) }),
  );

  router.post('/api/v1/admin/feedback/:id/status', ({ res, user, params, body }) =>
    sendJson(res, 200, { ok: true, ...setFeedbackStatus(dataDir, user, params.id, body) }),
  );

  router.get('/api/v1/admin/feedback/:id', ({ res, user, params }) =>
    sendJson(res, 200, { ok: true, feedback: getFeedback(dataDir, user, params.id) }),
  );
}
