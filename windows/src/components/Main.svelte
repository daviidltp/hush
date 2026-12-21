<script lang="ts">
  import { api } from "../lib/api";
  import Icon from "../lib/Icon.svelte";
  import { t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";
  import Detail from "./Detail.svelte";
  import Editor from "./Editor.svelte";
  import EntryList from "./EntryList.svelte";
  import Generator from "./Generator.svelte";
  import History from "./History.svelte";
  import SettingsSheet from "./SettingsSheet.svelte";
  import Sidebar from "./Sidebar.svelte";

  let searchInput = $state<HTMLInputElement>();

  function editing(e: KeyboardEvent) {
    const target = e.target as HTMLElement;
    return target.closest("input, textarea") !== null;
  }

  function onkeydown(e: KeyboardEvent) {
    if (app.editor || app.sheet || app.dialog) return;
    const ctrl = e.ctrlKey || e.metaKey;
    const selected = app.selected;
    if (ctrl && e.key.toLowerCase() === "a" && !editing(e)) {
      // Seleccionar todo fuera de un campo no tiene sentido en una app: se ignora.
      e.preventDefault();
    } else if (ctrl && e.key.toLowerCase() === "f") {
      e.preventDefault();
      searchInput?.focus();
      searchInput?.select();
    } else if (ctrl && !e.shiftKey && e.key.toLowerCase() === "n") {
      e.preventDefault();
      app.newEntry();
    } else if (ctrl && e.key.toLowerCase() === "l") {
      e.preventDefault();
      app.lock();
    } else if (ctrl && e.key.toLowerCase() === "g") {
      e.preventDefault();
      app.generatorOpen = !app.generatorOpen;
    } else if (ctrl && e.key === ",") {
      e.preventDefault();
      app.sheet = "settings";
    } else if (selected && ctrl && !editing(e) && e.key.toLowerCase() === "c" && !window.getSelection()?.toString()) {
      e.preventDefault();
      if (selected.kind === "login") app.copy(selected.id, "Password", t("Contraseña"));
    } else if (selected && ctrl && e.key.toLowerCase() === "b") {
      e.preventDefault();
      app.copy(selected.id, "UserName", t("Usuario"));
    } else if (selected && ctrl && e.key.toLowerCase() === "t" && selected.totp) {
      e.preventDefault();
      app.copy(selected.id, "totp", t("Código 2FA"));
    } else if (selected && ctrl && e.key.toLowerCase() === "e") {
      e.preventDefault();
      app.edit(selected.id);
    } else if (selected && e.key === "Delete" && !editing(e)) {
      e.preventDefault();
      confirmDelete(selected.id, selected.title, selected.inRecycleBin);
    }
  }

  export function confirmDelete(id: string, title: string, inBin: boolean) {
    if (!inBin) {
      app.run(() => api.deleteEntry(id), t("Movida a la papelera"));
      return;
    }
    app.dialog = {
      title: t("¿Eliminar «%@» para siempre?", title || t("Sin título")),
      message: t("No se puede deshacer."),
      confirm: t("Eliminar"),
      destructive: true,
      run: () => app.run(() => api.deleteEntry(id)),
    };
  }

  async function reload() {
    await app.run(() => api.reload(), t("Base recargada"));
  }
</script>

<svelte:window {onkeydown} />

<div class="main">
  <Sidebar />
  <div class="content">
    <div class="toolbar">
      <div class="search">
        <Icon name="search" size={15} />
        <input
          bind:this={searchInput}
          bind:value={app.search}
          placeholder={t("Buscar")}
          aria-label={t("Buscar")}
          spellcheck="false"
          onkeydown={(e) => {
            if (e.key === "Escape") {
              app.search = "";
              searchInput?.blur();
            } else if (e.key === "ArrowDown" || e.key === "Enter") {
              e.preventDefault();
              document.querySelector<HTMLElement>(".entries")?.focus();
              if (!app.selectedId) app.selectedId = app.visible[0]?.id ?? null;
            }
          }}
        />
        {#if app.search}
          <button class="icon-btn small" title={t("Borrar búsqueda")} onclick={() => (app.search = "")}><Icon name="dismissCircle" size={14} /></button>
        {:else}
          <span class="kbd">Ctrl+F</span>
        {/if}
      </div>
      <div class="actions">
        {#if app.vault?.changedOnDisk}
          <button class="btn secondary compact" onclick={reload}><Icon name="arrowClockwise" size={14} />{t("Recargar")}</button>
        {/if}
        <div class="generator-anchor">
          <button class="icon-btn" class:active={app.generatorOpen} title={t("Generador de contraseñas") + " (Ctrl+G)"} onclick={() => (app.generatorOpen = !app.generatorOpen)}>
            <Icon name="password" size={18} />
          </button>
          {#if app.generatorOpen}
            <Generator onclose={() => (app.generatorOpen = false)} />
          {/if}
        </div>
        <button class="icon-btn" title={t("Bloquear") + " (Ctrl+L)"} onclick={() => app.lock()}><Icon name="lock" size={18} /></button>
        <button class="icon-btn" title={t("Ajustes") + " (Ctrl+,)"} onclick={() => (app.sheet = "settings")}><Icon name="settings" size={18} /></button>
        <button class="btn primary compact new" onclick={() => app.newEntry()} title={t("Nueva entrada") + " (Ctrl+N)"}>
          <Icon name="add" size={15} />{t("Nueva entrada")}
        </button>
      </div>
    </div>
    <div class="columns">
      <EntryList onDelete={confirmDelete} />
      <Detail onDelete={confirmDelete} />
    </div>
  </div>
</div>

{#if app.editor}
  <Editor draft={app.editor} />
{/if}
{#if app.sheet === "settings"}
  <SettingsSheet />
{:else if app.sheet === "history"}
  <History />
{/if}

<style>
  .main {
    flex: 1;
    min-height: 0;
    display: flex;
    animation: appear 0.3s var(--ease-out);
  }
  .content {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    background: var(--background);
  }
  .toolbar {
    height: 52px;
    flex: none;
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 0 12px 0 14px;
    border-bottom: 1px solid var(--border);
  }
  .search {
    flex: 1;
    max-width: 420px;
    height: 32px;
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 0 6px 0 11px;
    border-radius: 999px;
    background: var(--fill);
    border: 1px solid transparent;
    color: var(--text-tertiary);
    transition:
      border-color 0.12s ease-out,
      background-color 0.12s ease-out;
  }
  .search:focus-within {
    background: var(--background);
    border-color: var(--border-strong);
  }
  .search input {
    flex: 1;
    min-width: 0;
    border: 0;
    outline: none;
    background: transparent;
    color: var(--text);
  }
  .search input::placeholder {
    color: var(--text-tertiary);
  }
  .search .kbd {
    padding-right: 6px;
  }
  .actions {
    margin-left: auto;
    display: flex;
    align-items: center;
    gap: 4px;
  }
  .actions .icon-btn {
    width: 34px;
    height: 34px;
  }
  .icon-btn.active {
    background: var(--selected);
    color: var(--text);
  }
  .new {
    margin-left: 6px;
  }
  .generator-anchor {
    position: relative;
  }
  .columns {
    flex: 1;
    min-height: 0;
    display: grid;
    grid-template-columns: minmax(340px, 1.15fr) minmax(360px, 1fr);
  }
  @keyframes appear {
    from {
      opacity: 0;
    }
  }
</style>
