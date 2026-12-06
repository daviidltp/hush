// Detector de formularios de la extensión (Extension/src/forms.js): node --test Tests/Extension
const test = require("node:test");
const assert = require("node:assert/strict");
const forms = require("../../Extension/src/forms.js");

const field = (d) => ({ type: "text", ...d });
const kinds = (list) => forms.classifyScope(list.map(field)).map((r) => (r ? `${r.kind}:${r.field}` : null));

test("autocomplete manda, también con sección y envío", () => {
  assert.deepEqual(forms.classify(field({ autocomplete: "section-pago cc-number" })), { kind: "card", field: "cc-number" });
  assert.deepEqual(forms.classify(field({ autocomplete: "shipping street-address" })), { kind: "identity", field: "street-address" });
  assert.deepEqual(forms.classify(field({ autocomplete: "billing country" })), { kind: "identity", field: "country" });
  assert.deepEqual(forms.classify(field({ autocomplete: "username" })), { kind: "login" });
});

test("pago en español: número, titular, caducidad y CVV", () => {
  assert.deepEqual(kinds([
    { name: "numeroTarjeta", label: "Número de la tarjeta" },
    { id: "titular", label: "Titular de la tarjeta" },
    { name: "caducidad", placeholder: "MM/AA" },
    { name: "cvv", label: "CVV" },
  ]), ["card:cc-number", "card:cc-name", "card:cc-exp", "card:cc-csc"]);
});

test("pago en inglés con mes y año separados", () => {
  assert.deepEqual(kinds([
    { name: "card_number", label: "Card number" },
    { name: "name_on_card" },
    { tag: "select", name: "exp_month", label: "Month" },
    { tag: "select", name: "exp_year", label: "Year" },
    { name: "security_code", label: "Security code" },
  ]), ["card:cc-number", "card:cc-name", "card:cc-exp-month", "card:cc-exp-year", "card:cc-csc"]);
});

test("pago en español con desplegables de mes y año («anio» sin ñ)", () => {
  assert.deepEqual(kinds([
    { id: "num", name: "numero_tarjeta", label: "Número de tarjeta" },
    { tag: "select", id: "mes", name: "mes_caducidad", label: "Mes" },
    { tag: "select", id: "anio", name: "anio_caducidad", label: "Año" },
    { id: "cvv", name: "cvv", label: "CVV" },
  ]), ["card:cc-number", "card:cc-exp-month", "card:cc-exp-year", "card:cc-csc"]);
});

test("mes y año sueltos solo cuentan con una tarjeta en el formulario", () => {
  assert.deepEqual(kinds([{ name: "cc", label: "Card number" }, { name: "mm" }, { name: "yy" }]), ["card:cc-number", "card:cc-exp-month", "card:cc-exp-year"]);
  assert.deepEqual(kinds([{ name: "mm" }, { name: "yy" }]), [null, null]);
});

test("en el marco de una pasarela, un campo de tarjeta suelto ya es un pago", () => {
  const exp = [field({ autocomplete: "cc-exp" })];
  assert.deepEqual(forms.classifyScope(exp), [null]);
  assert.deepEqual(forms.classifyScope(exp, { cardContext: true }), [{ kind: "card", field: "cc-exp" }]);
  assert.deepEqual(forms.classifyScope([field({ name: "cardholder" })], { cardContext: true }), [{ kind: "card", field: "cc-name" }]);
});

test("datos personales en español", () => {
  assert.deepEqual(kinds([
    { name: "nombre", label: "Nombre" },
    { name: "apellidos", label: "Apellidos" },
    { type: "email", name: "correo" },
    { type: "tel", name: "movil" },
    { name: "dni", label: "DNI/NIE" },
    { name: "direccion", label: "Dirección" },
    { name: "piso", label: "Piso y puerta" },
    { name: "cp", label: "Código postal" },
    { name: "localidad" },
    { name: "provincia" },
    { tag: "select", name: "pais", label: "País" },
    { name: "empresa", label: "Nombre de la empresa" },
    { type: "date", name: "fecha_nacimiento" },
  ]), ["identity:given-name", "identity:family-name", "identity:email", "identity:tel", "identity:document",
    "identity:address-line1", "identity:address-line2", "identity:postal-code", "identity:address-level2",
    "identity:address-level1", "identity:country-name", "identity:organization", "identity:bday"]);
});

test("shipping form in English", () => {
  assert.deepEqual(kinds([
    { name: "firstName" }, { name: "lastName" }, { name: "address1", label: "Street address" },
    { name: "address2", label: "Apartment, suite, etc." }, { name: "city" }, { name: "state" }, { name: "zip" }, { name: "phone" },
  ]), ["identity:given-name", "identity:family-name", "identity:address-line1", "identity:address-line2",
    "identity:address-level2", "identity:address-level1", "identity:postal-code", "identity:tel"]);
});

test("con contraseña es un inicio de sesión o un registro: nada de identidades", () => {
  assert.deepEqual(kinds([{ type: "email", name: "email" }, { name: "nombre" }, { type: "password", name: "password" }]), [null, null, null]);
});

test("un correo suelto no es un formulario de datos personales", () => {
  assert.deepEqual(kinds([{ type: "email", name: "email" }]), [null]);
});

test("buscadores, cupones y usuario no se tocan", () => {
  assert.equal(forms.classify(field({ name: "q", placeholder: "Buscar" })), null);
  assert.equal(forms.classify(field({ name: "coupon_code", label: "Código promocional" })), null);
  assert.equal(forms.classify(field({ type: "search", name: "address" })), null);
});

const card = { "cc-name": "ANA GARCIA", "cc-number": "4242424242424242", "cc-csc": "123", "cc-exp-month": "03", "cc-exp-year": "2029", "cc-type": "Visa" };

test("caducidad en el formato del campo", () => {
  assert.equal(forms.valueFor("cc-exp", card, { placeholder: "MM/AA" }), "03/29");
  assert.equal(forms.valueFor("cc-exp", card, { placeholder: "MM / YY" }), "03 / 29");
  assert.equal(forms.valueFor("cc-exp", card, { placeholder: "MM/AAAA" }), "03/2029");
  assert.equal(forms.valueFor("cc-exp", card, { maxLength: 4 }), "0329");
  assert.equal(forms.valueFor("cc-exp-year", card, { maxLength: 2 }), "29");
  assert.equal(forms.valueFor("cc-exp-year", card, {}), "2029");
  assert.equal(forms.valueFor("cc-number", card, { placeholder: "0000 0000 0000 0000" }), "4242 4242 4242 4242");
  assert.equal(forms.valueFor("cc-number", card, {}), "4242424242424242");
});

const ana = { "given-name": "Ana", "family-name": "García López", name: "Ana García López", tel: "+34 600 123 456",
  "address-line1": "Calle Mayor 5", "address-line2": "3º B", "street-address": "Calle Mayor 5, 3º B",
  "country-name": "España", "address-level1": "Málaga", "bday-day": "15", "bday-month": "04", "bday-year": "1990", bday: "1990-04-15" };

test("identidad: nombre entero si no hay apellidos, teléfono que cabe y fecha de nacimiento", () => {
  assert.equal(forms.valueFor("given-name", ana, {}, { fullName: true }), "Ana García López");
  assert.equal(forms.valueFor("given-name", ana, {}), "Ana");
  assert.equal(forms.valueFor("tel", ana, { maxLength: 9 }), "600123456");
  assert.equal(forms.valueFor("tel", ana, {}), "+34 600 123 456");
  assert.equal(forms.valueFor("bday", ana, { type: "date" }), "1990-04-15");
  assert.equal(forms.valueFor("bday", ana, { placeholder: "dd/mm/aaaa" }), "15/04/1990");
  assert.equal(forms.valueFor("bday", ana, { placeholder: "MM/DD/YYYY" }), "04/15/1990");
  assert.equal(forms.valueFor("address-line1", ana, {}, { noLine2: true }), "Calle Mayor 5, 3º B");
});

test("desplegables: mes, año, país, provincia y marca", () => {
  const months = [{ value: "", text: "Mes" }, ...["Enero", "Febrero", "Marzo"].map((t, i) => ({ value: String(i + 1), text: t }))];
  assert.equal(forms.optionFor("cc-exp-month", card, months), "3");
  assert.equal(forms.optionFor("cc-exp-month", card, [{ value: "01", text: "01 - Jan" }, { value: "03", text: "03 - Mar" }]), "03");
  assert.equal(forms.optionFor("cc-exp-year", card, [{ value: "28", text: "28" }, { value: "29", text: "29" }]), "29");
  assert.equal(forms.optionFor("cc-exp-year", card, [{ value: "2029", text: "2029" }]), "2029");
  assert.equal(forms.optionFor("bday-month", ana, [{ value: "mar", text: "March" }, { value: "apr", text: "April" }]), "apr");
  assert.equal(forms.optionFor("country-name", ana, [{ value: "FR", text: "Francia" }, { value: "ES", text: "España" }]), "ES");
  assert.equal(forms.optionFor("country-name", ana, [{ value: "fr", text: "France" }, { value: "es", text: "Spain" }]), "es");
  assert.equal(forms.optionFor("address-level1", ana, [{ value: "28", text: "Madrid" }, { value: "29", text: "Malaga" }]), "29");
  assert.equal(forms.optionFor("cc-type", card, [{ value: "MC", text: "Mastercard" }, { value: "VI", text: "Visa" }]), "VI");
});

test("pasarelas de pago reconocibles", () => {
  assert.ok(forms.isPaymentHost("js.stripe.com"));
  assert.ok(forms.isPaymentHost("checkoutshopper-live.adyen.com"));
  assert.ok(!forms.isPaymentHost("stripe.com.evil.example"));
  assert.ok(!forms.isPaymentHost("notstripe.com"));
});

test("calle y número en campos separados", () => {
  assert.deepEqual(kinds([
    { name: "street", label: "Calle" },
    { name: "streetNumber", label: "Número" },
    { name: "piso", label: "Piso" },
    { name: "cp", label: "Código postal" },
  ]), ["identity:address-line1", "identity:address-number", "identity:address-line2", "identity:postal-code"]);
  const values = { "address-line1": "Calle de Alcalá 120", "address-line2": "4º A" };
  assert.equal(forms.valueFor("address-line1", values, {}, { hasNumber: true }), "Calle de Alcalá");
  assert.equal(forms.valueFor("address-number", values, {}), "120");
  assert.equal(forms.valueFor("address-line1", values, {}, { hasNumber: true, noLine2: true }), "Calle de Alcalá, 4º A");
  assert.equal(forms.valueFor("address-line1", values, {}, { noLine2: true }), "Calle de Alcalá 120, 4º A");
  assert.equal(forms.valueFor("address-number", { "address-line1": "Calle Mayor, nº 5B" }, {}), "5B");
});

test("caducidad en un campo de mes del navegador y país como código", () => {
  assert.equal(forms.valueFor("cc-exp", { "cc-exp-month": "08", "cc-exp-year": "2029" }, { type: "month" }), "2029-08");
  assert.equal(forms.valueFor("country", { "country-name": "España" }, {}), "ES");
  assert.equal(forms.optionFor("country", { "country-name": "España" }, [{ value: "", text: "—" }, { value: "FR", text: "Francia" }, { value: "ES", text: "España" }]), "ES");
});

test("número escrito en «Número y piso» y «Nombre y apellidos» en un solo campo", () => {
  const values = { "address-line1": "Calle Mayor", "address-line2": "5, 2.º B" };
  assert.equal(forms.valueFor("address-line1", values, {}, { hasNumber: true }), "Calle Mayor");
  assert.equal(forms.valueFor("address-number", values, {}), "5");
  assert.equal(forms.valueFor("address-line2", values, {}, { hasNumber: true }), "2.º B");
  assert.equal(forms.valueFor("address-number", { "address-line1": "Calle Mayor", "address-line2": "3º B" }, {}), null);
  assert.deepEqual(kinds([{ name: "nombre_completo", label: "Nombre y apellidos" }, { type: "email", name: "correo" }]), ["identity:name", "identity:email"]);
});

test("titular en nombre y apellidos por separado", () => {
  assert.deepEqual(forms.classify(field({ autocomplete: "cc-given-name" })), { kind: "card", field: "cc-given-name" });
  const values = { "cc-name": "LUCÍA MARTÍN ORTEGA" };
  assert.equal(forms.valueFor("cc-given-name", values, {}), "LUCÍA");
  assert.equal(forms.valueFor("cc-family-name", values, {}), "MARTÍN ORTEGA");
});

test("«Tipo de tarjeta» es la marca, no el número", () => {
  assert.deepEqual(forms.classify(field({ label: "Tipo de tarjeta" })), { kind: "card", field: "cc-type" });
  assert.deepEqual(forms.classify(field({ label: "Número de tarjeta" })), { kind: "card", field: "cc-number" });
});
