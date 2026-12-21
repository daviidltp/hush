<script lang="ts">
  import type { EntrySummary } from "../lib/api";
  import Icon from "../lib/Icon.svelte";
  import { app } from "../lib/state.svelte";

  let { entry, size = 38 }: { entry: Pick<EntrySummary, "title" | "kind" | "icon" | "subtitle">; size?: number } = $props();

  const custom = $derived(entry.icon ? app.icons[entry.icon] : undefined);
  const letter = $derived((entry.kind === "identity" ? entry.subtitle : entry.title).trim().charAt(0).toUpperCase() || "•");
</script>

{#if custom}
  <span class="tile image" style:width="{size}px" style:height="{size}px" style:border-radius="{size * 0.3}px">
    <img src={custom} alt="" style:width="{size * 0.64}px" style:height="{size * 0.64}px" />
  </span>
{:else if entry.kind === "card"}
  <span class="tile card" style:width="{size}px" style:height="{size}px" style:border-radius="{size * 0.3}px">
    <Icon name="payment" size={size * 0.5} />
  </span>
{:else if entry.kind === "identity"}
  <span class="tile avatar" style:width="{size}px" style:height="{size}px" style:font-size="{size * 0.42}px">{letter}</span>
{:else}
  <span class="tile" style:width="{size}px" style:height="{size}px" style:border-radius="{size * 0.3}px" style:font-size="{size * 0.44}px">{letter}</span>
{/if}

<style>
  .tile {
    display: grid;
    place-items: center;
    flex: none;
    background: var(--fill);
    color: var(--text);
    font-weight: 600;
    line-height: 1;
  }
  .image {
    background: #fff;
    border: 1px solid var(--border);
  }
  .card {
    background: linear-gradient(135deg, #2b2f36, #0d0f12);
    color: #fff;
  }
  .avatar {
    border-radius: 50%;
    background: color-mix(in srgb, var(--icon-orange) 18%, var(--fill));
    color: var(--icon-orange);
  }
</style>
