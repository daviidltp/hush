<script lang="ts">
  import { onMount } from "svelte";
  import { api, type Generated, type GeneratorOptions } from "../lib/api";
  import Icon from "../lib/Icon.svelte";
  import { t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";
  import StrengthBar from "./StrengthBar.svelte";

  let { onclose, onuse, inline = false }: { onclose: () => void; onuse?: (password: string) => void; inline?: boolean } = $props();

  const stored = localStorage.getItem("generator");
  let options = $state<GeneratorOptions>({
    length: 24,
    uppercase: true,
    lowercase: true,
    digits: true,
    symbols: true,
    avoidAmbiguous: true,
    requireEachGroup: true,
    usePassphrase: false,
    wordCount: 5,
    separator: "-",
    capitalize: true,
    addNumber: true,
    language: "es",
    ...(stored ? (JSON.parse(stored) as Partial<GeneratorOptions>) : {}),
  });
  let result = $state<Generated | null>(null);

  async function regenerate() {
    options.language = app.info.language;
    // Solo las opciones (nunca la contraseña) se recuerdan.
    localStorage.setItem("generator", JSON.stringify(options));
    result = await api.generate($state.snapshot(options));
  }

  onMount(() => {
    regenerate();
  });

  async function copy() {
    if (!result) return;
    const seconds = await api.copyText(result.password);
    app.show(t("Copiado: %@%@", t("Contraseña"), seconds > 0 ? t(" · se borra en %lld s", seconds) : ""));
  }

  function chars(text: string) {
    return [...text].map((c) => ({ c, kind: /\p{N}/u.test(c) ? "digit" : /\p{L}/u.test(c) ? "letter" : "symbol" }));
  }
</script>

<svelte:window onkeydown={(e) => { if (e.key === "Escape" && !inline) onclose(); }} />

{#if !inline}
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="scrim" onclick={onclose}></div>
{/if}
<div class="generator" class:inline role="dialog" aria-label={t("Generador de contraseñas")}>
  <div class="output">
    <span class="password mono selectable">
      {#if result}{#each chars(result.password) as ch, i (i)}<span class={ch.kind}>{ch.c}</span>{/each}{/if}
    </span>
    <button class="icon-btn small" title={t("Generar otra")} onclick={regenerate}><Icon name="arrowClockwise" size={15} /></button>
  </div>
  {#if result}
    <StrengthBar fraction={result.fraction} label="{t(result.label)} · {result.bits} bits" />
  {/if}

  <div class="segmented" role="tablist">
    <button role="tab" aria-selected={!options.usePassphrase} class:on={!options.usePassphrase} onclick={() => { options.usePassphrase = false; regenerate(); }}>{t("Caracteres")}</button>
    <button role="tab" aria-selected={options.usePassphrase} class:on={options.usePassphrase} onclick={() => { options.usePassphrase = true; regenerate(); }}>{t("Frase")}</button>
  </div>

  {#if options.usePassphrase}
    <label class="slider">
      <span>{t("Palabras")}</span>
      <input type="range" min="3" max="10" bind:value={options.wordCount} oninput={regenerate} />
      <span class="num">{options.wordCount}</span>
    </label>
    <label class="check"><input type="checkbox" bind:checked={options.capitalize} onchange={regenerate} />{t("Mayúscula inicial")}</label>
    <label class="check"><input type="checkbox" bind:checked={options.addNumber} onchange={regenerate} />{t("Añadir un número")}</label>
    <label class="slider">
      <span>{t("Separador")}</span>
      <input class="field sep" maxlength="3" bind:value={options.separator} oninput={regenerate} />
    </label>
  {:else}
    <label class="slider">
      <span>{t("Longitud")}</span>
      <input type="range" min="8" max="64" bind:value={options.length} oninput={regenerate} />
      <span class="num">{options.length}</span>
    </label>
    <div class="checks">
      <label class="check"><input type="checkbox" bind:checked={options.uppercase} onchange={regenerate} />A–Z</label>
      <label class="check"><input type="checkbox" bind:checked={options.lowercase} onchange={regenerate} />a–z</label>
      <label class="check"><input type="checkbox" bind:checked={options.digits} onchange={regenerate} />0–9</label>
      <label class="check"><input type="checkbox" bind:checked={options.symbols} onchange={regenerate} />!@#</label>
    </div>
    <label class="check"><input type="checkbox" bind:checked={options.avoidAmbiguous} onchange={regenerate} />{t("Evitar caracteres parecidos (l, 1, O, 0)")}</label>
  {/if}

  <div class="buttons">
    <button class="btn secondary compact" onclick={copy}><Icon name="copy" size={14} />{t("Copiar")}</button>
    {#if onuse}
      <button class="btn primary compact" onclick={() => result && onuse?.(result.password)}>{t("Usar")}</button>
    {/if}
  </div>
</div>

<style>
  .scrim {
    position: fixed;
    inset: 0;
    z-index: 30;
  }
  .generator {
    position: absolute;
    right: 0;
    top: calc(100% + 8px);
    z-index: 31;
    width: 340px;
    padding: 16px;
    display: flex;
    flex-direction: column;
    gap: 12px;
    border-radius: 14px;
    background: var(--sheet);
    border: 1px solid var(--border);
    box-shadow: var(--sheet-shadow);
    animation: pop 0.18s var(--ease-out);
    transform-origin: top right;
  }
  .generator.inline {
    position: static;
    width: auto;
    box-shadow: none;
    background: var(--background-subtle);
    border: 0;
    animation: none;
  }
  .output {
    display: flex;
    align-items: center;
    gap: 6px;
    min-height: 54px;
    padding: 8px 8px 8px 12px;
    border-radius: 10px;
    background: var(--fill);
  }
  .password {
    flex: 1;
    min-width: 0;
    font-size: 15px;
    line-height: 1.4;
    overflow-wrap: anywhere;
  }
  .digit {
    color: var(--text-secondary);
  }
  .symbol {
    color: var(--red);
  }
  .segmented {
    display: grid;
    grid-template-columns: 1fr 1fr;
    padding: 3px;
    border-radius: 999px;
    background: var(--fill);
  }
  .segmented button {
    height: 26px;
    border: 0;
    border-radius: 999px;
    background: transparent;
    font-size: 12px;
    font-weight: 500;
    color: var(--text-secondary);
    transition:
      background-color 0.15s ease-out,
      color 0.15s ease-out;
  }
  .segmented button.on {
    background: var(--sidebar-selected);
    color: var(--text);
    box-shadow: var(--card-shadow);
  }
  .slider {
    display: flex;
    align-items: center;
    gap: 10px;
    font-size: 12px;
    color: var(--text-secondary);
  }
  .slider input[type="range"] {
    flex: 1;
    accent-color: var(--primary);
  }
  .num {
    width: 22px;
    text-align: right;
    font-variant-numeric: tabular-nums;
    color: var(--text);
  }
  .sep {
    width: 60px;
    height: 28px;
    margin-left: auto;
    text-align: center;
  }
  .checks {
    display: flex;
    gap: 14px;
  }
  .check {
    display: flex;
    align-items: center;
    gap: 7px;
    font-size: 12px;
  }
  .check input {
    accent-color: var(--primary);
    margin: 0;
  }
  .buttons {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
  }
  @keyframes pop {
    from {
      opacity: 0;
      transform: scale(0.96) translateY(-4px);
    }
  }
</style>
