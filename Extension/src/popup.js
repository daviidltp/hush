// Ventanita de la extensión: sugerencias para esta web, todas las cuentas, vista de cada cuenta y generador.
// Las contraseñas no se guardan aquí: se piden a Hush al rellenar, copiar o pulsar el ojo, y se olvidan al salir.
const api = globalThis.browser ?? globalThis.chrome;
const view = document.getElementById("view");
const count = document.getElementById("count");
const tabs = document.getElementById("tabs");
const toast = document.getElementById("toast");

// Iconos (trazos simples, mismo color que el texto).
const svg = (body, size = 16) =>
  `<svg viewBox="0 0 16 16" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">${body}</svg>`;
const ICONS = {
  copy: svg('<rect x="5.5" y="5.5" width="8" height="8.5" rx="2"/><path d="M10.5 3.5V3a1.5 1.5 0 0 0-1.5-1.5H4A1.5 1.5 0 0 0 2.5 3v6A1.5 1.5 0 0 0 4 10.5h1"/>'),
  user: svg('<circle cx="8" cy="5.5" r="2.75"/><path d="M2.75 14c.6-2.6 2.7-4 5.25-4s4.65 1.4 5.25 4"/>', 14),
  key: svg('<circle cx="5.5" cy="8" r="3"/><path d="M8.5 8h6M12.5 8v2.5M14.5 8v2"/>', 14),
  code: svg('<circle cx="8" cy="8" r="6"/><path d="M8 4.75V8l2.25 1.5"/>', 14),
  eye: svg('<path d="M1.5 8S4 3.5 8 3.5 14.5 8 14.5 8 12 12.5 8 12.5 1.5 8 1.5 8Z"/><circle cx="8" cy="8" r="2"/>'),
  eyeOff: svg('<path d="M2 2l12 12M6.6 3.7A6.6 6.6 0 0 1 8 3.5c4 0 6.5 4.5 6.5 4.5a11 11 0 0 1-1.8 2.3M10.2 12.1a6 6 0 0 1-2.2.4c-4 0-6.5-4.5-6.5-4.5a11 11 0 0 1 2.6-3"/><path d="M6.6 6.6a2 2 0 0 0 2.8 2.8"/>'),
  back: svg('<path d="M10 3 5 8l5 5"/>', 18),
  chevron: svg('<path d="M4 10l4-4 4 4"/>', 12),
  vault: svg('<rect x="2" y="3" width="12" height="10" rx="2.5"/><circle cx="8" cy="8" r="2"/>', 14),
  folder: svg('<path d="M2 4.5A1.5 1.5 0 0 1 3.5 3h2.6l1.5 1.5h4.9A1.5 1.5 0 0 1 14 6v5.5a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.5Z"/>', 14),
};

const send = (message) => api.runtime.sendMessage(message).catch(() => ({ error: "offline" }));
const isMac = /Mac/i.test(navigator.platform);

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}

function iconButton(name, label) {
  const button = el("button", "icon");
  button.innerHTML = ICONS[name];
  button.title = label;
  button.setAttribute("aria-label", label);
  return button;
}

/// Logo de la web de la cuenta (lo manda Hush en las sugerencias) o, si no hay, la inicial.
function badge(entry) {
  const node = el("div", "badge", (entry.title || "?").trim().charAt(0).toUpperCase());
  if (entry.icon?.startsWith("data:image/")) {
    const img = document.createElement("img");
    img.alt = "";
    img.className = "logo";
    img.src = entry.icon;
    node.textContent = "";
    node.append(img);
    img.addEventListener("error", () => { node.textContent = (entry.title || "?").trim().charAt(0).toUpperCase(); });
  }
  return node;
}

let toastTimer;
function say(message, error) {
  toast.textContent = message;
  toast.className = "toast show" + (error ? " error" : "");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (toast.className = "toast" + (error ? " error" : "")), 2200);
}

const COPIED = { user: "Usuario copiado", password: "Contraseña copiada", totp: "Código copiado" };
// Solo confirma si Hush dice que ha copiado (si se ha bloqueado mientras tanto, no copia nada).
function copied(reply, message) {
  if (reply.ok) return say(message);
  say(reply.locked ? "Hush está bloqueada" : "No se ha podido copiar", true);
}

async function copy(entry, field, name) {
  copied(await send({ type: "copy", entry, field, name }), name ? `«${name}» copiado` : COPIED[field]);
}

async function fill(entry) {
  const reply = await send({ type: "fill", entry });
  if (reply.locked) return say("Hush está bloqueada", true);
  if (reply.error === "no-page") return say("En esta página no se puede rellenar", true);
  if (reply.error === "disabled") return say("Hush está desactivado en esta web", true);
  if (reply.error === "insecure-page") return say("Esta página no es segura (http)", true);
  if (reply.error) return say("No se ha podido rellenar", true);
  window.close();
}

// ---------- Menú de copiar ----------

let openMenu = null;
function closeMenu() {
  if (!openMenu) return;
  openMenu.anchor.classList.remove("open");
  openMenu.node.remove();
  openMenu = null;
}

function showCopyMenu(anchor, entry) {
  const reopen = openMenu?.anchor === anchor;
  closeMenu();
  if (reopen) return;
  const menu = el("div", "menu");
  menu.setAttribute("role", "menu");
  const options = [["user", "Copiar usuario"], ["password", "Copiar contraseña"]];
  if (entry.totp) options.push(["totp", "Copiar código 2FA"]);
  // Campos personalizados de la cuenta.
  for (const name of entry.fields || []) options.push(["custom", `Copiar ${name}`, name]);
  const icons = { user: "user", password: "key", totp: "code", custom: "copy" };
  for (const [field, label, name] of options) {
    const item = el("button");
    item.setAttribute("role", "menuitem");
    item.innerHTML = ICONS[icons[field]];
    item.append(el("span", null, label));
    item.addEventListener("click", (event) => {
      event.stopPropagation();
      closeMenu();
      copy(entry, field, name);
    });
    menu.append(item);
  }
  document.body.append(menu);
  // Bajo el botón y alineado a su derecha; si no cabe debajo, encima.
  const box = anchor.getBoundingClientRect();
  const height = menu.offsetHeight;
  // Donde haya más sitio; si aun así no cabe, se desplaza por dentro.
  const below = box.bottom + 4 + height <= window.innerHeight - 8 || window.innerHeight - box.bottom > box.top;
  const room = below ? window.innerHeight - box.bottom - 12 : box.top - 12;
  menu.style.maxHeight = `${room}px`;
  menu.style.top = `${below ? box.bottom + 4 : box.top - 4 - Math.min(height, room)}px`;
  menu.style.left = `${Math.max(8, box.right - menu.offsetWidth)}px`;
  anchor.classList.add("open");
  openMenu = { node: menu, anchor };
  menu.querySelector("button").focus();
}

document.addEventListener("click", (event) => {
  if (openMenu && !openMenu.node.contains(event.target)) closeMenu();
});

// ---------- Arranque y estados ----------

function stateView(title, body, buttonLabel, action, extra) {
  document.body.classList.remove("app");
  tabs.hidden = true;
  count.textContent = "";
  view.textContent = "";
  const box = el("div", "state");
  box.append(el("h2", null, title), el("p", null, body));
  if (extra) box.append(extra);
  if (buttonLabel) {
    const button = el("button", "button", buttonLabel);
    button.addEventListener("click", () => action(button));
    box.append(button);
  }
  view.append(box);
}

async function start() {
  const state = await send({ type: "state" });
  if (state.error === "offline" || state.error === "timeout") {
    stateView("No se puede hablar con Hush", "Abre Hush en el Mac. Si acabas de instalarla, ábrela una vez para que el navegador la encuentre.", "Reintentar", start);
  } else if (state.error === "unpaired") {
    stateView("Conecta el navegador", "Hush te pedirá permiso. Comprueba que el código coincide:", "Conectar con Hush", async (button) => {
      button.disabled = true;
      button.textContent = "Esperando a Hush…";
      const reply = await send({ type: "pair" });
      if (reply.paired) start();
      else stateView("No se ha conectado", "Has dicho que no en Hush, o se ha cerrado el aviso.", "Volver a intentarlo", start);
    }, el("div", "code", state.code));
  } else if (state.locked) {
    stateView("Hush está bloqueada", "Desbloquéala para ver tus contraseñas.", "Desbloquear Hush", async () => {
      await send({ type: "unlock" });
      window.close();
    });
  } else if (state.error) {
    stateView("Algo ha fallado", "Vuelve a abrir la extensión.", "Reintentar", start);
  } else {
    document.body.classList.add("app");
    tabs.hidden = false;
    showVault();
  }
}

for (const tab of tabs.querySelectorAll(".tab")) {
  tab.addEventListener("click", () => (tab.dataset.tab === "generator" ? showGenerator() : showVault()));
}

function selectTab(name) {
  for (const tab of tabs.querySelectorAll(".tab")) tab.classList.toggle("on", tab.dataset.tab === name);
}

// Atajos de la vista activa (se cambian al cambiar de vista).
let onKey = null;
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && openMenu) {
    event.preventDefault();
    const anchor = openMenu.anchor;
    closeMenu();
    anchor.focus();
    return;
  }
  onKey?.(event);
});

// ---------- Lista ----------

// Lo cargado se guarda para volver de la vista de una cuenta sin pedirlo otra vez.
const vault = { here: null, all: null, site: null, query: "", closed: new Set(), scroll: 0 };

async function showVault() {
  selectTab("vault");
  closeMenu();
  view.textContent = "";
  const search = el("input", "search");
  search.placeholder = "Buscar en Hush";
  search.value = vault.query;
  const content = el("div");
  view.append(search, content);

  let rows = [];
  let highlighted = 0;

  if (!vault.here) {
    const [here, all, site] = await Promise.all([send({ type: "list" }), send({ type: "all" }), send({ type: "site" })]);
    vault.here = here.entries || [];
    vault.all = all.entries || [];
    vault.site = site.site ? { name: site.site, disabled: site.disabled === true } : null;
  }
  count.textContent = `${vault.all.length} ${vault.all.length === 1 ? "elemento" : "elementos"}`;

  function section(key, title, n) {
    const head = el("button", "section" + (key ? "" : " static"));
    head.append(el("span", null, title));
    if (n != null) head.append(el("span", "n", String(n)));
    if (key) {
      const chevron = el("span", "chevron");
      chevron.innerHTML = ICONS.chevron;
      head.append(chevron);
      head.classList.toggle("closed", vault.closed.has(key));
      head.setAttribute("aria-expanded", String(!vault.closed.has(key)));
      head.addEventListener("click", () => {
        vault.closed.has(key) ? vault.closed.delete(key) : vault.closed.add(key);
        draw(lastGroups);
      });
    }
    return head;
  }

  function row(entry, suggested) {
    const item = el("div", "row");
    const text = el("div", "text");
    // Sugerencia de una web asociada: con la web en la que se guardó.
    text.append(el("div", "title", entry.title), el("div", "user", (entry.user || "Sin usuario") + (suggested && entry.via ? ` · ${entry.via}` : "")));
    item.append(badge(entry), text);
    if (suggested) {
      const fillButton = el("button", "pill", "Rellenar");
      fillButton.addEventListener("click", (event) => { event.stopPropagation(); fill(entry); });
      item.append(fillButton);
    }
    const copyButton = iconButton("copy", "Copiar");
    copyButton.setAttribute("aria-haspopup", "menu");
    copyButton.addEventListener("click", (event) => { event.stopPropagation(); showCopyMenu(copyButton, entry); });
    item.append(copyButton);
    item.title = "Ver cuenta";
    item.setAttribute("role", "button");
    item.tabIndex = 0;
    item.setAttribute("aria-label", `${entry.title}, ${entry.user || "sin usuario"}`);
    const open = () => {
      vault.scroll = view.scrollTop;
      showEntry(entry);
    };
    item.addEventListener("click", open);
    item.addEventListener("keydown", (event) => {
      if (event.target === item && (event.key === "Enter" || event.key === " ")) {
        event.preventDefault();
        open();
      }
    });
    return item;
  }

  let lastGroups = [];
  // Cada grupo: { key, title, entries, hint, suggested }. Sin key, no se pliega.
  function draw(groups) {
    lastGroups = groups;
    closeMenu();
    content.textContent = "";
    rows = [];
    for (const group of groups) {
      content.append(section(group.key, group.title, group.entries.length || (group.key === "all" ? 0 : null)));
      if (group.key && vault.closed.has(group.key)) continue;
      if (!group.entries.length) {
        content.append(el("div", group.hint ? "hint" : "empty", group.hint || `Nada coincide con «${search.value.trim()}»`));
        continue;
      }
      const list = el("div", "list");
      for (const entry of group.entries) {
        const node = row(entry, group.suggested);
        node.dataset.index = rows.length;
        rows.push({ entry, node });
        list.append(node);
      }
      content.append(list);
    }
    // Intro rellena la fila marcada: de entrada, solo una sugerencia de esta web o el primer resultado buscado.
    highlight(groups[0]?.pick && !vault.closed.has(groups[0].key) && groups[0].entries.length ? 0 : -1);
  }

  function highlight(index) {
    highlighted = index;
    rows.forEach((r, i) => r.node.classList.toggle("on", i === index));
    rows[index]?.node.scrollIntoView({ block: "nearest" });
  }

  function drawHome() {
    // Desactivado en esta web: sin sugerencias ni «Rellenar»; las cuentas se pueden seguir copiando.
    const groups = [{ key: "all", title: "Todos los elementos", entries: vault.all, hint: "Aún no tienes cuentas en Hush." }];
    if (!vault.site?.disabled) {
      groups.unshift({ key: "here", title: "Sugerencias de autocompletado", entries: vault.here, suggested: true, pick: true,
        hint: "No tienes cuentas de esta web. Guárdala al entrar o búscala arriba." });
    }
    draw(groups);
    if (vault.site) content.prepend(siteSwitch(vault.site));
  }

  // Hush apagado en esta web: la página no recibe nada (útil para dejarla a otro gestor). La ventanita sigue funcionando.
  function siteSwitch(site) {
    const box = el("div", "site" + (site.disabled ? " off" : ""));
    box.append(el("span", null, site.disabled ? `Hush está desactivado en ${site.name}` : site.name));
    const button = el("button", "link", site.disabled ? "Activar" : "Desactivar en esta web");
    button.addEventListener("click", async () => {
      button.disabled = true;
      const reply = await send({ type: "site-disable", disabled: !site.disabled });
      if (!reply.ok) {
        button.disabled = false;
        return say(reply.error === "bad-request" ? "Actualiza Hush para usar esto" : "No se ha podido cambiar", true);
      }
      vault.site = { name: reply.site || site.name, disabled: reply.disabled === true };
      say(vault.site.disabled ? "Desactivado. Recarga la web" : "Activado. Recarga la web");
      if (!search.value.trim()) drawHome();
    });
    box.append(button);
    return box;
  }

  let searchTimer;
  async function runSearch() {
    const query = search.value.trim();
    vault.query = search.value;
    clearTimeout(searchTimer);
    // Hasta que lleguen los resultados de este texto, ni las flechas ni Intro usan los anteriores.
    highlight(-1);
    rows = [];
    if (!query) return drawHome();
    searchTimer = setTimeout(async () => {
      const reply = await send({ type: "search", query });
      if (search.value.trim() === query) draw([{ title: "Resultados", entries: reply.entries || [], pick: true }]);
    }, 120);
  }
  search.addEventListener("input", runSearch);

  search.addEventListener("keydown", (event) => {
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      if (!rows.length) return;
      highlight(event.key === "ArrowDown" ? Math.min(highlighted + 1, rows.length - 1) : Math.max(highlighted - 1, 0));
    } else if (event.key === "Enter" && rows[highlighted]) {
      fill(rows[highlighted].entry);
    }
  });

  // Los mismos atajos que en Hush: ⌘C contraseña, ⌘B usuario, ⌘T código 2FA (sobre la cuenta marcada).
  onKey = (event) => {
    const mod = isMac ? event.metaKey : event.ctrlKey;
    if (!mod || event.shiftKey || event.altKey) return;
    const entry = rows[highlighted]?.entry;
    const key = event.key.toLowerCase();
    if (!entry || !["c", "b", "t"].includes(key)) return;
    // Con texto seleccionado en el buscador, ⌘C copia ese texto.
    if (key === "c" && search.selectionStart !== search.selectionEnd) return;
    event.preventDefault();
    if (key === "c") copy(entry, "password");
    else if (key === "b") copy(entry, "user");
    else if (entry.totp) copy(entry, "totp");
    else say("Esta cuenta no tiene código 2FA", true);
  };

  if (vault.query.trim()) runSearch();
  else drawHome();
  view.scrollTop = vault.scroll;
  vault.scroll = 0;
  search.focus();
}

// ---------- Vista de una cuenta ----------

function showEntry(entry) {
  closeMenu();
  view.textContent = "";
  view.scrollTop = 0;

  const back = el("button", "back");
  back.innerHTML = ICONS.back;
  back.append("Ver cuenta");
  back.setAttribute("aria-label", "Volver a la lista");
  back.addEventListener("click", showVault);

  const card = el("div", "card");
  const head = el("div", "head");
  head.append(badge(entry), el("div", "title", entry.title));
  card.append(head);
  const meta = (icon, text) => {
    const line = el("div", "meta");
    line.innerHTML = ICONS[icon];
    line.append(el("span", null, text));
    return line;
  };
  if (entry.vaultName) card.append(meta("vault", entry.vaultName));
  card.append(meta("folder", entry.folder || "Sin carpeta"));
  const fillButton = el("button", "primary", "Autorrellenar");
  fillButton.addEventListener("click", () => fill(entry));
  card.append(fillButton);

  const fields = el("div", "card fields");
  function field(name, value, { secret, copyField, empty } = {}) {
    const line = el("div", "field");
    const text = el("div", "text");
    const shown = el("div", "value" + (secret ? " secret" : "") + (empty ? " empty" : ""), value);
    text.append(el("div", "name", name), shown);
    line.append(text);
    if (secret) {
      // El ojo pide la contraseña a Hush solo al pulsarlo; al ocultarla se olvida.
      const eye = iconButton("eye", "Mostrar contraseña");
      let visible = false;
      eye.addEventListener("click", async () => {
        if (visible) {
          visible = false;
          shown.textContent = value;
          eye.innerHTML = ICONS.eye;
          eye.title = "Mostrar contraseña";
          return;
        }
        const reply = await send({ type: "reveal", entry });
        if (reply.error || reply.password == null) return say(reply.locked ? "Hush está bloqueada" : "No se ha podido mostrar", true);
        visible = true;
        shown.textContent = reply.password || "(vacía)";
        eye.innerHTML = ICONS.eyeOff;
        eye.title = "Ocultar contraseña";
      });
      line.append(eye);
    }
    if (copyField && !empty) {
      const button = iconButton("copy", `Copiar ${name.toLowerCase()}`);
      button.addEventListener("click", () => copy(entry, copyField));
      line.append(button);
    }
    return line;
  }
  fields.append(
    field("Usuario", entry.user || "Sin usuario", { copyField: "user", empty: !entry.user }),
    field("Contraseña", "••••••••", { secret: true, copyField: "password" }),
  );
  if (entry.totp) fields.append(field("Código 2FA", "••• •••", { copyField: "totp" }));
  if (entry.url) fields.append(field("Web", entry.url));

  view.append(back, card, el("div", "label", "Credenciales"), fields);
  back.focus();

  onKey = (event) => {
    if (event.key === "Escape" || (event.key === "Backspace" && event.target === document.body)) {
      event.preventDefault();
      showVault();
    }
  };
}

// ---------- Generador ----------

async function showGenerator() {
  selectTab("generator");
  closeMenu();
  onKey = null;
  view.textContent = "";
  view.scrollTop = 0;
  const output = el("div", "generated");
  const copyButton = el("button", "primary", "Copiar");
  const again = el("button", "secondary", "Generar otra");
  const buttons = el("div", "buttons");
  buttons.append(copyButton, again);
  view.append(el("div", "label", "Contraseña nueva"), output, buttons,
    el("div", "note", "Usa los ajustes del generador de Hush (longitud, símbolos o frase de palabras)."));

  async function generate() {
    const reply = await send({ type: "generate" });
    if (reply.error || !reply.password) {
      output.textContent = "";
      return say(reply.locked ? "Hush está bloqueada" : "No se ha podido generar", true);
    }
    output.textContent = reply.password;
  }
  copyButton.addEventListener("click", async () => copied(await send({ type: "copy-generated" }), "Contraseña copiada"));
  again.addEventListener("click", generate);
  await generate();
}

start();
