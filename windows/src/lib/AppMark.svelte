<script lang="ts">
  import mark from "../../src-tauri/icons/128x128@2x.png";

  let { size = 40 }: { size?: number } = $props();
</script>

<img src={mark} alt="" width={size} height={size} draggable="false" />

<style>
  img {
    display: block;
    flex: none;
  }
</style>
