// Estado de la ventana. Lo secreto no vive aquí: solo lo que se ve en la lista.
import { api, message, type AppInfo, type EntryDraft, type EntrySummary, type Kind, type Recent, type Settings, type VaultView } from "./api";
import { t } from "./i18n";

export type SidebarItem =
  | { type: "all" }
  | { type: "favorites" }
  | { type: "kind"; kind: Kind }
  | { type: "totp" }
  | { type: "passkeys" }
  | { type: "attachments" }
  | { type: "expired" }
  | { type: "bin" }
  | { type: "group"; id: string }
  | { type: "tag"; tag: string }
  | { type: "audit"; audit: "weak" | "duplicates" | "expired" | "all" };

export type SortKey = "title" | "modified" | "created" | "username" | "web";

export type Screen = "loading" | "welcome" | "unlock" | "main";

export interface Dialog {
  title: string;
  message?: string;
  confirm: string;
  destructive?: boolean;
  input?: { value: string; placeholder: string };
  run: (value: string) => Promise<void> | void;
}

const sameItem = (a: SidebarItem, b: SidebarItem) => JSON.stringify(a) === JSON.stringify(b);

function sortEntries(list: EntrySummary[], key: SortKey, ascending: boolean): EntrySummary[] {
  const collator = new Intl.Collator(undefined, { sensitivity: "base", numeric: true });
  const value = (e: EntrySummary): string => {
    switch (key) {
      case "modified":
        return e.modified ?? "";
      case "created":
        return e.created ?? "";
      case "username":
        return e.username;
      case "web":
        return e.host;
      default:
        return e.title;
    }
  };
  const sorted = [...list].sort((a, b) => collator.compare(value(a), value(b)) || collator.compare(a.title, b.title));
  return ascending ? sorted : sorted.reverse();
}

class AppState {
  screen = $state<Screen>("loading");
  info = $state<AppInfo>({ version: "", platform: "other", helloAvailable: false, language: "es" });
  settings = $state<Settings>({
    recents: [],
    autoLockMinutes: 5,
    clipboardSeconds: 30,
    lockOnSessionLock: true,
    appearance: "system",
    hideUsernames: false,
    collapsedSections: [],
  });
  recents = $state<Recent[]>([]);
  unlockPath = $state<string | null>(null);
  vault = $state<VaultView | null>(null);
  icons = $state<Record<string, string>>({});

  sidebar = $state<SidebarItem>({ type: "all" });
  search = $state("");
  selectedId = $state<string | null>(null);
  sortKey = $state<SortKey>("title");
  sortAscending = $state(true);

  editor = $state<EntryDraft | null>(null);
  sheet = $state<"settings" | "history" | "createVault" | null>(null);
  generatorOpen = $state(false);
  dialog = $state<Dialog | null>(null);
  toast = $state<{ id: number; text: string; tone: "info" | "error" } | null>(null);
  /** Cambia cada vez que algo de la base cambia, para que el detalle se vuelva a pedir. */
  revision = $state(0);

  bin = $derived(this.vault?.recycleBin ?? null);
  live = $derived((this.vault?.entries ?? []).filter((e) => !e.inRecycleBin));

  visible = $derived.by(() => {
    const vault = this.vault;
    if (!vault) return [] as EntrySummary[];
    const query = this.search.trim().toLowerCase();
    let list: EntrySummary[];
    if (query) {
      const words = query.split(/\s+/);
      list = this.live.filter((e) => words.every((w) => e.search.includes(w) || e.groupPath.join(" ").toLowerCase().includes(w)));
    } else {
      list = this.filter(this.sidebar);
    }
    return sortEntries(list, this.sortKey, this.sortAscending);
  });

  selected = $derived(this.vault?.entries.find((e) => e.id === this.selectedId) ?? null);

  filter(item: SidebarItem): EntrySummary[] {
    const vault = this.vault;
    if (!vault) return [];
    const audit = vault.audit;
    switch (item.type) {
      case "all":
        return this.live;
      case "favorites":
        return this.live.filter((e) => e.favorite);
      case "kind":
        return this.live.filter((e) => e.kind === item.kind);
      case "totp":
        return this.live.filter((e) => e.totp);
      case "passkeys":
        return this.live.filter((e) => e.passkey);
      case "attachments":
        return this.live.filter((e) => e.attachments > 0);
      case "expired":
        return this.live.filter((e) => e.expired);
      case "bin":
        return vault.entries.filter((e) => e.inRecycleBin);
      case "group":
        return vault.entries.filter((e) => e.groupId === item.id);
      case "tag":
        return this.live.filter((e) => e.tags.includes(item.tag));
      case "audit": {
        const ids =
          item.audit === "all"
            ? new Set([...audit.weak, ...audit.duplicates, ...audit.expired])
            : new Set(audit[item.audit]);
        return this.live.filter((e) => ids.has(e.id));
      }
    }
  }

  count(item: SidebarItem): number {
    return this.filter(item).length;
  }

  isSelected(item: SidebarItem): boolean {
    return !this.search && sameItem(this.sidebar, item);
  }

  sidebarTitle = $derived.by(() => {
    const item = this.sidebar;
    switch (item.type) {
      case "all":
        return t("Todas las entradas");
      case "favorites":
        return t("Favoritos");
      case "kind":
        return { login: t("Contraseñas"), card: t("Tarjetas"), identity: t("Identidades"), note: t("Notas seguras") }[item.kind];
      case "totp":
        return t("Códigos 2FA");
      case "passkeys":
        return t("Claves de acceso");
      case "attachments":
        return t("Adjuntos");
      case "expired":
        return t("Caducadas");
      case "bin":
        return t("Papelera");
      case "group":
        return findGroup(this.vault?.root, item.id)?.name ?? "";
      case "tag":
        return item.tag;
      case "audit":
        return { weak: t("Débiles"), duplicates: t("Repetidas"), expired: t("Caducadas"), all: t("Todos los problemas") }[item.audit];
    }
  });

  select(item: SidebarItem) {
    this.sidebar = item;
    this.search = "";
    this.selectedId = this.visible[0]?.id ?? null;
  }

  show(text: string, tone: "info" | "error" = "info") {
    const id = Date.now();
    this.toast = { id, text, tone };
    setTimeout(() => {
      if (this.toast?.id === id) this.toast = null;
    }, tone === "error" ? 6000 : 2400);
  }

  fail(error: unknown) {
    this.show(t(message(error)), "error");
  }

  setVault(view: VaultView) {
    this.vault = view;
    this.revision++;
    if (this.selectedId && !view.entries.some((e) => e.id === this.selectedId)) this.selectedId = null;
    if (!this.selectedId) this.selectedId = this.visible[0]?.id ?? null;
  }

  async opened(view: VaultView) {
    this.sidebar = { type: "all" };
    this.search = "";
    this.selectedId = null;
    this.setVault(view);
    this.screen = "main";
    this.icons = await api.customIcons().catch(() => ({}));
    this.recents = await api.recents();
  }

  async run(action: () => Promise<VaultView>, done?: string) {
    try {
      this.setVault(await action());
      if (done) this.show(done);
    } catch (error) {
      this.fail(error);
      // Si la base cambió fuera, se enseña lo que hay ahora en disco.
      api.vault().then((v) => this.setVault(v)).catch(() => {});
    }
  }

  async copy(id: string, key: string, label: string) {
    try {
      const seconds = await api.copyField(id, key);
      this.show(t("Copiado: %@%@", label, seconds > 0 ? t(" · se borra en %lld s", seconds) : ""));
    } catch (error) {
      this.fail(error);
    }
  }

  async lock() {
    await api.lock();
    this.locked();
  }

  /** Lo llama también el aviso del núcleo cuando se bloquea solo. */
  locked() {
    const path = this.vault?.path ?? this.unlockPath;
    this.vault = null;
    this.icons = {};
    this.editor = null;
    this.sheet = null;
    this.dialog = null;
    this.generatorOpen = false;
    this.search = "";
    this.selectedId = null;
    if (path) {
      this.unlockPath = path;
      this.screen = "unlock";
    } else {
      this.screen = "welcome";
    }
  }

  async newEntry(kind: Kind = "login") {
    const item = this.sidebar;
    const group = item.type === "group" && item.id !== this.bin ? item.id : null;
    const fromKind = item.type === "kind" ? item.kind : kind;
    this.editor = {
      id: null,
      groupId: group,
      kind: fromKind,
      title: "",
      username: "",
      password: "",
      url: "",
      notes: "",
      otp: "",
      tags: item.type === "tag" ? [item.tag] : [],
      favorite: item.type === "favorites",
      expires: null,
      fields: [],
    };
  }

  async edit(id: string) {
    try {
      this.editor = await api.editableEntry(id);
    } catch (error) {
      this.fail(error);
    }
  }

  async savePreferences(change: Partial<Settings>) {
    this.settings = await api.setSettings({ ...this.settings, ...change });
  }
}

export function findGroup(node: { id: string; children: GroupNodeLike[]; name: string } | undefined, id: string): GroupNodeLike | undefined {
  if (!node) return undefined;
  if (node.id === id) return node as GroupNodeLike;
  for (const child of node.children) {
    const found = findGroup(child, id);
    if (found) return found;
  }
  return undefined;
}

interface GroupNodeLike {
  id: string;
  name: string;
  children: GroupNodeLike[];
  recycleBin: boolean;
}

export const app = new AppState();
