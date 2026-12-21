<script lang="ts">
  import Icon from "../lib/Icon.svelte";
  import { app } from "../lib/state.svelte";
</script>

<div class="host" aria-live="polite">
  {#if app.toast}
    {#key app.toast.id}
      <div class="toast" class:error={app.toast.tone === "error"} role={app.toast.tone === "error" ? "alert" : "status"}>
        <Icon name={app.toast.tone === "error" ? "warning" : "checkmark"} size={15} />
        <span>{app.toast.text}</span>
      </div>
    {/key}
  {/if}
</div>

<style>
  .host {
    position: fixed;
    left: 50%;
    bottom: 22px;
    transform: translateX(-50%);
    z-index: 100;
    pointer-events: none;
  }
  .toast {
    display: flex;
    align-items: center;
    gap: 8px;
    max-width: 560px;
    padding: 9px 16px 9px 12px;
    border-radius: 999px;
    background: var(--primary);
    color: var(--on-primary);
    font-size: 12px;
    font-weight: 500;
    box-shadow: 0 10px 30px rgba(0, 0, 0, 0.2);
    animation: toast 0.32s var(--spring);
    white-space: pre-line;
  }
  .toast.error {
    border-radius: 14px;
    background: var(--icon-red);
    color: #fff;
  }
  @keyframes toast {
    from {
      opacity: 0;
      transform: translateY(12px) scale(0.96);
    }
  }
</style>
