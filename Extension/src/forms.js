// Formularios de pago y de datos personales: qué pide cada campo y qué valor le toca.
// Solo lógica, sin tocar la página: content.js la usa para ofrecer tarjetas e identidades y para rellenarlas,
// y los tests (Tests/Extension) la prueban con node.
((root) => {
  // ---------- Qué dice el campo de sí mismo ----------

  /// Minúsculas, sin acentos, y «firstName», «first_name» o «first-name» como «first name».
  function normalize(text) {
    return String(text || "")
      .replace(/([a-z])([A-Z])/g, "$1 $2")
      .normalize("NFD").replace(/[̀-ͯ]/g, "")
      .toLowerCase()
      .replace(/[_\-.[\]():*]+/g, " ")
      .replace(/\s+/g, " ")
      .replace(/\banio\b/g, "ano") // «anio» es como se escribe «año» sin la ñ en muchos formularios
      .trim();
  }

  const CARD_TOKENS = new Set(["cc-name", "cc-given-name", "cc-family-name", "cc-number", "cc-exp", "cc-exp-month", "cc-exp-year", "cc-csc", "cc-type"]);
  const IDENTITY_TOKENS = new Set(["name", "given-name", "additional-name", "family-name", "email", "tel", "tel-national", "organization",
    "street-address", "address-line1", "address-line2", "address-line3", "postal-code", "address-level1", "address-level2",
    "country", "country-name", "bday", "bday-day", "bday-month", "bday-year"]);
  const ALIASES = { "tel-national": "tel", "address-line3": "address-line2" };

  /// El campo según su `autocomplete` («shipping street-address», «section-pago cc-number»…).
  function fromAutocomplete(value) {
    const tokens = String(value || "").toLowerCase().split(/\s+/).filter(Boolean);
    for (let i = tokens.length - 1; i >= 0; i--) {
      const token = tokens[i];
      if (CARD_TOKENS.has(token)) return { kind: "card", field: ALIASES[token] || token };
      if (IDENTITY_TOKENS.has(token)) return { kind: "identity", field: ALIASES[token] || token };
      if (["username", "current-password", "new-password", "one-time-code", "webauthn"].includes(token)) return { kind: "login" };
    }
    return null;
  }

  // Lo que no es para rellenar: buscadores, cupones, códigos de un solo uso…
  const IGNORE = /\b(search|buscar|busqueda|query|coupon|cupon|promo|voucher|captcha|otp|totp|one time|newsletter|gift|regalo|password|contrasena|username|usuario|login|message|mensaje|comment|comentario)\b/;

  // Por orden: lo más concreto primero («código postal» antes que «código», «nombre de la empresa» antes que «nombre»).
  const CARD_RULES = [
    ["cc-csc", /\b(cvv2?|cvc2?|csc|cvn|cid)\b|security code|codigo de seguridad|card code|card verification|verification (code|number)|codigo de verificacion/],
    ["cc-name", /card ?holder|holder name|name on (the )?card|nombre (en|de|del titular de) (la )?tarjeta|\btitular\b|\bcc ?name\b|name ?on ?card/],
    ["cc-exp-month", /\b(exp|expiry|expiration|cad|caducidad|venc|vencimiento|valid)\w* ?(month|mes|mm(?! ?\/? ?(aa|yy)))\b|\b(month|mes) (de )?(exp|cad|venc)/],
    ["cc-exp-year", /\b(exp|expiry|expiration|cad|caducidad|venc|vencimiento|valid)\w* ?(year|ano|yy|yyyy|aa|aaaa)\b|\b(year|ano) (de )?(exp|cad|venc)/],
    ["cc-exp", /expir|expiry|\bexp ?date\b|caducidad|vencimiento|fecha de caducidad|valid (thru|until)|\bmm ?\/ ?(aa|yy)|\bmm ?(aa|yy)\b/],
    ["cc-type", /card ?(type|brand)|tipo de (la )?tarjeta|marca de (la )?tarjeta/],
    ["cc-number", /card ?number|card ?no\b|card ?num|\bcc ?(num|number|no)\b|credit ?card\b(?! (holder|name|exp))|numero de (la )?tarjeta|numero tarjeta|n de tarjeta|\btarjeta\b(?! (de )?(regalo|fidelidad|holder))|\bpan\b|debit card/],
  ];

  const IDENTITY_RULES = [
    ["email", /e ?mail|correo/],
    ["document", /\b(dni|nie|nif|cif|passport|pasaporte|document(o)?( number| de identidad| nacional)?|id number|national id|identity (card|number)|numero de identificacion|identificacion fiscal|tax id)\b/],
    ["bday-day", /\b(birth|nacimiento|bday|dob)\w* ?(day|dia|dd)\b|\b(day|dia) (de )?(birth|nacimiento)/],
    ["bday-month", /\b(birth|nacimiento|bday|dob)\w* ?(month|mes|mm)\b|\b(month|mes) (de )?(birth|nacimiento)/],
    ["bday-year", /\b(birth|nacimiento|bday|dob)\w* ?(year|ano|yyyy|aaaa)\b|\b(year|ano) (de )?(birth|nacimiento)/],
    ["bday", /birth|nacimiento|\bbday\b|\bdob\b|cumpleanos/],
    ["tel", /phone|telefono|\bmovil\b|mobile|\btel\b|celular|\bphone\b/],
    ["postal-code", /\bzip\b|zip ?code|postal|post ?code|\bcp\b|codigo postal|\bpostcode\b/],
    ["address-line2", /address ?(line)? ?2\b|\baddress2\b|apartment|\bapt\b|suite|\bpiso\b|\bpuerta\b|\bplanta\b|\bfloor\b|escalera|numero y piso|\bbloque\b/],
    ["address-number", /house ?(number|no)|street ?(number|no)|building ?number|\bnumero\b|\bnum\b|\bportal\b/],
    ["address-level2", /\bcity\b|ciudad|localidad|\btown\b|poblacion|municipio|locality/],
    ["address-level1", /province|provincia|\bstate\b|\bregion\b|county|comunidad autonoma/],
    ["country-name", /country|\bpais\b|\bnation/],
    ["organization", /company|empresa|organi[sz]ation|business name|razon social|\bcompania\b/],
    ["name", /full ?name|nombre completo|nombre y apellidos?/], // antes que «apellidos» suelto
    ["family-name", /last ?name|surname|family ?name|\blname\b|apellido/],
    ["given-name", /first ?name|given ?name|\bfname\b|forename|\bnombre\b(?! (de usuario|completo|y apellidos))/],
    ["name", /full ?name|nombre completo|nombre y apellidos|your name|\bname\b/],
    ["address-line1", /address|direccion|street|\bcalle\b|domicilio|\baddr\b|\bvia\b/],
  ];

  // Mes o año sin más: de la caducidad si en el formulario hay una tarjeta.
  const GENERIC_MONTH = /^(mm|month|mes)$|\bmonth\b|\bmes\b/;
  const GENERIC_YEAR = /^(yy|yyyy|aa|aaaa|year|ano)$|\byear\b|\bano\b/;

  /**
   * Qué pide un campo. `d` describe el campo (lo arma content.js):
   * { tag, type, autocomplete, name, id, placeholder, label, aria, maxLength }.
   * Devuelve { kind: "card" | "identity", field } (`field` con los nombres de `autocomplete`), { kind: "login" } o null.
   * `generic: true` marca un mes o un año suelto, que solo cuenta si el formulario tiene una tarjeta.
   */
  function classify(d) {
    const type = String(d.type || "").toLowerCase();
    if (["password", "hidden", "submit", "button", "checkbox", "radio", "file", "image", "reset", "search", "range", "color"].includes(type)) {
      return type === "password" ? { kind: "login" } : null;
    }
    const auto = fromAutocomplete(d.autocomplete);
    if (auto) return auto;
    const text = normalize([d.name, d.id, d.placeholder, d.label, d.aria].filter(Boolean).join(" "));
    if (!text && type !== "email" && type !== "tel") return null;
    if (IGNORE.test(text)) return null;
    for (const [field, rule] of CARD_RULES) if (rule.test(text)) return { kind: "card", field };
    if (type === "email") return { kind: "identity", field: "email" };
    if (type === "tel") return { kind: "identity", field: "tel" };
    for (const [field, rule] of IDENTITY_RULES) if (rule.test(text)) return { kind: "identity", field };
    if (GENERIC_MONTH.test(text)) return { kind: "card", field: "cc-exp-month", generic: true };
    if (GENERIC_YEAR.test(text)) return { kind: "card", field: "cc-exp-year", generic: true };
    return null;
  }

  /**
   * Todos los campos de un formulario a la vez, porque el contexto importa:
   * - con una contraseña es un inicio de sesión o un registro: ahí no se ofrecen identidades;
   * - es de tarjeta si tiene el número (o el CVV y la caducidad);
   * - es de datos personales si tiene al menos dos campos de identidad.
   * `context.cardContext`: ya se sabe que es un pago (el marco de una pasarela, o la página que la incrusta),
   * así que cualquier campo de tarjeta vale aunque el número esté en otro marco.
   * Devuelve un array paralelo a `list` con { kind, field } o null.
   */
  function classifyScope(list, context = {}) {
    const raw = list.map(classify);
    const fields = (kind) => raw.filter((r) => r && r.kind === kind && !r.generic).map((r) => r.field);
    const card = fields("card");
    const isCard = card.includes("cc-number") || (card.includes("cc-csc") && card.some((f) => f.startsWith("cc-exp")))
      || (!!context.cardContext && card.length > 0);
    const hasPassword = list.some((d) => String(d.type || "").toLowerCase() === "password");
    const isIdentity = !hasPassword && new Set(fields("identity")).size >= 2;
    return raw.map((r) => {
      if (!r || r.kind === "login") return null;
      if (r.kind === "card") return isCard ? { kind: "card", field: r.field } : null;
      return isIdentity ? { kind: "identity", field: r.field } : null;
    });
  }

  // ---------- Qué valor toca ----------

  /// La caducidad en un solo campo: «MM/AA» salvo que el campo pida el año entero o no admita la barra.
  function expiry(values, d) {
    const month = values["cc-exp-month"], year = values["cc-exp-year"];
    if (!month || !year) return null;
    if (String(d.type).toLowerCase() === "month") return `${year}-${month}`;
    const hint = normalize(d.placeholder || d.label || "");
    const max = Number(d.maxLength) > 0 ? Number(d.maxLength) : 0;
    const fullYear = /yyyy|aaaa/.test(hint) || max >= 7;
    if (max === 4) return month + year.slice(-2);
    const separator = /mm ?- ?(aa|yy)/.test(hint) ? "-" : "/";
    const spaced = /mm \/ (aa|yy)/.test(String(d.placeholder || "").toLowerCase()) ? " / " : separator;
    return month + spaced + (fullYear ? year : year.slice(-2));
  }

  /// La fecha de nacimiento según el campo: ISO en un campo de fecha; si no, como diga su ejemplo (DD/MM/AAAA por defecto).
  function birthDate(values, d) {
    const day = values["bday-day"], month = values["bday-month"], year = values["bday-year"];
    if (!day || !month || !year) return values.bday || null;
    if (String(d.type).toLowerCase() === "date") return `${year}-${month}-${day}`;
    const hint = normalize(d.placeholder || "");
    if (/^(yyyy|aaaa)/.test(hint)) return `${year}-${month}-${day}`;
    if (/^mm/.test(hint)) return `${month}/${day}/${year}`;
    const separator = /dd ?- ?mm/.test(hint) ? "-" : /dd ?\. ?mm/.test(hint) ? "." : "/";
    return [day, month, year].join(separator);
  }

  /// El teléfono cabe en el campo: sin espacios y, si solo admite 9 cifras, sin el prefijo +34.
  function phone(value, d) {
    const max = Number(d.maxLength) > 0 ? Number(d.maxLength) : 0;
    if (!max || value.length <= max) return value;
    let digits = value.replace(/[^\d+]/g, "");
    if (digits.length > max) digits = digits.replace(/^(\+|00)34/, "");
    if (digits.length > max) digits = digits.replace(/^\+\d{1,3}/, "");
    return digits.slice(0, max);
  }

  /**
   * Valor de un campo de texto. `values` son los que da Hush al elegir (cc-number, given-name…).
   * `options.fullName`: no hay campo de apellidos, así que el nombre va entero en «nombre».
   */
  function valueFor(field, values, d, options = {}) {
    switch (field) {
      case "cc-exp": return expiry(values, d);
      case "cc-exp-year": {
        const year = values["cc-exp-year"];
        if (!year) return null;
        const hint = normalize(d.placeholder || "");
        return Number(d.maxLength) === 2 || /^(yy|aa)$/.test(hint) ? year.slice(-2) : year;
      }
      case "bday": return birthDate(values, d);
      case "tel": return values.tel ? phone(values.tel, d) : null;
      case "given-name": return (options.fullName ? values.name : values["given-name"]) || null;
      case "name": return values.name || null;
      case "address-line1": {
        // Con un campo aparte para el número, la calle va sin él (y el piso, sin el número si lo llevaba).
        const parts = options.hasNumber ? addressParts(values) : { street: values["address-line1"], extra: values["address-line2"] };
        return (options.noLine2 ? [parts.street, parts.extra].filter(Boolean).join(", ") : parts.street) || null;
      }
      case "address-line2": return (options.hasNumber ? addressParts(values).extra : values["address-line2"]) || null;
      case "address-number": return addressParts(values).number;
      case "cc-given-name": return holderParts(values["cc-name"])[0] || null;
      case "cc-family-name": return holderParts(values["cc-name"])[1] || null;
      case "country": return countryCode(values["country-name"] || "");
      case "cc-number": {
        const number = values["cc-number"];
        if (!number) return null;
        // Si el campo enseña el número en grupos («0000 0000 0000 0000»), con espacios.
        return /\d{4} \d{4}|0000 0000|x{4} x{4}/i.test(String(d.placeholder || "")) && number.length === 16
          ? number.replace(/(\d{4})(?=\d)/g, "$1 ") : number;
      }
      default: return values[field] ?? null;
    }
  }

  /// «Calle Mayor 5» → calle «Calle Mayor» y número «5» (también «Calle Mayor, nº 5B»).
  function splitStreet(text) {
    const match = String(text || "").trim().match(/^(.*?)[,\s]+(?:n[ºo°.]*\s*)?(\d+\s?[a-z]?)$/i);
    return match ? { street: match[1].trim(), number: match[2].replace(/\s/g, "") } : { street: String(text || "").trim(), number: null };
  }

  /// Calle, número y piso, venga el número al final de la calle («Calle Mayor 5») o al principio del piso («5, 2º B»).
  function addressParts(values) {
    const { street, number } = splitStreet(values["address-line1"]);
    const extra = String(values["address-line2"] || "").trim();
    if (number) return { street, number, extra };
    const match = extra.match(/^(?:n[ºo°.]*\s*)?(\d+\s?[a-z]?)\s*(?:,\s*|$)(.*)$/i);
    return match ? { street, number: match[1].replace(/\s/g, ""), extra: match[2].trim() } : { street, number: null, extra };
  }

  /// Titular «LUCÍA MARTÍN ORTEGA» → nombre «LUCÍA» y apellidos «MARTÍN ORTEGA».
  function holderParts(holder) {
    const words = String(holder || "").trim().split(/\s+/).filter(Boolean);
    return [words[0] || "", words.slice(1).join(" ")];
  }

  // ---------- Listas desplegables ----------

  const MONTHS = [
    ["ene", "jan"], ["feb"], ["mar"], ["abr", "apr"], ["may"], ["jun"],
    ["jul"], ["ago", "aug"], ["sep", "set"], ["oct"], ["nov"], ["dic", "dec"],
  ];

  /// Códigos de país (ES, FR…) que corresponden a un nombre en español o en inglés («España», «Spain»).
  let countryNames = null;
  function countryCode(name) {
    const wanted = normalize(name);
    if (!wanted) return null;
    if (/^[a-z]{2}$/.test(wanted)) return wanted.toUpperCase();
    if (!countryNames) {
      countryNames = new Map();
      try {
        const es = new Intl.DisplayNames(["es"], { type: "region" }), en = new Intl.DisplayNames(["en"], { type: "region" });
        for (let a = 65; a <= 90; a++) for (let b = 65; b <= 90; b++) {
          const code = String.fromCharCode(a, b);
          for (const names of [es, en]) {
            const label = names.of(code);
            if (label && label !== code) countryNames.set(normalize(label), code);
          }
        }
      } catch {}
    }
    return countryNames.get(wanted) || null;
  }

  /**
   * Qué opción elegir en un desplegable. `options` son { value, text }. Devuelve el `value` de la opción o null.
   */
  function optionFor(field, values, options) {
    const items = options.map((o) => ({ value: String(o.value ?? ""), raw: String(o.text ?? ""), text: normalize(o.text), norm: normalize(o.value) }));
    const pick = (test) => items.find((o) => o.value !== "" && test(o))?.value ?? null;
    const number = (text) => (/^\d+$/.test(text) ? Number(text) : NaN);
    switch (field) {
      case "cc-exp-month":
      case "bday-month": {
        const month = Number(values[field]);
        if (!month) return null;
        const names = MONTHS[month - 1];
        return pick((o) => number(o.norm) === month || number(o.text) === month
          || /^\d{1,2}\b/.test(o.text) && Number(o.text.match(/^\d{1,2}/)[0]) === month
          || names.some((n) => o.text.startsWith(n)));
      }
      case "cc-exp-year":
      case "bday-year": {
        const year = values[field];
        if (!year) return null;
        return pick((o) => o.norm === year || o.text === year) ?? pick((o) => o.norm === year.slice(-2) || o.text === year.slice(-2));
      }
      case "bday-day": {
        const day = Number(values[field]);
        return day ? pick((o) => number(o.norm) === day || number(o.text) === day) : null;
      }
      case "country":
      case "country-name": {
        const name = normalize(values["country-name"]);
        if (!name) return null;
        const code = countryCode(name);
        return pick((o) => o.text === name || o.norm === name)
          ?? (code ? pick((o) => o.value.toUpperCase() === code || o.text === normalize(code)) : null)
          ?? (code ? pick((o) => countryCode(o.raw) === code) : null);
      }
      case "cc-type": {
        const brand = normalize(values["cc-type"]);
        if (!brand) return null;
        const key = brand.startsWith("american") ? "amex" : brand.split(" ")[0];
        return pick((o) => o.text.includes(key) || o.norm.includes(key) || (key === "amex" && o.text.includes("american")));
      }
      default: {
        const value = normalize(valueFor(field, values, {}) ?? "");
        if (!value) return null;
        return pick((o) => o.text === value || o.norm === value) ?? pick((o) => o.text.startsWith(value) || value.startsWith(o.text) && o.text.length > 2);
      }
    }
  }

  // ---------- Pasarelas de pago ----------

  // Marcos de pago incrustados que se reconocen sin dudas: el número va en un iframe del proveedor y no en la web.
  const PAYMENT_HOSTS = ["stripe.com", "stripecdn.com", "adyen.com", "adyenpayments.com", "braintreegateway.com", "braintree-api.com",
    "checkout.com", "redsys.es", "paypal.com", "squareup.com", "squarecdn.com", "mollie.com", "recurly.com", "worldpay.com", "klarna.com"];

  function isPaymentHost(hostname) {
    const host = String(hostname || "").toLowerCase().replace(/\.$/, "");
    return PAYMENT_HOSTS.some((h) => host === h || host.endsWith("." + h));
  }

  const api = { normalize, classify, classifyScope, valueFor, optionFor, isPaymentHost, countryCode, PAYMENT_HOSTS };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.__hushForms = api;
})(globalThis);
