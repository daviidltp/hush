// Órdenes del núcleo (src-tauri/src/lib.rs). La interfaz nunca abre ni guarda la base por su cuenta.
import { invoke } from "@tauri-apps/api/core";

export type Kind = "login" | "card" | "identity" | "note";

export interface AppInfo {
  version: string;
  platform: "windows" | "other";
  helloAvailable: boolean;
  language: string;
}

export interface Settings {
  recents: string[];
  autoLockMinutes: number;
  clipboardSeconds: number;
  lockOnSessionLock: boolean;
  appearance: "system" | "light" | "dark";
  hideUsernames: boolean;
  collapsedSections: string[];
}

export interface Recent {
  path: string;
  name: string;
  folder: string;
  exists: boolean;
  hello: boolean;
}

export interface EntrySummary {
  id: string;
  title: string;
  subtitle: string;
  username: string;
  host: string;
  kind: Kind;
  favorite: boolean;
  totp: boolean;
  passkey: boolean;
  attachments: number;
  expired: boolean;
  modified: string | null;
  created: string | null;
  groupId: string;
  groupPath: string[];
  tags: string[];
  inRecycleBin: boolean;
  icon: string | null;
  search: string;
}

export interface GroupNode {
  id: string;
  name: string;
  children: GroupNode[];
  recycleBin: boolean;
  hiddenFromAgents: boolean;
}

export interface Audit {
  weak: string[];
  duplicates: string[];
  expired: string[];
}

export interface VaultView {
  name: string;
  path: string;
  root: GroupNode;
  recycleBin: string | null;
  entries: EntrySummary[];
  tags: string[];
  changedOnDisk: boolean;
  audit: Audit;
}

export interface FieldView {
  key: string;
  value: string;
  secret: boolean;
  hasValue: boolean;
}

export interface Strength {
  bits: number;
  fraction: number;
  label: string;
}

export interface HistoryItem {
  index: number;
  modified: string | null;
  title: string;
  username: string;
  passwordChanged: boolean;
}

export interface EntryDetail extends EntrySummary {
  url: string;
  notes: string;
  hasPassword: boolean;
  strength: Strength | null;
  kindFields: FieldView[];
  customFields: FieldView[];
  totpPeriod: number | null;
  passkeySite: string | null;
  attachmentList: { name: string; size: number }[];
  history: HistoryItem[];
  expires: string | null;
  hiddenFromAgents: boolean;
}

export interface EditableField {
  key: string;
  value: string;
  secret: boolean;
}

export interface EntryDraft {
  id: string | null;
  groupId: string | null;
  kind: Kind;
  title: string;
  username: string;
  password: string;
  url: string;
  notes: string;
  otp: string;
  tags: string[];
  favorite: boolean;
  expires: string | null;
  fields: EditableField[];
}

export interface GeneratorOptions {
  length: number;
  uppercase: boolean;
  lowercase: boolean;
  digits: boolean;
  symbols: boolean;
  avoidAmbiguous: boolean;
  requireEachGroup: boolean;
  usePassphrase: boolean;
  wordCount: number;
  separator: string;
  capitalize: boolean;
  addNumber: boolean;
  language: string;
}

export interface Generated extends Strength {
  password: string;
}

export const api = {
  appInfo: () => invoke<AppInfo>("app_info"),
  getSettings: () => invoke<Settings>("get_settings"),
  setSettings: (settings: Settings) => invoke<Settings>("set_settings", { settings }),
  recents: () => invoke<Recent[]>("recents"),
  removeRecent: (path: string) => invoke<void>("remove_recent", { path }),
  pickDatabase: () => invoke<string | null>("pick_database"),
  pickKeyfile: () => invoke<string | null>("pick_keyfile"),
  pickNewDatabase: (name: string) => invoke<string | null>("pick_new_database", { name }),
  unlock: (path: string, password: string, keyfile: string | null) => invoke<VaultView>("unlock", { path, password, keyfile }),
  unlockWithHello: (path: string) => invoke<VaultView>("unlock_with_hello", { path }),
  createDatabase: (path: string, name: string, password: string, keyfile: string | null) =>
    invoke<VaultView>("create_database", { path, name, password, keyfile }),
  lock: () => invoke<void>("lock"),
  vault: () => invoke<VaultView>("vault"),
  reload: () => invoke<VaultView>("reload"),
  customIcons: () => invoke<Record<string, string>>("custom_icons"),
  entry: (id: string) => invoke<EntryDetail>("entry", { id }),
  editableEntry: (id: string) => invoke<EntryDraft>("editable_entry", { id }),
  reveal: (id: string, key: string) => invoke<string>("reveal", { id, key }),
  totpCode: (id: string) => invoke<{ code: string; remaining: number; period: number }>("totp_code", { id }),
  copyField: (id: string, key: string) => invoke<number>("copy_field", { id, key }),
  copyText: (text: string) => invoke<number>("copy_text", { text }),
  saveEntry: (draft: EntryDraft) => invoke<{ id: string; vault: VaultView }>("save_entry", { draft }),
  toggleFavorite: (id: string) => invoke<VaultView>("toggle_favorite", { id }),
  deleteEntry: (id: string) => invoke<VaultView>("delete_entry", { id }),
  restoreEntry: (id: string) => invoke<VaultView>("restore_entry", { id }),
  emptyRecycleBin: () => invoke<VaultView>("empty_recycle_bin"),
  restoreVersion: (id: string, index: number) => invoke<VaultView>("restore_version", { id, index }),
  addGroup: (name: string, parent: string | null) => invoke<VaultView>("add_group", { name, parent }),
  renameGroup: (id: string, name: string) => invoke<VaultView>("rename_group", { id, name }),
  deleteGroup: (id: string) => invoke<VaultView>("delete_group", { id }),
  moveEntry: (id: string, group: string) => invoke<VaultView>("move_entry", { id, group }),
  generate: (options: GeneratorOptions) => invoke<Generated>("generate", { options }),
  strength: (password: string) => invoke<Strength>("strength", { password }),
  helloStatus: () => invoke<{ available: boolean; enrolled: boolean }>("hello_status"),
  helloEnable: () => invoke<void>("hello_enable"),
  helloDisable: () => invoke<void>("hello_disable"),
  changeMasterPassword: (current: string, password: string) => invoke<void>("change_master_password", { current, password }),
  openUrl: (id: string) => invoke<void>("open_url", { id }),
  saveAttachment: (id: string, name: string) => invoke<boolean>("save_attachment", { id, name }),
  activity: () => invoke<void>("activity"),
  debugAutounlock: () => invoke<VaultView | null>("debug_autounlock"),
};

/** Los errores del núcleo llegan como texto; cualquier otra cosa se convierte en texto legible. */
export function message(error: unknown): string {
  if (typeof error === "string") return error;
  if (error instanceof Error) return error.message;
  return String(error);
}
