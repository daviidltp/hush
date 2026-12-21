<script lang="ts">
  import { api, message, type Strength } from "../lib/api";
  import Icon from "../lib/Icon.svelte";
  import { t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";
  import Sheet from "./Sheet.svelte";
  import StrengthBar from "./StrengthBar.svelte";

  let name = $state(t("Contraseñas"));
  let password = $state("");
  let confirm = $state("");
  let reveal = $state(false);
  let busy = $state(false);
  let error = $state<string | null>(null);
  let strength = $state<Strength | null>(null);

  const valid = $derived(name.trim().length > 0 && password.length >= 8 && password === confirm);

  $effect(() => {
    const current = password;
    if (!current) {
      strength = null;
      return;
    }
    api.strength(current).then((s) => {
      if (password === current) strength = s;
    });
  });

  async function suggest() {
    const generated = await api.generate({
      length: 24, uppercase: true, lowercase: true, digits: true, symbols: true, avoidAmbiguous: true, requireEachGroup: true,
      usePassphrase: true, wordCount: 5, separator: "-", capitalize: true, addNumber: true, language: app.info.language,
    });
    password = generated.password;
    confirm = generated.password;
    reveal = true;
  }

  async function create() {
    if (!valid || busy) return;
    error = null;
    const path = await api.pickNewDatabase(name);
    if (!path) return;
    busy = true;
    try {
      const view = await api.createDatabase(path, name, password, null);
      password = "";
      confirm = "";
      app.sheet = null;
      await app.opened(view);
    } catch (e) {
      error = t(message(e));
    } finally {
      busy = false;
    }
  }
</script>

<Sheet width={460} label={t("Crear una base de datos")} onclose={() => (app.sheet = null)}>
  <form class="create" onsubmit={(e) => { e.preventDefault(); create(); }}>
    <h2>{t("Crear una base de datos")}</h2>
    <p>{t("Elige una contraseña maestra que recuerdes. Sin ella no hay forma de abrir el archivo: ni Hush puede recuperarla.")}</p>
    <label>
      <span class="label">{t("Nombre")}</span>
      <input class="field" bind:value={name} />
    </label>
    <label>
      <span class="label">{t("Contraseña maestra")}</span>
      <span class="with-action">
        <input class="field" type={reveal ? "text" : "password"} bind:value={password} autocomplete="off" spellcheck="false" />
        <button type="button" class="icon-btn small" title={reveal ? t("Ocultar") : t("Mostrar")} onclick={() => (reveal = !reveal)}>
          <Icon name={reveal ? "eyeOff" : "eye"} size={15} />
        </button>
      </span>
    </label>
    <label>
      <span class="label">{t("Repite la contraseña")}</span>
      <input class="field" type={reveal ? "text" : "password"} bind:value={confirm} autocomplete="off" spellcheck="false" />
    </label>
    {#if strength}
      <StrengthBar fraction={strength.fraction} label="{t(strength.label)} · {strength.bits} bits" />
    {/if}
    <button type="button" class="btn ghost compact suggest" onclick={suggest}><Icon name="password" size={15} />{t("Proponer una frase")}</button>
    {#if password && confirm && password !== confirm}
      <span class="error">{t("Las contraseñas no coinciden.")}</span>
    {:else if password && password.length < 8}
      <span class="hint">{t("Al menos 8 caracteres.")}</span>
    {/if}
    {#if error}<span class="error">{error}</span>{/if}
    <div class="buttons">
      <button type="button" class="btn secondary" onclick={() => (app.sheet = null)}>{t("Cancelar")}</button>
      <button type="submit" class="btn primary" disabled={!valid || busy}>{t("Crear…")}</button>
    </div>
  </form>
</Sheet>

<style>
  .create {
    padding: 24px;
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  h2 {
    margin: 0;
    font-size: 17px;
    font-weight: 600;
    letter-spacing: -0.2px;
  }
  p {
    margin: 0 0 4px;
    color: var(--text-secondary);
    font-size: 12px;
  }
  label {
    display: flex;
    flex-direction: column;
    gap: 5px;
  }
  .with-action {
    position: relative;
    display: block;
  }
  .with-action .icon-btn {
    position: absolute;
    right: 4px;
    top: 4px;
  }
  .suggest {
    align-self: flex-start;
    margin-left: -10px;
  }
  .error {
    color: var(--red);
    font-size: 12px;
  }
  .hint {
    color: var(--text-tertiary);
    font-size: 12px;
  }
  .buttons {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 6px;
  }
</style>
