<script lang="ts">
  let { fraction, label }: { fraction: number; label: string } = $props();
  const color = $derived(fraction < 0.3 ? "var(--red)" : fraction < 0.5 ? "var(--amber)" : "var(--green)");
</script>

<div class="strength">
  <div class="track"><div class="fill" style:width="{Math.max(fraction, 0.04) * 100}%" style:background={color}></div></div>
  <span style:color>{label}</span>
</div>

<style>
  .strength {
    display: flex;
    align-items: center;
    gap: 10px;
  }
  .track {
    flex: 1;
    height: 4px;
    border-radius: 4px;
    background: var(--selected);
    overflow: hidden;
  }
  .fill {
    height: 100%;
    border-radius: 4px;
    transition:
      width 0.3s var(--ease-out),
      background-color 0.3s ease-out;
  }
  span {
    font-size: 11px;
    font-weight: 500;
    white-space: nowrap;
  }
</style>
