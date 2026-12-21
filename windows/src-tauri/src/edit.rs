//! Cambios en la base, con las mismas reglas que Hush para Mac: cada cambio guarda la versión
//! anterior en el historial (con el límite de la base), borrar manda a la papelera y solo desde
//! la papelera se elimina del todo.

use keepass::db::{fields, CustomDataItem, CustomDataValue, Database, EntryId, GroupId, Times, Value};
use serde::Deserialize;

use crate::model::{self, EditableField, FAVORITE_TAG, KIND_KEY};

#[derive(Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct EntryDraft {
    pub id: Option<String>,
    pub group_id: Option<String>,
    pub kind: String,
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

#[derive(Debug, PartialEq)]
pub enum EditError {
    NotFound,
    Invalid(&'static str),
}

impl std::fmt::Display for EditError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EditError::NotFound => write!(f, "La entrada ya no existe."),
            EditError::Invalid(reason) => write!(f, "{reason}"),
        }
    }
}

/// Límite de versiones del historial según la base (None = sin límite). KeePass usa 10 por defecto.
pub fn history_limit(db: &Database) -> Option<usize> {
    match db.meta.history_max_items {
        Some(n) if n < 0 => None,
        Some(n) => Some(n as usize),
        None => Some(10),
    }
}

fn parse_expiry(text: &Option<String>) -> Option<chrono::NaiveDateTime> {
    let text = text.as_ref()?.trim();
    if text.is_empty() {
        return None;
    }
    chrono::DateTime::parse_from_rfc3339(text)
        .map(|d| d.naive_utc())
        .ok()
        .or_else(|| chrono::NaiveDate::parse_from_str(text, "%Y-%m-%d").ok().and_then(|d| d.and_hms_opt(0, 0, 0)))
}

/// Campos de texto que quedarán en la entrada (todo lo que gestiona el editor).
fn target_fields(draft: &EntryDraft) -> Vec<(String, Value<String>)> {
    let mut out: Vec<(String, Value<String>)> = vec![
        (fields::TITLE.into(), Value::unprotected(draft.title.trim().to_string())),
        (fields::USERNAME.into(), Value::unprotected(draft.username.clone())),
        (fields::PASSWORD.into(), Value::protected(draft.password.clone())),
        (fields::URL.into(), Value::unprotected(draft.url.trim().to_string())),
        (fields::NOTES.into(), Value::unprotected(draft.notes.clone())),
    ];
    for field in &draft.fields {
        let key = field.key.trim();
        if key.is_empty() || model::is_internal_field(key) {
            continue;
        }
        // Los campos del tipo vacíos no se guardan, como en Mac; los personalizados sí.
        let kind_field = model::kind_fields(&draft.kind).contains(&key);
        if kind_field && field.value.is_empty() {
            continue;
        }
        let secret = field.secret || model::is_secret_field(&draft.kind, key);
        let value = if secret { Value::protected(field.value.clone()) } else { Value::unprotected(field.value.clone()) };
        out.push((key.to_string(), value));
    }
    out
}

fn tags(draft: &EntryDraft) -> Vec<String> {
    let mut tags: Vec<String> = Vec::new();
    for tag in &draft.tags {
        let t = tag.trim();
        if !t.is_empty() && t != FAVORITE_TAG && !tags.iter().any(|x| x == t) {
            tags.push(t.to_string());
        }
    }
    if draft.favorite {
        tags.push(FAVORITE_TAG.into());
    }
    tags
}

/// Aplica el borrador sobre una entrada sin tocar lo que el editor no gestiona (pases, adjuntos,
/// iconos, datos propios de otras apps).
fn apply(entry: &mut keepass::db::Entry, draft: &EntryDraft) {
    let keep: Vec<String> = entry
        .fields
        .keys()
        .filter(|k| {
            let k = k.as_str();
            k.starts_with("KPEX_PASSKEY_") || (k.starts_with("Boveda_"))
        })
        .cloned()
        .collect();
    let otp_fields: Vec<String> = entry.fields.keys().filter(|k| crate::totp::Totp::FIELD_KEYS.contains(&k.as_str())).cloned().collect();
    let previous_otp = crate::totp::Totp::raw_value(entry);
    entry.fields.retain(|k, _| keep.contains(k) || (otp_fields.contains(k) && draft.otp.trim() == previous_otp));
    for (key, value) in target_fields(draft) {
        entry.fields.insert(key, value);
    }
    if draft.otp.trim() != previous_otp && !draft.otp.trim().is_empty() {
        entry.fields.insert("otp".into(), Value::protected(normalize_otp(draft.otp.trim(), &draft.title, &draft.username)));
    }
    entry.tags = tags(draft);
    match draft.kind.as_str() {
        "card" | "identity" | "note" => {
            entry.custom_data.insert(
                KIND_KEY.into(),
                CustomDataItem { value: Some(CustomDataValue::String(draft.kind.clone())), last_modification_time: Some(Times::now()) },
            );
        }
        _ => {
            entry.custom_data.remove(KIND_KEY);
        }
    }
    match parse_expiry(&draft.expires) {
        Some(expiry) => {
            entry.times.expires = Some(true);
            entry.times.expiry = expiry;
        }
        None => entry.times.expires = Some(false),
    }
}

/// Una clave suelta se guarda como enlace `otpauth://`, que entienden todas las apps compatibles.
fn normalize_otp(text: &str, title: &str, username: &str) -> String {
    if text.to_lowercase().starts_with("otpauth://") {
        return text.to_string();
    }
    let secret: String = text.chars().filter(|c| !c.is_whitespace() && *c != '-').collect::<String>().to_uppercase();
    let label = if username.is_empty() { title.to_string() } else { format!("{title}:{username}") };
    let encode = |s: &str| url::form_urlencoded::byte_serialize(s.as_bytes()).collect::<String>().replace('+', "%20");
    format!("otpauth://totp/{}?secret={}&issuer={}", encode(&label), secret, encode(title))
}

fn same_content(a: &keepass::db::Entry, b: &keepass::db::Entry) -> bool {
    a.fields == b.fields && a.tags == b.tags && a.custom_data.keys().eq(b.custom_data.keys()) && {
        let kind = |e: &keepass::db::Entry| model::kind_of(e);
        kind(a) == kind(b)
    } && a.times.expires == b.times.expires
        && (a.times.expires != Some(true) || a.times.expiry == b.times.expiry)
}

/// Crea o cambia una entrada. Devuelve su id.
pub fn save_entry(db: &mut Database, draft: &EntryDraft) -> Result<EntryId, EditError> {
    if draft.otp.trim().len() > 0 && crate::totp::Totp::parse(draft.otp.trim()).is_none() && draft.otp.trim() != existing_otp(db, draft) {
        return Err(EditError::Invalid("La clave 2FA no es válida. Pega el enlace otpauth:// o la clave en base32."));
    }
    let limit = history_limit(db);
    match draft.id.as_deref().and_then(model::parse_entry_id) {
        Some(id) => {
            let mut preview = db.entry(id).ok_or(EditError::NotFound)?.clone();
            let before = preview.clone();
            apply(&mut preview, draft);
            if !same_content(&before, &preview) {
                let mut entry = db.entry_mut(id).ok_or(EditError::NotFound)?;
                {
                    let mut tracked = entry.track_changes();
                    let mut current = tracked.as_mut();
                    apply(&mut current, draft);
                    let now = Times::now();
                    current.times.last_modification = Some(now);
                    current.times.last_access = Some(now);
                }
                if let Some(limit) = limit {
                    entry.trim_history(limit);
                }
            }
            move_if_needed(db, id, draft)?;
            Ok(id)
        }
        None => {
            let group = draft
                .group_id
                .as_deref()
                .and_then(model::parse_group_id)
                .filter(|g| db.group(*g).is_some() && Some(*g) != model::recycle_bin(db))
                .unwrap_or_else(|| db.root().id());
            let mut parent = db.group_mut(group).ok_or(EditError::NotFound)?;
            let mut entry = parent.add_entry();
            apply(&mut entry, draft);
            Ok(entry.id())
        }
    }
}

fn existing_otp(db: &Database, draft: &EntryDraft) -> String {
    draft
        .id
        .as_deref()
        .and_then(model::parse_entry_id)
        .and_then(|id| db.entry(id).map(|e| crate::totp::Totp::raw_value(&e)))
        .unwrap_or_default()
}

fn move_if_needed(db: &mut Database, id: EntryId, draft: &EntryDraft) -> Result<(), EditError> {
    let Some(target) = draft.group_id.as_deref().and_then(model::parse_group_id) else { return Ok(()) };
    let current = db.entry(id).ok_or(EditError::NotFound)?.parent().id();
    if current == target || db.group(target).is_none() || Some(target) == model::recycle_bin(db) {
        return Ok(());
    }
    let mut entry = db.entry_mut(id).ok_or(EditError::NotFound)?;
    entry.move_to(target).map_err(|_| EditError::NotFound)?;
    entry.times.location_changed = Some(Times::now());
    Ok(())
}

/// Marca o desmarca favorito sin ensuciar el historial.
pub fn toggle_favorite(db: &mut Database, id: EntryId) -> Result<bool, EditError> {
    let mut entry = db.entry_mut(id).ok_or(EditError::NotFound)?;
    let favorite = entry.tags.iter().any(|t| t == FAVORITE_TAG);
    if favorite {
        entry.tags.retain(|t| t != FAVORITE_TAG);
    } else {
        entry.tags.push(FAVORITE_TAG.into());
    }
    entry.times.last_modification = Some(Times::now());
    Ok(!favorite)
}

fn uses_recycle_bin(db: &Database) -> bool {
    db.meta.recyclebin_enabled.unwrap_or(true)
}

/// Papelera como hacen KeePassXC y Hush para Mac: se crea si no existe.
pub fn ensure_recycle_bin(db: &mut Database) -> GroupId {
    if let Some(bin) = model::recycle_bin(db) {
        return bin;
    }
    let mut root = db.root_mut();
    let mut group = root.add_group();
    group.name = "Papelera".into();
    group.set_icon_builtin(43);
    group.enable_searching = Some(false);
    group.enable_autotype = Some(false);
    let id = group.id();
    db.meta.recyclebin_uuid = Some(id.uuid());
    db.meta.recyclebin_changed = Some(Times::now());
    id
}

/// Borra una entrada: a la papelera; si ya estaba en ella (o la base no usa papelera), del todo.
pub fn delete_entry(db: &mut Database, id: EntryId) -> Result<(), EditError> {
    let entry = db.entry(id).ok_or(EditError::NotFound)?;
    let in_bin = model::in_recycle_bin(db, &entry);
    if in_bin || !uses_recycle_bin(db) {
        let entry = db.entry_mut(id).ok_or(EditError::NotFound)?;
        entry.remove();
        db.deleted_objects.insert(id.uuid(), Some(Times::now()));
        return Ok(());
    }
    let bin = ensure_recycle_bin(db);
    let mut entry = db.entry_mut(id).ok_or(EditError::NotFound)?;
    entry.move_to(bin).map_err(|_| EditError::NotFound)?;
    entry.times.location_changed = Some(Times::now());
    Ok(())
}

/// Saca de la papelera y la devuelve a su grupo de antes (o a la raíz si ya no existe).
pub fn restore_entry(db: &mut Database, id: EntryId) -> Result<(), EditError> {
    let entry = db.entry(id).ok_or(EditError::NotFound)?;
    if !model::in_recycle_bin(db, &entry) {
        return Ok(());
    }
    let bin = model::recycle_bin(db);
    let previous = entry.previous_parent().map(|g| g.id());
    let target = previous
        .filter(|g| db.group(*g).is_some() && bin.is_none_or(|b| !model::is_in_group(db, *g, b)))
        .unwrap_or_else(|| db.root().id());
    let mut entry = db.entry_mut(id).ok_or(EditError::NotFound)?;
    entry.move_to(target).map_err(|_| EditError::NotFound)?;
    entry.times.location_changed = Some(Times::now());
    Ok(())
}

pub fn empty_recycle_bin(db: &mut Database) {
    let Some(bin) = model::recycle_bin(db) else { return };
    let now = Times::now();
    let entries: Vec<EntryId> = db.iter_all_entries().filter(|e| model::is_in_group(db, e.parent().id(), bin)).map(|e| e.id()).collect();
    for id in entries {
        if let Some(entry) = db.entry_mut(id) {
            entry.remove();
            db.deleted_objects.insert(id.uuid(), Some(now));
        }
    }
    let groups: Vec<GroupId> = db.group(bin).map(|g| g.groups().map(|c| c.id()).collect()).unwrap_or_default();
    for id in groups {
        let mut removed: Vec<uuid::Uuid> = Vec::new();
        if let Some(group) = db.group(id) {
            collect_groups(&group, &mut removed);
        }
        if let Some(group) = db.group_mut(id) {
            group.remove();
        }
        for uuid in removed {
            db.deleted_objects.insert(uuid, Some(now));
        }
    }
}

fn collect_groups(group: &keepass::db::GroupRef<'_>, out: &mut Vec<uuid::Uuid>) {
    out.push(group.id().uuid());
    for child in group.groups() {
        collect_groups(&child, out);
    }
}

pub fn add_group(db: &mut Database, name: &str, parent: Option<GroupId>) -> Result<GroupId, EditError> {
    let name = name.trim();
    if name.is_empty() {
        return Err(EditError::Invalid("Escribe un nombre para el grupo."));
    }
    let parent = parent.filter(|p| db.group(*p).is_some()).unwrap_or_else(|| db.root().id());
    let mut parent = db.group_mut(parent).ok_or(EditError::NotFound)?;
    let mut group = parent.add_group();
    group.name = name.to_string();
    group.set_icon_builtin(48);
    Ok(group.id())
}

pub fn rename_group(db: &mut Database, id: GroupId, name: &str) -> Result<(), EditError> {
    let name = name.trim();
    if name.is_empty() {
        return Err(EditError::Invalid("Escribe un nombre para el grupo."));
    }
    let mut group = db.group_mut(id).ok_or(EditError::NotFound)?;
    group.name = name.to_string();
    group.times.last_modification = Some(Times::now());
    Ok(())
}

/// Borra un grupo: a la papelera; si ya estaba dentro (o no hay papelera), del todo.
pub fn delete_group(db: &mut Database, id: GroupId) -> Result<(), EditError> {
    if id == db.root().id() || Some(id) == model::recycle_bin(db) {
        return Err(EditError::Invalid("Este grupo no se puede borrar."));
    }
    let bin = model::recycle_bin(db);
    let inside_bin = bin.is_some_and(|b| model::is_in_group(db, id, b));
    if inside_bin || !uses_recycle_bin(db) {
        let now = Times::now();
        let mut removed = Vec::new();
        if let Some(group) = db.group(id) {
            collect_groups(&group, &mut removed);
            let entries: Vec<uuid::Uuid> = db.iter_all_entries().filter(|e| model::is_in_group(db, e.parent().id(), id)).map(|e| e.id().uuid()).collect();
            removed.extend(entries);
        }
        db.group_mut(id).ok_or(EditError::NotFound)?.remove();
        for uuid in removed {
            db.deleted_objects.insert(uuid, Some(now));
        }
        return Ok(());
    }
    let bin = ensure_recycle_bin(db);
    let mut group = db.group_mut(id).ok_or(EditError::NotFound)?;
    group.move_to(bin).map_err(|_| EditError::Invalid("No se ha podido mover el grupo a la papelera."))?;
    group.times.location_changed = Some(Times::now());
    Ok(())
}

/// Vuelve a una versión del historial guardando la actual en el historial, como en Mac.
pub fn restore_version(db: &mut Database, id: EntryId, index: usize) -> Result<(), EditError> {
    let version = {
        let entry = db.entry(id).ok_or(EditError::NotFound)?;
        entry.history.as_ref().and_then(|h| h.get_entries().get(index).cloned()).ok_or(EditError::NotFound)?
    };
    let limit = history_limit(db);
    let mut entry = db.entry_mut(id).ok_or(EditError::NotFound)?;
    {
        let mut tracked = entry.track_changes();
        let mut current = tracked.as_mut();
        current.fields = version.fields.clone();
        current.tags = version.tags.clone();
        current.custom_data = version.custom_data.clone();
        current.times.expires = version.times.expires;
        current.times.expiry = version.times.expiry;
        current.times.last_modification = Some(Times::now());
    }
    if let Some(limit) = limit {
        entry.trim_history(limit);
    }
    Ok(())
}
