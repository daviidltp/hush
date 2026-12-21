<script lang="ts">
  import { api, type GroupNode } from "../lib/api";
  import AppMark from "../lib/AppMark.svelte";
  import Icon from "../lib/Icon.svelte";
  import type { IconName } from "../lib/icons";
  import { t } from "../lib/i18n";
  import { app, type SidebarItem } from "../lib/state.svelte";

  type Row = { item: SidebarItem; title: string; icon: IconName; tint?: string; hideEmpty?: boolean };

  const categories = $derived<Row[]>([
    { item: { type: "all" }, title: t("Todas las entradas"), icon: "stackFilled" },
    { item: { type: "favorites" }, title: t("Favoritos"), icon: "starFilled" },
    { item: { type: "kind", kind: "login" }, title: t("Contraseñas"), icon: "keyFilled" },
    { item: { type: "passkeys" }, title: t("Claves de acceso"), icon: "passkey", hideEmpty: true },
    { item: { type: "kind", kind: "note" }, title: t("Notas seguras"), icon: "documentTextFilled" },
    { item: { type: "kind", kind: "card" }, title: t("Tarjetas"), icon: "paymentFilled" },
    { item: { type: "kind", kind: "identity" }, title: t("Identidades"), icon: "contactCardFilled" },
    { item: { type: "totp" }, title: t("Códigos 2FA"), icon: "clockFilled" },
    { item: { type: "attachments" }, title: t("Adjuntos"), icon: "attach", hideEmpty: true },
    { item: { type: "expired" }, title: t("Caducadas"), icon: "clockAlarmFilled", hideEmpty: true },
  ]);

  const audits = $derived<Row[]>([
    { item: { type: "audit", audit: "duplicates" }, title: t("Repetidas"), icon: "shieldError" },
    { item: { type: "audit", audit: "weak" }, title: t("Débiles"), icon: "shieldError" },
    { item: { type: "audit", audit: "expired" }, title: t("Caducadas"), icon: "shieldError" },
    { item: { type: "audit", audit: "all" }, title: t("Todos los problemas"), icon: "shieldError" },
  ]);

  const groups = $derived((app.vault?.root.children ?? []).filter((g) => !g.recycleBin));
  let expanded = $state<Record<string, boolean>>({});

  function collapsed(section: string) {
    return app.settings.collapsedSections.includes(section);
  }

  function toggle(section: string) {
    const list = collapsed(section)
      ? app.settings.collapsedSections.filter((s) => s !== section)
      : [...app.settings.collapsedSections, section];
    app.savePreferences({ collapsedSections: list });
  }

  function newGroup(parent: string | null) {
    const parentName = parent ? groupName(parent) : null;
    app.dialog = {
      title: parentName ? t("Nuevo grupo en %@", parentName) : t("Nuevo grupo"),
      confirm: t("Crear"),
      input: { value: "", placeholder: t("Nombre del grupo") },
      run: (name) => app.run(() => api.addGroup(name, parent)),
    };
  }

  function groupName(id: string): string {
    const find = (nodes: GroupNode[]): string | undefined => {
      for (const node of nodes) {
        if (node.id === id) return node.name;
        const inner = find(node.children);
        if (inner) return inner;
      }
    };
    return find(app.vault?.root.children ?? []) ?? "";
  }

  function rename(group: GroupNode) {
    app.dialog = {
      title: t("Cambiar nombre"),
      confirm: t("Guardar"),
      input: { value: group.name, placeholder: t("Nombre del grupo") },
      run: (name) => app.run(() => api.renameGroup(group.id, name)),
    };
  }

  function remove(group: GroupNode) {
    app.dialog = {
      title: t("¿Borrar el grupo «%@»?", group.name),
      message: t("El grupo y sus entradas irán a la papelera."),
      confirm: t("Borrar"),
      destructive: true,
      run: async () => {
        await app.run(() => api.deleteGroup(group.id));
        if (app.sidebar.type === "group" && app.sidebar.id === group.id) app.select({ type: "all" });
      },
    };
  }

  function emptyBin() {
    app.dialog = {
      title: t("¿Vaciar la papelera?"),
      message: t("Lo que hay dentro se eliminará para siempre. No se puede deshacer."),
      confirm: t("Vaciar"),
      destructive: true,
      run: () => app.run(() => api.emptyRecycleBin()),
    };
  }

  let menu = $state<{ x: number; y: number; group: GroupNode } | null>(null);

  // Arrastrar una entrada a un grupo la mueve.
  let dropTarget = $state<string | null>(null);
  function drop(e: DragEvent, group: string) {
    e.preventDefault();
    dropTarget = null;
    const id = e.dataTransfer?.getData("application/x-hush-entry");
    if (id) app.run(() => api.moveEntry(id, group), t("Movida a %@", groupName(group)));
  }
</script>

{#snippet row(r: Row)}
  {@const count = app.count(r.item)}
  {#if !r.hideEmpty || count > 0}
    {@const selected = app.isSelected(r.item)}
    <button class="row" class:selected onclick={() => app.select(r.item)} aria-current={selected}>
      <span class="row-icon" style:color={r.tint ?? (selected ? "var(--text)" : "var(--sidebar-icon)")}><Icon name={r.icon} size={17} /></span>
      <span class="row-title">{r.title}</span>
      {#if count > 0}<span class="count">{count}</span>{/if}
    </button>
  {/if}
{/snippet}

{#snippet header(id: string, title: string, first = false)}
  <div class="header" class:first>
    <button class="header-btn" onclick={() => toggle(id)} aria-expanded={!collapsed(id)}>
      <span class="chevron" class:closed={collapsed(id)}><Icon name="chevronDown" size={10} /></span>
      {title}
    </button>
    {#if id === "grupos"}
      <button class="icon-btn small add" title={t("Nuevo grupo")} onclick={() => newGroup(app.vault?.root.id ?? null)}>
        <Icon name="folderAddFilled" size={15} />
      </button>
    {/if}
  </div>
{/snippet}

{#snippet groupRow(group: GroupNode, depth: number)}
  {@const item = { type: "group", id: group.id } as SidebarItem}
  {@const selected = app.isSelected(item)}
  {@const count = app.count(item)}
  {@const open = expanded[group.id] ?? false}
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    class="group-wrap"
    class:drop={dropTarget === group.id}
    ondragover={(e) => { e.preventDefault(); dropTarget = group.id; }}
    ondragleave={() => (dropTarget = null)}
    ondrop={(e) => drop(e, group.id)}
    oncontextmenu={(e) => { e.preventDefault(); menu = { x: e.clientX, y: e.clientY, group }; }}
  >
    <button class="row" class:selected style:padding-left="{10 + depth * 16}px" onclick={() => app.select(item)} aria-current={selected}>
      {#if group.children.length > 0}
        <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
        <span class="disclosure" class:open onclick={(e) => { e.stopPropagation(); expanded[group.id] = !open; }}>
          <Icon name="chevronRight" size={10} />
        </span>
      {:else}
        <span class="disclosure-space"></span>
      {/if}
      <span class="row-icon" style:color="var(--icon-blue)"><Icon name="folderFilled" size={17} /></span>
      <span class="row-title">{group.name}</span>
      {#if count > 0}<span class="count">{count}</span>{/if}
    </button>
  </div>
  {#if open}
    {#each group.children as child (child.id)}
      {@render groupRow(child, depth + 1)}
    {/each}
  {/if}
{/snippet}

<aside class="sidebar">
  <div class="vault">
    <AppMark size={22} />
    <span class="vault-name" title={app.vault?.path}>{app.vault?.name}</span>
  </div>
  <nav>
    {@render header("categorias", t("Categorías"), true)}
    {#if !collapsed("categorias")}
      {#each categories as r (JSON.stringify(r.item))}{@render row(r)}{/each}
      {#if app.bin}
        {@const binItem = { type: "bin" } as SidebarItem}
        <!-- svelte-ignore a11y_no_static_element_interactions -->
        <div oncontextmenu={(e) => { e.preventDefault(); emptyBin(); }}>
          {@render row({ item: binItem, title: t("Papelera"), icon: "deleteFilled" })}
        </div>
      {/if}
    {/if}

    {@render header("grupos", t("Grupos"))}
    {#if !collapsed("grupos")}
      {#each groups as group (group.id)}{@render groupRow(group, 0)}{/each}
    {/if}

    {#if (app.vault?.tags.length ?? 0) > 0}
      {@render header("etiquetas", t("Etiquetas"))}
      {#if !collapsed("etiquetas")}
        {#each app.vault?.tags ?? [] as tag (tag)}
          {@render row({ item: { type: "tag", tag }, title: tag, icon: "tagFilled" })}
        {/each}
      {/if}
    {/if}

    {@render header("auditoria", t("Auditoría"))}
    {#if !collapsed("auditoria")}
      {#each audits as r (JSON.stringify(r.item))}
        {@const count = app.count(r.item)}
        {@render row({ ...r, icon: count > 0 ? "shieldError" : "shieldCheck", tint: count > 0 ? "var(--icon-amber)" : "var(--icon-green)" })}
      {/each}
    {/if}

    {@render header("herramientas", t("Herramientas"))}
    {#if !collapsed("herramientas")}
      <button class="row" onclick={() => (app.generatorOpen = true)}>
        <span class="row-icon" style:color="var(--icon-orange)"><Icon name="password" size={17} /></span>
        <span class="row-title">{t("Generador de contraseñas")}</span>
      </button>
    {/if}
  </nav>
</aside>

{#if menu}
  {@const m = menu}
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="scrim" onclick={() => (menu = null)} oncontextmenu={(e) => { e.preventDefault(); menu = null; }}></div>
  <div class="context" style:left="{m.x}px" style:top="{m.y}px" role="menu">
    <button role="menuitem" onclick={() => { menu = null; newGroup(m.group.id); }}><Icon name="folderAdd" size={15} />{t("Nuevo grupo dentro…")}</button>
    <button role="menuitem" onclick={() => { menu = null; rename(m.group); }}><Icon name="edit" size={15} />{t("Cambiar nombre…")}</button>
    <div class="sep"></div>
    <button role="menuitem" class="danger" onclick={() => { menu = null; remove(m.group); }}><Icon name="deleteRegular" size={15} />{t("Borrar grupo…")}</button>
  </div>
{/if}

<style>
  .sidebar {
    width: 260px;
    flex: none;
    display: flex;
    flex-direction: column;
    background: var(--sidebar);
    border-right: 1px solid var(--border);
  }
  .vault {
    height: 52px;
    flex: none;
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 0 18px;
  }
  .vault-name {
    font-size: 14px;
    font-weight: 600;
    letter-spacing: -0.2px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  nav {
    flex: 1;
    overflow-y: auto;
    padding: 0 0 16px;
  }
  .header {
    display: flex;
    align-items: center;
    margin: 6px 18px 2px;
    padding-top: 10px;
    border-top: 1px solid var(--border);
  }
  .header.first {
    border-top: 0;
    padding-top: 0;
    margin-top: 0;
  }
  .header-btn {
    flex: 1;
    display: flex;
    align-items: center;
    gap: 6px;
    height: 22px;
    border: 0;
    background: none;
    padding: 0;
    font-size: 11px;
    font-weight: 500;
    color: var(--text-tertiary);
    text-align: left;
  }
  .chevron {
    display: inline-grid;
    width: 10px;
    transition: transform 0.2s ease-in-out;
  }
  .chevron.closed {
    transform: rotate(-90deg);
  }
  .add {
    margin-right: -6px;
    color: var(--sidebar-icon);
  }
  .row {
    position: relative;
    width: calc(100% - 20px);
    height: 32px;
    margin: 1px 10px;
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 0 10px;
    border: 0;
    border-radius: 8px;
    background: transparent;
    text-align: left;
    color: var(--text-secondary);
    transition: background-color 0.12s ease-out;
  }
  .row:hover:not(.selected) {
    background: color-mix(in srgb, var(--hover) 70%, transparent);
  }
  .row.selected {
    background: var(--sidebar-selected);
    box-shadow: var(--card-shadow);
    color: var(--text);
    font-weight: 500;
  }
  .row-icon {
    width: 20px;
    display: inline-grid;
    place-items: center;
    flex: none;
  }
  .row-title {
    flex: 1;
    min-width: 0;
    font-size: 13px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .count {
    font-size: 12px;
    font-weight: 400;
    color: var(--text-tertiary);
    font-variant-numeric: tabular-nums;
  }
  .disclosure-space {
    width: 12px;
    margin-left: -6px;
    flex: none;
  }
  .disclosure {
    width: 12px;
    height: 20px;
    margin-left: -6px;
    flex: none;
    display: inline-grid;
    place-items: center;
    color: var(--text-tertiary);
    transition: transform 0.2s ease-in-out;
  }
  .disclosure.open {
    transform: rotate(90deg);
  }
  .group-wrap.drop .row {
    background: color-mix(in srgb, var(--icon-blue) 16%, transparent);
    box-shadow: inset 0 0 0 1.5px var(--icon-blue);
  }
  .scrim {
    position: fixed;
    inset: 0;
    z-index: 40;
  }
  .context {
    position: fixed;
    z-index: 41;
    min-width: 210px;
    padding: 4px;
    border-radius: 10px;
    background: var(--sheet);
    border: 1px solid var(--border);
    box-shadow: var(--sheet-shadow);
    animation: pop 0.14s var(--ease-out);
    transform-origin: top left;
  }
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
  .context button:hover {
    background: var(--hover);
  }
  .context .danger {
    color: var(--red);
  }
  .sep {
    height: 1px;
    margin: 4px 6px;
    background: var(--border);
  }
  @keyframes pop {
    from {
      opacity: 0;
      transform: scale(0.96);
    }
  }
</style>
