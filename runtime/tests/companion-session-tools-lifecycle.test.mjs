// Actual 0.3 Agent, scope, tool registry, Cordis disposal and streamed HTTP body.
// The owner's admission and active-Agent controller are controlled Host inputs;
// this fixture never sends a model request or invokes a phone action.
import assert from 'node:assert/strict';
import http from 'node:http';
import { once } from 'node:events';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { createCompanionRoutes } from '../bridge/dsh-go-bridge/lib/companion/routes.js';

const preset = 'dsh-go-companion-full';
const route = '/dsh-go/v1/companion/session-tools/open';
const tool = { name: 'reminder', description: 'Synthetic phone reminder',
  input_schema: { type: 'object', properties: { text: { type: 'string' } } } };

async function fixture(t) {
  const home = await mkdtemp(join(tmpdir(), 'companion-tools-lifecycle-'));
  const previousHome = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  let ctx, owner, server, routes, generation = 0;
  const requests = new Set();
  t.after(async () => {
    try {
      await owner?.dispose();
      for (const request of requests) request.destroy();
      if (server) {
        server.closeAllConnections();
        await new Promise(resolve => server.close(resolve));
      }
      await ctx?.fiber.dispose();
    } finally {
      if (previousHome === undefined) delete process.env.DSH_HOME;
      else process.env.DSH_HOME = previousHome;
      await rm(home, { recursive: true, force: true });
    }
  });
  const modules = join(resolve(process.env.DSH_PREFIX), 'node_modules', '@deepseek-ai');
  const modulePath = name => pathToFileURL(join(modules, name, 'lib/index.js')).href;
  const { boot } = await import(modulePath('dsh-app-boot'));
  const main = join(home, 'main.json');
  await writeFile(main, JSON.stringify([
    'dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-agent', 'dsh-agent-preset-registry', 'dsh-system-prompt', 'dsh-llm',
    'dsh-tools', 'dsh-tool-registry-native', 'dsh-agent-loop',
  ].map(name => ({ id: name, name: modulePath(name) }))));
  ctx = await boot('dsh', main, [], scope => {
    scope.provide('profileContext', { dir: home, home, installAnchor: join(modules, 'dsh-session/package.json') });
    scope.provide('connection', { admit: () => ({ peer: { principal: { kind: 'owner' } } }) });
  });
  await ctx.agentPresets.register({ id: preset, plugins: [] });
  const { agent } = await ctx.agents.create({ sessionId: 'phone-tools-lifecycle',
    agentOptions: { provider: 'synthetic-unused', model: 'synthetic-unused' },
    meta: { cwd: home, agentPreset: preset },
    setup: async scope => { await ctx.agentPresets.mount(scope, preset); },
  });
  ctx.provide('sessionController', { resolveAgent: async id => ({ agent: ctx.agents.get(id) }) });
  async function mount() {
    owner = ctx.plugin({ name: `phone-routes-${++generation}`, apply(scope) {
      routes = createCompanionRoutes({ ctx: scope, send(res, status, body) {
        res.writeHead(status, { 'content-type': 'application/json' });
        res.end(JSON.stringify(body));
      } });
      scope.effect(() => () => routes.dispose());
    } });
    await owner.await();
    return owner;
  }
  await mount();
  const reading = Promise.withResolvers();
  server = http.createServer((req, res) => {
    const work = routes.handle(req, res, req.url);
    reading.resolve(req);
    work.catch(error => res.destroy(error));
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  function open(requestId, delayed = false) {
    const body = JSON.stringify({ sessionId: agent.id, requestId, tools: [tool] });
    const received = Promise.withResolvers();
    const request = http.request({ hostname: '127.0.0.1', port: server.address().port, path: route, method: 'POST',
      headers: { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) },
    }, response => {
      let text = '';
      response.setEncoding('utf8');
      response.on('data', chunk => {
        text += chunk;
        if (text.includes('\n')) received.resolve({ status: response.statusCode, text });
      });
      response.on('end', () => received.resolve({ status: response.statusCode, text }));
      response.on('error', received.reject);
    });
    requests.add(request);
    request.on('error', received.reject);
    if (delayed) request.write(body.slice(0, 1));
    else request.end(body);
    return { response: received.promise, finish: () => request.end(body.slice(1)) };
  }
  return { ctx, agent, owner, mount, open, reading: reading.promise,
    names: () => ctx.tools.getAll(agent).map(tool => tool.name) };
}

for (const disposeWhileReading of [false, true]) {
  test(`phone tool open ${disposeWhileReading ? 'refuses a body completed after bridge disposal' : 'survives an ordinary slow body'}`, {
    skip: !process.env.DSH_PREFIX, concurrency: false, timeout: 15000,
  }, async t => {
    const f = await fixture(t), pending = f.open('slow-body', true);
    const incoming = await f.reading;
    assert(incoming.listenerCount('end') > 0, 'the actual JSON reader is waiting for the remaining body');
    assert.deepEqual(f.names(), []);
    if (disposeWhileReading) {
      await f.owner.dispose();
      assert.notEqual(f.owner.state, 2);
    }
    pending.finish();
    const response = await pending.response;
    assert.equal(response.status, disposeWhileReading ? 409 : 200, response.text);
    if (disposeWhileReading) {
      assert.equal(JSON.parse(response.text).error.code, 'companion/device-unavailable');
      assert.deepEqual(f.names(), []);
      const freshOwner = await f.mount();
      const fresh = await f.open('fresh-bridge').response;
      assert.equal(fresh.status, 200, fresh.text);
      assert.equal(JSON.parse(fresh.text).type, 'ready');
      assert.deepEqual(f.names(), ['companion_reminder']);
      await freshOwner.dispose();
    } else {
      assert.equal(JSON.parse(response.text).type, 'ready');
      assert.deepEqual(f.names(), ['companion_reminder']);
      await f.owner.dispose();
    }
    assert.deepEqual(f.names(), []);
  });
}
