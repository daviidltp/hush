// Hush en la página: detecta los campos de inicio de sesión y pone el icono de Hush dentro del campo,
// a la derecha. Al pulsarlo (o con ↓) enseña tus cuentas de esta web y rellena al elegir una.
// No se abre solo. El icono y la lista van en un Shadow DOM cerrado.
(() => {
  if (window.__hushLoaded) return;
  window.__hushLoaded = true;
  const api = globalThis.browser ?? globalThis.chrome;

  const USER_HINT = /user|email|e-mail|mail|login|account|usuario|correo|identifier|nif|dni|cuenta/i;
  const NOT_LOGIN = /search|buscar|query|coupon|cupon|captcha|otp|totp|one-time|code|codigo|código/i;

  // Icono de la app, incrustado al armar la extensión (así la web no puede detectar la extensión por sus archivos).
  const APP_ICON = "__ICON__";
  const SVG = (path) => `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${path}</svg>`;
  const LOCK_ICON = SVG('<rect x="3.5" y="7" width="9" height="6.5" rx="1.6"/><path d="M5.5 7V5.2a2.5 2.5 0 0 1 5 0V7"/>');

  // ---------- Campos ----------

  function visible(el) {
    if (!el.isConnected || el.disabled || el.readOnly) return false;
    const rect = el.getBoundingClientRect();
    if (rect.width < 30 || rect.height < 12) return false;
    const style = getComputedStyle(el);
    return style.visibility !== "hidden" && style.display !== "none" && style.opacity !== "0";
  }

  const isPassword = (el) => el instanceof HTMLInputElement && el.type === "password";
  const textType = (el) => ["text", "email", "tel", ""].includes((el.getAttribute("type") || "text").toLowerCase());

  function hints(el) {
    return [el.name, el.id, el.placeholder, el.getAttribute("aria-label"), el.getAttribute("autocomplete")].join(" ");
  }

  function inputs(scope) {
    return [...(scope || document).querySelectorAll("input")].filter(visible);
  }

  function isUsername(el) {
    if (!(el instanceof HTMLInputElement) || !textType(el)) return false;
    const auto = (el.getAttribute("autocomplete") || "").toLowerCase();
    if (auto.includes("one-time-code")) return false;
    if (auto.includes("username") || auto.includes("email")) return true;
    const text = hints(el);
    if (NOT_LOGIN.test(text)) return false;
    if (el.type === "email" || USER_HINT.test(text)) return true;
    // Un campo de texto justo antes de una contraseña también vale.
    return !!passwordAfter(el);
  }

  function passwordAfter(el) {
    const list = inputs(el.form || document);
    const index = list.indexOf(el);
    return list.slice(index + 1, index + 4).find(isPassword) || null;
  }

  function isLoginField(el) {
    if (!(el instanceof HTMLInputElement) || !visible(el)) return false;
    if (isPassword(el)) return true;
    return isUsername(el);
  }

  /// Usuario y contraseña del mismo formulario que el campo.
  function pair(field) {
    const scope = field.form || document;
    const list = inputs(scope);
    let password = isPassword(field) ? field : list.find(isPassword) || null;
    let user = null;
    const anchor = password || field;
    const index = list.indexOf(anchor);
    for (let i = index - 1; i >= 0; i--) {
      if (!isPassword(list[i]) && textType(list[i]) && !NOT_LOGIN.test(hints(list[i]))) {
        user = list[i];
        break;
      }
    }
    if (!isPassword(field)) user = field;
    return { user, password };
  }

  function firstLoginField() {
    return inputs(document).find(isPassword) || inputs(document).find(isUsername) || null;
  }

  function setValue(el, value) {
    if (!el || value == null) return;
    el.focus({ preventScroll: true });
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
    setter.call(el, value);
    el.dispatchEvent(new Event("input", { bubbles: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
  }

  function fill(field, user, password) {
    field = field?.isConnected ? field : firstLoginField();
    if (!field) return;
    const { user: userField, password: passwordField } = pair(field);
    if (userField && user) setValue(userField, user);
    if (passwordField && password) setValue(passwordField, password);
    (passwordField || userField)?.focus({ preventScroll: true });
  }

  // ---------- Lista bajo el campo ----------

  let host = null;
  let shadow = null;
  let badgeHost = null; // icono dentro del campo
  let badgeField = null;
  let current = null; // campo al que se refiere la lista
  let entries = null; // cuentas de esta web
  let locked = false;
  let highlighted = -1;

  let loading = null; // petición en curso: el foco y el clic del mismo gesto comparten la misma
  function loadEntries() {
    // Se pregunta en cada foco: Hush puede haberse bloqueado o desbloqueado entretanto, y el icono lo enseña.
    loading ??= (async () => {
      const reply = await api.runtime.sendMessage({ type: "list" }).catch(() => ({ error: "offline" }));
      locked = !!reply.locked;
      entries = reply.entries || [];
      if (reply.error) entries = null; // sin emparejar o sin Hush: se vuelve a intentar en otro foco
      paintBadge();
    })().finally(() => { loading = null; });
    return loading;
  }

  function ensureHost() {
    if (host?.isConnected) return;
    host = document.createElement("hush-autofill");
    host.style.cssText = "all: initial; position: fixed; z-index: 2147483647; top: 0; left: 0;";
    shadow = host.attachShadow({ mode: "closed" });
    // Colores de docs/DESIGN_SYSTEM.md (Theme.swift), en claro y en oscuro según el sistema.
    shadow.innerHTML = `<style>
      :host { all: initial; }
      .menu { --bg: #ffffff; --fill: #f2f2f2; --hover: #f0f0f0; --selected: #e8e8e8; --border: #ececec;
        --text: #0d0d0d; --text-2: #595959; --text-3: #6d6d6d; --primary: #0d0d0d; --on-primary: #ffffff;
        --shadow: 0 10px 30px rgba(0,0,0,.12), 0 2px 6px rgba(0,0,0,.06);
        box-sizing: border-box; background: var(--bg); color: var(--text); overflow: hidden;
        border: 1px solid var(--border); border-radius: 10px; box-shadow: var(--shadow);
        font: 13px/1.3 -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif;
        -webkit-font-smoothing: antialiased; }
      @media (prefers-color-scheme: dark) {
        .menu { --bg: #101213; --fill: #181818; --hover: #161616; --selected: #232526; --border: #242424;
          --text: #fafafa; --text-2: #b4b4b4; --text-3: #999999; --primary: #ffffff; --on-primary: #050505;
          --shadow: 0 12px 32px rgba(0,0,0,.5), 0 2px 6px rgba(0,0,0,.3); }
      }
      svg { width: 16px; height: 16px; display: block; }
      .row { display: flex; align-items: center; gap: 10px; width: 100%; box-sizing: border-box; padding: 9px 12px;
        border: 0; border-radius: 0; background: transparent; color: inherit; text-align: left; cursor: pointer; font: inherit; }
      .row + .row { box-shadow: inset 0 1px var(--border); }
      .row:hover { background: var(--hover); }
      .row.on { background: var(--selected); }
      .avatar { flex: none; width: 28px; height: 28px; border-radius: 8px; background: var(--fill); color: var(--text);
        display: grid; place-items: center; font-weight: 600; font-size: 14px; }
      .text { flex: 1; min-width: 0; }
      .title { font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .user { color: var(--text-2); font-size: 12px; margin-top: 1px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .lock { display: flex; gap: 10px; align-items: center; padding: 12px 12px 10px; }
      .lock .avatar svg { width: 16px; height: 16px; }
      .lock .user { white-space: normal; }
      .unlock { display: flex; align-items: center; justify-content: center; gap: 6px; width: calc(100% - 24px); margin: 0 12px 12px; box-sizing: border-box;
        height: 34px; border: 0; border-radius: 999px; background: var(--primary); color: var(--on-primary);
        font: inherit; font-weight: 600; cursor: pointer; }
      .unlock:hover, .unlock.on { opacity: .88; }
      .unlock.on { outline: 2px solid var(--text-3); outline-offset: 2px; }
    </style><div class="menu" role="listbox" aria-label="Hush"></div>`;
    document.documentElement.appendChild(host);
    host.addEventListener("mousedown", (event) => event.preventDefault()); // no quitar el foco al campo
  }

  function place() {
    if (!host || !current) return;
    const rect = current.getBoundingClientRect();
    const menu = shadow.querySelector(".menu");
    menu.style.width = `${Math.max(240, rect.width)}px`; // del ancho del campo (antes de medir el menú)
    const below = rect.bottom + 4;
    const fitsBelow = below + menu.offsetHeight < window.innerHeight;
    host.style.top = `${fitsBelow ? below : Math.max(6, rect.top - menu.offsetHeight - 6)}px`;
    host.style.left = `${Math.max(6, Math.min(rect.left, window.innerWidth - menu.offsetWidth - 6))}px`;
  }

  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text != null) node.textContent = text;
    return node;
  }

  // La propia página no puede pulsar por ti: solo clics de verdad.
  function onTrustedClick(node, action) {
    node.addEventListener("click", (event) => {
      if (event.isTrusted) action();
    });
  }

  function render() {
    const menu = shadow.querySelector(".menu");
    menu.textContent = "";

    if (locked) {
      // Bloqueada: lo dice claro y ofrece desbloquear.
      const box = el("div", "lock");
      const icon = el("span", "avatar");
      icon.innerHTML = LOCK_ICON;
      const text = el("span", "text");
      text.append(el("div", "title", "Hush está bloqueada"), el("div", "user", "Desbloquéala para ver tus cuentas."));
      box.append(icon, text);
      const button = el("button", "unlock" + (highlighted === 0 ? " on" : ""));
      button.type = "button";
      button.innerHTML = LOCK_ICON;
      button.append("Desbloquear Hush");
      onTrustedClick(button, unlockAndWait);
      menu.append(box, button);
    } else {
      entries.slice(0, 6).forEach((entry, index) => {
        const initial = (entry.title || "?").trim().charAt(0).toUpperCase() || "?";
        menu.append(row(initial, entry.title || "Sin título", entry.user || "Sin usuario", () => choose(entry), index));
      });
    }

    place();
  }

  function row(initial, title, subtitle, action, index) {
    const button = el("button", "row" + (index === highlighted ? " on" : ""));
    button.type = "button";
    button.setAttribute("role", "option");
    button.setAttribute("aria-label", `Rellenar con ${title}, ${subtitle}`);
    const text = el("span", "text");
    text.append(el("div", "title", title), el("div", "user", subtitle));
    button.append(el("span", "avatar", initial), text);
    onTrustedClick(button, action);
    return button;
  }

  /// Pide a Hush que se desbloquee y, en cuanto lo está, enseña las cuentas en el mismo campo.
  let waitingUnlock = 0;
  async function unlockAndWait() {
    const field = current;
    hide();
    api.runtime.sendMessage({ type: "unlock" });
    const ticket = ++waitingUnlock;
    const until = Date.now() + 120000;
    while (Date.now() < until && ticket === waitingUnlock) {
      await new Promise((resolve) => setTimeout(resolve, 600));
      if (ticket !== waitingUnlock) return;
      await loadEntries();
      if (entries && !locked) {
        if (entries.length === 0) hideBadge(); // no hay cuentas de esta web: fuera el icono
        else if (field?.isConnected && document.activeElement === field) show(field);
        return;
      }
    }
  }

  async function choose(entry) {
    const field = current;
    hide();
    const reply = await api.runtime.sendMessage({ type: "fill", uuid: entry.uuid, vault: entry.vault }).catch(() => null);
    if (reply && !reply.error) fill(field, reply.user, reply.password);
  }

  function itemCount() {
    return locked ? 1 : Math.min(entries?.length || 0, 6);
  }

  /// Abre la lista de cuentas del campo (al pulsar el icono o con ↓).
  async function show(field) {
    current = field;
    await loadEntries();
    if (current !== field) return;
    if (!entries || (!locked && entries.length === 0)) return;
    ensureHost();
    highlighted = -1;
    host.style.display = "block";
    render();
  }

  function hide() {
    if (host) host.style.display = "none";
    current = null;
    highlighted = -1;
  }

  const isOpen = () => host && host.style.display !== "none" && current;

  // ---------- Icono dentro del campo ----------

  /// Campo donde va el icono: el de usuario del formulario (o la contraseña si no hay usuario),
  /// para no chocar con el ojo de «mostrar contraseña» que muchas webs ponen a la derecha.
  function badgeTarget(field) {
    const { user, password } = pair(field);
    return user && visible(user) ? user : password;
  }

  let badgeButton = null;

  function ensureBadge() {
    if (badgeHost?.isConnected) return;
    badgeHost = document.createElement("hush-badge");
    badgeHost.style.cssText = "all: initial; position: fixed; z-index: 2147483646; top: 0; left: 0; display: none;";
    const root = badgeHost.attachShadow({ mode: "closed" });
    // Bloqueada: el mismo icono con un candado en la esquina, para saberlo sin abrir la lista.
    root.innerHTML = `<style>
      button { all: initial; position: relative; display: block; width: 22px; height: 22px; cursor: pointer; border-radius: 6px;
        transition: transform .12s; }
      .icon { position: absolute; inset: 0; border-radius: 6px; background: url("${APP_ICON}") center / 22px 22px no-repeat;
        opacity: .9; transition: opacity .12s; }
      button:hover { transform: scale(1.06); }
      button:hover .icon { opacity: 1; }
      .lock { display: none; position: absolute; right: -4px; bottom: -4px; width: 13px; height: 13px; border-radius: 50%;
        background: #f8f9fa; color: #555555; box-shadow: 0 0 0 1px rgba(0,0,0,.12); place-items: center; }
      .lock svg { width: 9px; height: 9px; display: block; }
      button.locked .lock { display: grid; }
      button:focus-visible { outline: 2px solid #4c8dff; outline-offset: 2px; }
    </style><button type="button"><span class="icon"></span><span class="lock">${LOCK_ICON.replace('stroke-width="1.6"', 'stroke-width="2.2"')}</span></button>`;
    document.documentElement.appendChild(badgeHost);
    badgeHost.addEventListener("mousedown", (event) => event.preventDefault()); // el campo no pierde el foco
    badgeButton = root.querySelector("button");
    paintBadge();
    badgeButton.addEventListener("click", (event) => {
      if (!event.isTrusted || !badgeField) return;
      if (isOpen()) hide();
      else show(badgeField);
    });
  }

  function paintBadge() {
    if (!badgeButton) return;
    badgeButton.classList.toggle("locked", locked);
    const label = locked ? "Hush está bloqueada: pulsa para desbloquear" : "Rellenar con Hush";
    badgeButton.title = label;
    badgeButton.setAttribute("aria-label", label);
  }

  function placeBadge() {
    if (!badgeHost || !badgeField) return;
    if (!badgeField.isConnected || !visible(badgeField)) return hideBadge();
    const rect = badgeField.getBoundingClientRect();
    const size = 22;
    badgeHost.style.left = `${rect.right - size - 10}px`;
    badgeHost.style.top = `${rect.top + (rect.height - size) / 2}px`;
  }

  /// Campo con el foco, también dentro de un Shadow DOM abierto.
  function focusedInput() {
    let el = document.activeElement;
    while (el?.shadowRoot?.activeElement) el = el.shadowRoot.activeElement;
    return el instanceof HTMLInputElement ? el : null;
  }

  async function showBadge(field) {
    const target = badgeTarget(field);
    if (!target) return;
    await loadEntries();
    // La app puede tardar en contestar: si mientras tanto has cambiado de campo, aquí ya no va.
    if (focusedInput() !== field) return;
    // Solo si hay algo que ofrecer: cuentas de esta web o Hush bloqueada.
    if (!entries || (!locked && entries.length === 0)) return;
    ensureBadge();
    badgeField = target;
    badgeHost.style.display = "block";
    placeBadge();
  }

  function hideBadge() {
    if (badgeHost) badgeHost.style.display = "none";
    badgeField = null;
  }

  document.addEventListener("focusin", (event) => {
    const field = event.composedPath()[0];
    if (field instanceof HTMLInputElement && isLoginField(field)) {
      if (current && current !== field) hide();
      showBadge(field);
    } else if (event.target !== host && event.target !== badgeHost) {
      hide();
      hideBadge();
    }
  }, true);

  // Si la web dio el foco al campo antes de que cargara Hush, no habrá «focusin»: se mira al arrancar y,
  // si aun así no hay icono, al pulsar el campo que ya tiene el foco.
  const badgeShownFor = (field) => badgeHost?.style.display === "block" && badgeField === badgeTarget(field);
  function offerIfFocused(field) {
    if (field && field === focusedInput() && isLoginField(field) && !badgeShownFor(field)) showBadge(field);
  }
  offerIfFocused(focusedInput());
  document.addEventListener("click", (event) => {
    if (event.isTrusted) offerIfFocused(event.composedPath()[0]);
  }, true);

  // En una web desactivada en Hush, ⇧⌘L se deja pasar (puede ser el atajo de otro gestor de contraseñas).
  let siteOff = false;
  api.runtime.sendMessage({ type: "site-check" }).then((reply) => { siteOff = reply?.error === "disabled"; }, () => {});

  document.addEventListener("keydown", (event) => {
    // Solo teclas de verdad: la página no puede abrir la lista ni elegir una cuenta con eventos inventados.
    if (!event.isTrusted) return;
    // ⇧⌘L (⇧Ctrl+L fuera del Mac): rellenar con la última cuenta de esta web. Si el navegador ya tiene el atajo
    // asignado a Hush, la página ni lo ve; esto cubre cuando no lo asignó.
    const mac = /Mac/i.test(navigator.platform);
    if (!siteOff && event.key?.toLowerCase() === "l" && event.shiftKey && !event.altKey
        && (mac ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey)) {
      event.preventDefault();
      event.stopPropagation();
      api.runtime.sendMessage({ type: "autofill" }).catch(() => {});
      return;
    }
    const target = event.composedPath()[0];
    if (!isOpen() && event.key === "ArrowDown" && !event.altKey && badgeField && target instanceof HTMLInputElement
        && isLoginField(target) && badgeHost?.style.display !== "none") {
      event.preventDefault();
      show(target);
      return;
    }
    if (!isOpen() || event.target !== current) return;
    const count = itemCount();
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      highlighted = event.key === "ArrowDown" ? Math.min(highlighted + 1, count - 1) : Math.max(highlighted - 1, 0);
      render();
    } else if (event.key === "Enter" && highlighted >= 0) {
      event.preventDefault();
      event.stopPropagation();
      if (locked) unlockAndWait();
      else choose(entries[highlighted]);
    } else if (event.key === "Escape" || event.key.length === 1) {
      hide(); // Esc o escribir a mano: la lista se aparta (el icono sigue ahí).
    }
  }, true);

  document.addEventListener("mousedown", (event) => {
    if (isOpen() && event.target !== host && event.target !== badgeHost && event.target !== current) hide();
  }, true);

  // Al volver a la pestaña con el campo aún enfocado: Hush puede haberse bloqueado entretanto.
  window.addEventListener("focus", () => { if (badgeField) loadEntries(); });

  const reposition = () => { place(); placeBadge(); };
  window.addEventListener("scroll", reposition, true);
  window.addEventListener("resize", reposition);

  // Relleno pedido desde la ventanita o con ⇧⌘L.
  api.runtime.onMessage.addListener((message) => {
    if (message?.type !== "hush-fill") return;
    // Solo la página para la que se pidió: si la pestaña ha cambiado de web entretanto, no se rellena.
    if (message.origin !== location.origin) return;
    const field = document.activeElement instanceof HTMLInputElement && isLoginField(document.activeElement)
      ? document.activeElement
      : firstLoginField();
    fill(field, message.user, message.password);
  });
})();
