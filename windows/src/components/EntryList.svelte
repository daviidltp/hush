<script lang="ts">
  import { tick } from "svelte";
  import { api, type EntrySummary } from "../lib/api";
  import Icon from "../lib/Icon.svelte";
  import { relative, t } from "../lib/i18n";
  import { app, type SortKey } from "../lib/state.svelte";
  import EntryIcon from "./EntryIcon.svelte";

  let { onDelete }: { onDelete: (id: string, title: string, inBin: boolean) => void } = $props();

  let list = $state<HTMLDivElement>();
  let sortOpen = $state(false);
  let menu = $state<{ x: number; y: number; entry: EntrySummary } | null>(null);

  const sortKeys: [SortKey, string][] = [
    ["title", "Título"],
    ["username", "Usuario"],
    ["web", "Web"],
    ["modified", "Modificación"],
    ["created", "Creación"],
  ];

  const auditGroups = $derived(app.vault?.audit);

  function issue(entry: EntrySummary): string | null {
    if (app.sidebar.type !== "audit" || !auditGroups) return null;
    if (auditGroups.duplicates.includes(entry.id)) return t("Repetida");
    if (auditGroups.weak.includes(entry.id)) return t("Débil");
    if (auditGroups.expired.includes(entry.id)) return t("Caducada");
    return null;
  }

  async function move(delta: number) {
    const entries = app.visible;
    if (entries.length === 0) return;
    const index = entries.findIndex((e) => e.id === app.selectedId);
    const next = entries[Math.min(Math.max(index + delta, 0), entries.length - 1)];
    if (next) {
      app.selectedId = next.id;
      await tick();
      list?.querySelector(`[data-id="${next.id}"]`)?.scrollIntoView({ block: "nearest" });
    }
  }

  function onkeydown(e: KeyboardEvent) {
    if (e.key === "ArrowDown") {
      e.preventDefault();
      move(1);
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      move(-1);
    } else if (e.key === "Enter" && app.selectedId) {
      e.preventDefault();
      app.edit(app.selectedId);
    } else if (e.key === "Escape" && app.search) {
      app.search = "";
    }
  }

  function sort(key: SortKey) {
    if (app.sortKey === key) app.sortAscending = !app.sortAscending;
    else {
      app.sortKey = key;
      app.sortAscending = !["modified", "created"].includes(key);
    }
    sortOpen = false;
  }

  const empty = $derived.by(() => {
    if (app.search) return { icon: "search" as const, title: t("Nada coincide con «%@»", app.search), detail: t("Busca por título, usuario, web, notas o etiquetas."), offersNew: false };
    switch (app.sidebar.type) {
      case "audit":
        return { icon: "shieldCheck" as const, title: t("Sin problemas"), detail: t("Ninguna entrada tiene este problema."), offersNew: false };
      case "bin":
        return { icon: "deleteRegular" as const, title: t("La papelera está vacía"), detail: t("Lo que borres aparecerá aquí."), offersNew: false };
      case "favorites":
        return { icon: "star" as const, title: t("Aún no hay favoritos"), detail: t("Marca una entrada con la estrella para tenerla a mano."), offersNew: false };
      default:
        return { icon: "folderOpen" as const, title: t("No hay entradas aquí"), detail: t("Crea una con Ctrl+N."), offersNew: true };
    }
  });

  function emptyBin() {
    app.dialog = {
      title: t("¿Vaciar la papelera?"),
      message: t("Lo que hay dentro se eliminará para siempre. No se puede deshacer."),
      confirm: t("Vaciar"),
      destructive: true,
      run: () => app.run(() => api.emptyRecycleBin()),
    };
  }
</script>

<section class="list">
  <header>
    <h2>{app.search ? t("Resultados") : app.sidebarTitle}</h2>
    <span class="total">{app.visible.length}</span>
    <span class="spacer"></span>
    {#if app.sidebar.type === "bin" && !app.search && app.visible.length > 0}
      <button class="btn secondary compact" onclick={emptyBin}>{t("Vaciar")}</button>
    {/if}
    <div class="sort">
      <button class="sort-btn" onclick={() => (sortOpen = !sortOpen)} title={t("Ordenar")}>
        <Icon name="arrowSort" size={13} />
        {t(sortKeys.find(([k]) => k === app.sortKey)?.[1] ?? "Título")}
      </button>
      {#if sortOpen}
        <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
        <div class="scrim" onclick={() => (sortOpen = false)}></div>
        <div class="menu" role="menu">
          {#each sortKeys as [key, label] (key)}
            <button role="menuitemradio" aria-checked={app.sortKey === key} onclick={() => sort(key)}>
              <span class="check">{#if app.sortKey === key}<Icon name="checkmark" size={14} />{/if}</span>
              {t(label)}
              {#if app.sortKey === key}<span class="dir">{app.sortAscending ? "↑" : "↓"}</span>{/if}
            </button>
          {/each}
        </div>
      {/if}
    </div>
  </header>

  {#if app.visible.length === 0}
    <div class="empty">
      <span class="empty-icon"><Icon name={empty.icon} size={20} /></span>
      <strong>{empty.title}</strong>
      <span>{empty.detail}</span>
      {#if empty.offersNew}
        <button class="btn primary compact" onclick={() => app.newEntry()}>{t("Nueva entrada")}</button>
      {/if}
    </div>
  {:else}
    <!-- svelte-ignore a11y_no_noninteractive_tabindex -->
    <div class="entries" bind:this={list} tabindex="0" role="listbox" aria-label={app.sidebarTitle} {onkeydown}>
      {#each app.visible as entry (entry.id)}
        {@const selected = entry.id === app.selectedId}
        {@const problem = issue(entry)}
        <!-- svelte-ignore a11y_click_events_have_key_events -->
        <div
          class="row"
          class:selected
          data-id={entry.id}
          role="option"
          aria-selected={selected}
          tabindex="-1"
          draggable={!entry.inRecycleBin}
          ondragstart={(e) => e.dataTransfer?.setData("application/x-hush-entry", entry.id)}
          onclick={() => (app.selectedId = entry.id)}
          ondblclick={() => app.edit(entry.id)}
          oncontextmenu={(e) => { e.preventDefault(); app.selectedId = entry.id; menu = { x: e.clientX, y: e.clientY, entry }; }}
        >
          <EntryIcon {entry} />
          <div class="main">
            <div class="title">
              <span class="name">{entry.title || t("Sin título")}</span>
              {#if entry.favorite}<span class="star"><Icon name="starFilled" size={11} /></span>{/if}
              {#if entry.totp}<span class="badge" title={t("Código 2FA")}><Icon name="clock" size={11} /></span>{/if}
              {#if problem}<span class="issue" title={problem}><Icon name="shieldErrorRegular" size={12} /></span>{/if}
            </div>
            <span class="sub">{entry.kind === "login" && app.settings.hideUsernames ? "••••••" : t(entry.subtitle)}</span>
          </div>
          <div class="meta">
            <span>{entry.host}</span>
            <span>{relative(entry.modified)}</span>
          </div>
        </div>
      {/each}
    </div>
  {/if}
</section>

{#if menu}
  {@const m = menu}
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="scrim" onclick={() => (menu = null)} oncontextmenu={(e) => { e.preventDefault(); menu = null; }}></div>
  <div class="context" style:left="{m.x}px" style:top="{m.y}px" role="menu">
    {#if m.entry.kind === "login"}
      <button role="menuitem" onclick={() => { menu = null; app.copy(m.entry.id, "UserName", t("Usuario")); }}><Icon name="copy" size={15} />{t("Copiar usuario")}<span class="kbd">Ctrl+B</span></button>
      <button role="menuitem" onclick={() => { menu = null; app.copy(m.entry.id, "Password", t("Contraseña")); }}><Icon name="key" size={15} />{t("Copiar contraseña")}<span class="kbd">Ctrl+C</span></button>
    {/if}
    {#if m.entry.totp}
      <button role="menuitem" onclick={() => { menu = null; app.copy(m.entry.id, "totp", t("Código 2FA")); }}><Icon name="clock" size={15} />{t("Copiar código 2FA")}<span class="kbd">Ctrl+T</span></button>
    {/if}
    {#if m.entry.host}
      <button role="menuitem" onclick={() => { menu = null; api.openUrl(m.entry.id).catch((e) => app.fail(e)); }}><Icon name="arrowUpRight" size={15} />{t("Abrir web")}</button>
    {/if}
    <div class="sep"></div>
    {#if m.entry.inRecycleBin}
      <button role="menuitem" onclick={() => { menu = null; app.run(() => api.restoreEntry(m.entry.id), t("Restaurada")); }}><Icon name="arrowUndo" size={15} />{t("Restaurar")}</button>
    {:else}
      <button role="menuitem" onclick={() => { menu = null; app.edit(m.entry.id); }}><Icon name="edit" size={15} />{t("Editar")}<span class="kbd">Ctrl+E</span></button>
      <button role="menuitem" onclick={() => { menu = null; app.run(() => api.toggleFavorite(m.entry.id)); }}>
        <Icon name={m.entry.favorite ? "star" : "starFilled"} size={15} />{m.entry.favorite ? t("Quitar de favoritos") : t("Añadir a favoritos")}
      </button>
    {/if}
    <div class="sep"></div>
    <button role="menuitem" class="danger" onclick={() => { menu = null; onDelete(m.entry.id, m.entry.title, m.entry.inRecycleBin); }}>
      <Icon name="deleteRegular" size={15} />{m.entry.inRecycleBin ? t("Eliminar para siempre…") : t("Mover a la papelera")}<span class="kbd">Supr</span>
    </button>
  </div>
{/if}

<style>
  .list {
    min-width: 0;
    display: flex;
    flex-direction: column;
    border-right: 1px solid var(--border);
    min-height: 0;
  }
  header {
    display: flex;
    align-items: baseline;
    gap: 8px;
    padding: 18px 24px 12px;
  }
  h2 {
    margin: 0;
    font-family: var(--font-display);
    font-size: 20px;
    font-weight: 600;
    letter-spacing: -0.3px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .total {
    font-size: 14px;
    color: var(--text-tertiary);
  }
  .spacer {
    flex: 1;
  }
  .sort {
    position: relative;
    align-self: center;
  }
  .sort-btn {
    display: flex;
    align-items: center;
    gap: 4px;
    height: 26px;
    padding: 0 10px;
    border: 0;
    border-radius: 999px;
    background: var(--fill);
    font-size: 12px;
    font-weight: 500;
    color: var(--text-secondary);
  }
  .sort-btn:hover {
    background: var(--hover);
  }
  .menu {
    position: absolute;
    right: 0;
    top: calc(100% + 6px);
    z-index: 21;
    min-width: 180px;
    padding: 4px;
    border-radius: 10px;
    background: var(--sheet);
    border: 1px solid var(--border);
    box-shadow: var(--sheet-shadow);
    animation: pop 0.14s var(--ease-out);
    transform-origin: top right;
  }
  .menu button,
  .context button {
    width: 100%;
    height: 30px;
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 0 8px;
    border: 0;
    border-radius: 6px;
    background: none;
    text-align: left;
  }
  .menu button:hover,
  .context button:hover {
    background: var(--hover);
  }
  .check {
    width: 14px;
    display: inline-grid;
  }
  .dir {
    margin-left: auto;
    color: var(--text-tertiary);
  }
  .scrim {
    position: fixed;
    inset: 0;
    z-index: 20;
  }
  .context {
    position: fixed;
    z-index: 41;
    min-width: 230px;
    padding: 4px;
    border-radius: 10px;
    background: var(--sheet);
    border: 1px solid var(--border);
    box-shadow: var(--sheet-shadow);
    animation: pop 0.14s var(--ease-out);
    transform-origin: top left;
  }
  .context .kbd {
    margin-left: auto;
  }
  .context .danger {
    color: var(--red);
  }
  .sep {
    height: 1px;
    margin: 4px 6px;
    background: var(--border);
  }
  .entries {
    flex: 1;
    overflow-y: auto;
    padding: 0 14px 14px;
    outline: none;
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .row {
    height: 64px;
    flex: none;
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 0 12px;
    border-radius: 12px;
    transition: background-color 0.1s ease-out;
  }
  .row:hover:not(.selected) {
    background: var(--hover);
  }
  .row.selected {
    background: var(--selected);
  }
  .entries:focus-visible .row.selected {
    box-shadow: inset 0 0 0 1px var(--text-tertiary);
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 3px;
  }
  .title {
    display: flex;
    align-items: center;
    gap: 5px;
    min-width: 0;
  }
  .name {
    font-size: 13px;
    font-weight: 600;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .star {
    display: inline-grid;
    color: var(--amber);
  }
  .badge {
    display: inline-grid;
    color: var(--text-tertiary);
  }
  .issue {
    display: inline-grid;
    color: var(--amber);
  }
  .sub {
    font-size: 12px;
    color: var(--text-secondary);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .meta {
    max-width: 140px;
    display: flex;
    flex-direction: column;
    align-items: flex-end;
    gap: 3px;
    font-size: 12px;
    color: var(--text-tertiary);
    white-space: nowrap;
  }
  .meta span {
    max-width: 140px;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .meta span:last-child {
    font-size: 11px;
  }
  .row.selected .meta {
    color: var(--text-secondary);
  }
  .empty {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 10px;
    padding: 0 24px 40px;
    text-align: center;
  }
  .empty-icon {
    width: 44px;
    height: 44px;
    border-radius: 50%;
    display: grid;
    place-items: center;
    background: var(--fill);
    color: var(--text-secondary);
  }
  .empty strong {
    font-size: 14px;
    font-weight: 600;
  }
  .empty span {
    font-size: 13px;
    color: var(--text-secondary);
  }
  .empty .btn {
    margin-top: 4px;
  }
  @keyframes pop {
    from {
      opacity: 0;
      transform: scale(0.96);
    }
  }
</style>
