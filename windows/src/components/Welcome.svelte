<script lang="ts">
  import { api } from "../lib/api";
  import AppMark from "../lib/AppMark.svelte";
  import Icon from "../lib/Icon.svelte";
  import type { IconName } from "../lib/icons";
  import { t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";

  async function open() {
    const path = await api.pickDatabase();
    if (path) choose(path);
  }

  function choose(path: string) {
    app.unlockPath = path;
    app.screen = "unlock";
  }

  async function forget(path: string) {
    await api.removeRecent(path);
    app.recents = await api.recents();
  }

  const features: [IconName, string, string][] = [
    ["documentText", "Tu archivo, donde tú quieras", "Las contraseñas viven en un archivo .kdbx cifrado: en el PC, en tu nube o en un pendrive. Se abre también en el móvil."],
    ["lockShield", "Cifrado aquí, sin cuentas", "Hush no tiene servidores. Nada sale del PC sin cifrar y nadie más tiene tu llave."],
    ["globe", "Gratis y de código abierto", "Sin suscripciones. Cualquiera puede revisar el código."],
  ];
</script>

<div class="welcome">
  <div class="column">
    <header>
      <AppMark size={40} />
      <h1>Hush</h1>
      <p>{t("Tus contraseñas, en tu archivo KDBX. Sin nube, sin cuentas.")}</p>
    </header>

    {#if app.recents.length > 0}
      <section>
        <div class="caption">{t("Recientes")}</div>
        <div class="recents">
          {#each app.recents as recent (recent.path)}
            <div class="recent-row">
              <button class="recent" disabled={!recent.exists} onclick={() => choose(recent.path)} title={recent.path}>
                <span class="text">
                  <span class="name">{recent.name}</span>
                  <span class="folder">{recent.exists ? recent.folder : t("No se encuentra el archivo")}</span>
                </span>
                {#if recent.hello}
                  <span class="hello" title={t("Windows Hello activado")}><Icon name="emoji" size={16} /></span>
                {/if}
                <Icon name="chevronRight" size={12} />
              </button>
              <button class="icon-btn small forget" title={t("Quitar de recientes")} onclick={() => forget(recent.path)}>
                <Icon name="dismiss" size={14} />
              </button>
            </div>
          {/each}
        </div>
      </section>
      <div class="actions">
        <button class="btn primary" onclick={open}>{t("Abrir base de datos…")}</button>
        <button class="btn secondary" onclick={() => (app.sheet = "createVault")}>{t("Crear nueva")}</button>
      </div>
    {:else}
      <div class="features">
        {#each features as [icon, title, detail]}
          <div class="feature">
            <span class="feature-icon"><Icon name={icon} size={16} /></span>
            <span>
              <strong>{t(title)}</strong>
              <span>{t(detail)}</span>
            </span>
          </div>
        {/each}
      </div>
      <div class="actions">
        <button class="btn primary" onclick={() => (app.sheet = "createVault")}>{t("Crear una base de datos")}</button>
        <button class="btn secondary" onclick={open}>{t("Abrir un archivo .kdbx…")}</button>
      </div>
    {/if}
  </div>
</div>

<style>
  .welcome {
    flex: 1;
    display: grid;
    place-items: center;
    background: var(--background-subtle);
    animation: appear 0.35s var(--ease-out);
  }
  .column {
    width: 440px;
    display: flex;
    flex-direction: column;
    gap: 24px;
  }
  header {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  h1 {
    margin: 0;
    font-family: var(--font-display);
    font-size: 28px;
    font-weight: 600;
    letter-spacing: -0.6px;
  }
  header p {
    margin: 0;
    font-size: 14px;
    color: var(--text-secondary);
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .caption {
    font-size: 12px;
    font-weight: 500;
    color: var(--text-secondary);
  }
  .recents {
    max-height: calc(5 * 57px);
    overflow-y: auto;
    border-radius: var(--radius-large);
    background: var(--background);
    border: 1px solid var(--border);
  }
  .recent-row {
    position: relative;
    border-bottom: 1px solid var(--border);
  }
  .recent-row:last-child {
    border-bottom: 0;
  }
  .recent {
    width: 100%;
    height: 56px;
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 0 12px;
    border: 0;
    background: transparent;
    text-align: left;
    color: var(--text-tertiary);
    transition: background-color 0.12s ease-out;
  }
  .recent:hover:not(:disabled) {
    background: var(--hover);
  }
  .recent:disabled {
    opacity: 0.55;
  }
  .text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .name {
    font-size: 13px;
    font-weight: 500;
    color: var(--text);
  }
  .folder {
    font-size: 11px;
    color: var(--text-tertiary);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .hello {
    display: inline-grid;
    color: var(--text-tertiary);
  }
  .forget {
    position: absolute;
    right: 34px;
    top: 15px;
    opacity: 0;
  }
  .recent-row:hover .forget {
    opacity: 1;
  }
  .features {
    display: flex;
    flex-direction: column;
    gap: 14px;
    padding: 18px;
    border-radius: var(--radius-large);
    background: var(--background);
    border: 1px solid var(--border);
  }
  .feature {
    display: flex;
    gap: 12px;
    align-items: flex-start;
  }
  .feature-icon {
    width: 30px;
    height: 30px;
    border-radius: 8px;
    background: var(--fill);
    display: grid;
    place-items: center;
    flex: none;
  }
  .feature strong {
    display: block;
    font-size: 13px;
    font-weight: 600;
  }
  .feature span span {
    display: block;
    font-size: 12px;
    color: var(--text-secondary);
  }
  .actions {
    display: flex;
    gap: 8px;
  }
  @keyframes appear {
    from {
      opacity: 0;
      transform: translateY(6px);
    }
  }
</style>
