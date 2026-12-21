<script lang="ts">
  import { untrack } from "svelte";
  import { api, message, type EntryDraft, type GroupNode, type Kind, type Strength } from "../lib/api";
  import Icon from "../lib/Icon.svelte";
  import type { IconName } from "../lib/icons";
  import { t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";
  import Generator from "./Generator.svelte";
  import Sheet from "./Sheet.svelte";
  import StrengthBar from "./StrengthBar.svelte";

  let { draft: incoming }: { draft: EntryDraft } = $props();
  // El editor trabaja sobre lo que había al abrirlo, aunque la base cambie detrás.
  const initial = untrack(() => $state.snapshot(incoming) as EntryDraft);

  // Copia local: nada se guarda hasta pulsar «Guardar».
  let draft = $state<EntryDraft>(structuredClone(initial));
  let reveal = $state(initial.id === null);
  let showGenerator = $state(false);
  let saving = $state(false);
  let error = $state<string | null>(null);
  let tagText = $state(initial.tags.join(", "));
  let strength = $state<Strength | null>(null);
  let expiry = $state(initial.expires ? initial.expires.slice(0, 10) : "");

  const kindFields: Record<Kind, string[]> = {
    login: [],
    note: [],
    card: ["Titular", "Número de tarjeta", "Caducidad", "CVV", "PIN"],
    identity: ["Nombre", "Apellidos", "Correo", "Teléfono", "DNI/NIE", "Fecha de nacimiento", "Calle", "Número y piso", "Código postal", "Ciudad", "Provincia", "País", "Empresa"],
  };
  const secretKinds: Record<string, string[]> = { card: ["Número de tarjeta", "CVV", "PIN"], identity: ["DNI/NIE"] };

  const kinds: [Kind, string, IconName][] = [
    ["login", "Contraseña", "key"],
    ["card", "Tarjeta", "payment"],
    ["identity", "Identidad", "contactCard"],
    ["note", "Nota", "note"],
  ];

  // Los campos propios del tipo siempre aparecen, aunque estén vacíos.
  function ensureKindFields(kind: Kind) {
    const keys = kindFields[kind];
    const existing = new Map(draft.fields.map((f) => [f.key, f]));
    // Los campos vacíos de otro tipo (al cambiar de tipo) sobran; los que tienen datos se quedan.
    const otherKinds = Object.values(kindFields).flat();
    const custom = draft.fields.filter((f) => !keys.includes(f.key) && (f.value !== "" || !otherKinds.includes(f.key)));
    draft.fields = [
      ...keys.map((key) => existing.get(key) ?? { key, value: "", secret: (secretKinds[kind] ?? []).includes(key) }),
      ...custom,
    ];
  }
  ensureKindFields(draft.kind);
  if (!draft.groupId) draft.groupId = app.vault?.root.id ?? null;

  const typeFields = $derived(draft.fields.filter((f) => kindFields[draft.kind].includes(f.key)));
  const customFields = $derived(draft.fields.filter((f) => !kindFields[draft.kind].includes(f.key)));

  $effect(() => {
    const current = draft.password;
    if (!current) {
      strength = null;
      return;
    }
    api.strength(current).then((s) => {
      if (draft.password === current) strength = s;
    });
  });

  const groups = $derived.by(() => {
    const out: { id: string; label: string }[] = [];
    const root = app.vault?.root;
    if (!root) return out;
    out.push({ id: root.id, label: app.vault?.name ?? "" });
    const walk = (nodes: GroupNode[], depth: number) => {
      for (const node of nodes) {
        if (node.recycleBin) continue;
        out.push({ id: node.id, label: `${"   ".repeat(depth)}${node.name}` });
        walk(node.children, depth + 1);
      }
    };
    walk(root.children, 1);
    return out;
  });

  function setKind(kind: Kind) {
    draft.kind = kind;
    ensureKindFields(kind);
  }

  function addField() {
    draft.fields = [...draft.fields, { key: "", value: "", secret: false }];
  }

  function removeField(index: number) {
    const target = customFields[index];
    draft.fields = draft.fields.filter((f) => f !== target);
  }

  async function save() {
    if (saving) return;
    saving = true;
    error = null;
    draft.tags = tagText.split(",").map((s) => s.trim()).filter(Boolean);
    draft.expires = expiry || null;
    if (!draft.title.trim()) draft.title = draft.url ? draft.url.replace(/^https?:\/\//, "").replace(/^www\./, "").split("/")[0] ?? "" : "";
    try {
      const { id, vault } = await api.saveEntry($state.snapshot(draft) as EntryDraft);
      app.editor = null;
      app.setVault(vault);
      app.selectedId = id;
      app.show(initial.id ? t("Cambios guardados") : t("Entrada creada"));
    } catch (e) {
      error = t(message(e));
    } finally {
      saving = false;
    }
  }

  function onkeydown(e: KeyboardEvent) {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "s") {
      e.preventDefault();
      save();
    }
  }
</script>

<Sheet width={600} label={initial.id ? t("Editar entrada") : t("Nueva entrada")} onclose={() => (app.editor = null)}>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="editor" {onkeydown}>
    <header>
      <h2>{initial.id ? t("Editar entrada") : t("Nueva entrada")}</h2>
      {#if !initial.id}
        <div class="segmented">
          {#each kinds as [kind, label, icon] (kind)}
            <button class:on={draft.kind === kind} onclick={() => setKind(kind)}><Icon name={icon} size={14} />{t(label)}</button>
          {/each}
        </div>
      {/if}
    </header>

    <div class="body">
      <label class="row">
        <span class="label">{t("Título")}</span>
        <input class="field" bind:value={draft.title} placeholder={draft.kind === "login" ? t("Ej.: GitHub") : ""} />
      </label>

      {#if draft.kind === "login"}
        <label class="row">
          <span class="label">{t("Usuario")}</span>
          <input class="field" bind:value={draft.username} autocomplete="off" spellcheck="false" />
        </label>
        <div class="row">
          <span class="label">{t("Contraseña")}</span>
          <div class="with-actions">
            <input class="field mono" type={reveal ? "text" : "password"} bind:value={draft.password} autocomplete="off" spellcheck="false" aria-label={t("Contraseña")} />
            <button class="icon-btn small" title={reveal ? t("Ocultar") : t("Mostrar")} onclick={() => (reveal = !reveal)}><Icon name={reveal ? "eyeOff" : "eye"} size={15} /></button>
            <button class="icon-btn small" class:on={showGenerator} title={t("Generar contraseña")} onclick={() => (showGenerator = !showGenerator)}><Icon name="password" size={15} /></button>
          </div>
          {#if strength}<StrengthBar fraction={strength.fraction} label="{t(strength.label)} · {strength.bits} bits" />{/if}
          {#if showGenerator}
            <Generator inline onclose={() => (showGenerator = false)} onuse={(p) => { draft.password = p; reveal = true; showGenerator = false; }} />
          {/if}
        </div>
        <label class="row">
          <span class="label">{t("Web")}</span>
          <input class="field" bind:value={draft.url} placeholder="https://" spellcheck="false" />
        </label>
        <label class="row">
          <span class="label">{t("Código 2FA")}</span>
          <input class="field mono" bind:value={draft.otp} placeholder={t("Clave o enlace otpauth://")} spellcheck="false" autocomplete="off" />
        </label>
      {/if}

      {#if typeFields.length > 0}
        <div class="grid">
          {#each typeFields as field (field.key)}
            <label class="row" class:wide={["Calle", "Correo", "Titular", "Número de tarjeta"].includes(field.key)}>
              <span class="label">{t(field.key)}</span>
              <input class="field" class:mono={field.secret} type={field.secret && !reveal ? "password" : "text"} bind:value={field.value} autocomplete="off" spellcheck="false" />
            </label>
          {/each}
        </div>
      {/if}

      <label class="row">
        <span class="label">{draft.kind === "note" ? t("Nota") : t("Notas")}</span>
        <textarea class="field" rows={draft.kind === "note" ? 10 : 3} bind:value={draft.notes}></textarea>
      </label>

      {#if customFields.length > 0}
        <div class="row">
          <span class="label">{t("Campos personalizados")}</span>
          {#each customFields as field, index (index)}
            <div class="custom">
              <input class="field name" bind:value={field.key} placeholder={t("Nombre")} />
              <input class="field" class:mono={field.secret} type={field.secret && !reveal ? "password" : "text"} bind:value={field.value} placeholder={t("Valor")} autocomplete="off" spellcheck="false" />
              <button class="icon-btn small" class:on={field.secret} title={field.secret ? t("Oculto: se guarda protegido") : t("Ocultar el valor")} onclick={() => (field.secret = !field.secret)}>
                <Icon name={field.secret ? "eyeOff" : "eye"} size={15} />
              </button>
              <button class="icon-btn small" title={t("Quitar campo")} onclick={() => removeField(index)}><Icon name="subtract" size={15} /></button>
            </div>
          {/each}
        </div>
      {/if}
      <button class="btn ghost compact add" onclick={addField}><Icon name="add" size={14} />{t("Añadir campo")}</button>

      <div class="grid">
        <label class="row">
          <span class="label">{t("Grupo")}</span>
          <select class="field" bind:value={draft.groupId}>
            {#each groups as g (g.id)}
              <option value={g.id}>{g.label}</option>
            {/each}
          </select>
        </label>
        <label class="row">
          <span class="label">{t("Caduca")}</span>
          <input class="field" type="date" bind:value={expiry} />
        </label>
      </div>
      <label class="row">
        <span class="label">{t("Etiquetas")}</span>
        <input class="field" bind:value={tagText} placeholder={t("Separadas por comas")} />
      </label>
      <label class="favorite">
        <input type="checkbox" bind:checked={draft.favorite} />
        <Icon name={draft.favorite ? "starFilled" : "star"} size={15} color={draft.favorite ? "var(--amber)" : undefined} />
        {t("Favorito")}
      </label>
    </div>

    <footer>
      {#if error}<span class="error">{error}</span>{/if}
      <span class="kbd">Ctrl+S</span>
      <button class="btn secondary" onclick={() => (app.editor = null)}>{t("Cancelar")}</button>
      <button class="btn primary" onclick={save} disabled={saving}>{t("Guardar")}</button>
    </footer>
  </div>
</Sheet>

<style>
  .editor {
    display: flex;
    flex-direction: column;
    min-height: 0;
    max-height: calc(100vh - 48px);
  }
  header {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 18px 22px 12px;
  }
  h2 {
    margin: 0;
    flex: 1;
    font-family: var(--font-display);
    font-size: 17px;
    font-weight: 600;
    letter-spacing: -0.2px;
  }
  .segmented {
    display: flex;
    padding: 3px;
    border-radius: 999px;
    background: var(--fill);
  }
  .segmented button {
    display: flex;
    align-items: center;
    gap: 5px;
    height: 26px;
    padding: 0 10px;
    border: 0;
    border-radius: 999px;
    background: transparent;
    font-size: 12px;
    font-weight: 500;
    color: var(--text-secondary);
    transition: background-color 0.15s ease-out;
  }
  .segmented button.on {
    background: var(--sidebar-selected);
    color: var(--text);
    box-shadow: var(--card-shadow);
  }
  .body {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    padding: 4px 22px 16px;
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .row {
    display: flex;
    flex-direction: column;
    gap: 5px;
    min-width: 0;
  }
  .grid {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 12px;
  }
  .grid .wide {
    grid-column: span 2;
  }
  .with-actions {
    position: relative;
    display: flex;
    align-items: center;
  }
  .with-actions .field {
    padding-right: 64px;
  }
  .with-actions .icon-btn:nth-of-type(1) {
    position: absolute;
    right: 32px;
  }
  .with-actions .icon-btn:nth-of-type(2) {
    position: absolute;
    right: 4px;
  }
  .icon-btn.on {
    color: var(--text);
    background: var(--selected);
  }
  .custom {
    display: grid;
    grid-template-columns: 160px 1fr auto auto;
    gap: 6px;
    align-items: center;
  }
  .add {
    align-self: flex-start;
    margin: -4px 0 0 -10px;
  }
  select.field {
    appearance: auto;
  }
  .favorite {
    display: flex;
    align-items: center;
    gap: 7px;
    font-size: 13px;
  }
  .favorite input {
    accent-color: var(--primary);
    margin: 0;
  }
  footer {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 14px 22px;
    border-top: 1px solid var(--border);
  }
  footer .kbd {
    margin-left: auto;
    margin-right: 4px;
  }
  .error {
    color: var(--red);
    font-size: 12px;
    max-width: 320px;
  }
</style>
