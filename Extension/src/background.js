// Hush: habla con la app (mensajería nativa) y reparte las respuestas a la página y a la ventanita.
// Las contraseñas no se guardan nunca en la extensión: se piden a Hush justo al rellenar.
const api = globalThis.browser ?? globalThis.chrome;
const HOST = "__HOST__";

let port = null;
let nextId = 1;
const pending = new Map();

function connect() {
  port = api.runtime.connectNative(HOST);
  port.onMessage.addListener((message) => {
    if (!message.error) retryDelay = 2000;
    // Hush pide rellenar en nombre de un agente (Claude Code, Codex…): ver agentFill.
    if (message.push === "agent-fill") {
      agentFill(message);
      return;
    }
    const waiting = pending.get(message.id);
    if (waiting) {
      pending.delete(message.id);
      waiting(message);
    } else if (message.error === "offline") {
      failAll("offline");
    }
  });
  port.onDisconnect.addListener(() => {
    port = null;
    failAll("offline");
    scheduleReconnect();
  });
}

// Con la conexión abierta, Hush puede pedir un relleno en nombre de un agente (hush_fill). Si se cae (Hush se ha
// reiniciado o cerrado), se reintenta cada vez más espaciado, sin abrir Hush si está cerrada («_reconnect»).
let retryDelay = 2000;
let retryTimer = null;

function scheduleReconnect() {
  if (retryTimer) return;
  retryTimer = setTimeout(() => {
    retryTimer = null;
    retryDelay = Math.min(retryDelay * 2, 60000);
    reconnect();
  }, retryDelay);
}

async function reconnect() {
  if (port) return;
  try {
    connect();
    port.postMessage({ type: "_reconnect", client: await clientId() });
  } catch {
    port = null;
    scheduleReconnect();
  }
}

// El navegador duerme la extensión cuando se queda sin conexión un rato (y con ella los reintentos): una alarma
// la despierta cada minuto para volver a conectar.
api.alarms?.create("hush-reconnect", { periodInMinutes: 1 });
api.alarms?.onAlarm.addListener((alarm) => {
  if (alarm.name === "hush-reconnect") reconnect();
});

function failAll(error) {
  for (const resolve of pending.values()) resolve({ error });
  pending.clear();
}

async function clientId() {
  const stored = await api.storage.local.get("client");
  if (stored.client) return stored.client;
  const bytes = crypto.getRandomValues(new Uint8Array(24));
  const client = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  await api.storage.local.set({ client });
  return client;
}

/// Mismo código que enseña Hush al pedir permiso.
async function pairingCode() {
  const hex = (await clientId()).toUpperCase();
  return `${hex.slice(0, 4)}-${hex.slice(4, 8)}`;
}

async function call(type, payload = {}, timeout = 10000) {
  const client = await clientId();
  if (!port) {
    try {
      connect();
    } catch {
      return { error: "offline" };
    }
  }
  const id = nextId++;
  return new Promise((resolve) => {
    pending.set(id, resolve);
    try {
      port.postMessage({ id, client, type, ...payload });
    } catch {
      pending.delete(id);
      port = null;
      resolve({ error: "offline" });
      return;
    }
    setTimeout(() => {
      if (pending.delete(id)) resolve({ error: "timeout" });
    }, timeout);
  });
}

/// Favicon de la pestaña como data: URL, para el menú del campo. Sale de la caché del navegador (ya lo cargó para
/// la pestaña), sin cookies, y la web no puede detectar la extensión por sus archivos.
const iconCache = new Map();
async function siteIcon(tab) {
  const source = tab?.favIconUrl;
  if (!source || !/^(https:|data:image\/)/.test(source)) return null;
  if (iconCache.has(source)) return iconCache.get(source);
  let icon = null;
  try {
    const response = await fetch(source, { cache: "force-cache", credentials: "omit" });
    const type = response.headers.get("content-type") || "";
    const bytes = new Uint8Array(await response.arrayBuffer());
    if (response.ok && (type.startsWith("image/") || source.startsWith("data:")) && bytes.length < 65536) {
      let binary = "";
      for (let i = 0; i < bytes.length; i += 8192) binary += String.fromCharCode(...bytes.subarray(i, i + 8192));
      icon = `data:${type.split(";")[0] || "image/png"};base64,${btoa(binary)}`;
    }
  } catch {}
  if (iconCache.size > 50) iconCache.clear();
  iconCache.set(source, icon);
  return icon;
}

async function activeTab() {
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  return tab;
}

/// Envía usuario y contraseña a un marco de la pestaña (el principal si no se dice otro).
/// La contraseña va atada al origen de la web autorizada: si la pestaña navega mientras Hush responde,
/// la página nueva no la acepta (content.js compara su origen) y aquí tampoco se envía.
/// En un marco incrustado, Hush comprueba la dirección del marco, no la de la pestaña.
async function fillTab(tab, entry, explicit, frame = { frameId: 0, url: tab.url }) {
  let origin;
  try {
    origin = new URL(frame.url).origin;
  } catch {
    return { error: "no-page" };
  }
  const reply = await call("fill", { uuid: entry.uuid, vault: entry.vault, url: frame.url, explicit });
  if (reply.error || reply.locked) return reply;
  if (frame.frameId === 0) {
    const now = await api.tabs.get(tab.id).catch(() => null);
    if (!now?.url || new URL(now.url).origin !== origin) return { error: "no-page" };
  }
  let answer;
  try {
    answer = await api.tabs.sendMessage(tab.id, { type: "hush-fill", origin, user: reply.user, password: reply.password }, { frameId: frame.frameId });
  } catch {
    return { error: "no-page" };
  }
  return { ok: true, filled: answer?.filled === true || (frame.frameId === 0 && answer?.filled !== false), totpCopied: !!reply.totpCopied };
}

/// Marcos de la pestaña con un campo de inicio de sesión a la vista, el principal primero. Muchas webs ponen el
/// formulario en un iframe de otra dirección (App Store Connect lo carga de idmsa.apple.com).
async function loginFrames(tab) {
  let frames;
  try {
    const results = await api.scripting.executeScript({ target: { tabId: tab.id, allFrames: true }, func: () => location.href });
    frames = results.map((result) => ({ frameId: result.frameId, url: result.result }));
  } catch {
    frames = [{ frameId: 0, url: tab.url }];
  }
  frames = frames.filter((frame) => typeof frame.url === "string" && /^https?:/.test(frame.url));
  frames.sort((a, b) => (a.frameId !== 0) - (b.frameId !== 0));
  const found = [];
  for (const frame of frames) {
    const answer = await api.tabs.sendMessage(tab.id, { type: "hush-probe" }, { frameId: frame.frameId }).catch(() => null);
    if (answer?.field) found.push(frame);
  }
  return found;
}

/// Un agente ha pedido a Hush rellenar una cuenta (herramienta hush_fill). La contraseña va de Hush a la página
/// como al rellenar tú, y al agente solo se le dice si ha ido bien. Se busca una pestaña abierta de esa web,
/// empezando por la que se ve en cada ventana, y en ella el marco con el formulario (la página o un iframe).
/// Hush comprueba la web de cada marco igual que siempre (explicit: false): solo se rellena un marco cuya
/// dirección coincide con la de la cuenta, nunca un iframe de otra web.
async function agentFill({ request, uuid, vault }) {
  let result = { error: "no-page" };
  const note = (reply, tab) => {
    if (reply.ok) result = { error: "no-field", url: tab.url };
    else if (reply.locked) result = { error: "locked" };
    else if (reply.error !== "wrong-site" && reply.error !== "no-page" && result.error === "no-page") result = { error: reply.error };
  };
  try {
    const tabs = (await api.tabs.query({})).filter((tab) => /^https?:/.test(tab.url || ""));
    tabs.sort((a, b) => (b.active - a.active) || ((b.lastAccessed || 0) - (a.lastAccessed || 0)));
    search: for (const tab of tabs) {
      const frames = await loginFrames(tab);
      for (const frame of frames) {
        const reply = await fillTab(tab, { uuid, vault }, false, frame);
        if (reply.ok && reply.filled) {
          result = { ok: true, url: tab.url };
          break search;
        }
        note(reply, tab);
        if (reply.locked) break search;
      }
      // Sin formulario a la vista en ningún marco: se pregunta por la página para saber si es la web de la cuenta
      // (y decir al agente que vaya al formulario) o es otra.
      if (!frames.some((frame) => frame.frameId === 0)) note(await fillTab(tab, { uuid, vault }, false), tab);
      if (result.error === "locked") break;
    }
  } catch {
    result = { error: "failed" };
  }
  call("agent-fill-result", { request, result });
}

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  // Solo esta extensión.
  if (sender.id !== api.runtime.id) return false;
  handle(message, sender).then(sendResponse, () => sendResponse({ error: "failed" }));
  return true;
});

async function handle(message, sender) {
  // Las páginas de la propia extensión (la ventanita) tienen su dirección; el resto son webs.
  const fromPage = !(sender.url || "").startsWith(api.runtime.getURL(""));
  if (fromPage) {
    // La página solo puede pedir lo de su propia web; la dirección la pone el navegador, no la página.
    const url = sender.url || sender.tab.url;
    // En las webs desactivadas (Ajustes → Navegadores en Hush) la página no recibe nada: ni cuentas, ni relleno,
    // ni guardar, ni claves de acceso (page.js vuelve a las del Mac o del navegador).
    // También en los marcos incrustados de una web desactivada.
    if ((await disabledOn(url)) || (sender.tab?.url && sender.tab.url !== url && (await disabledOn(sender.tab.url)))) {
      if (message.type === "list") return { entries: [] };
      if (message.type === "save-enabled") return { enabled: false };
      return { error: "disabled" };
    }
    switch (message.type) {
      // Para saber si la web está desactivada (contesta «disabled» arriba).
      case "site-check":
        return { ok: true };
      case "list": {
        const reply = await call("list", { url });
        // El favicon de la pestaña para el menú del campo (solo en la página principal: un iframe es otra web).
        // Sin esperar más de 300 ms: si tarda, la lista sale con la inicial de cada cuenta.
        if (reply.entries?.length && sender.frameId === 0) {
          reply.icon = await Promise.race([siteIcon(sender.tab), new Promise((resolve) => setTimeout(() => resolve(null), 300))]);
        }
        return reply;
      }
      case "fill":
        return call("fill", { uuid: message.uuid, vault: message.vault, url, explicit: false });
      // Tarjetas e identidades para los formularios de pago y de datos personales.
      case "card-frame":
        if (sender.frameId !== 0 && formAllowed("card", sender, url)) rememberCardFrame(sender, url);
        return { ok: true };
      case "forms-list": {
        if (!formAllowed(message.kind, sender, url)) return { error: "bad-request" };
        if (message.kind === "card" && sender.frameId !== 0) rememberCardFrame(sender, url);
        return call(message.kind === "card" ? "cards" : "identities");
      }
      case "forms-fill":
        if (!formAllowed(message.kind, sender, url)) return { error: "bad-request" };
        return fillForm(message, sender, url);
      case "unlock":
        return call("unlock");
      // ⇧⌘L pulsado en la página: el navegador no siempre asigna el atajo (si otra extensión lo usa o si
      // Hush se instaló antes de tenerlo), así que content.js también lo escucha. Siempre en la pestaña que lo envía.
      case "autofill":
        // Solo desde la página principal: un iframe de otra web no puede pedir rellenar la de arriba.
        return sender.tab && sender.frameId === 0 ? autofill(sender.tab) : { error: "bad-request" };
      case "passkey-create":
      case "passkey-get": {
        // Solo la página principal. El origen sale de la dirección que da el navegador, no de la página.
        if (sender.frameId !== 0) return { error: "bad-request" };
        let origin;
        try {
          origin = new URL(url).origin;
        } catch {
          return { error: "bad-request" };
        }
        // Hasta dos minutos: Hush espera a que confirmes (o a que desbloquees la base).
        return call(message.type, { origin, options: message.options ?? {} }, 125000);
      }
      case "save-enabled":
      case "save-capture":
      case "save-user":
      case "save-offer":
      case "save-recheck":
      case "save-unlock":
      case "save-commit":
      case "save-done":
        return handleSave(message, sender, url);
      default:
        return { error: "bad-request" };
    }
  }

  // Desde la ventanita de la extensión.
  switch (message.type) {
    case "state": {
      syncPasskeys(true);
      const tab = await activeTab();
      const status = await call("status");
      return { ...status, code: await pairingCode(), url: tab?.url ?? "" };
    }
    case "pair":
      return call("pair", {}, 120000);
    // «Desactivar en esta web»: siempre la pestaña activa.
    case "site": {
      const tab = await activeTab();
      if (!tab?.url || !/^https?:/.test(tab.url)) return { site: null };
      return call("site-settings", { url: tab.url });
    }
    case "site-disable": {
      const tab = await activeTab();
      if (!tab?.url || !/^https?:/.test(tab.url)) return { error: "no-page" };
      const reply = await call("site-disable", { url: tab.url, disabled: message.disabled === true });
      offerCache.clear();
      return reply;
    }
    case "unlock":
      return call("unlock");
    case "list": {
      const tab = await activeTab();
      return tab?.url ? call("list", { url: tab.url }) : { entries: [] };
    }
    case "search":
      return call("search", { query: message.query });
    case "all":
      return call("all");
    // Solo la ventanita: ver la contraseña al pulsar el ojo y el generador.
    case "reveal":
      return call("reveal", { uuid: message.entry.uuid, vault: message.entry.vault });
    case "generate":
    case "copy-generated":
      return call(message.type);
    case "fill": {
      const tab = await activeTab();
      if (!tab) return { error: "no-page" };
      if (await disabledOn(tab.url)) return { error: "disabled" };
      return fillTab(tab, message.entry, true);
    }
    case "copy": {
      const tab = await activeTab();
      return call("copy", { uuid: message.entry.uuid, vault: message.entry.vault, field: message.field, name: message.name, url: tab?.url ?? "", explicit: true });
    }
    default:
      return { error: "bad-request" };
  }
}

// ⇧⌘L: rellena con la entrada de esta web que usaste la última vez.
async function autofill(tab) {
  if (!tab?.url) return { error: "no-page" };
  if (await disabledOn(tab.url)) return { error: "disabled" };
  const reply = await call("list", { url: tab.url });
  if (reply.locked) {
    call("unlock");
    return { locked: true };
  }
  const entry = reply.entries?.[0];
  return entry ? fillTab(tab, entry, false) : { error: "no-entry" };
}

// ---------- Claves de acceso (passkeys) ----------
// Por defecto Hush no toca navigator.credentials: las passkeys las da el Mac (o el navegador).
// Solo si activas «Guardar y usar claves de acceso con Hush» en Hush se inyectan page.js y relay.js.
const PASSKEY_SCRIPTS = [
  { id: "hush-passkey-page", js: ["page.js"], world: "MAIN" },
  { id: "hush-passkey-relay", js: ["relay.js"] },
].map((script) => ({ ...script, matches: ["https://*/*", "http://localhost/*"], runAt: "document_start", persistAcrossSessions: false }));
const PASSKEY_TTL = 30 * 1000;
let passkeyCheck = { until: 0, running: null };

async function syncPasskeys(force = false) {
  if (!force && passkeyCheck.until > Date.now()) return;
  if (passkeyCheck.running) return passkeyCheck.running;
  passkeyCheck.running = (async () => {
    // Sin respuesta clara de Hush (cerrada, sin conectar o versión antigua), apagadas.
    const reply = await call("passkey-settings");
    const enabled = reply.enabled === true;
    const ids = PASSKEY_SCRIPTS.map((script) => script.id);
    const registered = (await api.scripting.getRegisteredContentScripts({ ids }).catch(() => [])).length === ids.length;
    if (enabled && !registered) {
      await api.scripting.unregisterContentScripts({ ids }).catch(() => {});
      await api.scripting.registerContentScripts(PASSKEY_SCRIPTS).catch(() => {});
    } else if (!enabled) {
      await api.scripting.unregisterContentScripts({ ids }).catch(() => {});
    }
    passkeyCheck.until = Date.now() + PASSKEY_TTL;
  })().finally(() => {
    passkeyCheck.running = null;
  });
  return passkeyCheck.running;
}

syncPasskeys(true); // también abre la conexión con Hush
api.runtime.onStartup?.addListener(() => syncPasskeys(true));
api.runtime.onInstalled?.addListener(() => syncPasskeys(true));
// Al cambiar el ajuste en Hush, se nota en la siguiente web que cargues (como mucho 30 s después).
api.tabs.onUpdated.addListener((_tabId, change) => {
  if (change.status === "loading") syncPasskeys();
});

api.commands.onCommand.addListener(async (command) => {
  if (command === "autofill") autofill(await activeTab());
});

// ---------- Guardar lo que escribes al entrar o registrarte ----------
// La contraseña solo vive en memoria (nunca en storage) hasta que guardas o cierras el panel, y como mucho unos minutos.
// El panel se enseña en la página principal de la pestaña, también tras la navegación que suele seguir al entrar,
// pero solo si sigue siendo el mismo sitio.

const OFFER_TTL = 3 * 60 * 1000;
const USER_TTL = 10 * 60 * 1000;
const offers = new Map(); // pestaña → { id, site, url, user, password, check, expires }
const tabUsers = new Map(); // pestaña → { site, user, expires } (primer paso de un inicio de sesión en varias páginas)
const sites = new Map(); // host → dominio registrable (lo calcula Hush con la Public Suffix List)

async function siteOf(url) {
  let host;
  try {
    const parsed = new URL(url);
    if (!/^https?:$/.test(parsed.protocol)) return null;
    host = parsed.hostname;
  } catch {
    return null;
  }
  if (sites.has(host)) return sites.get(host);
  const reply = await call("site", { url });
  if (!reply.site) return null;
  sites.set(host, reply.site);
  return reply.site;
}

const hostKey = (url) => {
  try {
    return new URL(url).hostname.replace(/^www\./, "");
  } catch {
    return "";
  }
};

// ¿Se ofrece guardar en esta web? Lo decide Hush (su ajuste y su lista de «No preguntar»); aquí solo se
// recuerda unos segundos en memoria para no preguntar a cada página. Sin Hush, no se captura nada.
const SETTINGS_TTL = 10 * 1000;
const offerCache = new Map(); // host → { enabled, until }

async function offersToSave(url) {
  const host = hostKey(url);
  if (!host || !/^https?:/.test(url)) return false;
  const cached = offerCache.get(host);
  if (cached && cached.until > Date.now()) return cached.enabled;
  const reply = await call("save-settings", { url });
  const enabled = reply.enabled === true;
  if (!reply.error) offerCache.set(host, { enabled, until: Date.now() + SETTINGS_TTL });
  return enabled;
}

// ¿Está Hush desactivado en esta web? Lo decide Hush (Ajustes → Navegadores) y se pregunta cada vez, así un cambio
// se nota al recargar. Si Hush no contesta o es una versión que no lo conoce, no está desactivado.
async function disabledOn(url) {
  if (!hostKey(url) || !/^https?:/.test(url)) return false;
  return (await call("site-settings", { url })).disabled === true;
}

// Versiones anteriores guardaban «No preguntar» en la extensión; ahora vive en Hush.
api.storage.local.remove("neverSave").catch(() => {});

const captureGeneration = new Map();

function forgetOffer(tabId) {
  const offer = offers.get(tabId);
  if (offer) offer.password = "";
  offers.delete(tabId);
}

/// Se borra a los pocos minutos; mientras usas el panel (desbloquear, guardar) se alarga.
function expireLater(tabId, offer) {
  setTimeout(() => {
    if (offers.get(tabId) !== offer) return;
    if (offer.expires > Date.now()) expireLater(tabId, offer);
    else forgetOffer(tabId);
  }, Math.max(1000, offer.expires - Date.now()));
}

/// Oferta de la pestaña, si la página que pregunta es la principal y del mismo sitio.
/// Al usar el panel (desbloquear, guardar) se alarga su vida; solo por cargar páginas, no.
async function liveOffer(tabId, sender, url, extend = true) {
  const offer = offers.get(tabId);
  if (sender.frameId !== 0 || !offer || (await siteOf(url)) !== offer.site) return null;
  if (extend) offer.expires = Date.now() + OFFER_TTL;
  return offer;
}

async function handleSave(message, sender, url) {
  const tabId = sender.tab?.id;
  if (tabId == null) return { error: "bad-request" };
  const text = (value, limit) => (typeof value === "string" ? value.slice(0, limit) : "");

  switch (message.type) {
    case "save-enabled":
      return { enabled: await offersToSave(url) };

    case "save-user": {
      if (!(await offersToSave(url))) return { ok: false };
      const user = text(message.user, 1024).trim();
      const site = user && (await siteOf(url));
      if (site) tabUsers.set(tabId, { site, user, expires: Date.now() + USER_TTL });
      return { ok: true };
    }

    case "save-capture": {
      // Capturas seguidas en la misma pestaña: solo cuenta la última (las respuestas pueden llegar desordenadas).
      const generation = (captureGeneration.get(tabId) ?? 0) + 1;
      captureGeneration.set(tabId, generation);
      const latest = () => captureGeneration.get(tabId) === generation;
      const password = text(message.password, 4096);
      if (!password || !/^https?:/.test(url)) return { ok: false };
      if (!(await offersToSave(url))) return { ok: false };
      let user = text(message.user, 1024).trim();
      const previous = text(message.previous, 4096);
      const site = await siteOf(url);
      if (!site || !latest()) return { ok: false };
      const remembered = tabUsers.get(tabId);
      if (!user && remembered && remembered.expires > Date.now() && remembered.site === site) user = remembered.user;
      const pending = offers.get(tabId);
      if (pending && pending.site === site && pending.user === user && pending.password === password) return { ok: true };
      const check = await call("save-check", { url, user, password, previous });
      if (!latest()) return { ok: false };
      if (check.known && offers.get(tabId)?.site === site) {
        // Lo que acabas de escribir ya está en Hush: una oferta anterior de esta web (p. ej. una contraseña
        // equivocada justo antes) ya no vale. Se retira y la página quita su panel.
        forgetOffer(tabId);
        api.tabs.sendMessage(tabId, { type: "hush-save-offer" }, { frameId: 0 }).catch(() => {});
      }
      // Sin Hush, sin emparejar o ya guardada: nada que ofrecer.
      if (check.error || check.known || check.disabled) return { ok: false };
      forgetOffer(tabId);
      tabUsers.delete(tabId);
      const offer = { id: crypto.randomUUID(), site: check.site || site, url, user, password, previous, check, expires: Date.now() + OFFER_TTL };
      offers.set(tabId, offer);
      expireLater(tabId, offer);
      // Aviso a la página principal (si la web navega, la página nueva lo pide al cargar).
      api.tabs.sendMessage(tabId, { type: "hush-save-offer" }, { frameId: 0 }).catch(() => {});
      return { ok: true };
    }

    case "save-offer": {
      // Solo en una página del mismo sitio en el que escribiste la contraseña.
      const offer = await liveOffer(tabId, sender, url, false);
      if (!offer) return null;
      const { check } = offer;
      // Entra deslizándose la primera vez. Si la web navega justo después de entrar (lo normal), la página
      // anterior apenas lo llegó a enseñar: en la nueva también se desliza. Si reaparece más tarde, con un fundido.
      offer.shownAt ??= Date.now();
      const animate = Date.now() - offer.shownAt < 1500 ? "slide" : "fade";
      // El logo: el de Hush (de la cuenta o de la web) y, si falta, el de la pestaña.
      const icon = typeof check.icon === "string" && check.icon.startsWith("data:image/") ? check.icon
        : await Promise.race([siteIcon(sender.tab), new Promise((resolve) => setTimeout(() => resolve(null), 300))]);
      return {
        id: offer.id, animate, user: offer.user, password: offer.password, title: check.title, web: check.web,
        icon, locked: !!check.locked, update: check.update ?? null, choices: check.choices ?? null, groups: check.groups ?? [], vaultName: check.vaultName ?? "",
      };
    }

    case "save-recheck": {
      const live = await liveOffer(tabId, sender, url);
      if (!live) return { error: "expired" };
      const reply = await call("save-check", { url, user: text(message.user, 1024).trim(), password: text(message.password, 4096), previous: live.previous || "" });
      if (reply.locked) return { error: "locked" };
      return reply;
    }

    case "save-unlock":
      if (!(await liveOffer(tabId, sender, url))) return { error: "expired" };
      return call("save-unlock", {}, 130000);

    case "save-commit": {
      if (!(await liveOffer(tabId, sender, url))) return { error: "expired" };
      // La dirección es la de la página (la da el navegador); Hush comprueba que la web es de ese mismo sitio.
      const reply = await call("save-login", {
        url,
        password: text(message.password, 4096),
        title: text(message.title, 1024),
        user: text(message.user, 1024),
        web: text(message.web, 1024),
        notes: text(message.notes, 65536),
        group: message.group ? text(message.group, 64) : undefined,
        uuid: message.uuid ? text(message.uuid, 64) : undefined,
        vault: message.vault ? text(message.vault, 4096) : undefined,
      }, 60000);
      if (reply.ok) forgetOffer(tabId);
      return reply;
    }

    case "save-done": {
      const offer = offers.get(tabId);
      if (offer && offer.id === message.id) forgetOffer(tabId);
      if (message.never) {
        offerCache.delete(hostKey(url));
        return call("save-never", { url });
      }
      return { ok: true };
    }
  }
  return { error: "bad-request" };
}

api.tabs.onRemoved.addListener((tabId) => {
  cardFrames.delete(tabId);
  forgetOffer(tabId);
  tabUsers.delete(tabId);
  captureGeneration.delete(tabId);
});

// ---------- Tarjetas e identidades ----------
// La dirección de cada marco la da el navegador (sender.url), no la página.
// - Identidades: solo la página principal.
// - Tarjetas: nunca sin cifrar; en la página principal o en el marco de una pasarela de pago reconocible
//   (Stripe, Adyen, Redsys…) dentro de una página también cifrada. El número y el CVV solo salen al elegir la tarjeta.

const PAYMENT_HOSTS = ["stripe.com", "stripecdn.com", "adyen.com", "adyenpayments.com", "braintreegateway.com", "braintree-api.com",
  "checkout.com", "redsys.es", "paypal.com", "squareup.com", "squarecdn.com", "mollie.com", "recurly.com", "worldpay.com", "klarna.com"];
const cardFrames = new Map(); // pestaña → Map(marco → origen) de las pasarelas con campos de tarjeta

function parsed(url) {
  try { return new URL(url); } catch { return null; }
}

function isPaymentFrame(url) {
  const page = parsed(url);
  if (page?.protocol !== "https:") return false;
  const host = page.hostname.toLowerCase();
  return PAYMENT_HOSTS.some((h) => host === h || host.endsWith("." + h));
}

function formAllowed(kind, sender, url) {
  if (!sender.tab) return false;
  if (kind === "identity") return sender.frameId === 0;
  if (kind !== "card") return false;
  const top = parsed(sender.tab.url);
  if (top?.protocol !== "https:") return false;
  return sender.frameId === 0 ? parsed(url)?.protocol === "https:" : isPaymentFrame(url);
}

function rememberCardFrame(sender, url) {
  const frames = cardFrames.get(sender.tab.id) ?? new Map();
  frames.set(sender.frameId, parsed(url).origin);
  cardFrames.set(sender.tab.id, frames);
}

async function fillForm(message, sender, url) {
  const kind = message.kind;
  const tab = sender.tab;
  // Para la tarjeta, Hush comprueba la dirección de la página principal (https); para la identidad es la misma.
  const reply = await call(kind === "card" ? "fill-card" : "fill-identity", { uuid: message.uuid, vault: message.vault, url: tab.url });
  if (!reply.values || kind !== "card") return reply;
  // La tarjeta también va a los otros marcos de pago de la pestaña y a la página (el titular suele estar en ella),
  // cada uno atado a su origen: si un marco ha navegado entretanto, no la acepta.
  const targets = new Map(cardFrames.get(tab.id) ?? []);
  const top = parsed(tab.url);
  if (top) targets.set(0, top.origin);
  targets.delete(sender.frameId);
  for (const [frameId, origin] of targets) {
    api.tabs.sendMessage(tab.id, { type: "hush-fill-form", kind: "card", origin, values: reply.values }, { frameId }).catch(() => {});
  }
  return reply;
}

// Al cargar otra página en la pestaña, sus marcos de pago ya no valen.
api.tabs.onUpdated.addListener((tabId, change) => {
  if (change.status === "loading") cardFrames.delete(tabId);
});
