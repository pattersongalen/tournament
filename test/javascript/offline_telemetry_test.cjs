const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const test = require('node:test');
const { runInNewContext } = require('node:vm');

const worker = readFileSync(new URL('../../app/views/pwa/service_worker.js.erb', `file://${__filename}`), 'utf8');

function simulate(fetch, { indexedDB, immediateTimeout = false, appBuild = 'test-build' } = {}) {
  const listeners = {};
  const context = {
    self: { addEventListener: (name, fn) => { (listeners[name] ||= []).push(fn); } },
    URL, fetch, indexedDB, crypto, performance, AbortController, AbortSignal, location: { origin: 'https://app.test' },
    setTimeout: immediateTimeout ? (fn) => setTimeout(fn, 0) : setTimeout,
    clearTimeout, caches: { match: async () => 'offline shell' }
  };
  runInNewContext(worker.replace(/<%=[\s\S]*?%>/g, () => JSON.stringify(appBuild))
    .replace(/<%[\s\S]*?%>/g, ''), context);
  return {
    async visit(path) {
      let response;
      const jobs = [];
      listeners.fetch[0]({ request: { url: `https://app.test${path}`, method: 'GET', mode: 'navigate' },
        respondWith: (result) => { response = result; }, waitUntil: (job) => jobs.push(job) });
      const result = await response;
      await Promise.all(jobs);
      return result;
    },
    flush() {
      let job;
      listeners.message.forEach((fn) => fn({ data: { type: 'flush-offline-telemetry' }, waitUntil: (result) => { job = result; } }));
      return job;
    }
  };
}

for (const reason of ['fetch_failed', 'header_timeout']) {
  test(`stores ${reason} without identifiers and uploads after a worker restart`, async () => {
    const { IDBFactory } = require('fake-indexeddb');
    const indexedDB = new IDBFactory();
    const failed = simulate(reason === 'fetch_failed' ? async () => { throw new TypeError('private URL'); }
      : () => new Promise(() => {}), { indexedDB, immediateTimeout: reason === 'header_timeout' });
    assert.equal(await failed.visit('/tournaments/123?token=secret'), 'offline shell');
    const attempts = [];
    const recovered = simulate(async (url, options) => {
      if (url === '/api/session') return new Response(JSON.stringify({ csrf_token: 'csrf' }));
      assert.equal(url, '/api/offline_telemetry');
      assert.equal(options.headers['X-CSRF-Token'], 'csrf');
      attempts.push(JSON.parse(options.body).events[0]);
      if (attempts.length === 1) return new Response(null, { status: 503 });
      return new Response(null, { status: 204 });
    }, { indexedDB });
    await recovered.flush();
    await recovered.flush();
    await recovered.flush();
    assert.equal(attempts.length, 2);
    assert.deepEqual(attempts[0], attempts[1]);
    const [event] = attempts;
    assert.equal(event.reason, reason);
    assert.equal(event.route, 'tournament');
    assert.match(event.id, /^[a-f0-9-]{36}$/);
    assert.ok(Number.isFinite(Date.parse(event.occurred_at)));
    assert.ok(event.elapsed_ms >= 0);
    assert.equal(event.deadline_ms, 6000);
    assert.equal(event.app_build, 'test-build');
    assert.equal(Object.hasOwn(event, 'path'), false);
  });
}

test('an actual HTTP response is not treated as the offline fallback', async () => {
  const live = new Response(null, { status: 503 });
  const worker = simulate(async () => live);
  assert.equal(await worker.visit('/'), live);
});

for (const [label, appBuild, expected] of [
  ['preserves + and truncates', `v1.2.3-rc_1+ci /雪${'x'.repeat(90)}`, `v1.2.3-rc_1+ci${'x'.repeat(66)}`],
  ['falls back for an empty label', ' /雪\n', 'unknown']
]) {
  test(`normalizes the build label: ${label}`, async () => {
    const { IDBFactory } = require('fake-indexeddb');
    const builds = [];
    const worker = simulate(async (url, options) => {
      if (url === '/api/session') return new Response(JSON.stringify({ csrf_token: 'csrf' }));
      if (url === '/api/offline_telemetry') {
        builds.push(...JSON.parse(options.body).events.map(({ app_build }) => app_build));
        return new Response(null, { status: 204 });
      }
      throw new TypeError('offline');
    }, { indexedDB: new IDBFactory(), appBuild });
    await worker.visit('/');
    await worker.flush();
    assert.deepEqual(builds, [expected]);
  });
}

for (const transientStatus of [429, 503]) {
  test(`isolates a rejected event without losing an event that receives ${transientStatus}`, async () => {
    const { IDBFactory } = require('fake-indexeddb');
    const indexedDB = new IDBFactory();
    const legacy = simulate(async () => { throw new TypeError('offline'); }, { indexedDB });
    await legacy.visit('/tournaments/123');
    await legacy.visit('/');
    await legacy.visit('/rules');

    const attempted = [];
    const delivered = [];
    const deferred = [];
    let recovered = false;
    const worker = simulate(async (url, options) => {
      if (url === '/api/session') return new Response(JSON.stringify({ csrf_token: 'csrf' }));
      const routes = JSON.parse(options.body).events.map(({ route }) => route);
      attempted.push(routes);
      if (routes.includes('tournament')) return new Response(null, { status: 422 });
      if (!recovered && routes.includes('rules')) {
        deferred.push(...routes);
        return new Response(null, { status: transientStatus });
      }
      delivered.push(...routes);
      return new Response(null, { status: 204 });
    }, { indexedDB });

    await worker.flush();
    assert.ok(attempted.some((routes) => routes.length === 3));
    assert.ok(attempted.some((routes) => routes.length === 1 && routes[0] === 'tournament'));
    assert.ok(deferred.includes('rules'));

    attempted.length = 0;
    recovered = true;
    await worker.flush();
    await worker.flush();
    assert.deepEqual(attempted.flat().sort(), deferred.sort());
    assert.deepEqual(delivered.sort(), ['home', 'rules']);
  });
}
