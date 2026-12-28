// Hush en la página: detecta los campos de inicio de sesión y pone el icono de Hush dentro del campo,
// a la derecha. Al enfocar un campo de login vacío se abre sola la lista con tus cuentas de esta web
// (también al pulsar el icono o con ↓); Esc la aparta para ese campo. El icono y la lista van en un Shadow DOM cerrado.
// En los formularios de pago y de datos personales (forms.js dice qué pide cada campo) la misma lista ofrece
// tus tarjetas o tus identidades. Una tarjeta solo en https y en la página principal o en el marco de una pasarela de pago.
(() => {
  if (window.__hushLoaded) return;
  window.__hushLoaded = true;
  const api = globalThis.browser ?? globalThis.chrome;
  const forms = globalThis.__hushForms;
  const inFrame = window !== window.top;

  const USER_HINT = /user|email|e-mail|mail|login|log-in|signin|sign-in|account|usuario|correo|identifier|nif|dni|cuenta|phone|tel[eé]fono|m[oó]vil/i;
  const NOT_LOGIN = /search|buscar|query|coupon|cupon|captcha|otp|totp|one-time|code|codigo|código|newsletter|subscribe|suscri/i;
  // Señales de un inicio de sesión en dos pasos (y no de un boletín): el botón dice «Entrar», «Iniciar sesión»…;
  // o dice «Siguiente»/«Continuar» y el campo o su formulario hablan de cuenta o de sesión.
  const LOGIN_BUTTON = /log.?in|sign.?in|iniciar|inicia|entrar|acceder|accede/i;
  const NEXT_BUTTON = /continu|next|siguiente/i;
  const LOGIN_CONTEXT = /user|login|log-in|signin|sign-in|account|usuario|identifier|cuenta|auth|session|sesi[oó]n/i;
  const MAX_ROWS = 6;

  // Icono de la app, incrustado al armar la extensión (así la web no puede detectar la extensión por sus archivos).
  const APP_ICON = "__ICON__";
  const SVG = (path) => `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${path}</svg>`;
  const UNLOCK_ICON = SVG('<rect x="3.5" y="7" width="9" height="6.5" rx="1.6"/><path d="M5.5 7V5.2a2.5 2.5 0 0 1 4.8-1"/>');
  const LOCK_ICON = SVG('<rect x="3.5" y="7" width="9" height="6.5" rx="1.6"/><path d="M5.5 7V5.2a2.5 2.5 0 0 1 5 0V7"/>');
  const RETURN_ICON = SVG('<path d="M12.5 3.5v4.5a2 2 0 0 1-2 2H4"/><path d="M6.5 7.5 4 10l2.5 2.5"/>');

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
  const autocomplete = (el) => (el.getAttribute("autocomplete") || "").toLowerCase();

  /// Lo que dice el campo de sí mismo, también su etiqueta: en las SPA el nombre y el id suelen ser aleatorios.
  function hints(el) {
    const labels = [...(el.labels || [])].map((label) => label.textContent);
    const labelledBy = (el.getAttribute("aria-labelledby") || "").split(/\s+/).filter(Boolean)
      .map((id) => el.getRootNode().getElementById?.(id)?.textContent);
    return [el.name, el.id, el.placeholder, el.title, el.getAttribute("aria-label"), autocomplete(el), ...labels, ...labelledBy]
      .join(" ").slice(0, 400);
  }

  /// Dónde buscar los otros campos: su formulario o, si no tiene, la raíz donde vive (la página o un Shadow DOM).
  const scopeOf = (el) => el.form || el.getRootNode();

  function inputs(scope) {
    return [...(scope || document).querySelectorAll("input")].filter(visible);
  }

  function isUsername(el) {
    if (!(el instanceof HTMLInputElement) || !textType(el)) return false;
    const auto = autocomplete(el);
    if (auto.includes("one-time-code")) return false;
    if (auto.includes("username") || auto.includes("webauthn")) return true;
    const text = hints(el);
    if (NOT_LOGIN.test(text)) return false;
    if (auto.includes("email")) return true;
    if (el.type === "email" || el.inputMode === "email" || USER_HINT.test(text)) return true;
    // Un campo de texto justo antes de una contraseña también vale.
    return !!passwordAfter(el);
  }

  function passwordAfter(el) {
    const list = inputs(scopeOf(el));
    const index = list.indexOf(el);
    return list.slice(index + 1, index + 4).find(isPassword) || null;
  }

  function isLoginField(el) {
    if (!(el instanceof HTMLInputElement) || !visible(el)) return false;
    if (isPassword(el)) return true;
    return isUsername(el);
  }

  /// Campo que es claramente de inicio de sesión: aquí la lista se abre sola. En los dudosos (un correo suelto en
  /// un formulario de contacto, la contraseña nueva al registrarte) solo se pone el icono.
  function isClearLogin(el) {
    const auto = autocomplete(el);
    if (isPassword(el)) {
      if (auto.includes("new-password")) return false;
      return inputs(scopeOf(el)).filter(isPassword).length === 1; // dos o tres: registro o cambio de contraseña
    }
    if (auto.includes("username") || auto.includes("webauthn")) return true;
    if (pair(el).password) return true;
    // Inicio de sesión en dos pasos: el usuario va solo en su caja (el formulario o, sin formulario, el bloque
    // que lo rodea con su botón), el botón dice «Siguiente», «Continuar», «Entrar»… y la contraseña llega después.
    const box = loginBox(el);
    if (!box) return false;
    const others = inputs(box).filter((input) => input !== el && textType(input));
    if (others.length || [...box.querySelectorAll("textarea, select")].some(visible)) return false;
    const labels = [...box.querySelectorAll('button, input[type="submit"], [role="button"]')]
      .map((button) => [button.textContent, button.value, button.getAttribute("aria-label")].join(" ").slice(0, 200));
    if (labels.some((label) => LOGIN_BUTTON.test(label))) return true;
    const context = [hints(el), box.id, box.getAttribute("name"), box.getAttribute("action"), box.className,
      location.hostname, location.pathname, document.title].join(" ");
    return labels.some((label) => NEXT_BUTTON.test(label)) && LOGIN_CONTEXT.test(context);
  }

  /// Formulario del campo o, si no tiene, el bloque más cercano que contiene un botón (hasta seis niveles).
  function loginBox(el) {
    if (el.form) return el.form;
    let node = el.parentElement;
    for (let i = 0; node && i < 6; i++, node = node.parentElement) {
      if (node.querySelector('button, input[type="submit"], [role="button"]')) return node;
    }
    return null;
  }

  /// Usuario y contraseña del mismo formulario que el campo.
  function pair(field) {
    const list = inputs(scopeOf(field));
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

  // ---------- Formularios de pago y de datos personales ----------

  const controls = (scope) => [...(scope || document).querySelectorAll("input, select, textarea")].filter(visible);

  /// Lo que forms.js necesita saber de un campo (también el texto de sus etiquetas).
  function describe(el) {
    const labels = [...(el.labels || [])].map((label) => label.textContent);
    const labelledBy = (el.getAttribute("aria-labelledby") || "").split(/\s+/).filter(Boolean)
      .map((id) => el.getRootNode().getElementById?.(id)?.textContent);
    return {
      tag: el.tagName.toLowerCase(),
      type: el instanceof HTMLSelectElement ? "select" : el instanceof HTMLTextAreaElement ? "textarea" : (el.getAttribute("type") || "text"),
      autocomplete: el.getAttribute("autocomplete") || "",
      name: el.name || "", id: el.id || "", placeholder: el.placeholder || "",
      label: [...labels, ...labelledBy, el.title].filter(Boolean).join(" ").slice(0, 200),
      aria: el.getAttribute("aria-label") || "",
      maxLength: el.maxLength > 0 ? el.maxLength : 0,
    };
  }

  /// Marco de una pasarela de pago (el número de la tarjeta suele ir ahí y no en la web de la tienda).
  const isGatewayFrame = () => inFrame && forms?.isPaymentHost(location.hostname);
  /// En la página: si incrusta una pasarela, el titular suelto ya es parte de un pago.
  const hasGatewayFrame = () => [...document.querySelectorAll("iframe[src]")].some((frame) => {
    try { return forms.isPaymentHost(new URL(frame.src, location.href).hostname); } catch { return false; }
  });

  /// Qué pide el campo en su formulario: { kind: "card" | "identity", field }, o null si no es de esos.
  function formInfo(el) {
    if (!forms || !(el instanceof HTMLInputElement) || !visible(el)) return null;
    const list = controls(scopeOf(el));
    const index = list.indexOf(el);
    if (index < 0) return null;
    const cardContext = isGatewayFrame() || (!inFrame && hasGatewayFrame());
    const own = forms.classifyScope(list.map(describe), { cardContext })[index];
    if (!own) return null;
    // Tarjetas: nunca sin cifrar; en un marco, solo en el de una pasarela y con sitio para la lista.
    if (own.kind === "card" && (location.protocol !== "https:" || (inFrame && !(isGatewayFrame() && roomForMenu())))) return null;
    // Identidades: solo en la página principal.
    if (own.kind === "identity" && inFrame) return null;
    return own;
  }

  const roomForMenu = () => window.innerHeight >= 220 && window.innerWidth >= 300;

  /// Qué ofrece la lista en este campo: cuentas, tarjetas, identidades o nada.
  function fieldMode(el) {
    if (!(el instanceof HTMLInputElement)) return null;
    const form = formInfo(el);
    if (form) return form.kind;
    return isLoginField(el) ? "login" : null;
  }

  function setSelect(el, value) {
    const setter = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, "value").set;
    setter.call(el, value);
    el.dispatchEvent(new Event("input", { bubbles: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
  }

  /// Rellena los campos del tipo elegido en el formulario del campo (o en el primero que haya, si no hay campo).
  let fillingUntil = 0;
  function fillForm(field, kind, values, cardContext = false) {
    let anchor = field?.isConnected ? field : null;
    const classified = (scope) => {
      const list = controls(scope);
      return { list, kinds: forms.classifyScope(list.map(describe), { cardContext: cardContext || isGatewayFrame() || hasGatewayFrame() }) };
    };
    if (!anchor) {
      const all = classified(document);
      anchor = all.list.find((control, i) => control instanceof HTMLInputElement && all.kinds[i]?.kind === kind) || null;
    }
    if (!anchor) return;
    const { list, kinds } = classified(scopeOf(anchor));
    const present = new Set(kinds.filter((k) => k?.kind === kind).map((k) => k.field));
    const options = { fullName: !present.has("family-name"), noLine2: !present.has("address-line2"), hasNumber: present.has("address-number") };
    fillingUntil = performance.now() + 800; // los focos de rellenar no abren la lista
    list.forEach((control, i) => {
      const k = kinds[i];
      if (!k || k.kind !== kind) return;
      if (control instanceof HTMLSelectElement) {
        const value = forms.optionFor(k.field, values, [...control.options].map((o) => ({ value: o.value, text: o.textContent })));
        if (value != null) setSelect(control, value);
      } else {
        const value = forms.valueFor(k.field, values, describe(control), options);
        if (value) setValue(control, value);
      }
    });
    anchor.focus({ preventScroll: true });
  }

  // Marco de pasarela con campos de tarjeta: se avisa para recibir los datos cuando elijas la tarjeta en otro marco
  // (Stripe, por ejemplo, pone el número, la caducidad y el CVV cada uno en su iframe).
  if (isGatewayFrame() && location.protocol === "https:") {
    const announce = () => {
      const list = controls(document);
      if (forms.classifyScope(list.map(describe), { cardContext: true }).some((k) => k?.kind === "card")) {
        api.runtime.sendMessage({ type: "card-frame" }).catch(() => {});
      }
    };
    setTimeout(announce, 500);
    setTimeout(announce, 2500);
  }

  function setValue(el, value, deadline) {
    if (!el || value == null) return;
    el.focus({ preventScroll: true });
    // focus() puede ejecutar código síncrono de la web y retrasar la escritura.
    if (deadline !== undefined && Date.now() >= deadline) return false;
    const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, "value").set.call(el, value);
    el.dispatchEvent(new Event("input", { bubbles: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
    return true;
  }

  function fill(field, user, password, filled = [], deadline) {
    field = field?.isConnected ? field : firstLoginField();
    if (!field) return false;
    const { user: userField, password: passwordField } = pair(field);
    const filledUser = !!(userField && user && setValue(userField, user, deadline));
    const filledPassword = !!(passwordField && password && setValue(passwordField, password, deadline));
    (passwordField || userField)?.focus({ preventScroll: true });
    if (filledUser) filled.push("username");
    if (filledPassword) filled.push("password");
    return filledUser || filledPassword;
  }

  // ---------- Lista bajo el campo ----------

  let host = null;
  let shadow = null;
  let badgeHost = null; // icono dentro del campo
  let badgeField = null;
  let current = null; // campo al que se refiere la lista
  let entries = null; // cuentas de esta web (o tarjetas o identidades, según `mode`)
  let mode = "login"; // qué ofrece la lista: "login", "card" o "identity"
  let siteIconURL = null; // favicon de la pestaña (lo da background.js)
  let locked = false;
  let highlighted = -1;
  let shownAt = 0;
  const dismissed = new WeakSet(); // campos donde cerraste la lista con Esc: ya no se abre sola en ellos
  let lockedOffered = false; // bloqueada: el aviso se abre solo una vez por página

  let loading = null; // petición en curso: el foco y el clic del mismo gesto comparten la misma
  let loadingMode = null;
  function loadEntries() {
    // Se pregunta en cada foco: Hush puede haberse bloqueado o desbloqueado entretanto, y el icono lo enseña.
    if (loading && loadingMode === mode) return loading;
    const kind = (loadingMode = mode);
    const request = kind === "login" ? { type: "list" } : { type: "forms-list", kind };
    const promise = (async () => {
      const reply = await api.runtime.sendMessage(request).catch(() => ({ error: "offline" }));
      if (kind !== mode) return; // has pasado a otro tipo de campo mientras Hush contestaba
      locked = !!reply.locked;
      entries = reply.entries || [];
      if (reply.icon) siteIconURL = reply.icon;
      if (reply.error) entries = null; // sin emparejar o sin Hush: se vuelve a intentar en otro foco
      paintBadge();
    })().finally(() => { if (loading === promise) loading = null; });
    loading = promise;
    return loading;
  }

  /// Cambia lo que ofrece la lista según el campo enfocado.
  function setMode(next) {
    if (next === mode) return;
    mode = next;
    entries = null;
  }

  function ensureHost() {
    if (host?.isConnected) return;
    host = document.createElement("hush-autofill");
    host.style.cssText = "all: initial; position: fixed; z-index: 2147483647; top: 0; left: 0; display: none;";
    shadow = host.attachShadow({ mode: "closed" });
    // Colores de docs/DESIGN_SYSTEM.md (Theme.swift), en claro y en oscuro según el sistema. Tamaños al nivel de
    // los gestores grandes: título 15 px, usuario 14 px, favicon de 26 px.
    shadow.innerHTML = `<style>
      :host { all: initial; }
      .menu { --bg: #ffffff; --fill: #f2f2f2; --hover: #f4f4f4; --selected: #ececec; --border: #ececec; --border-strong: #d4d4d4;
        --text: #0d0d0d; --text-2: #595959; --text-3: #6d6d6d; --primary: #0d0d0d; --on-primary: #ffffff; --link: #0a6cff;
        --shadow: 0 16px 40px rgba(0,0,0,.14), 0 3px 10px rgba(0,0,0,.06);
        box-sizing: border-box; background: var(--bg); color: var(--text); overflow: hidden; padding: 6px;
        border: 1px solid var(--border); border-radius: 16px; box-shadow: var(--shadow);
        font: 15px/1.35 -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif;
        -webkit-font-smoothing: antialiased; transform-origin: top left; overflow-y: auto; overscroll-behavior: contain; }
      .menu.in { animation: in .14s cubic-bezier(.2,.8,.2,1); }
      .menu.above { transform-origin: bottom left; }
      @keyframes in { from { opacity: 0; transform: translateY(-4px) scale(.98); } }
      .menu.above.in { animation-name: in-above; }
      @keyframes in-above { from { opacity: 0; transform: translateY(4px) scale(.98); } }
      @media (prefers-reduced-motion: reduce) { .menu.in, .menu.above.in { animation: none; } }
      @media (prefers-color-scheme: dark) {
        .menu { --bg: #101213; --fill: #1c1c1c; --hover: #191a1b; --selected: #232526; --border: #242424; --border-strong: #383838;
          --text: #fafafa; --text-2: #b4b4b4; --text-3: #999999; --primary: #ffffff; --on-primary: #050505; --link: #74b9e8;
          --shadow: 0 16px 40px rgba(0,0,0,.55), 0 3px 10px rgba(0,0,0,.35); }
      }
      svg { width: 16px; height: 16px; display: block; }
      .head { display: flex; align-items: center; gap: 8px; padding: 6px 8px 8px; color: var(--text-2); font-size: 13px; font-weight: 500; }
      .logo { flex: none; width: 18px; height: 18px; border-radius: 5px; background: url("${APP_ICON}") center / 18px 18px no-repeat; }
      .head .name { color: var(--text); font-weight: 600; font-size: 14px; }
      .head .site { margin-left: auto; min-width: 0; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; color: var(--text-3); }
      .row { display: flex; align-items: center; gap: 12px; width: 100%; box-sizing: border-box; padding: 8px 10px 8px 8px; min-height: 56px;
        border: 0; border-radius: 10px; background: transparent; color: inherit; text-align: left; cursor: pointer; font: inherit; }
      .row:hover { background: var(--hover); }
      .row.on { background: var(--selected); }
      .tile { flex: none; width: 38px; height: 38px; border-radius: 10px; background: var(--fill); color: var(--text);
        box-shadow: inset 0 0 0 1px var(--border); display: grid; place-items: center; font-weight: 600; font-size: 15px; overflow: hidden; }
      .tile img { width: 26px; height: 26px; display: block; object-fit: contain; }
      /* Los logos, siempre sobre blanco: uno con fondo transparente y otro con fondo propio se ven igual (como en la ventana de la extensión). */
      .tile.logo { background: #ffffff; }
      /* Un logo con fondo propio (esquinas opacas) ocupa todo el recuadro, como un icono de app. */
      .tile.logo.full img { width: 100%; height: 100%; object-fit: cover; }
      .text { flex: 1; min-width: 0; }
      .title { font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .user { color: var(--text-2); font-size: 14px; margin-top: 2px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .key { flex: none; display: none; align-items: center; justify-content: center; width: 26px; height: 22px; border-radius: 6px;
        color: var(--text-2); box-shadow: inset 0 0 0 1px var(--border-strong); }
      .key svg { width: 13px; height: 13px; }
      .row.on .key { display: flex; }
      .more { padding: 6px 8px 4px; color: var(--text-3); font-size: 12px; }
      /* Tarjeta: la marca de la red sobre blanco, como los logos. Identidad: las iniciales en un círculo. */
      .tile.card { background: #ffffff; color: #1f1f1f; }
      .tile.card svg { width: 20px; height: 20px; }
      .brand { font: 800 11px/1 -apple-system, BlinkMacSystemFont, system-ui, sans-serif; letter-spacing: .2px; }
      .brand.visa { color: #1a1f71; font-style: italic; font-size: 12px; }
      .brand.amex { color: #016fd0; font-size: 10px; }
      .brand.other { color: #1f1f1f; font-size: 8px; text-transform: uppercase; }
      .mc { display: flex; }
      .mc i { width: 14px; height: 14px; border-radius: 50%; background: #eb001b; display: block; }
      .mc i + i { margin-left: -6px; background: #f79e1b; opacity: .92; }
      .tile.person { border-radius: 50%; font-size: 13px; letter-spacing: .3px; }
      .digits { font-variant-numeric: tabular-nums; letter-spacing: .5px; }
      /* Bloqueada, como Bitwarden: una frase, una línea y la acción en azul (Theme.blue). */
      .lockmsg { padding: 8px 10px 10px; color: var(--text-2); font-size: 14px; }
      .divider { height: 1px; margin: 0 4px 4px; background: var(--border); }
      .unlock { display: flex; align-items: center; gap: 10px; width: 100%; box-sizing: border-box; padding: 9px 10px;
        border: 0; border-radius: 10px; background: transparent; color: var(--link); font: inherit; font-size: 14px; font-weight: 600;
        text-align: left; cursor: pointer; }
      .unlock:hover { background: var(--hover); }
      .unlock.on { background: var(--selected); }
    </style><div class="menu" role="listbox" aria-label="Hush"></div>`;
    document.documentElement.appendChild(host);
    host.addEventListener("mousedown", (event) => event.preventDefault()); // no quitar el foco al campo
  }

  function place() {
    if (!host || !current || host.style.display === "none") return;
    const rect = current.getBoundingClientRect();
    const menu = shadow.querySelector(".menu");
    // Del ancho del campo, entre 300 y 420 px (antes de medir el menú).
    menu.style.width = `${Math.min(420, Math.max(300, rect.width))}px`;
    const below = rect.bottom + 6;
    const spaceBelow = window.innerHeight - below - 6;
    const spaceAbove = rect.top - 12;
    menu.style.maxHeight = "";
    // Debajo si cabe (o si hay más sitio que encima); si no cabe en ninguno, con desplazamiento.
    const fitsBelow = menu.offsetHeight <= spaceBelow || spaceBelow >= spaceAbove;
    menu.style.maxHeight = `${Math.max(60, fitsBelow ? spaceBelow : spaceAbove)}px`;
    menu.classList.toggle("above", !fitsBelow);
    host.style.top = `${fitsBelow ? below : Math.max(6, rect.top - menu.offsetHeight - 6)}px`;
    menu.querySelector(".on")?.scrollIntoView({ block: "nearest" });
    host.style.left = `${Math.max(6, Math.min(rect.left, window.innerWidth - menu.offsetWidth - 6))}px`;
  }

  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text != null) node.textContent = text;
    return node;
  }

  // La propia página no puede pulsar por ti: solo clics de verdad, y no el que ya venía cuando la lista apareció
  // (una web podría abrirla justo debajo del ratón para que la pulses sin querer).
  function onTrustedClick(node, action) {
    node.addEventListener("click", (event) => {
      if (event.isTrusted && performance.now() - shownAt > 350) action();
    });
  }

  /// Dominio base aproximado (las dos últimas partes): para saber si el favicon de la pestaña vale para una cuenta.
  const base = (hostname) => hostname.toLowerCase().replace(/^www\./, "").split(".").slice(-2).join(".");
  function sameSite(url) {
    try {
      return base(new URL(url.includes("://") ? url : `https://${url}`).hostname) === base(location.hostname);
    } catch {
      return false;
    }
  }

  /** Si el logo trae fondo propio: sus cuatro esquinas son opacas. Solo mira logos en data: (no ensucian el lienzo). */
  function opaqueCorners(img) {
    if (!img.src.startsWith("data:image/")) return false;
    try {
      const size = 16, canvas = document.createElement("canvas");
      canvas.width = canvas.height = size;
      const ctx = canvas.getContext("2d", { willReadFrequently: true });
      ctx.drawImage(img, 0, 0, size, size);
      const data = ctx.getImageData(0, 0, size, size).data;
      return [[0, 0], [size - 1, 0], [0, size - 1], [size - 1, size - 1]].every(([x, y]) => data[(y * size + x) * 4 + 3] > 240);
    } catch { return false; }
  }

  function tile(entry) {
    const node = el("span", "tile");
    const letter = (entry.title || "?").trim().charAt(0).toUpperCase() || "?";
    // El logo de la web de la cuenta que guarda Hush; si no lo tiene, el favicon de la pestaña (misma web); si no, la inicial.
    const icon = entry.icon?.startsWith("data:image/") ? entry.icon : (siteIconURL && !entry.via && sameSite(entry.url || location.href) ? siteIconURL : null);
    if (icon) {
      const img = document.createElement("img");
      img.alt = "";
      img.addEventListener("error", () => { node.classList.remove("logo"); node.textContent = letter; });
      img.addEventListener("load", () => { if (opaqueCorners(img)) node.classList.add("full"); });
      img.src = icon;
      node.classList.add("logo");
      node.append(img);
    } else {
      node.textContent = letter;
    }
    return node;
  }

  function header() {
    const head = el("div", "head");
    head.append(el("span", "logo"), el("span", "name", "Hush"), el("span", "site", location.hostname.replace(/^www\./, "")));
    return head;
  }

  function render() {
    const menu = shadow.querySelector(".menu");
    menu.textContent = "";
    if (locked) {
      // Bloqueada: lo dice en una frase y debajo, tras una línea, la acción de desbloquear.
      const button = el("button", "unlock" + (highlighted === 0 ? " on" : ""));
      button.type = "button";
      button.innerHTML = UNLOCK_ICON;
      button.append("Desbloquear Hush");
      onTrustedClick(button, unlockAndWait);
      const what = { login: "tus cuentas de esta web", card: "tus tarjetas", identity: "tus identidades" }[mode];
      menu.append(el("div", "lockmsg", `Desbloquea Hush para ver ${what}.`), el("div", "divider"), button);
    } else {
      menu.append(header());
      entries.slice(0, MAX_ROWS).forEach((entry, index) => menu.append(row(entry, index)));
      if (entries.length > MAX_ROWS) {
        const rest = entries.length - MAX_ROWS;
        const [one, many] = { login: ["cuenta más", "cuentas más"], card: ["tarjeta más", "tarjetas más"], identity: ["identidad más", "identidades más"] }[mode];
        menu.append(el("div", "more", `${rest} ${rest === 1 ? one : many} en Hush`));
      }
    }

    place();
  }

  const CARD_ICON = SVG('<rect x="1.5" y="3.5" width="13" height="9" rx="1.8"/><path d="M1.5 6.5h13M4 10h3"/>');

  /// Tarjeta: la marca de su red (Visa, Mastercard, AMEX…) o un icono de tarjeta.
  function cardTile(entry) {
    const node = el("span", "tile card");
    if (entry.brand === "mastercard" || entry.brand === "maestro") {
      const mark = el("span", "mc");
      mark.append(el("i"), el("i"));
      node.append(mark);
    } else if (entry.brand === "visa") node.append(el("span", "brand visa", "VISA"));
    else if (entry.brand === "amex") node.append(el("span", "brand amex", "AMEX"));
    else if (entry.brandName) node.append(el("span", "brand other", entry.brandName.split(" ")[0]));
    else node.innerHTML = CARD_ICON;
    return node;
  }

  /// Identidad: las iniciales de la persona.
  function personTile(entry) {
    const words = (entry.name || entry.title || "").split(/\s+/).filter((word) => /\p{L}/u.test(word.charAt(0)));
    return el("span", "tile person", words.slice(0, 2).map((word) => word.charAt(0).toUpperCase()).join("") || "•");
  }

  function row(entry, index) {
    if (mode !== "login") return formRow(entry, index);
    const title = entry.title || "Sin título";
    // Cuenta de una web asociada (live.com con una de microsoft.com): Hush dice de qué web es, y se ve antes de elegirla.
    const subtitle = (entry.user || "Sin usuario") + (entry.via ? ` · ${entry.via}` : "");
    const button = el("button", "row" + (index === highlighted ? " on" : ""));
    button.type = "button";
    button.setAttribute("role", "option");
    button.setAttribute("aria-selected", String(index === highlighted));
    button.setAttribute("aria-label", `Rellenar con ${title}, ${subtitle}`);
    const text = el("span", "text");
    text.append(el("div", "title", title), el("div", "user", subtitle));
    const key = el("span", "key");
    key.innerHTML = RETURN_ICON;
    button.append(tile(entry), text, key);
    onTrustedClick(button, () => choose(entry));
    return button;
  }

  /// Fila de una tarjeta («Visa •••• 4242») o de una identidad (su nombre o su correo).
  function formRow(entry, index) {
    const title = entry.title || "Sin título";
    const card = mode === "card";
    const subtitle = card
      ? [entry.brandName, entry.last4 ? `•••• ${entry.last4}` : ""].filter(Boolean).join(" ") || "Tarjeta"
      : entry.subtitle || "Identidad";
    const button = el("button", "row" + (index === highlighted ? " on" : ""));
    button.type = "button";
    button.setAttribute("role", "option");
    button.setAttribute("aria-selected", String(index === highlighted));
    button.setAttribute("aria-label", `Rellenar con ${title}, ${subtitle}`);
    const text = el("span", "text");
    text.append(el("div", "title", title), el("div", "user" + (card ? " digits" : ""), subtitle));
    const key = el("span", "key");
    key.innerHTML = RETURN_ICON;
    button.append(card ? cardTile(entry) : personTile(entry), text, key);
    onTrustedClick(button, () => choose(entry));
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
        else if (field?.isConnected && focusedInput() === field) show(field);
        return;
      }
    }
  }

  async function choose(entry) {
    const field = current;
    hide();
    if (mode !== "login") {
      // Los datos completos (el número, el CVV) solo llegan ahora, al elegirla.
      const kind = mode;
      const reply = await api.runtime.sendMessage({ type: "forms-fill", kind, uuid: entry.uuid, vault: entry.vault }).catch(() => null);
      if (reply?.values) fillForm(field, kind, reply.values);
      return;
    }
    const reply = await api.runtime.sendMessage({ type: "fill", uuid: entry.uuid, vault: entry.vault }).catch(() => null);
    if (reply && !reply.error) fill(field, reply.user, reply.password);
  }

  function itemCount() {
    return locked ? 1 : Math.min(entries?.length || 0, MAX_ROWS);
  }

  /// Abre la lista de cuentas del campo (sola al enfocarlo, al pulsar el icono o con ↓).
  async function show(field) {
    current = field;
    await loadEntries();
    if (current !== field || focusedInput() !== field) return;
    if (!entries || (!locked && entries.length === 0)) return;
    ensureHost();
    const wasOpen = host.style.display !== "none";
    highlighted = -1;
    host.style.display = "block";
    const menu = shadow.querySelector(".menu");
    if (!wasOpen) {
      shownAt = performance.now();
      menu.classList.remove("in");
      void menu.offsetWidth; // reinicia la animación
      menu.classList.add("in");
    }
    render();
    badgeButton?.setAttribute("aria-expanded", "true");
  }

  function hide() {
    if (host) host.style.display = "none";
    current = null;
    highlighted = -1;
    badgeButton?.setAttribute("aria-expanded", "false");
  }

  const isOpen = () => host && host.style.display !== "none" && current;

  // ---------- Icono dentro del campo ----------

  /// Campo donde va el icono: el de usuario del formulario (o la contraseña si no hay usuario),
  /// para no chocar con el ojo de «mostrar contraseña» que muchas webs ponen a la derecha.
  function badgeTarget(field) {
    if (mode !== "login") return field; // tarjetas e identidades: en el campo que tienes delante
    const { user, password } = pair(field);
    return user && visible(user) ? user : password;
  }

  let badgeButton = null;

  function ensureBadge() {
    if (badgeHost?.isConnected) return;
    badgeHost = document.createElement("hush-badge");
    badgeHost.style.cssText = "all: initial; position: fixed; z-index: 2147483646; top: 0; left: 0; display: none;";
    const root = badgeHost.attachShadow({ mode: "closed" });
    // Un botón de 28 px (fácil de pulsar) con el icono de la app; bloqueada, con un candado en la esquina.
    root.innerHTML = `<style>
      button { all: initial; position: relative; display: grid; place-items: center; width: var(--size, 28px); height: var(--size, 28px);
        cursor: pointer; border-radius: 8px; transition: background-color .12s, transform .12s; }
      .icon { width: var(--icon, 20px); height: var(--icon, 20px); border-radius: 5px; background: url("${APP_ICON}") center / contain no-repeat;
        box-shadow: 0 1px 2px rgba(0,0,0,.18); }
      button:hover, button[aria-expanded="true"] { background: rgba(127,127,127,.16); }
      button:active { transform: scale(.94); }
      .lock { display: none; position: absolute; right: 0; bottom: 0; width: 14px; height: 14px; border-radius: 50%;
        background: #ffffff; color: #0d0d0d; box-shadow: 0 0 0 1px rgba(0,0,0,.14), 0 1px 2px rgba(0,0,0,.15); place-items: center; }
      .lock svg { width: 9px; height: 9px; display: block; }
      button.locked .lock { display: grid; }
      button:focus-visible { outline: 2px solid #0a6cff; outline-offset: 1px; }
      @media (prefers-color-scheme: dark) { .icon { box-shadow: 0 0 0 1px rgba(255,255,255,.16); } }
    </style><button type="button" aria-haspopup="listbox" aria-expanded="false"><span class="icon"></span><span class="lock">${LOCK_ICON.replace('stroke-width="1.6"', 'stroke-width="2.2"')}</span></button>`;
    document.documentElement.appendChild(badgeHost);
    badgeHost.addEventListener("mousedown", (event) => event.preventDefault()); // el campo no pierde el foco
    badgeButton = root.querySelector("button");
    paintBadge();
    badgeButton.addEventListener("click", (event) => {
      if (!event.isTrusted || !badgeField) return;
      if (isOpen()) return hide();
      const field = focusedInput() && fieldMode(focusedInput()) === mode ? focusedInput() : badgeField;
      dismissed.delete(field);
      field.focus({ preventScroll: true });
      show(field);
    });
  }

  function paintBadge() {
    if (!badgeButton) return;
    badgeButton.classList.toggle("locked", locked);
    const label = locked ? "Hush está bloqueada: pulsa para desbloquear"
      : { login: "Rellenar con Hush", card: "Rellenar la tarjeta con Hush", identity: "Rellenar tus datos con Hush" }[mode];
    badgeButton.title = label;
    badgeButton.setAttribute("aria-label", label);
  }

  function placeBadge() {
    if (!badgeHost || !badgeField) return;
    if (!badgeField.isConnected || !visible(badgeField)) return hideBadge();
    const rect = badgeField.getBoundingClientRect();
    // El botón se adapta al alto del campo: 28 px en un campo normal, menos en uno pequeño.
    const size = Math.round(Math.max(20, Math.min(28, rect.height - 8)));
    const icon = Math.round(size * 0.72);
    badgeButton.style.setProperty("--size", `${size}px`);
    badgeButton.style.setProperty("--icon", `${icon}px`);
    const inset = Math.max(4, Math.min(8, (rect.height - size) / 2));
    badgeHost.style.left = `${rect.right - size - inset}px`;
    badgeHost.style.top = `${rect.top + (rect.height - size) / 2}px`;
  }

  /// Campo con el foco, también dentro de un Shadow DOM abierto.
  function focusedInput() {
    let el = document.activeElement;
    while (el?.shadowRoot?.activeElement) el = el.shadowRoot.activeElement;
    return el instanceof HTMLInputElement ? el : null;
  }

  /// Pone el icono en el formulario del campo. Devuelve si hay algo que ofrecer.
  async function showBadge(field) {
    const target = badgeTarget(field);
    if (!target) return false;
    await loadEntries();
    // La app puede tardar en contestar: si mientras tanto has cambiado de campo, aquí ya no va.
    if (focusedInput() !== field) return false;
    // Solo si hay algo que ofrecer: cuentas de esta web o Hush bloqueada.
    if (!entries || (!locked && entries.length === 0)) return false;
    ensureBadge();
    badgeField = target;
    badgeHost.style.display = "block";
    placeBadge();
    return true;
  }

  function hideBadge() {
    if (badgeHost) badgeHost.style.display = "none";
    badgeField = null;
  }

  /// Al enfocar un campo de login: el icono siempre y, si es claramente un inicio de sesión y está vacío, la lista.
  async function offer(field) {
    if (!(await showBadge(field))) return;
    if (isOpen() || focusedInput() !== field || dismissed.has(field)) return;
    if (mode === "login") {
      // Un usuario ya escrito (o que recuerda la web) no impide abrirla; una contraseña escrita, sí.
      if (isPassword(field) && field.value) return;
      if (!isClearLogin(field)) return watchForm(field);
    } else if (field.value) {
      return; // tarjetas e identidades: sola, solo en un campo vacío; si no, con el icono o ↓
    }
    if (locked) {
      if (lockedOffered) return; // bloqueada, el aviso se abre solo una vez; luego, con el icono
      lockedOffered = true;
    }
    show(field);
  }

  /// Usuario dudoso enfocado: si la web añade o enseña después la contraseña (SPA), se vuelve a mirar mientras
  /// siga con el foco, como mucho 10 s.
  let watcher = null;
  function watchForm(field) {
    watcher?.disconnect();
    if (isPassword(field)) return;
    let timer = null;
    const started = Date.now();
    watcher = new MutationObserver(() => {
      if (focusedInput() !== field || Date.now() - started > 10000) return watcher?.disconnect();
      clearTimeout(timer);
      timer = setTimeout(() => {
        if (focusedInput() === field && isClearLogin(field)) { watcher?.disconnect(); offer(field); }
      }, 150);
    });
    watcher.observe(field.getRootNode(), { childList: true, subtree: true, attributes: true, attributeFilter: ["style", "class", "hidden", "type"] });
  }

  /// Mira el campo enfocado. Se hace un instante después del foco, y otra vez poco más tarde: hay webs que
  /// quitan «readonly» al enfocar o enseñan el formulario con una animación.
  function check(field, attempt = 0) {
    if (focusedInput() !== field) return;
    const kind = fieldMode(field);
    if (kind) {
      if (current && current !== field) hide();
      setMode(kind);
      offer(field);
    } else if (attempt < 2 && field.isConnected) {
      setTimeout(() => check(field, attempt + 1), attempt === 0 ? 150 : 400);
    } else if (badgeField && field !== badgeField) {
      hideBadge(); // otro campo que no es de login (un buscador, por ejemplo)
    }
  }

  document.addEventListener("focusin", (event) => {
    if (!event.isTrusted || event.target === host || event.target === badgeHost) return;
    if (performance.now() < fillingUntil) return; // Hush pasando por los campos al rellenar
    const field = event.composedPath()[0];
    if (current && current !== field) hide();
    watcher?.disconnect();
    if (field instanceof HTMLInputElement) {
      if (badgeField && scopeOf(field) !== scopeOf(badgeField)) hideBadge();
      setTimeout(() => check(field), 0);
    } else {
      hideBadge();
    }
  }, true);

  // Si la web dio el foco al campo antes de que cargara Hush, no habrá «focusin»: se mira al arrancar.
  const initial = focusedInput();
  if (initial) check(initial);

  // Pulsar un campo que ya tenía el foco y no enseña la lista: se abre (es una petición explícita, aunque antes
  // la cerraras con Esc). Si aún no había icono (la web enfocó el campo antes de cargar Hush), se pone.
  let focusedBeforeClick = null;
  document.addEventListener("mousedown", (event) => {
    if (!event.isTrusted) return;
    focusedBeforeClick = focusedInput();
    if (isOpen() && event.target !== host && event.target !== badgeHost && event.composedPath()[0] !== current) hide();
  }, true);
  document.addEventListener("click", (event) => {
    if (!event.isTrusted) return;
    const field = event.composedPath()[0];
    if (!(field instanceof HTMLInputElement) || field !== focusedInput()) return;
    const kind = fieldMode(field);
    if (!kind || kind !== mode) return;
    if (field === focusedBeforeClick && !isOpen() && badgeField && (kind !== "login" || isClearLogin(field))) {
      dismissed.delete(field);
      show(field);
    } else if (!badgeField) {
      offer(field);
    }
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
        && fieldMode(target) === mode && badgeHost?.style.display !== "none") {
      event.preventDefault();
      dismissed.delete(target);
      show(target).then(() => {
        if (isOpen()) { highlighted = 0; render(); }
      });
      return;
    }
    if (!isOpen() || target !== current) return;
    const count = itemCount();
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      highlighted = event.key === "ArrowDown"
        ? (highlighted + 1) % count
        : (highlighted <= 0 ? count - 1 : highlighted - 1);
      render();
    } else if (event.key === "Enter" && highlighted >= 0) {
      event.preventDefault();
      event.stopPropagation();
      if (locked) unlockAndWait();
      else choose(entries[highlighted]);
    } else if (event.key === "Escape") {
      event.preventDefault();
      dismissed.add(current);
      hide(); // Esc: la lista se aparta y no vuelve sola a este campo (el icono sigue ahí).
    } else if (event.key === "Tab" || event.key.length === 1) {
      hide(); // escribir a mano o pasar al siguiente campo: la lista se aparta.
    }
  }, true);

  // Al volver a la pestaña con el campo aún enfocado: Hush puede haberse bloqueado entretanto.
  window.addEventListener("focus", () => {
    if (!badgeField) return;
    loadEntries().then(() => {
      if (!isOpen()) return;
      if (!entries || (!locked && entries.length === 0)) return hide();
      highlighted = -1; // la lista puede haber cambiado: nada elegido
      render();
    });
  });

  const reposition = () => { place(); placeBadge(); };
  window.addEventListener("scroll", reposition, true);
  window.addEventListener("resize", reposition);

  // Identificador efímero del documento, solo en el mundo aislado de la extensión.
  const agentDocument = Array.from(crypto.getRandomValues(new Uint32Array(4))).join("-");

  // Relleno pedido desde la ventanita o con ⇧⌘L.
  api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    // La tarjeta elegida en otro marco de esta pestaña (la página o el marco de la pasarela de pago).
    if (message?.type === "hush-fill-form") {
      if (message.origin !== location.origin || message.kind !== "card" || location.protocol !== "https:") return;
      const active = focusedInput();
      fillForm(active && formInfo(active)?.kind === "card" ? active : null, "card", message.values || {}, true);
      return;
    }
    if (message?.type === "hush-agent-probe") {
      if (inFrame && (innerWidth < 20 || innerHeight < 10)) return;
      const field = firstLoginField();
      sendResponse({ document: agentDocument, origin: self.origin, user: !!field && !isPassword(field), password: isPassword(field) });
      return;
    }
    if (message?.type === "hush-agent-write") {
      if (message.document !== agentDocument || message.origin !== self.origin) return;
      if (siteOff) {
        sendResponse({ error: "site-disabled" });
        return;
      }
      const field = firstLoginField();
      if (!Number.isFinite(message.deadline) || Date.now() >= message.deadline) {
        sendResponse({ error: "timeout" });
        return;
      }
      const filled = [];
      fill(field, message.user, message.password, filled, message.deadline);
      sendResponse(!filled.length && Date.now() >= message.deadline ? { error: "timeout" } : { filled });
      return;
    }
    if (message?.type !== "hush-fill") return;
    // Solo la página para la que se pidió: si la pestaña ha cambiado de web entretanto, no se rellena.
    if (message.origin !== location.origin) return;
    const active = focusedInput();
    const field = active && isLoginField(active) ? active : firstLoginField();
    // Se contesta si había dónde rellenar (un agente lo necesita saber; la ventanita lo ignora). Nunca la contraseña.
    sendResponse({ filled: fill(field, message.user, message.password) });
  });
})();
