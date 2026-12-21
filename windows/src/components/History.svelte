<script lang="ts">
  import { onMount } from "svelte";
  import { api, type EntryDetail } from "../lib/api";
  import Icon from "../lib/Icon.svelte";
  import { longDate, t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";
  import Sheet from "./Sheet.svelte";

  let detail = $state<EntryDetail | null>(null);

  onMount(async () => {
    if (app.selectedId) detail = await api.entry(app.selectedId).catch(() => null);
  });

  function restore(index: number, when: string | null) {
    const id = detail?.id;
    if (!id) return;
    app.dialog = {
      title: t("¿Volver a la versión del %@?", longDate(when)),
      message: t("La versión actual se guarda en el historial, así que puedes deshacerlo."),
      confirm: t("Restaurar"),
      run: async () => {
        await app.run(() => api.restoreVersion(id, index), t("Versión restaurada"));
        app.sheet = null;
      },
    };
  }
</script>

<Sheet width={480} label={t("Historial")} onclose={() => (app.sheet = null)}>
  <div class="history">
    <header>
      <h2>{t("Historial")}</h2>
      <span>{detail?.title}</span>
    </header>
    <div class="list">
      {#each detail?.history ?? [] as item (item.index)}
        <div class="item">
          <span class="dot"><Icon name="history" size={14} /></span>
          <div class="text">
            <strong>{longDate(item.modified)}</strong>
            <span>
              {item.title || t("Sin título")}{item.username ? ` · ${item.username}` : ""}
              {#if item.passwordChanged}<em>· {t("otra contraseña")}</em>{/if}
            </span>
          </div>
          <button class="btn secondary compact" onclick={() => restore(item.index, item.modified)}>{t("Restaurar")}</button>
        </div>
      {/each}
    </div>
    <footer>
      <button class="btn secondary" onclick={() => (app.sheet = null)}>{t("Cerrar")}</button>
    </footer>
  </div>
</Sheet>

<style>
  .history {
    display: flex;
    flex-direction: column;
    max-height: min(560px, calc(100vh - 48px));
  }
  header {
    padding: 20px 22px 10px;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  h2 {
    margin: 0;
    font-size: 17px;
    font-weight: 600;
  }
  header span {
    color: var(--text-tertiary);
    font-size: 12px;
  }
  .list {
    flex: 1;
    overflow-y: auto;
    padding: 0 12px;
  }
  .item {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 10px;
    border-radius: 10px;
  }
  .item:hover {
    background: var(--hover);
  }
  .dot {
    width: 28px;
    height: 28px;
    border-radius: 50%;
    background: var(--fill);
    display: grid;
    place-items: center;
    color: var(--text-secondary);
    flex: none;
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
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  em {
    font-style: normal;
    color: var(--amber);
  }
  footer {
    display: flex;
    justify-content: flex-end;
    padding: 14px 22px;
    border-top: 1px solid var(--border);
  }
</style>
