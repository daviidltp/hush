// Protocolo entre la extensión y la app. Sin navegador personal ni base de datos.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const source = fs.readFileSync(path.join(__dirname, "../../Extension/src/background.js"), "utf8");
const token = "11111111-2222-4333-8444-555555555555";
const marker = "about:blank#hush-" + token;

function browser(now = () => Date.now()) {
  const events = [], messages = [], writes = [], visited = [];
  const top = { frameId: 0, document: "main", origin: "https://example.test" };
  const frame = { frameId: 7, document: "form", origin: "https://login.example.test", password: true };
  const frames = [top, frame];
  let resolve;
  const port = {
    onMessage: { addListener: (fn) => (port.receive = fn) },
    onDisconnect: { addListener() {} },
    postMessage(m) {
      messages.push(m);
      if (m.type === "agent-reply") resolve(m);
      queueMicrotask(() => port.receive({ id: m.id, ok: true }));
    },
  };
  const chrome = {
    runtime: { id: "hush", connectNative: () => port, onMessage: { addListener() {} } },
    storage: { local: { get: async () => ({ client: "synthetic" }), remove: async () => {} } },
    commands: { onCommand: { addListener() {} } },
    tabs: {
      onUpdated: { addListener(fn) { events.push(fn); } }, onRemoved: { addListener() {} },
      query() { visited.push("all"); throw Error("must not enumerate tabs"); },
      async sendMessage(tabId, m, target) {
        visited.push(tabId);
        const f = frames.find(f => f.frameId === target.frameId && f.document === target.documentId);
        if (!f) throw Error("document gone");
        if (m.type === "hush-agent-probe") return f;
        writes.push({ tabId, target, type: m.type, document: m.document });
        return { filled: ["password"], extra: "never return this" };
      },
    },
    scripting: {
      executeScript: async ({ target }) => {
        visited.push(target.tabId);
        return frames.map(f => ({ frameId: f.frameId, documentId: f.document, result: f.origin }));
      },
      getRegisteredContentScripts: async () => [], unregisterContentScripts: async () => {},
    },
  };
  vm.runInNewContext(source + "\nconnect()", { chrome, URL, crypto, Date: { now }, setTimeout: () => {}, clearTimeout });
  const update = (url, incognito) => events.forEach(fn => fn(42, { url }, { incognito }));
  const request = (push, data = {}) => new Promise(done => {
    resolve = done;
    port.receive({ push, request: "r", tabId: 42, deadline: now() + 10000, ...data });
  });
  return { update, request, messages, writes, frames, visited, port };
}

test("solo una marca exacta en una pestaña normal registra el destino", async () => {
  const b = browser();
  b.update(marker, true);
  b.update(marker, undefined);
  b.update("https://example.test/#hush-" + token, false);
  b.update(marker + "x", false);
  b.update(marker, false);
  await new Promise(setImmediate);
  const binds = b.messages.filter(m => m.type === "agent-bind");
  assert.deepEqual(binds.map(m => [m.token, m.tabId]), [[token, 42]]);
  b.port.receive({ push: "agent-fill", request: "old" });
  await new Promise(setImmediate);
  assert.deepEqual(b.visited, []);
});

test("solo se escribe en el documento elegido de la pestaña reservada", async () => {
  const b = browser();
  const { frames: [top, frame] } = await b.request("agent-probe");
  assert.equal(b.writes.length, 0);
  const result = await b.request("agent-write", { top, frame, password: "fixture" });
  assert.deepEqual(JSON.parse(JSON.stringify(b.writes)), [
    { tabId: 42, target: { frameId: 7, documentId: "form" }, type: "hush-agent-write", document: "form" },
  ]);
  assert(b.visited.every(id => id === 42));
  assert.deepEqual(Object.keys(result).sort(), ["client", "filled", "id", "request", "type"]);
  assert.deepEqual(result.filled, ["password"]);
});

for (const index of [0, 1]) {
  test("rechaza un cambio de documento aunque el origen siga igual, marco " + index, async () => {
    const b = browser();
    const { frames: [top, frame] } = await b.request("agent-probe");
    b.frames[index].document = "reloaded";
    const result = await b.request("agent-write", { top, frame, password: "fixture" });
    assert.equal(result.filled, undefined);
    assert.deepEqual(b.writes, []);
  });
}

test("la escritura que se reanuda después del plazo no llega al formulario", async () => {
  let clock = 0;
  const b = browser(() => clock);
  const { frames: [top, frame] } = await b.request("agent-probe");
  const pending = b.request("agent-write", { top, frame, password: "fixture" });
  clock += 16000;
  assert.equal((await pending).error, "timeout");
  assert.deepEqual(b.writes, []);
});

test("el formulario rechaza un mensaje vencido incluso si el fondo ya lo envió", () => {
  let receive, writes = 0, clock = 0, focusDelay = 0;
  const window = { addEventListener() {}, origin: "https://example.test" };
  window.top = window;
  class Input {
    type = "password";
    isConnected = true;
    getRootNode() { return document; }
    getBoundingClientRect() { return { width: 120, height: 24 }; }
    set value(_) { writes++; }
    dispatchEvent() {}
    focus() { clock += focusDelay; }
  }
  const input = new Input();
  const document = { addEventListener() {}, querySelectorAll: () => [input] };
  const runtime = { onMessage: { addListener(fn) { receive = fn; } }, sendMessage: async () => ({}) };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../../Extension/src/content.js"), "utf8"), {
    window, self: window, document, chrome: { runtime }, crypto, Date: { now: () => clock },
    HTMLInputElement: Input, HTMLTextAreaElement: class {}, Event, getComputedStyle: () => ({}),
  });
  const send = (message) => {
    let reply;
    receive(message, {}, value => { reply = value; });
    return reply;
  };
  const { origin, document: id } = send({ type: "hush-agent-probe" });
  const message = { type: "hush-agent-write", origin, document: id, password: "fixture", deadline: 10000 };
  clock = 10000;
  assert.equal(send(message).error, "timeout");
  assert.equal(writes, 0);
  focusDelay = 10000;
  assert.equal(send({ ...message, deadline: 20000 }).error, "timeout");
  assert.equal(writes, 0);
  focusDelay = 0;
  assert.equal(send({ ...message, deadline: clock + 10000 }).filled[0], "password");
  assert.equal(writes, 1);
});
