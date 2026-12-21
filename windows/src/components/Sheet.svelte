<script lang="ts">
  import type { Snippet } from "svelte";
  import { onMount } from "svelte";

  let {
    width = 520,
    onclose,
    children,
    label,
  }: { width?: number; onclose: () => void; children: Snippet; label: string } = $props();

  let panel = $state<HTMLDivElement>();
  let previous: Element | null = null;

  onMount(() => {
    previous = document.activeElement;
    // El primer campo recibe el foco; si no hay, el panel.
    const first = panel?.querySelector<HTMLElement>("input:not([type=checkbox]), textarea, [data-autofocus]");
    (first ?? panel)?.focus();
    return () => (previous as HTMLElement | null)?.focus?.();
  });

  function onkeydown(e: KeyboardEvent) {
    if (e.key === "Escape") {
      e.stopPropagation();
      onclose();
    }
    // El foco no sale de la hoja con Tab.
    if (e.key === "Tab" && panel) {
      const items = [...panel.querySelectorAll<HTMLElement>("button:not(:disabled), input:not(:disabled), textarea, select, [tabindex='0']")];
      if (items.length === 0) return;
      const first = items[0]!;
      const last = items[items.length - 1]!;
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    }
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="overlay" {onkeydown}>
  <!-- svelte-ignore a11y_click_events_have_key_events -->
  <div class="scrim" onclick={onclose}></div>
  <div class="panel" bind:this={panel} style:width="{width}px" role="dialog" aria-modal="true" aria-label={label} tabindex="-1">
    {@render children()}
  </div>
</div>

<style>
  .overlay {
    position: fixed;
    inset: 0;
    z-index: 50;
    display: grid;
    place-items: center;
  }
  .scrim {
    position: absolute;
    inset: 0;
    background: var(--overlay);
    animation: fade 0.18s ease-out;
  }
  .panel {
    position: relative;
    max-width: calc(100vw - 48px);
    max-height: calc(100vh - 48px);
    display: flex;
    flex-direction: column;
    border-radius: 14px;
    background: var(--sheet);
    box-shadow: var(--sheet-shadow);
    outline: none;
    animation: rise 0.26s var(--ease-out);
    overflow: hidden;
  }
  @keyframes fade {
    from {
      opacity: 0;
    }
  }
  @keyframes rise {
    from {
      opacity: 0;
      transform: translateY(10px) scale(0.98);
    }
  }
</style>
