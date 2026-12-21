<script lang="ts">
  import { message } from "../lib/api";
  import { t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";
  import Sheet from "./Sheet.svelte";

  let value = $state("");
  let busy = $state(false);
  let error = $state<string | null>(null);

  $effect(() => {
    value = app.dialog?.input?.value ?? "";
    error = null;
  });

  async function confirm() {
    const dialog = app.dialog;
    if (!dialog || busy) return;
    if (dialog.input && !value.trim()) return;
    busy = true;
    try {
      await dialog.run(value);
      app.dialog = null;
    } catch (e) {
      error = t(message(e));
    } finally {
      busy = false;
    }
  }
</script>

{#if app.dialog}
  {@const dialog = app.dialog}
  <Sheet width={400} label={dialog.title} onclose={() => (app.dialog = null)}>
    <form class="dialog" onsubmit={(e) => { e.preventDefault(); confirm(); }}>
      <h2>{dialog.title}</h2>
      {#if dialog.message}<p>{dialog.message}</p>{/if}
      {#if dialog.input}
        <input class="field" bind:value placeholder={dialog.input.placeholder} />
      {/if}
      {#if error}<p class="error">{error}</p>{/if}
      <div class="buttons">
        <button type="button" class="btn secondary" onclick={() => (app.dialog = null)}>{t("Cancelar")}</button>
        <button type="submit" class="btn {dialog.destructive ? 'danger' : 'primary'}" disabled={busy || (Boolean(dialog.input) && !value.trim())} data-autofocus>
          {dialog.confirm}
        </button>
      </div>
    </form>
  </Sheet>
{/if}

<style>
  .dialog {
    padding: 22px;
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  h2 {
    margin: 0;
    font-size: 15px;
    font-weight: 600;
  }
  p {
    margin: 0;
    font-size: 13px;
    color: var(--text-secondary);
    white-space: pre-line;
  }
  .error {
    color: var(--red);
    font-size: 12px;
  }
  .buttons {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 6px;
  }
</style>
