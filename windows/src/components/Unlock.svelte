<script lang="ts">
  import { onMount, tick } from "svelte";
  import { api, message } from "../lib/api";
  import AppMark from "../lib/AppMark.svelte";
  import Icon from "../lib/Icon.svelte";
  import { t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";

  let { path }: { path: string } = $props();

  let password = $state("");
  let reveal = $state(false);
  let keyfile = $state<string | null>(null);
  let busy = $state(false);
  let error = $state<string | null>(null);
  let shake = $state(false);
  let input = $state<HTMLInputElement>();
  let menuOpen = $state(false);

  const recent = $derived(app.recents.find((r) => r.path === path));
  const name = $derived(recent?.name ?? path.split(/[\\/]/).pop()?.replace(/\.kdbx$/i, "") ?? "");
  const hello = $derived(Boolean(recent?.hello) && app.info.helloAvailable);
  let usePassword = $state(false);
  const waitingForHello = $derived(hello && !usePassword);
  let helloPending = $state(false);
  const canSubmit = $derived(!busy && (password.length > 0 || keyfile !== null));
  const keyfileName = $derived(keyfile?.split(/[\\/]/).pop() ?? "");

  onMount(() => {
    if (hello) askHello();
    else focus();
  });

  async function focus() {
    await tick();
    input?.focus();
  }

  function fail(text: string) {
    error = t(text);
    shake = true;
    setTimeout(() => (shake = false), 360);
  }

  async function submit() {
    if (!canSubmit) return;
    busy = true;
    error = null;
    try {
      const view = await api.unlock(path, password, keyfile);
      password = "";
      await app.opened(view);
    } catch (e) {
      // El campo tiene que estar activo antes de recibir el foco para volver a escribir.
      busy = false;
      fail(message(e));
      await focus();
      input?.select();
    } finally {
      busy = false;
    }
  }

  async function askHello() {
    if (helloPending || busy) return;
    usePassword = false;
    helloPending = true;
    error = null;
    try {
      const view = await api.unlockWithHello(path);
      await app.opened(view);
    } catch (e) {
      const text = message(e);
      // Si se cancela no es un error: se pasa a la contraseña sin aviso rojo.
      if (!text.includes("cancelado")) error = t(text);
      showPassword();
    } finally {
      helloPending = false;
    }
  }

  function showPassword() {
    usePassword = true;
    focus();
  }

  async function pickKeyfile() {
    const chosen = await api.pickKeyfile();
    if (chosen) keyfile = chosen;
    focus();
  }

  async function openOther() {
    const chosen = await api.pickDatabase();
    if (chosen) app.unlockPath = chosen;
  }

  function switchTo(other: string) {
    menuOpen = false;
    if (other !== path) app.unlockPath = other;
  }
</script>

<div class="unlock">
  <div class="spacer"></div>
  <div class="center">
    <div class="title">
      <AppMark size={56} />
      {#if app.recents.length > 1}
        <div class="switcher">
          <button class="name-btn" onclick={() => (menuOpen = !menuOpen)} title={path}>
            <span class="name">{name}</span>
            <Icon name="chevronDown" size={14} />
          </button>
          {#if menuOpen}
            <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
            <div class="scrim" onclick={() => (menuOpen = false)}></div>
            <div class="menu" role="menu">
              {#each app.recents.filter((r) => r.exists) as other (other.path)}
                <button role="menuitem" onclick={() => switchTo(other.path)}>
                  <span class="check">{#if other.path === path}<Icon name="checkmark" size={14} />{/if}</span>
                  {other.name}
                </button>
              {/each}
              <div class="sep"></div>
              <button role="menuitem" onclick={() => { menuOpen = false; openOther(); }}>
                <span class="check"></span>{t("Abrir otra base de datos…")}
              </button>
            </div>
          {/if}
        </div>
      {:else}
        <span class="name" title={path}>{name}</span>
      {/if}
    </div>

    {#if waitingForHello}
      <div class="hello">
        <button class="hello-circle" class:pending={helloPending} onclick={askHello} disabled={helloPending} aria-label={t("Desbloquear con Windows Hello")}>
          <Icon name="emoji" size={34} />
        </button>
        <div class="hello-action">
          {#if helloPending}
            <span class="hint">{t("Confirma con Windows Hello")}</span>
          {:else}
            <button class="btn primary" onclick={askHello}><Icon name="emoji" size={16} />{t("Desbloquear con Windows Hello")}</button>
          {/if}
        </div>
        <button class="btn ghost compact" onclick={showPassword} disabled={busy}>{t("Usar contraseña")}</button>
      </div>
    {:else}
      <div class="form">
        <form class="password" class:shake onsubmit={(e) => { e.preventDefault(); submit(); }}>
          <input
            bind:this={input}
            bind:value={password}
            type={reveal ? "text" : "password"}
            placeholder={t("Contraseña maestra")}
            aria-label={t("Contraseña maestra")}
            autocomplete="off"
            spellcheck="false"
            disabled={busy}
          />
          {#if password}
            <button type="button" class="icon-btn small" title={reveal ? t("Ocultar") : t("Mostrar")} onclick={() => (reveal = !reveal)}>
              <Icon name={reveal ? "eyeOff" : "eye"} size={15} />
            </button>
          {/if}
          <button type="submit" class="go" class:ready={canSubmit} disabled={!canSubmit} aria-label={busy ? t("Desbloqueando") : t("Desbloquear")} title={t("Desbloquear (↩)")}>
            <Icon name="arrowRight" size={15} />
          </button>
        </form>

        <div class="status">
          {#if busy}
            <div class="progress"><div class="bar"></div></div>
            <span class="progress-label">{t("Descifrando…")}</span>
          {:else if error}
            <span class="error" role="alert">{error}</span>
          {/if}
        </div>

        {#if keyfile}
          <div class="keyfile">
            <Icon name="key" size={13} />
            <span>{keyfileName}</span>
            <button class="icon-btn small" title={t("Quitar archivo de clave")} onclick={() => (keyfile = null)}><Icon name="dismissCircle" size={14} /></button>
          </div>
        {/if}

        {#if hello}
          <button class="btn ghost compact" onclick={askHello} disabled={busy || helloPending}><Icon name="emoji" size={15} />{t("Usar Windows Hello")}</button>
        {/if}
      </div>
    {/if}
  </div>
  <div class="spacer"></div>
  <footer>
    <button onclick={() => (app.screen = "welcome")}>{t("Abrir otra base de datos…")}</button>
    <button onclick={pickKeyfile}>{keyfile ? t("Cambiar archivo de clave…") : t("Usar archivo de clave…")}</button>
  </footer>
</div>

<style>
  .unlock {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    background: var(--background);
    animation: appear 0.35s var(--ease-out);
  }
  .spacer {
    flex: 1;
  }
  .center {
    width: 480px;
    padding: 36px 40px;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 26px;
    background: radial-gradient(closest-side, var(--background) 60%, transparent);
  }
  .title {
    display: flex;
    align-items: center;
    gap: 12px;
    max-width: 100%;
  }
  .name {
    font-family: var(--font-display);
    font-size: 40px;
    font-weight: 600;
    letter-spacing: -1.2px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
    line-height: 1.15;
  }
  .switcher {
    position: relative;
    min-width: 0;
  }
  .name-btn {
    display: flex;
    align-items: center;
    gap: 6px;
    border: 0;
    background: none;
    padding: 0;
    color: var(--text-tertiary);
    max-width: 380px;
  }
  .name-btn .name {
    color: var(--text);
  }
  .scrim {
    position: fixed;
    inset: 0;
    z-index: 10;
  }
  .menu {
    position: absolute;
    top: calc(100% + 6px);
    left: 0;
    z-index: 11;
    min-width: 240px;
    padding: 4px;
    border-radius: 10px;
    background: var(--sheet);
    border: 1px solid var(--border);
    box-shadow: var(--sheet-shadow);
    animation: pop 0.16s var(--ease-out);
    transform-origin: top left;
  }
  .menu button {
    width: 100%;
    display: flex;
    align-items: center;
    gap: 6px;
    height: 30px;
    padding: 0 8px;
    border: 0;
    border-radius: 6px;
    background: none;
    text-align: left;
  }
  .menu button:hover {
    background: var(--hover);
  }
  .check {
    width: 16px;
    display: inline-grid;
  }
  .sep {
    height: 1px;
    margin: 4px 6px;
    background: var(--border);
  }
  .form {
    width: 400px;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 12px;
  }
  .password {
    width: 100%;
    height: 54px;
    display: flex;
    align-items: center;
    gap: 4px;
    padding: 0 6px 0 22px;
    border-radius: 999px;
    background: var(--background);
    border: 1px solid var(--border);
    box-shadow: 0 6px 18px rgba(0, 0, 0, 0.07);
    transition: border-color 0.12s ease-out;
  }
  .password:focus-within {
    border-color: var(--border-strong);
  }
  .password input {
    flex: 1;
    min-width: 0;
    border: 0;
    outline: none;
    background: transparent;
    font-size: 16px;
  }
  .password input::placeholder {
    color: var(--text-tertiary);
  }
  .go {
    width: 40px;
    height: 40px;
    border-radius: 50%;
    border: 0;
    display: grid;
    place-items: center;
    background: var(--selected);
    color: var(--text-tertiary);
    transition:
      background-color 0.12s ease-out,
      color 0.12s ease-out,
      transform 0.2s var(--spring);
  }
  .go.ready {
    background: var(--primary);
    color: var(--on-primary);
  }
  .go.ready:active {
    transform: scale(0.94);
  }
  .shake {
    animation: shake 0.36s cubic-bezier(0.36, 0.07, 0.19, 0.97);
  }
  .status {
    height: 34px;
    width: 100%;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 6px;
    padding: 0 22px;
  }
  .error {
    font-size: 12px;
    color: var(--red);
    text-align: center;
  }
  .progress {
    width: 100%;
    height: 4px;
    border-radius: 4px;
    background: var(--selected);
    overflow: hidden;
  }
  .bar {
    width: 40%;
    height: 100%;
    border-radius: 4px;
    background: var(--primary);
    animation: slide 1.1s var(--ease-out) infinite;
  }
  .progress-label {
    align-self: flex-start;
    font-size: 11px;
    font-weight: 500;
    color: var(--text-tertiary);
  }
  .keyfile {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 12px;
    color: var(--text-secondary);
  }
  .hello {
    height: 160px;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 14px;
  }
  .hello-circle {
    width: 64px;
    height: 64px;
    border-radius: 50%;
    border: 0;
    display: grid;
    place-items: center;
    background: var(--fill);
    color: var(--text-secondary);
    transition:
      color 0.2s ease-out,
      transform 0.2s var(--spring);
  }
  .hello-circle.pending {
    color: var(--text);
    animation: breathe 1.6s ease-in-out infinite;
  }
  .hello-action {
    width: 280px;
    height: 34px;
    display: grid;
    place-items: center;
  }
  .hint {
    font-size: 14px;
    color: var(--text-secondary);
  }
  footer {
    display: flex;
    gap: 18px;
    padding-bottom: 22px;
  }
  footer button {
    border: 0;
    background: none;
    font-size: 12px;
    color: var(--text-tertiary);
    padding: 4px 2px;
    border-radius: 4px;
  }
  footer button:hover {
    color: var(--text-secondary);
  }
  @keyframes shake {
    20%,
    60% {
      transform: translateX(-8px);
    }
    40%,
    80% {
      transform: translateX(6px);
    }
  }
  @keyframes slide {
    from {
      transform: translateX(-100%);
    }
    to {
      transform: translateX(260%);
    }
  }
  @keyframes breathe {
    50% {
      transform: scale(1.06);
    }
  }
  @keyframes pop {
    from {
      opacity: 0;
      transform: scale(0.96);
    }
  }
  @keyframes appear {
    from {
      opacity: 0;
    }
  }
</style>
