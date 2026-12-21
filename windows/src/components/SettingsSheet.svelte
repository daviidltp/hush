<script lang="ts">
  import { onMount } from "svelte";
  import { api, message } from "../lib/api";
  import AppMark from "../lib/AppMark.svelte";
  import Icon from "../lib/Icon.svelte";
  import type { IconName } from "../lib/icons";
  import { t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";
  import Sheet from "./Sheet.svelte";

  type Page = "security" | "appearance" | "about";
  let page = $state<Page>("security");
  let hello = $state<{ available: boolean; enrolled: boolean } | null>(null);
  let helloBusy = $state(false);

  let current = $state("");
  let next = $state("");
  let repeat = $state("");
  let passwordError = $state<string | null>(null);
  let passwordBusy = $state(false);

  const pages: [Page, string, IconName][] = [
    ["security", "Seguridad", "lockShield"],
    ["appearance", "Apariencia", "settings"],
    ["about", "Acerca de Hush", "info"],
  ];

  onMount(async () => {
    hello = await api.helloStatus().catch(() => null);
  });

  async function toggleHello() {
    if (!hello || helloBusy) return;
    helloBusy = true;
    try {
      if (hello.enrolled) {
        await api.helloDisable();
        app.show(t("Windows Hello desactivado para esta base"));
      } else {
        await api.helloEnable();
        app.show(t("Windows Hello activado para esta base"));
      }
      hello = await api.helloStatus();
      app.recents = await api.recents();
    } catch (e) {
      app.fail(e);
    } finally {
      helloBusy = false;
    }
  }

  async function changePassword() {
    passwordError = null;
    if (next.length < 8) return (passwordError = t("Al menos 8 caracteres."));
    if (next !== repeat) return (passwordError = t("Las contraseñas no coinciden."));
    passwordBusy = true;
    try {
      await api.changeMasterPassword(current, next);
      current = next = repeat = "";
      hello = await api.helloStatus();
      app.recents = await api.recents();
      app.show(t("Contraseña maestra cambiada"));
    } catch (e) {
      passwordError = t(message(e));
    } finally {
      passwordBusy = false;
    }
  }

  const autoLock: [number, string][] = [
    [1, "1 minuto"],
    [5, "5 minutos"],
    [15, "15 minutos"],
    [60, "1 hora"],
    [0, "Nunca"],
  ];
  const themes: ["system" | "light" | "dark", string][] = [
    ["system", "Sistema"],
    ["light", "Claro"],
    ["dark", "Oscuro"],
  ];
  const clipboard: [number, string][] = [
    [10, "10 segundos"],
    [30, "30 segundos"],
    [60, "1 minuto"],
    [0, "Nunca"],
  ];
</script>

{#snippet toggle(on: boolean, change: () => void, label: string, disabled = false)}
  <button class="switch" class:on role="switch" aria-checked={on} aria-label={label} {disabled} onclick={change}><span></span></button>
{/snippet}

<Sheet width={760} label={t("Ajustes")} onclose={() => (app.sheet = null)}>
  <div class="settings">
    <nav>
      <h2>{t("Ajustes")}</h2>
      {#each pages as [id, label, icon] (id)}
        <button class:selected={page === id} onclick={() => (page = id)}><Icon name={icon} size={16} />{t(label)}</button>
      {/each}
    </nav>
    <div class="page">
      <div class="page-head">
        <h3>{t(pages.find(([p]) => p === page)?.[1] ?? "")}</h3>
        <button class="icon-btn" title={t("Cerrar")} onclick={() => (app.sheet = null)}><Icon name="dismiss" size={16} /></button>
      </div>

      {#if page === "security"}
        <section class="card">
          <div class="setting">
            <span class="text"><strong>{t("Bloquear si no usas el PC durante")}</strong></span>
            <select class="field small" value={app.settings.autoLockMinutes} onchange={(e) => app.savePreferences({ autoLockMinutes: Number(e.currentTarget.value) })}>
              {#each autoLock as [value, label] (value)}<option {value}>{t(label)}</option>{/each}
            </select>
          </div>
          <div class="setting">
            <span class="text">
              <strong>{t("Bloquear al bloquear Windows")}</strong>
              <span>{t("También al suspender el equipo.")}</span>
            </span>
            {@render toggle(app.settings.lockOnSessionLock, () => app.savePreferences({ lockOnSessionLock: !app.settings.lockOnSessionLock }), t("Bloquear al bloquear Windows"))}
          </div>
          <div class="setting">
            <span class="text">
              <strong>{t("Borrar el portapapeles tras")}</strong>
              <span>{t("Lo que copias en Hush no se guarda en el historial del portapapeles de Windows (Win+V) ni se sincroniza.")}</span>
            </span>
            <select class="field small" value={app.settings.clipboardSeconds} onchange={(e) => app.savePreferences({ clipboardSeconds: Number(e.currentTarget.value) })}>
              {#each clipboard as [value, label] (value)}<option {value}>{t(label)}</option>{/each}
            </select>
          </div>
        </section>

        <section class="card">
          <div class="setting">
            <span class="hello-icon"><Icon name="emoji" size={20} /></span>
            <span class="text">
              <strong>{t("Desbloquear con Windows Hello")}</strong>
              <span>
                {#if hello && !hello.available}
                  {t("Configura Windows Hello (cara, huella o PIN) en Configuración → Cuentas → Opciones de inicio de sesión.")}
                {:else}
                  {t("Para «%@», en este PC. La clave queda cifrada con tu Windows Hello y no sale del equipo.", app.vault?.name ?? "")}
                {/if}
              </span>
            </span>
            {@render toggle(Boolean(hello?.enrolled), toggleHello, t("Desbloquear con Windows Hello"), !hello?.available || helloBusy)}
          </div>
        </section>

        <h4>{t("Cambiar contraseña maestra")}</h4>
        <form class="card password" onsubmit={(e) => { e.preventDefault(); changePassword(); }}>
          <input class="field" type="password" bind:value={current} placeholder={t("Contraseña actual")} autocomplete="off" />
          <input class="field" type="password" bind:value={next} placeholder={t("Nueva contraseña")} autocomplete="off" />
          <input class="field" type="password" bind:value={repeat} placeholder={t("Repite la nueva contraseña")} autocomplete="off" />
          {#if passwordError}<span class="error">{passwordError}</span>{/if}
          <span class="hint">{t("Los demás dispositivos pedirán la nueva contraseña la próxima vez. Windows Hello se desactiva y hay que volver a activarlo.")}</span>
          <button class="btn primary compact" disabled={!current || !next || !repeat || passwordBusy}>{t("Cambiar contraseña")}</button>
        </form>
      {:else if page === "appearance"}
        <section class="card">
          <div class="setting">
            <span class="text"><strong>{t("Tema")}</strong></span>
            <div class="segmented">
              {#each themes as [value, label] (value)}
                <button class:on={app.settings.appearance === value} onclick={() => app.savePreferences({ appearance: value })}>{t(label)}</button>
              {/each}
            </div>
          </div>
          <div class="setting">
            <span class="text">
              <strong>{t("Ocultar los usuarios en la lista")}</strong>
              <span>{t("Útil si compartes pantalla.")}</span>
            </span>
            {@render toggle(app.settings.hideUsernames, () => app.savePreferences({ hideUsernames: !app.settings.hideUsernames }), t("Ocultar los usuarios en la lista"))}
          </div>
        </section>
      {:else}
        <section class="about">
          <AppMark size={64} />
          <strong>Hush</strong>
          <span>{t("Versión %@", app.info.version)}</span>
          <p>{t("Tus contraseñas, en tu archivo KDBX. Sin nube, sin cuentas.")}</p>
          <p class="small">{t("Las copias de seguridad de cada base están en %@.", "%APPDATA%\\Hush\\Copias")}</p>
        </section>
      {/if}
    </div>
  </div>
</Sheet>

<style>
  .settings {
    display: flex;
    height: min(560px, calc(100vh - 48px));
  }
  nav {
    width: 210px;
    flex: none;
    padding: 18px 10px;
    background: var(--sidebar);
    border-right: 1px solid var(--border);
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  nav h2 {
    margin: 0 10px 12px;
    font-family: var(--font-display);
    font-size: 17px;
    font-weight: 600;
  }
  nav button {
    height: 32px;
    display: flex;
    align-items: center;
    gap: 9px;
    padding: 0 10px;
    border: 0;
    border-radius: 8px;
    background: transparent;
    color: var(--text-secondary);
    text-align: left;
  }
  nav button:hover:not(.selected) {
    background: var(--hover);
  }
  nav button.selected {
    background: var(--sidebar-selected);
    box-shadow: var(--card-shadow);
    color: var(--text);
    font-weight: 500;
  }
  .page {
    flex: 1;
    min-width: 0;
    overflow-y: auto;
    padding: 14px 24px 24px;
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .page-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
  }
  h3 {
    margin: 0;
    font-size: 15px;
    font-weight: 600;
  }
  h4 {
    margin: 6px 2px -6px;
    font-size: 12px;
    font-weight: 500;
    color: var(--text-secondary);
  }
  .setting {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 12px 14px;
    border-bottom: 1px solid var(--border);
  }
  .setting:last-child {
    border-bottom: 0;
  }
  .text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .text strong {
    font-weight: 500;
  }
  .text span {
    font-size: 12px;
    color: var(--text-secondary);
  }
  .field.small {
    width: auto;
    min-width: 140px;
    height: 30px;
    appearance: auto;
  }
  .hello-icon {
    width: 32px;
    height: 32px;
    border-radius: 50%;
    display: grid;
    place-items: center;
    background: var(--fill);
    flex: none;
  }
  .switch {
    width: 40px;
    height: 22px;
    flex: none;
    border-radius: 999px;
    border: 1px solid var(--border-strong);
    background: var(--fill);
    padding: 2px;
    transition: background-color 0.18s ease-out;
  }
  .switch span {
    display: block;
    width: 16px;
    height: 16px;
    border-radius: 50%;
    background: var(--text-secondary);
    transition:
      transform 0.22s var(--spring),
      background-color 0.18s ease-out;
  }
  .switch.on {
    background: var(--primary);
    border-color: var(--primary);
  }
  .switch.on span {
    transform: translateX(18px);
    background: var(--on-primary);
  }
  .switch:disabled {
    opacity: 0.4;
  }
  .password {
    padding: 14px;
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .password .btn {
    align-self: flex-end;
  }
  .hint {
    font-size: 12px;
    color: var(--text-tertiary);
  }
  .error {
    font-size: 12px;
    color: var(--red);
  }
  .segmented {
    display: flex;
    padding: 3px;
    border-radius: 999px;
    background: var(--fill);
  }
  .segmented button {
    height: 26px;
    padding: 0 12px;
    border: 0;
    border-radius: 999px;
    background: transparent;
    font-size: 12px;
    font-weight: 500;
    color: var(--text-secondary);
  }
  .segmented button.on {
    background: var(--sidebar-selected);
    color: var(--text);
    box-shadow: var(--card-shadow);
  }
  .about {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 6px;
    text-align: center;
  }
  .about strong {
    font-family: var(--font-display);
    font-size: 22px;
    font-weight: 600;
    margin-top: 6px;
  }
  .about span,
  .about p {
    margin: 0;
    color: var(--text-secondary);
  }
  .about .small {
    font-size: 11px;
    color: var(--text-tertiary);
    margin-top: 10px;
  }
</style>
