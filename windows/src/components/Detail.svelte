<script lang="ts">
  import { api, message, type EntryDetail, type FieldView } from "../lib/api";
  import Icon from "../lib/Icon.svelte";
  import { fileSize, longDate, t } from "../lib/i18n";
  import { app } from "../lib/state.svelte";
  import EntryIcon from "./EntryIcon.svelte";
  import StrengthBar from "./StrengthBar.svelte";

  let { onDelete }: { onDelete: (id: string, title: string, inBin: boolean) => void } = $props();

  let detail = $state<EntryDetail | null>(null);
  let error = $state<string | null>(null);
  /** Valores enseñados con el ojo; se olvidan al cambiar de entrada. */
  let revealed = $state<Record<string, string>>({});
  let totp = $state<{ code: string; remaining: number; period: number } | null>(null);

  $effect(() => {
    const id = app.selectedId;
    void app.revision;
    revealed = {};
    if (!id) {
      detail = null;
      return;
    }
    api
      .entry(id)
      .then((d) => {
        if (app.selectedId === id) {
          detail = d;
          error = null;
        }
      })
      .catch((e) => (error = t(message(e))));
  });

  $effect(() => {
    const id = detail?.totp ? detail.id : null;
    totp = null;
    if (!id) return;
    const tick = () => api.totpCode(id).then((c) => (totp = c)).catch(() => (totp = null));
    tick();
    const timer = setInterval(tick, 1000);
    return () => clearInterval(timer);
  });

  async function toggleReveal(key: string) {
    if (!detail) return;
    if (key in revealed) {
      const { [key]: _, ...rest } = revealed;
      revealed = rest;
      return;
    }
    try {
      revealed = { ...revealed, [key]: await api.reveal(detail.id, key) };
    } catch (e) {
      app.fail(e);
    }
  }

  function group(code: string) {
    const mid = Math.floor(code.length / 2);
    return `${code.slice(0, mid)} ${code.slice(mid)}`;
  }

  function colored(text: string) {
    return [...text].map((c) => ({ c, kind: /\p{N}/u.test(c) ? "digit" : /\p{L}/u.test(c) ? "letter" : "symbol" }));
  }

  async function saveAttachment(name: string) {
    if (!detail) return;
    try {
      if (await api.saveAttachment(detail.id, name)) app.show(t("Adjunto guardado"));
    } catch (e) {
      app.fail(e);
    }
  }
</script>

{#snippet secret(label: string, key: string, field: { hasValue: boolean }, strength: EntryDetail["strength"] = null)}
  <div class="field-row">
    <div class="field-main">
      <span class="label">{label}</span>
      {#if key in revealed}
        <span class="value mono selectable password">
          {#each colored(revealed[key] ?? "") as ch, i (i)}<span class={ch.kind}>{ch.c}</span>{/each}
        </span>
      {:else}
        <span class="value mono" class:empty={!field.hasValue}>{field.hasValue ? "••••••••••••" : "—"}</span>
      {/if}
      {#if strength}
        <div class="strength"><StrengthBar fraction={strength.fraction} label="{t(strength.label)} · {strength.bits} bits" /></div>
      {/if}
    </div>
    {#if field.hasValue && detail}
      {@const id = detail.id}
      <button class="icon-btn small" title={key in revealed ? t("Ocultar") : t("Mostrar")} onclick={() => toggleReveal(key)}>
        <Icon name={key in revealed ? "eyeOff" : "eye"} size={15} />
      </button>
      <button class="icon-btn small" title={t("Copiar %@", label.toLowerCase())} onclick={() => app.copy(id, key, label)}>
        <Icon name="copy" size={15} />
      </button>
    {/if}
  </div>
{/snippet}

{#snippet plain(label: string, key: string, value: string)}
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="field-row" ondblclick={() => value && detail && app.copy(detail.id, key, label)}>
    <div class="field-main">
      <span class="label">{label}</span>
      <span class="value selectable" class:empty={!value}>{value || "—"}</span>
    </div>
    {#if value && detail}
      {@const id = detail.id}
      <button class="icon-btn small copy" title={t("Copiar %@", label.toLowerCase())} onclick={() => app.copy(id, key, label)}>
        <Icon name="copy" size={15} />
      </button>
    {/if}
  </div>
{/snippet}

<section class="detail">
  {#if detail && detail.id === app.selectedId}
    {@const d = detail}
    {#key d.id}
      <div class="scroll">
        <header>
          <EntryIcon entry={d} size={40} />
          <div class="heading">
            <h2 class="selectable">{d.title || t("Sin título")}</h2>
            <span class="path">{d.groupPath.length ? d.groupPath.join(" / ") : app.vault?.name}</span>
          </div>
          {#if !d.inRecycleBin}
            <button class="icon-btn" title={d.favorite ? t("Quitar de favoritos") : t("Añadir a favoritos")} onclick={() => app.run(() => api.toggleFavorite(d.id))}>
              <span class:fav={d.favorite}><Icon name={d.favorite ? "starFilled" : "star"} size={17} /></span>
            </button>
            <button class="btn secondary compact" onclick={() => app.edit(d.id)}>{t("Editar")}</button>
          {/if}
          <button class="icon-btn" title={d.inRecycleBin ? t("Eliminar para siempre…") : t("Mover a la papelera")} onclick={() => onDelete(d.id, d.title, d.inRecycleBin)}>
            <Icon name="deleteRegular" size={17} />
          </button>
        </header>

        {#if d.inRecycleBin}
          <div class="banner">
            <Icon name="deleteRegular" size={15} />
            <span>{t("Está en la papelera.")}</span>
            <button class="btn secondary compact" onclick={() => app.run(() => api.restoreEntry(d.id), t("Restaurada"))}>{t("Restaurar")}</button>
          </div>
        {/if}
        {#if d.expired}
          <div class="banner warn"><Icon name="warning" size={15} /><span>{t("Caducó el %@.", longDate(d.expires))}</span></div>
        {/if}
        {#if d.hiddenFromAgents}
          <span class="note"><Icon name="eyeOffFilled" size={13} />{t("Privada: los agentes no la ven")}</span>
        {/if}

        {#if d.kind === "login"}
          <div class="card">
            {@render plain(t("Usuario"), "UserName", d.username)}
            {@render secret(t("Contraseña"), "Password", { hasValue: d.hasPassword }, d.strength)}
            {#if d.url}
              <div class="field-row">
                <div class="field-main">
                  <span class="label">{t("Web")}</span>
                  <span class="value link selectable">{d.url}</span>
                </div>
                <button class="icon-btn small" title={t("Abrir web")} onclick={() => api.openUrl(d.id).catch((e) => app.fail(e))}><Icon name="arrowUpRight" size={15} /></button>
                <button class="icon-btn small" title={t("Copiar web")} onclick={() => app.copy(d.id, "URL", t("Web"))}><Icon name="copy" size={15} /></button>
              </div>
            {/if}
            {#if d.totp}
              <div class="field-row">
                <div class="field-main">
                  <span class="label">{t("Código 2FA")}</span>
                  <span class="totp mono" class:urgent={(totp?.remaining ?? 30) <= 5}>{totp ? group(totp.code) : "··· ···"}</span>
                </div>
                {#if totp}
                  {@const r = 10}
                  {@const c = 2 * Math.PI * r}
                  <svg class="ring" class:urgent={totp.remaining <= 5} width="26" height="26" viewBox="0 0 26 26" aria-hidden="true">
                    <circle cx="13" cy="13" r={r} class="track" />
                    <circle cx="13" cy="13" r={r} class="arc" stroke-dasharray={c} stroke-dashoffset={c * (1 - totp.remaining / totp.period)} />
                    <text x="13" y="16.5" text-anchor="middle">{totp.remaining}</text>
                  </svg>
                {/if}
                <button class="icon-btn small" title={t("Copiar código")} onclick={() => app.copy(d.id, "totp", t("Código 2FA"))}><Icon name="copy" size={15} /></button>
              </div>
            {/if}
          </div>
        {:else if d.kind === "note"}
          {#if d.notes}<div class="card notes selectable">{d.notes}</div>{/if}
        {:else}
          <div class="card">
            {#each d.kindFields.filter((f) => f.hasValue) as field (field.key)}
              {#if field.secret}
                {@render secret(t(field.key), field.key, field)}
              {:else}
                {@render plain(t(field.key), field.key, field.value)}
              {/if}
            {:else}
              <div class="field-row"><span class="value empty">{t("Sin datos")}</span></div>
            {/each}
          </div>
        {/if}

        {#if d.passkeySite}
          <div class="card">
            <div class="field-row">
              <div class="field-main">
                <span class="label">{t("Clave de acceso")}</span>
                <span class="value">{d.passkeySite}</span>
              </div>
              <Icon name="passkey" size={17} color="var(--text-tertiary)" />
            </div>
          </div>
        {/if}

        {#if d.customFields.length > 0}
          <h3 class="section-label">{t("Campos personalizados")}</h3>
          <div class="card">
            {#each d.customFields as field (field.key)}
              {#if field.secret}
                {@render secret(field.key, field.key, field)}
              {:else}
                {@render plain(field.key, field.key, field.value)}
              {/if}
            {/each}
          </div>
        {/if}

        {#if d.notes && d.kind !== "note"}
          <h3 class="section-label">{t("Notas")}</h3>
          <div class="card notes selectable">{d.notes}</div>
        {/if}

        {#if d.tags.length > 0}
          <h3 class="section-label">{t("Etiquetas")}</h3>
          <div class="tags">
            {#each d.tags as tag (tag)}
              <button class="tag" onclick={() => app.select({ type: "tag", tag })}>{tag}</button>
            {/each}
          </div>
        {/if}

        {#if d.attachmentList.length > 0}
          <h3 class="section-label">{t("Adjuntos")}</h3>
          <div class="card">
            {#each d.attachmentList as file (file.name)}
              <div class="field-row">
                <Icon name="attach" size={16} color="var(--text-tertiary)" />
                <div class="field-main">
                  <span class="value">{file.name}</span>
                  <span class="label">{fileSize(file.size)}</span>
                </div>
                <button class="icon-btn small" title={t("Guardar en…")} onclick={() => saveAttachment(file.name)}><Icon name="save" size={15} /></button>
              </div>
            {/each}
          </div>
        {/if}

        <div class="metadata">
          <span>{t("Creada")}: {longDate(d.created)}</span>
          <span>{t("Modificada")}: {longDate(d.modified)}</span>
          {#if d.history.length > 0}
            <button class="history" onclick={() => (app.sheet = "history")}>
              <Icon name="history" size={14} />{t("Historial")} · {d.history.length}
            </button>
          {/if}
        </div>
      </div>
    {/key}
  {:else if error}
    <div class="placeholder">{error}</div>
  {:else if !app.selectedId}
    <div class="placeholder">
      <span class="placeholder-icon"><Icon name="lockShield" size={22} /></span>
      <span>{t("Elige una entrada para ver sus datos.")}</span>
    </div>
  {/if}
</section>

<style>
  .detail {
    min-width: 0;
    min-height: 0;
    display: flex;
    flex-direction: column;
  }
  .scroll {
    flex: 1;
    overflow-y: auto;
    padding: 20px;
    display: flex;
    flex-direction: column;
    gap: 20px;
    animation: enter 0.22s var(--ease-out);
  }
  header {
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .heading {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  h2 {
    margin: 0;
    font-family: var(--font-display);
    font-size: 18px;
    font-weight: 600;
    letter-spacing: -0.3px;
    overflow: hidden;
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
  }
  .path {
    font-size: 12px;
    color: var(--text-tertiary);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .fav {
    color: var(--amber);
    display: inline-grid;
  }
  .banner {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 8px 8px 8px 12px;
    border-radius: 10px;
    background: var(--fill);
    font-size: 12px;
    color: var(--text-secondary);
  }
  .banner span {
    flex: 1;
  }
  .banner.warn {
    color: var(--amber);
    background: color-mix(in srgb, var(--amber) 10%, var(--background));
  }
  .note {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 12px;
    color: var(--text-tertiary);
    margin-top: -8px;
  }
  .field-row {
    display: flex;
    align-items: center;
    gap: 4px;
    padding: 11px 14px;
    border-bottom: 1px solid var(--border);
    transition: background-color 0.12s ease-out;
  }
  .field-row:last-child {
    border-bottom: 0;
  }
  .field-row:hover {
    background: color-mix(in srgb, var(--hover) 55%, transparent);
  }
  .field-row .copy {
    opacity: 0.55;
  }
  .field-row:hover .copy {
    opacity: 1;
  }
  .field-main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 3px;
  }
  .value {
    font-size: 13px;
    color: var(--text);
    overflow-wrap: anywhere;
  }
  .value.mono {
    font-size: 13px;
  }
  .value.empty {
    color: var(--text-tertiary);
  }
  .password .digit {
    color: var(--text-secondary);
  }
  .password .symbol {
    color: var(--red);
  }
  .link {
    text-decoration: underline;
    text-decoration-color: var(--border-strong);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .strength {
    margin-top: 6px;
  }
  .totp {
    font-size: 18px;
    font-weight: 500;
    letter-spacing: 1px;
    font-variant-numeric: tabular-nums;
  }
  .totp.urgent {
    color: var(--red);
  }
  .ring {
    margin-right: 4px;
  }
  .ring .track {
    fill: none;
    stroke: var(--border);
    stroke-width: 2;
  }
  .ring .arc {
    fill: none;
    stroke: var(--text);
    stroke-width: 2;
    stroke-linecap: round;
    transform: rotate(-90deg);
    transform-origin: center;
    transition: stroke-dashoffset 1s linear;
  }
  .ring.urgent .arc {
    stroke: var(--red);
  }
  .ring text {
    font-size: 10px;
    font-weight: 500;
    fill: var(--text-secondary);
    font-family: var(--font);
  }
  .notes {
    padding: 14px;
    font-size: 13px;
    white-space: pre-wrap;
    overflow-wrap: anywhere;
    line-height: 1.5;
  }
  .tags {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }
  .tag {
    height: 24px;
    padding: 0 10px;
    border: 0;
    border-radius: 999px;
    background: var(--fill);
    font-size: 12px;
    color: var(--text-secondary);
  }
  .tag:hover {
    background: var(--hover);
    color: var(--text);
  }
  .metadata {
    display: flex;
    flex-direction: column;
    gap: 4px;
    font-size: 11px;
    color: var(--text-tertiary);
    padding: 0 2px;
  }
  .history {
    align-self: flex-start;
    display: flex;
    align-items: center;
    gap: 5px;
    margin-top: 4px;
    height: 26px;
    padding: 0 10px;
    border: 0;
    border-radius: 999px;
    background: var(--fill);
    font-size: 12px;
    color: var(--text-secondary);
  }
  .history:hover {
    background: var(--hover);
  }
  .placeholder {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 10px;
    color: var(--text-tertiary);
    font-size: 13px;
    padding: 24px;
    text-align: center;
  }
  .placeholder-icon {
    width: 48px;
    height: 48px;
    border-radius: 50%;
    display: grid;
    place-items: center;
    background: var(--fill);
  }
  h3 {
    font-weight: 500;
  }
  @keyframes enter {
    from {
      opacity: 0;
      transform: translateY(4px);
    }
  }
</style>
