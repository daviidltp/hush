// Relleno pedido por un agente (hush_fill) en Extension/src/background.js: node --test Tests/Extension
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const source = fs.readFileSync(path.join(__dirname, "../../Extension/src/background.js"), "utf8");

/// Carga background.js con un navegador falso: una pestaña con sus marcos y una app Hush que solo da la
/// contraseña si la dirección pedida es de `site`.
function browser({ tab, frames, site }) {
  const sent = [];
  const asked = [];
  let results = null;
  const done = new Promise((resolve) => (results = resolve));
  const port = {
    onMessage: { addListener: (fn) => (port.receive = fn) },
    onDisconnect: { addListener: () => {} },
    postMessage(message) {
      if (message.type === "agent-fill-result") return results(message.result);
      if (message.type !== "fill") return;
      asked.push(message.url);
      const ok = new URL(message.url).hostname.endsWith(site);
      setTimeout(() => port.receive(ok ? { id: message.id, user: "yo@example.com", password: "secreta" } : { id: message.id, error: "wrong-site" }));
    },
  };
  const chrome = {
    runtime: { id: "hush", connectNative: () => port, onMessage: { addListener: () => {} }, getURL: (p) => `chrome-extension://hush/${p}` },
    alarms: { create() {}, onAlarm: { addListener() {} } },
    storage: { local: { get: async () => ({ client: "abc" }), set: async () => {}, remove: async () => {} } },
    commands: { onCommand: { addListener() {} } },
    tabs: {
      query: async () => [tab],
      get: async () => tab,
      onUpdated: { addListener() {} },
      onRemoved: { addListener() {} },
      async sendMessage(_tabId, message, { frameId }) {
        const frame = frames.find((f) => f.frameId === frameId);
        if (message.type === "hush-probe") return { field: frame.field };
        sent.push({ frameId, ...message });
        return { filled: frame.field && message.origin === new URL(frame.url).origin };
      },
    },
    scripting: {
      executeScript: async () => frames.map((f) => ({ frameId: f.frameId, result: f.url })),
      getRegisteredContentScripts: async () => [], registerContentScripts: async () => {}, unregisterContentScripts: async () => {},
    },
  };
  const context = { chrome, URL, setTimeout, clearTimeout, crypto, console, fetch: async () => ({}) };
  context.globalThis = context;
  vm.runInNewContext(source.replace("__HOST__", "test"), context);
  // Hush pide el relleno por la conexión con la app, como en el navegador.
  context.connect();
  port.receive({ push: "agent-fill", request: "r1", uuid: "u1", vault: "/v.kdbx" });
  return { done, sent, asked };
}

const appStoreConnect = { id: 1, url: "https://appstoreconnect.apple.com/login", active: true };

test("rellena el formulario de un iframe de la web de la cuenta (App Store Connect)", async () => {
  const { done, sent, asked } = browser({
    tab: appStoreConnect,
    site: "idmsa.apple.com",
    frames: [
      { frameId: 0, url: appStoreConnect.url, field: false },
      { frameId: 7, url: "https://idmsa.apple.com/appleauth/auth/signin?widgetKey=x", field: true },
    ],
  });
  const result = await done;
  assert.equal(result.ok, true);
  assert.deepEqual(asked, ["https://idmsa.apple.com/appleauth/auth/signin?widgetKey=x"]);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].frameId, 7);
  assert.equal(sent[0].origin, "https://idmsa.apple.com");
});

test("un iframe de otra web con formulario no recibe la contraseña", async () => {
  const { done, sent } = browser({
    tab: { id: 2, url: "https://example.com/", active: true },
    site: "idmsa.apple.com",
    frames: [
      { frameId: 0, url: "https://example.com/", field: false },
      { frameId: 3, url: "https://evil.example.net/login", field: true },
    ],
  });
  const result = await done;
  assert.equal(result.ok, undefined);
  assert.equal(result.error, "no-page");
  assert.deepEqual(sent, []);
});

test("la página principal sigue teniendo prioridad", async () => {
  const { done, sent } = browser({
    tab: { id: 3, url: "https://github.com/login", active: true },
    site: "github.com",
    frames: [
      { frameId: 0, url: "https://github.com/login", field: true },
      { frameId: 4, url: "https://github.com/embed", field: true },
    ],
  });
  assert.equal((await done).ok, true);
  assert.deepEqual(sent.map((m) => m.frameId), [0]);
});

test("en la web de la cuenta sin formulario a la vista, avisa de que falta el campo", async () => {
  const { done } = browser({
    tab: { id: 4, url: "https://github.com/", active: true },
    site: "github.com",
    frames: [{ frameId: 0, url: "https://github.com/", field: false }],
  });
  assert.equal((await done).error, "no-field");
});
