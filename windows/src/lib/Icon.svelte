<script lang="ts">
  import { icons, type IconName } from "./icons";

  let { name, size = 16, color }: { name: IconName; size?: number; color?: string } = $props();
</script>

<span class="icon" style:width="{size}px" style:height="{size}px" style:color={color}>{@html icons[name]}</span>

<style>
  .icon {
    display: inline-grid;
    place-items: center;
    flex: none;
    line-height: 0;
  }
  .icon :global(svg) {
    width: 100%;
    height: 100%;
  }
</style>
