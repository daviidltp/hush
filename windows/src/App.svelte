<script lang="ts">
  import { listen } from "@tauri-apps/api/event";
  import { onMount } from "svelte";
  import Dialog from "./components/Dialog.svelte";
  import Main from "./components/Main.svelte";
  import Toast from "./components/Toast.svelte";
  import Unlock from "./components/Unlock.svelte";
  import Welcome from "./components/Welcome.svelte";
  import CreateVault from "./components/CreateVault.svelte";
  import { api } from "./lib/api";
  import { setLanguage } from "./lib/i18n";
  import { app } from "./lib/state.svelte";

  let systemDark = $state(window.matchMedia("(prefers-color-scheme: dark)").matches);
  let ready = $state(false);

  $effect(() => {
    const dark = app.settings.appearance === "dark" || (app.settings.appearance === "system" && systemDark);
    document.documentElement.dataset.theme = dark ? "dark" : "light";
  });

  onMount(() => {
    const media = window.matchMedia("(prefers-color-scheme: dark)");
    const onScheme = (e: MediaQueryListEvent) => (systemDark = e.matches);
    media.addEventListener("change", onScheme);

    // La app avisa al núcleo de que se usa (cuenta para el bloqueo automático fuera de Windows).
    let lastPing = 0;
    const ping = () => {
      const now = Date.now();
      if (now - lastPing > 5000) {
        lastPing = now;
        api.activity().catch(() => {});
      }
    };
    window.addEventListener("pointermove", ping, { passive: true });
    window.addEventListener("keydown", ping);
    // Menú contextual del navegador fuera: no aporta nada y deja ver «Inspeccionar».
    const noMenu = (e: MouseEvent) => {
      const target = e.target as HTMLElement;
      if (!target.closest("input, textarea")) e.preventDefault();
    };
    window.addEventListener("contextmenu", noMenu);

    const unlisten = listen("hush://locked", () => app.locked());

    (async () => {
      const [info, settings, recents] = await Promise.all([api.appInfo(), api.getSettings(), api.recents()]);
      setLanguage(info.language);
      app.info = info;
      app.settings = settings;
      app.recents = recents;
      ready = true;
      const test = await api.debugAutounlock().catch(() => null);
      if (test) {
        await app.opened(test);
        return;
      }
      const first = recents.find((r) => r.exists);
      if (first) {
        app.unlockPath = first.path;
        app.screen = "unlock";
      } else {
        app.screen = "welcome";
      }
    })().catch((error) => {
      ready = true;
      app.screen = "welcome";
      app.fail(error);
    });

    return () => {
      media.removeEventListener("change", onScheme);
      window.removeEventListener("pointermove", ping);
      window.removeEventListener("keydown", ping);
      window.removeEventListener("contextmenu", noMenu);
      unlisten.then((f) => f());
    };
  });
</script>

<div class="app">
  {#if ready}
    {#if app.screen === "welcome"}
      <Welcome />
    {:else if app.screen === "unlock" && app.unlockPath}
      {#key app.unlockPath}
        <Unlock path={app.unlockPath} />
      {/key}
    {:else if app.screen === "main" && app.vault}
      <Main />
    {/if}
  {/if}
  {#if app.sheet === "createVault"}
    <CreateVault />
  {/if}
  <Dialog />
  <Toast />
</div>

<style>
  .app {
    height: 100%;
    display: flex;
    flex-direction: column;
  }
</style>
