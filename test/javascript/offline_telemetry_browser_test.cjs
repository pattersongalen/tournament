const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { createServer, request } = require('node:http');
const { setTimeout: sleep } = require('node:timers/promises');
const { test } = require('node:test');
const { chromium } = require('playwright');

const worker = readFileSync(`${__dirname}/../../app/views/pwa/service_worker.js.erb`, 'utf8')
  .replace(/<%[\s\S]*?%>/g, '')
  .replace('const APP_BUILD = ;', 'const APP_BUILD = "browser-test";')
  .replace('const CACHE = ;', 'const CACHE = "shell-browser-test";')
  .replace('const SHELL = ;', 'const SHELL = ["/offline"];')
  .replace('const VAPID_PUBLIC_KEY = ;', 'const VAPID_PUBLIC_KEY = null;');
const register = readFileSync(`${__dirname}/../../app/javascript/sw_register.js`, 'utf8');
const railsOrigin = process.env.TELEMETRY_TEST_RAILS_ORIGIN;
const signInPath = process.env.TELEMETRY_TEST_SIGN_IN_PATH;

function proxyToRails(req, res, body, observeStatus) {
  const upstream = request(new URL(req.url, railsOrigin), {
    method: req.method, headers: { ...req.headers, host: new URL(railsOrigin).host }
  }, (reply) => {
    observeStatus?.(reply.statusCode);
    const headers = { ...reply.headers };
    if (headers.location?.startsWith(railsOrigin)) headers.location = headers.location.slice(railsOrigin.length);
    res.writeHead(reply.statusCode, headers);
    reply.pipe(res);
  });
  upstream.on('error', () => res.writeHead(502).end());
  if (body === undefined) req.pipe(upstream);
  else upstream.end(body);
}

test('Chromium serves the offline screen and delivers both incidents after relaunch', async () => {
  const uploads = [];
  const statuses = [];
  let recover = false;
  const server = createServer(async (req, res) => {
    switch (new URL(req.url, 'http://localhost').pathname) {
      case '/service-worker.js':
      case '/register.js':
        res.writeHead(200, { 'Content-Type': 'text/javascript' });
        return res.end(req.url === '/register.js' ? register : worker);
      case '/tournaments/123':
        if (!recover) return; // Deliberately do not send headers.
        break;
      case '/catches/456':
        if (!recover) return req.socket.destroy();
        break;
      case '/api/session':
        if (recover && railsOrigin) return proxyToRails(req, res);
        res.writeHead(recover ? 200 : 503, { 'Content-Type': 'application/json' });
        return res.end(JSON.stringify({ csrf_token: 'test-only' }));
      case '/api/offline_telemetry': {
        if (!railsOrigin && req.headers['x-csrf-token'] !== 'test-only') return res.writeHead(401).end();
        let body = '';
        for await (const chunk of req) body += chunk;
        uploads.push(...JSON.parse(body).events);
        if (railsOrigin) return proxyToRails(req, res, body, (status) => statuses.push(status));
        statuses.push(204);
        return res.writeHead(204).end();
      }
      case '/session/consume':
        if (railsOrigin) return proxyToRails(req, res);
        break;
      case '/offline':
        res.writeHead(200, { 'Content-Type': 'text/html' });
        return res.end('<h1>Offline screen</h1><script src="/register.js"></script>');
    }
    res.writeHead(200, { 'Content-Type': 'text/html' });
    res.end('<h1>Online</h1><script src="/register.js"></script>');
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  let browser;
  try {
    browser = await chromium.launch();
    const context = await browser.newContext();
    let page = await context.newPage();
    assert.ok(!railsOrigin || signInPath, 'Rails mode requires a disposable sign-in path');
    if (railsOrigin) {
      const signIn = await context.request.get(base + signInPath, { maxRedirects: 0 });
      assert.equal(signIn.status(), 302);
    }
    await page.goto(base);
    await page.waitForFunction(() => navigator.serviceWorker.controller !== null);
    for (const path of ['/tournaments/123?token=secret', '/catches/456']) {
      await page.goto(base + path);
      assert.equal(await page.locator('h1').textContent(), 'Offline screen');
    }
    await page.waitForFunction(async () => new Promise((resolve) => {
      const open = indexedDB.open('offline-navigation-telemetry', 1);
      open.onerror = () => resolve(false);
      open.onsuccess = () => {
        const db = open.result;
        if (!db.objectStoreNames.contains('events')) { db.close(); return resolve(false); }
        const count = db.transaction('events').objectStore('events').count();
        count.onsuccess = () => { db.close(); resolve(count.result === 2); };
        count.onerror = () => { db.close(); resolve(false); };
      };
    }));
    await page.close();
    recover = true;
    page = await context.newPage();
    await page.goto(base);
    // SW-initiated requests do not belong to the page's response stream.
    for (let i = 0; i < 100 && !statuses.length; i++) await sleep(100);
    assert.deepEqual(statuses, [204]);
    assert.deepEqual(uploads.map((e) => [e.reason, e.route]), [['header_timeout', 'tournament'], ['fetch_failed', 'catch']]);
    assert.ok(uploads[0].elapsed_ms >= 5900);
    assert.ok(!JSON.stringify(uploads).includes('secret'));
  } finally {
    if (browser) await browser.close();
    server.closeAllConnections();
    server.close();
  }
});
