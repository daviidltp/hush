//! Lo que la interfaz puede leer de una base abierta. Las contraseñas y los campos protegidos
//! nunca viajan en la lista ni en el detalle: se piden uno a uno al mostrarlos o copiarlos.

use std::collections::BTreeSet;

use keepass::db::{fields, CustomDataValue, Database, EntryId, EntryRef, GroupId, GroupRef, Icon};
use serde::Serialize;

use crate::totp::Totp;

/// Marca de tipo que usa Hush para Mac e iPhone (tarjeta, identidad, nota; sin ella, inicio de sesión).
pub const KIND_KEY: &str = "Boveda_Tipo";
/// Marca de Hush para Mac: entrada o grupo que los agentes no ven. Se conserva tal cual.
pub const HIDDEN_FROM_AGENTS_KEY: &str = "Hush_SinAgentes";
pub const FAVORITE_TAG: &str = "Favorite";

pub const CARD_FIELDS: [&str; 5] = ["Titular", "Número de tarjeta", "Caducidad", "CVV", "PIN"];
pub const CARD_SECRET: [&str; 3] = ["Número de tarjeta", "CVV", "PIN"];
pub const IDENTITY_FIELDS: [&str; 13] = [
    "Nombre", "Apellidos", "Correo", "Teléfono", "DNI/NIE", "Fecha de nacimiento", "Calle", "Número y piso",
    "Código postal", "Ciudad", "Provincia", "País", "Empresa",
];
pub const IDENTITY_SECRET: [&str; 1] = ["DNI/NIE"];

pub fn kind_of(entry: &keepass::db::Entry) -> &'static str {
    match entry.custom_data.get(KIND_KEY).and_then(|item| item.value.as_ref()) {
        Some(CustomDataValue::String(kind)) if kind == "card" => "card",
        Some(CustomDataValue::String(kind)) if kind == "identity" => "identity",
        Some(CustomDataValue::String(kind)) if kind == "note" => "note",
        _ => "login",
    }
}

pub fn kind_fields(kind: &str) -> &'static [&'static str] {
    match kind {
        "card" => &CARD_FIELDS,
        "identity" => &IDENTITY_FIELDS,
        _ => &[],
    }
}

pub fn is_secret_field(kind: &str, key: &str) -> bool {
    key == fields::PASSWORD
        || (kind == "card" && CARD_SECRET.contains(&key))
        || (kind == "identity" && IDENTITY_SECRET.contains(&key))
}

/// Campos que la app gestiona por su cuenta y no enseña como «campos personalizados».
pub fn is_internal_field(key: &str) -> bool {
    [fields::TITLE, fields::USERNAME, fields::PASSWORD, fields::URL, fields::NOTES].contains(&key)
        || Totp::FIELD_KEYS.contains(&key)
        || key.starts_with("KPEX_PASSKEY_")
        || key.starts_with("Boveda_")
}

pub fn get<'a>(entry: &'a keepass::db::Entry, key: &str) -> &'a str {
    entry.get(key).unwrap_or("")
}

pub fn parse_entry_id(id: &str) -> Option<EntryId> {
    uuid::Uuid::parse_str(id).ok().map(EntryId::from_uuid)
}

pub fn parse_group_id(id: &str) -> Option<GroupId> {
    uuid::Uuid::parse_str(id).ok().map(GroupId::from_uuid)
}

pub fn recycle_bin(db: &Database) -> Option<GroupId> {
    db.meta.recyclebin_uuid.map(GroupId::from_uuid).filter(|id| db.group(*id).is_some())
}

pub fn is_in_group(db: &Database, mut group: GroupId, ancestor: GroupId) -> bool {
    loop {
        if group == ancestor {
            return true;
        }
        match db.group(group).and_then(|g| g.parent().map(|p| p.id())) {
            Some(parent) => group = parent,
            None => return false,
        }
    }
}

pub fn in_recycle_bin(db: &Database, entry: &EntryRef<'_>) -> bool {
    recycle_bin(db).is_some_and(|bin| is_in_group(db, entry.parent().id(), bin))
}

fn iso(time: Option<chrono::NaiveDateTime>) -> Option<String> {
    time.map(|t| t.and_utc().to_rfc3339())
}

fn group_path(group: &GroupRef<'_>) -> Vec<String> {
    let db = group.database();
    let mut names = Vec::new();
    let mut current = Some(group.id());
    while let Some(id) = current {
        let Some(g) = db.group(id) else { break };
        let parent = g.parent().map(|p| p.id());
        if parent.is_none() {
            break; // la raíz no se enseña: es el nombre de la base
        }
        names.push(g.name.clone());
        current = parent;
    }
    names.reverse();
    names
}

fn host(url: &str) -> String {
    let trimmed = url.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let candidate = if trimmed.contains("://") { trimmed.to_string() } else { format!("https://{trimmed}") };
    match url::Url::parse(&candidate).ok().and_then(|u| u.host_str().map(str::to_string)) {
        Some(h) => h.strip_prefix("www.").map(str::to_string).unwrap_or(h),
        None => trimmed.to_string(),
    }
}

fn custom_icon_id(entry: &keepass::db::Entry) -> Option<String> {
    match entry.icon() {
        Some(Icon::Custom(id)) => Some(id.uuid().to_string()),
        _ => None,
    }
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct EntrySummary {
    pub id: String,
    pub title: String,
    pub subtitle: String,
    pub username: String,
    pub host: String,
    pub kind: &'static str,
    pub favorite: bool,
    pub totp: bool,
    pub passkey: bool,
    pub attachments: usize,
    pub expired: bool,
    pub modified: Option<String>,
    pub created: Option<String>,
    pub group_id: String,
    pub group_path: Vec<String>,
    pub tags: Vec<String>,
    pub in_recycle_bin: bool,
    pub icon: Option<String>,
    /// Texto en minúsculas para buscar: título, usuario, web, notas, etiquetas y campos no protegidos.
    pub search: String,
}

fn subtitle(entry: &keepass::db::Entry, kind: &str) -> String {
    match kind {
        "card" => {
            let digits: String = get(entry, "Número de tarjeta").chars().filter(char::is_ascii_digit).collect();
            if digits.len() >= 4 {
                format!("•••• {}", &digits[digits.len() - 4..])
            } else {
                "Tarjeta".into()
            }
        }
        "identity" => {
            let name = format!("{} {}", get(entry, "Nombre"), get(entry, "Apellidos")).trim().to_string();
            if !name.is_empty() {
                name
            } else if !get(entry, "Correo").is_empty() {
                get(entry, "Correo").to_string()
            } else {
                "Identidad".into()
            }
        }
        "note" => get(entry, fields::NOTES).lines().next().unwrap_or("Nota").trim().to_string(),
        _ => {
            let user = get(entry, fields::USERNAME);
            if user.is_empty() { "Sin usuario".into() } else { user.to_string() }
        }
    }
}

pub fn summary(db: &Database, entry: EntryRef<'_>) -> EntrySummary {
    let kind = kind_of(&entry);
    let parent = entry.parent();
    let mut search = String::new();
    for (key, value) in entry.fields.iter() {
        if value.is_protected() || key == fields::PASSWORD || Totp::FIELD_KEYS.contains(&key.as_str()) || key.starts_with("KPEX_PASSKEY_") {
            continue;
        }
        search.push_str(value.get());
        search.push('\n');
    }
    for tag in &entry.tags {
        search.push_str(tag);
        search.push('\n');
    }
    let now = chrono::Utc::now().naive_utc();
    EntrySummary {
        id: entry.id().uuid().to_string(),
        title: get(&entry, fields::TITLE).to_string(),
        subtitle: subtitle(&entry, kind),
        username: get(&entry, fields::USERNAME).to_string(),
        host: host(get(&entry, fields::URL)),
        kind,
        favorite: entry.tags.iter().any(|t| t == FAVORITE_TAG),
        totp: Totp::from_entry(&entry).is_some(),
        passkey: entry.fields.keys().any(|k| k.starts_with("KPEX_PASSKEY_")),
        attachments: entry.attachments().count(),
        expired: entry.times.expires == Some(true) && entry.times.expiry < now,
        modified: iso(entry.times.last_modification),
        created: iso(entry.times.creation),
        group_id: parent.id().uuid().to_string(),
        group_path: group_path(&parent),
        tags: entry.tags.iter().filter(|t| *t != FAVORITE_TAG).cloned().collect(),
        in_recycle_bin: in_recycle_bin(db, &entry),
        icon: custom_icon_id(&entry),
        search: search.to_lowercase(),
    }
}

pub fn summaries(db: &Database) -> Vec<EntrySummary> {
    db.iter_all_entries().map(|entry| summary(db, entry)).collect()
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GroupNode {
    pub id: String,
    pub name: String,
    pub children: Vec<GroupNode>,
    pub recycle_bin: bool,
    pub hidden_from_agents: bool,
}

fn group_node(group: GroupRef<'_>, bin: Option<GroupId>) -> GroupNode {
    let mut children: Vec<GroupNode> = group.groups().map(|g| group_node(g, bin)).collect();
    children.sort_by_key(|g| g.name.to_lowercase());
    GroupNode {
        id: group.id().uuid().to_string(),
        name: group.name.clone(),
        recycle_bin: Some(group.id()) == bin,
        hidden_from_agents: group.custom_data.contains_key(HIDDEN_FROM_AGENTS_KEY),
        children,
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VaultView {
    pub name: String,
    pub path: String,
    pub root: GroupNode,
    pub recycle_bin: Option<String>,
    pub entries: Vec<EntrySummary>,
    pub tags: Vec<String>,
    pub changed_on_disk: bool,
    pub audit: Audit,
}

/// Auditoría local (sin red): contraseñas débiles, repetidas y entradas caducadas. Solo ids.
#[derive(Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Audit {
    pub weak: Vec<String>,
    pub duplicates: Vec<String>,
    pub expired: Vec<String>,
}

pub fn audit(db: &Database) -> Audit {
    let mut result = Audit::default();
    // Se agrupan por huella, sin copiar las contraseñas.
    let mut by_password: std::collections::HashMap<[u8; 32], Vec<String>> = std::collections::HashMap::new();
    let now = chrono::Utc::now().naive_utc();
    for entry in db.iter_all_entries() {
        if in_recycle_bin(db, &entry) || kind_of(&entry) != "login" {
            continue;
        }
        let id = entry.id().uuid().to_string();
        if entry.times.expires == Some(true) && entry.times.expiry < now {
            result.expired.push(id.clone());
        }
        let password = entry.fields.get(fields::PASSWORD).map(|v| v.get().as_str()).unwrap_or("");
        if password.is_empty() {
            continue;
        }
        if crate::generator::strength(password).bits < 45.0 {
            result.weak.push(id.clone());
        }
        by_password.entry(crate::vault::fingerprint(password.as_bytes())).or_default().push(id);
    }
    let mut duplicates: Vec<String> = by_password.into_values().filter(|ids| ids.len() > 1).flatten().collect();
    duplicates.sort();
    result.duplicates = duplicates;
    result
}

pub fn vault_view(db: &Database, name: String, path: String, changed_on_disk: bool) -> VaultView {
    let bin = recycle_bin(db);
    let entries = summaries(db);
    let tags: BTreeSet<String> = entries.iter().filter(|e| !e.in_recycle_bin).flat_map(|e| e.tags.clone()).collect();
    VaultView {
        name,
        path,
        root: group_node(db.root(), bin),
        recycle_bin: bin.map(|b| b.uuid().to_string()),
        entries,
        tags: tags.into_iter().collect(),
        changed_on_disk,
        audit: audit(db),
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FieldView {
    pub key: String,
    /// Vacío si el campo es secreto: el valor se pide aparte.
    pub value: String,
    pub secret: bool,
    pub has_value: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StrengthView {
    pub bits: u32,
    pub fraction: f64,
    pub label: &'static str,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HistoryItem {
    pub index: usize,
    pub modified: Option<String>,
    pub title: String,
    pub username: String,
    pub password_changed: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AttachmentView {
    pub name: String,
    pub size: usize,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EntryDetail {
    #[serde(flatten)]
    pub summary: EntrySummary,
    pub url: String,
    pub notes: String,
    pub has_password: bool,
    pub strength: Option<StrengthView>,
    pub kind_fields: Vec<FieldView>,
    pub custom_fields: Vec<FieldView>,
    pub totp_period: Option<u64>,
    pub passkey_site: Option<String>,
    pub attachment_list: Vec<AttachmentView>,
    pub history: Vec<HistoryItem>,
    pub expires: Option<String>,
    pub hidden_from_agents: bool,
}

fn field_view(entry: &keepass::db::Entry, kind: &str, key: &str) -> FieldView {
    let value = entry.fields.get(key);
    let secret = value.is_some_and(|v| v.is_protected()) || is_secret_field(kind, key);
    let raw = value.map(|v| v.get().as_str()).unwrap_or("");
    FieldView {
        key: key.to_string(),
        value: if secret { String::new() } else { raw.to_string() },
        secret,
        has_value: !raw.is_empty(),
    }
}

pub fn detail(db: &Database, entry: EntryRef<'_>) -> EntryDetail {
    let kind = kind_of(&entry);
    let password = get(&entry, fields::PASSWORD);
    let kind_keys = kind_fields(kind);
    let mut custom: Vec<&String> = entry.fields.keys().filter(|k| !is_internal_field(k) && !kind_keys.contains(&k.as_str())).collect();
    custom.sort();
    let history = entry
        .history
        .as_ref()
        .map(|h| {
            let versions = h.get_entries();
            versions
                .iter()
                .enumerate()
                .map(|(index, version)| HistoryItem {
                    index,
                    modified: iso(version.times.last_modification),
                    title: get(version, fields::TITLE).to_string(),
                    username: get(version, fields::USERNAME).to_string(),
                    password_changed: get(version, fields::PASSWORD) != password,
                })
                .rev()
                .collect()
        })
        .unwrap_or_default();
    let mut attachments: Vec<AttachmentView> = entry
        .attachments_named()
        .map(|(name, attachment)| AttachmentView { name: name.to_string(), size: attachment.data.get().len() })
        .collect();
    attachments.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    let strength = (!password.is_empty()).then(|| {
        let s = crate::generator::strength(password);
        StrengthView { bits: s.bits.round() as u32, fraction: s.fraction, label: s.label }
    });
    EntryDetail {
        url: get(&entry, fields::URL).to_string(),
        notes: get(&entry, fields::NOTES).to_string(),
        has_password: !password.is_empty(),
        strength,
        kind_fields: kind_keys.iter().map(|k| field_view(&entry, kind, k)).collect(),
        custom_fields: custom.iter().map(|k| field_view(&entry, kind, k)).collect(),
        totp_period: Totp::from_entry(&entry).map(|t| t.period),
        passkey_site: entry.get("KPEX_PASSKEY_RELYING_PARTY").map(str::to_string),
        attachment_list: attachments,
        history,
        expires: (entry.times.expires == Some(true)).then(|| entry.times.expiry.and_utc().to_rfc3339()),
        hidden_from_agents: entry.custom_data.contains_key(HIDDEN_FROM_AGENTS_KEY),
        summary: summary(db, entry),
    }
}

/// Todo lo de una entrada, secretos incluidos, para el editor (solo se pide al pulsar «Editar»).
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EditableEntry {
    pub id: String,
    pub group_id: String,
    pub kind: &'static str,
    pub title: String,
    pub username: String,
    pub password: String,
    pub url: String,
    pub notes: String,
    pub otp: String,
    pub tags: Vec<String>,
    pub favorite: bool,
    pub expires: Option<String>,
    pub fields: Vec<EditableField>,
}

#[derive(Serialize, serde::Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct EditableField {
    pub key: String,
    pub value: String,
    pub secret: bool,
}

pub fn editable(entry: EntryRef<'_>) -> EditableEntry {
    let kind = kind_of(&entry);
    let kind_keys = kind_fields(kind);
    let mut fields_list: Vec<EditableField> = kind_keys
        .iter()
        .map(|k| EditableField { key: k.to_string(), value: get(&entry, k).to_string(), secret: is_secret_field(kind, k) })
        .collect();
    let mut custom: Vec<&String> = entry.fields.keys().filter(|k| !is_internal_field(k) && !kind_keys.contains(&k.as_str())).collect();
    custom.sort();
    for key in custom {
        let value = &entry.fields[key];
        fields_list.push(EditableField { key: key.clone(), value: value.get().clone(), secret: value.is_protected() });
    }
    EditableEntry {
        id: entry.id().uuid().to_string(),
        group_id: entry.parent().id().uuid().to_string(),
        kind,
        title: get(&entry, fields::TITLE).to_string(),
        username: get(&entry, fields::USERNAME).to_string(),
        password: get(&entry, fields::PASSWORD).to_string(),
        url: get(&entry, fields::URL).to_string(),
        notes: get(&entry, fields::NOTES).to_string(),
        otp: Totp::raw_value(&entry),
        tags: entry.tags.iter().filter(|t| *t != FAVORITE_TAG).cloned().collect(),
        favorite: entry.tags.iter().any(|t| t == FAVORITE_TAG),
        expires: (entry.times.expires == Some(true)).then(|| entry.times.expiry.and_utc().to_rfc3339()),
        fields: fields_list,
    }
}
