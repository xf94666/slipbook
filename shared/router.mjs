// 零依赖路由表：按注册顺序匹配，支持 /a/:id/b 形式参数。
function compile(pattern) {
  if (pattern instanceof RegExp) return { regex: pattern, keys: [] };
  const keys = [];
  const source = String(pattern)
    .split('/')
    .map((part) => {
      if (part.startsWith(':')) {
        keys.push(part.slice(1));
        return '([^/]+)';
      }
      return part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    })
    .join('/');
  return { regex: new RegExp('^' + source + '/?$'), keys };
}

export function createRouter() {
  const routes = [];

  function add(method, pattern, handler, meta = {}) {
    const { regex, keys } = compile(pattern);
    routes.push({ method: method.toUpperCase(), pattern, regex, keys, handler, meta });
  }

  function match(method, pathname) {
    for (const route of routes) {
      if (route.method !== method) continue;
      const m = route.regex.exec(pathname);
      if (!m) continue;
      const params = {};
      for (let i = 0; i < route.keys.length; i++) {
        try { params[route.keys[i]] = decodeURIComponent(m[i + 1]); }
        catch { params[route.keys[i]] = m[i + 1]; }
      }
      return { route, params };
    }
    return null;
  }

  return {
    add,
    match,
    get: (pattern, handler, meta) => add('GET', pattern, handler, meta),
    post: (pattern, handler, meta) => add('POST', pattern, handler, meta),
    put: (pattern, handler, meta) => add('PUT', pattern, handler, meta),
    patch: (pattern, handler, meta) => add('PATCH', pattern, handler, meta),
    delete: (pattern, handler, meta) => add('DELETE', pattern, handler, meta),
  };
}
