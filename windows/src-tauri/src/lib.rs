//! Hush para Windows. La interfaz (HTML) solo ve lo que este núcleo le da: la base se abre,
//! se cambia y se guarda aquí, y las contraseñas se copian desde aquí sin pasar por la interfaz.

pub mod backup;
pub mod clipboard;
pub mod edit;
pub mod generator;
pub mod hello;
pub mod model;
pub mod settings;
pub mod system;
pub mod totp;
pub mod vault;

use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime};

use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, State};

use crate::backup::BackupStore;
use crate::clipboard::ClipboardGuard;
use crate::edit::EntryDraft;
use crate::generator::GeneratorOptions;
use crate::settings::Settings;
use crate::vault::{Credentials, Session, VaultError};

pub struct AppState {
    session: Mutex<Option<Session>>,
    settings: Mutex<Settings>,
    clipboard: ClipboardGuard,
    /// Última vez que se usó la app (sirve para el bloqueo fuera de Windows, donde no sabemos
    /// cuánto lleva el sistema sin usarse).
    activity: Mutex<Instant>,
}

type CmdResult<T> = Result<T, String>;

fn locked_error() -> String {
    "La base está bloqueada.".into()
}

fn with_session<T>(state: &State<'_, AppState>, f: impl FnOnce(&mut Session) -> CmdResult<T>) -> CmdResult<T> {
    let mut guard = state.session.lock().unwrap();
    let session = guard.as_mut().ok_or_else(locked_error)?;
    f(session)
}

/// Cambia la base y la guarda enseguida, como en Mac. Si otra app la cambió desde que la abrimos,
/// primero se recarga (aquí no hay cambios sin guardar, porque cada cambio se guarda al momento).
fn mutate<T>(state: &State<'_, AppState>, f: impl FnOnce(&mut keepass::Database) -> Result<T, String>) -> CmdResult<T> {
    with_session(state, |session| {
        if session.changed_on_disk() {
            session.reload().map_err(|e| e.to_string())?;
        }
        let result = f(&mut session.db)?;
        save(session)?;
        Ok(result)
    })
}

fn save(session: &mut Session) -> CmdResult<()> {
    match session.save(&BackupStore::default_store()) {
        Ok(()) => Ok(()),
        Err(error) => {
            // El cambio no se pierde: queda en una copia cifrada aparte, con la misma clave.
            let recovered = write_recovery_copy(session).map(|p| p.display().to_string());
            Err(match recovered {
                Some(path) => format!("{error}\n\nTus cambios están a salvo en una copia cifrada: {path}"),
                None => error.to_string(),
            })
        }
    }
}

fn write_recovery_copy(session: &Session) -> Option<PathBuf> {
    let dir = settings::app_dir().join("Sin guardar");
    std::fs::create_dir_all(&dir).ok()?;
    let stamp = chrono::Local::now().format("%Y-%m-%d %H.%M.%S");
    let path = dir.join(format!("{} {stamp}.kdbx", session.name()));
    let mut bytes = Vec::new();
    session.db.save(&mut bytes, session.credentials().key().ok()?).ok()?;
    vault::write_atomic(&path, &bytes).ok()?;
    Some(path)
}

fn view(session: &Session) -> model::VaultView {
    model::vault_view(&session.db, session.name(), session.path.display().to_string(), false)
}

fn entry_id(id: &str) -> CmdResult<keepass::db::EntryId> {
    model::parse_entry_id(id).ok_or_else(|| "La entrada ya no existe.".to_string())
}

fn read_keyfile(path: Option<String>) -> CmdResult<Option<Vec<u8>>> {
    match path.filter(|p| !p.is_empty()) {
        Some(p) => std::fs::read(&p).map(Some).map_err(|e| format!("No se ha podido leer el archivo de clave: {e}")),
        None => Ok(None),
    }
}

fn lock_now(app: &AppHandle) {
    let state = app.state::<AppState>();
    let had_session = state.session.lock().unwrap().take().is_some();
    state.clipboard.clear_now();
    if had_session {
        let _ = app.emit("hush://locked", ());
    }
}

// MARK: - Órdenes de la interfaz

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct AppInfo {
    version: &'static str,
    platform: &'static str,
    hello_available: bool,
    language: String,
}

#[tauri::command]
async fn app_info() -> AppInfo {
    let hello = tauri::async_runtime::spawn_blocking(hello::is_available).await.unwrap_or(false);
    AppInfo {
        version: env!("CARGO_PKG_VERSION"),
        platform: if cfg!(windows) { "windows" } else { "other" },
        hello_available: hello,
        language: system_language(),
    }
}

fn system_language() -> String {
    #[cfg(windows)]
    {
        use windows::Win32::Globalization::GetUserDefaultLocaleName;
        let mut buffer = [0u16; 85];
        let len = unsafe { GetUserDefaultLocaleName(&mut buffer) };
        if len > 1 {
            return String::from_utf16_lossy(&buffer[..(len - 1) as usize]);
        }
    }
    std::env::var("LANG").unwrap_or_else(|_| "es".into()).split('.').next().unwrap_or("es").replace('_', "-")
}

#[tauri::command]
fn get_settings(state: State<'_, AppState>) -> Settings {
    state.settings.lock().unwrap().clone()
}

#[tauri::command]
fn set_settings(state: State<'_, AppState>, settings: Settings) -> Settings {
    let mut current = state.settings.lock().unwrap();
    let recents = current.recents.clone();
    *current = Settings { recents, ..settings };
    current.auto_lock_minutes = current.auto_lock_minutes.min(24 * 60);
    current.clipboard_seconds = current.clipboard_seconds.min(600);
    current.save();
    current.clone()
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Recent {
    path: String,
    name: String,
    folder: String,
    exists: bool,
    hello: bool,
}

#[tauri::command]
fn recents(state: State<'_, AppState>) -> Vec<Recent> {
    let home = dirs::home_dir().map(|h| h.display().to_string()).unwrap_or_default();
    state
        .settings
        .lock()
        .unwrap()
        .recents
        .iter()
        .map(|p| {
            let path = Path::new(p);
            let folder = path.parent().map(|f| f.display().to_string()).unwrap_or_default();
            Recent {
                path: p.clone(),
                name: path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default(),
                folder: if !home.is_empty() && folder.starts_with(&home) { format!("~{}", &folder[home.len()..]) } else { folder },
                exists: path.exists(),
                hello: hello::is_enrolled(path),
            }
        })
        .collect()
}

#[tauri::command]
fn remove_recent(state: State<'_, AppState>, path: String) {
    let mut settings = state.settings.lock().unwrap();
    settings.forget(&path);
    settings.save();
}

#[tauri::command]
async fn pick_database() -> Option<String> {
    rfd::AsyncFileDialog::new()
        .set_title("Abrir base de datos")
        .add_filter("Base de datos KeePass", &["kdbx"])
        .pick_file()
        .await
        .map(|f| f.path().display().to_string())
}

#[tauri::command]
async fn pick_keyfile() -> Option<String> {
    rfd::AsyncFileDialog::new().set_title("Elegir archivo de clave").pick_file().await.map(|f| f.path().display().to_string())
}

#[tauri::command]
async fn pick_new_database(name: String) -> Option<String> {
    let file = format!("{}.kdbx", if name.trim().is_empty() { "Contraseñas" } else { name.trim() });
    rfd::AsyncFileDialog::new()
        .set_title("Crear base de datos")
        .set_file_name(file)
        .add_filter("Base de datos KeePass", &["kdbx"])
        .save_file()
        .await
        .map(|f| {
            let path = f.path().to_path_buf();
            if path.extension().is_some() { path } else { path.with_extension("kdbx") }.display().to_string()
        })
}

fn finish_unlock(state: &State<'_, AppState>, session: Session) -> model::VaultView {
    let result = view(&session);
    {
        let mut settings = state.settings.lock().unwrap();
        settings.remember(&session.path.display().to_string());
        settings.save();
    }
    *state.session.lock().unwrap() = Some(session);
    *state.activity.lock().unwrap() = Instant::now();
    result
}

#[tauri::command]
async fn unlock(state: State<'_, AppState>, path: String, password: String, keyfile: Option<String>) -> CmdResult<model::VaultView> {
    let credentials = Credentials::new(Some(password), read_keyfile(keyfile)?);
    let target = PathBuf::from(&path);
    // Descifrar con Argon2 tarda: se hace fuera del hilo de la ventana.
    let session = tauri::async_runtime::spawn_blocking(move || Session::open(&target, credentials))
        .await
        .map_err(|e| e.to_string())?
        .map_err(|e| e.to_string())?;
    Ok(finish_unlock(&state, session))
}

#[tauri::command]
async fn unlock_with_hello(state: State<'_, AppState>, path: String) -> CmdResult<model::VaultView> {
    let target = PathBuf::from(&path);
    let session = tauri::async_runtime::spawn_blocking(move || -> CmdResult<Session> {
        let credentials = hello::unlock(&target).map_err(|e| e.to_string())?;
        match Session::open(&target, credentials) {
            Ok(session) => Ok(session),
            Err(VaultError::WrongCredentials) => {
                // La contraseña cambió desde otra app: el registro ya no sirve.
                hello::forget(&target);
                Err("La contraseña maestra ha cambiado. Escríbela para volver a activar Windows Hello.".into())
            }
            Err(other) => Err(other.to_string()),
        }
    })
    .await
    .map_err(|e| e.to_string())??;
    Ok(finish_unlock(&state, session))
}

#[tauri::command]
async fn create_database(
    state: State<'_, AppState>,
    path: String,
    name: String,
    password: String,
    keyfile: Option<String>,
) -> CmdResult<model::VaultView> {
    if password.chars().count() < 8 && keyfile.as_deref().unwrap_or("").is_empty() {
        return Err("La contraseña maestra debe tener al menos 8 caracteres.".into());
    }
    let credentials = Credentials::new(Some(password), read_keyfile(keyfile)?);
    let target = PathBuf::from(&path);
    let name = if name.trim().is_empty() { "Contraseñas".to_string() } else { name.trim().to_string() };
    let session = tauri::async_runtime::spawn_blocking(move || Session::create(&target, &name, credentials))
        .await
        .map_err(|e| e.to_string())?
        .map_err(|e| e.to_string())?;
    Ok(finish_unlock(&state, session))
}

#[tauri::command]
fn lock(app: AppHandle) {
    lock_now(&app);
}

#[tauri::command]
fn vault(state: State<'_, AppState>) -> CmdResult<model::VaultView> {
    with_session(&state, |session| {
        Ok(model::vault_view(&session.db, session.name(), session.path.display().to_string(), session.changed_on_disk()))
    })
}

#[tauri::command]
fn reload(state: State<'_, AppState>) -> CmdResult<model::VaultView> {
    with_session(&state, |session| {
        session.reload().map_err(|e| e.to_string())?;
        Ok(view(session))
    })
}

#[tauri::command]
fn custom_icons(state: State<'_, AppState>) -> CmdResult<std::collections::HashMap<String, String>> {
    with_session(&state, |session| {
        Ok(session
            .db
            .iter_all_custom_icons()
            .map(|icon| (icon.id().uuid().to_string(), format!("data:image/png;base64,{}", base64(&icon.data))))
            .collect())
    })
}

fn base64(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let b = [chunk[0], *chunk.get(1).unwrap_or(&0), *chunk.get(2).unwrap_or(&0)];
        let n = (b[0] as u32) << 16 | (b[1] as u32) << 8 | b[2] as u32;
        out.push(TABLE[(n >> 18) as usize & 63] as char);
        out.push(TABLE[(n >> 12) as usize & 63] as char);
        out.push(if chunk.len() > 1 { TABLE[(n >> 6) as usize & 63] as char } else { '=' });
        out.push(if chunk.len() > 2 { TABLE[n as usize & 63] as char } else { '=' });
    }
    out
}

#[tauri::command]
fn entry(state: State<'_, AppState>, id: String) -> CmdResult<model::EntryDetail> {
    let id = entry_id(&id)?;
    with_session(&state, |session| {
        let entry = session.db.entry(id).ok_or_else(|| "La entrada ya no existe.".to_string())?;
        Ok(model::detail(&session.db, entry))
    })
}

#[tauri::command]
fn editable_entry(state: State<'_, AppState>, id: String) -> CmdResult<model::EditableEntry> {
    let id = entry_id(&id)?;
    with_session(&state, |session| {
        let entry = session.db.entry(id).ok_or_else(|| "La entrada ya no existe.".to_string())?;
        Ok(model::editable(entry))
    })
}

/// Valor de un campo para enseñarlo (el ojo). Solo campos de la entrada, nunca de otra.
#[tauri::command]
fn reveal(state: State<'_, AppState>, id: String, key: String) -> CmdResult<String> {
    let id = entry_id(&id)?;
    with_session(&state, |session| {
        let entry = session.db.entry(id).ok_or_else(|| "La entrada ya no existe.".to_string())?;
        Ok(entry.get(&key).unwrap_or("").to_string())
    })
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct TotpCode {
    code: String,
    remaining: u64,
    period: u64,
}

fn unix_now() -> u64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

#[tauri::command]
fn totp_code(state: State<'_, AppState>, id: String) -> CmdResult<TotpCode> {
    let id = entry_id(&id)?;
    with_session(&state, |session| {
        let entry = session.db.entry(id).ok_or_else(|| "La entrada ya no existe.".to_string())?;
        let totp = totp::Totp::from_entry(&entry).ok_or_else(|| "Esta entrada no tiene 2FA.".to_string())?;
        let now = unix_now();
        Ok(TotpCode { code: totp.code_at(now), remaining: totp.remaining_at(now), period: totp.period })
    })
}

/// Copia un campo sin que pase por la interfaz. `key` = "totp" copia el código 2FA actual.
#[tauri::command]
fn copy_field(state: State<'_, AppState>, id: String, key: String) -> CmdResult<u32> {
    let id = entry_id(&id)?;
    let value = with_session(&state, |session| {
        let entry = session.db.entry(id).ok_or_else(|| "La entrada ya no existe.".to_string())?;
        if key == "totp" {
            let totp = totp::Totp::from_entry(&entry).ok_or_else(|| "Esta entrada no tiene 2FA.".to_string())?;
            return Ok(zeroize::Zeroizing::new(totp.code_at(unix_now())));
        }
        Ok(zeroize::Zeroizing::new(entry.get(&key).unwrap_or("").to_string()))
    })?;
    let seconds = state.settings.lock().unwrap().clipboard_seconds;
    state.clipboard.copy(&value, seconds)?;
    Ok(seconds)
}

/// Copia algo que ya está en pantalla (una contraseña recién generada).
#[tauri::command]
fn copy_text(state: State<'_, AppState>, text: String) -> CmdResult<u32> {
    let text = zeroize::Zeroizing::new(text);
    let seconds = state.settings.lock().unwrap().clipboard_seconds;
    state.clipboard.copy(&text, seconds)?;
    Ok(seconds)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Saved {
    id: String,
    vault: model::VaultView,
}

#[tauri::command]
fn save_entry(state: State<'_, AppState>, draft: EntryDraft) -> CmdResult<Saved> {
    let id = mutate(&state, |db| edit::save_entry(db, &draft).map_err(|e| e.to_string()))?;
    Ok(Saved { id: id.uuid().to_string(), vault: vault(state)? })
}

#[tauri::command]
fn toggle_favorite(state: State<'_, AppState>, id: String) -> CmdResult<model::VaultView> {
    let id = entry_id(&id)?;
    mutate(&state, |db| edit::toggle_favorite(db, id).map_err(|e| e.to_string()))?;
    vault(state)
}

#[tauri::command]
fn delete_entry(state: State<'_, AppState>, id: String) -> CmdResult<model::VaultView> {
    let id = entry_id(&id)?;
    mutate(&state, |db| edit::delete_entry(db, id).map_err(|e| e.to_string()))?;
    vault(state)
}

#[tauri::command]
fn restore_entry(state: State<'_, AppState>, id: String) -> CmdResult<model::VaultView> {
    let id = entry_id(&id)?;
    mutate(&state, |db| edit::restore_entry(db, id).map_err(|e| e.to_string()))?;
    vault(state)
}

#[tauri::command]
fn empty_recycle_bin(state: State<'_, AppState>) -> CmdResult<model::VaultView> {
    mutate(&state, |db| {
        edit::empty_recycle_bin(db);
        Ok(())
    })?;
    vault(state)
}

#[tauri::command]
fn restore_version(state: State<'_, AppState>, id: String, index: usize) -> CmdResult<model::VaultView> {
    let id = entry_id(&id)?;
    mutate(&state, |db| edit::restore_version(db, id, index).map_err(|e| e.to_string()))?;
    vault(state)
}

#[tauri::command]
fn add_group(state: State<'_, AppState>, name: String, parent: Option<String>) -> CmdResult<model::VaultView> {
    let parent = parent.as_deref().and_then(model::parse_group_id);
    mutate(&state, |db| edit::add_group(db, &name, parent).map_err(|e| e.to_string()))?;
    vault(state)
}

#[tauri::command]
fn rename_group(state: State<'_, AppState>, id: String, name: String) -> CmdResult<model::VaultView> {
    let id = model::parse_group_id(&id).ok_or("El grupo ya no existe.")?;
    mutate(&state, |db| edit::rename_group(db, id, &name).map_err(|e| e.to_string()))?;
    vault(state)
}

#[tauri::command]
fn delete_group(state: State<'_, AppState>, id: String) -> CmdResult<model::VaultView> {
    let id = model::parse_group_id(&id).ok_or("El grupo ya no existe.")?;
    mutate(&state, |db| edit::delete_group(db, id).map_err(|e| e.to_string()))?;
    vault(state)
}

#[tauri::command]
fn move_entry(state: State<'_, AppState>, id: String, group: String) -> CmdResult<model::VaultView> {
    let id = entry_id(&id)?;
    let group = model::parse_group_id(&group).ok_or("El grupo ya no existe.")?;
    mutate(&state, |db| {
        if db.group(group).is_none() || Some(group) == model::recycle_bin(db) {
            return Err("El grupo ya no existe.".to_string());
        }
        let current = db.entry(id).ok_or("La entrada ya no existe.")?.parent().id();
        let mut entry = db.entry_mut(id).ok_or("La entrada ya no existe.")?;
        if current != group {
            entry.move_to(group).map_err(|e| e.to_string())?;
            entry.times.location_changed = Some(keepass::db::Times::now());
        }
        Ok(())
    })?;
    vault(state)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Generated {
    password: String,
    bits: u32,
    fraction: f64,
    label: &'static str,
}

#[tauri::command]
fn generate(options: GeneratorOptions) -> Generated {
    let password = generator::generate(&options);
    let s = generator::strength_of_bits(generator::entropy(&options));
    Generated { password, bits: s.bits.round() as u32, fraction: s.fraction, label: s.label }
}

#[tauri::command]
fn strength(password: String) -> model::StrengthView {
    let s = generator::strength(&password);
    model::StrengthView { bits: s.bits.round() as u32, fraction: s.fraction, label: s.label }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct HelloStatus {
    available: bool,
    enrolled: bool,
}

#[tauri::command]
async fn hello_status(state: State<'_, AppState>) -> CmdResult<HelloStatus> {
    let path = with_session(&state, |s| Ok(s.path.clone()))?;
    let available = tauri::async_runtime::spawn_blocking(hello::is_available).await.unwrap_or(false);
    Ok(HelloStatus { available, enrolled: hello::is_enrolled(&path) })
}

#[tauri::command]
async fn hello_enable(state: State<'_, AppState>) -> CmdResult<()> {
    let (path, credentials) = with_session(&state, |s| Ok((s.path.clone(), s.credentials().clone())))?;
    tauri::async_runtime::spawn_blocking(move || hello::enroll(&path, &credentials))
        .await
        .map_err(|e| e.to_string())?
        .map_err(|e| e.to_string())
}

#[tauri::command]
fn hello_disable(state: State<'_, AppState>) -> CmdResult<()> {
    let path = with_session(&state, |s| Ok(s.path.clone()))?;
    hello::forget(&path);
    Ok(())
}

#[tauri::command]
fn change_master_password(state: State<'_, AppState>, current: String, password: String) -> CmdResult<()> {
    if password.chars().count() < 8 {
        return Err("La contraseña maestra debe tener al menos 8 caracteres.".into());
    }
    with_session(&state, |session| {
        // Se pide la actual: alguien que encuentre el equipo desbloqueado no puede cambiarla.
        if session.credentials().password.as_ref().map(|p| p.as_str()) != Some(current.as_str()) {
            return Err("La contraseña actual no es correcta.".into());
        }
        if session.changed_on_disk() {
            session.reload().map_err(|e| e.to_string())?;
        }
        let keyfile = session.credentials().keyfile.as_ref().map(|k| k.to_vec());
        let previous = session.credentials().clone();
        session.change_credentials(Credentials::new(Some(password), keyfile));
        if let Err(error) = save(session) {
            session.change_credentials(previous);
            return Err(error);
        }
        hello::forget(&session.path);
        Ok(())
    })
}

/// Abre la web de una entrada en el navegador. Solo http y https.
#[tauri::command]
fn open_url(state: State<'_, AppState>, id: String) -> CmdResult<()> {
    let id = entry_id(&id)?;
    let url = with_session(&state, |session| {
        let entry = session.db.entry(id).ok_or_else(|| "La entrada ya no existe.".to_string())?;
        Ok(entry.get(keepass::db::fields::URL).unwrap_or("").trim().to_string())
    })?;
    let candidate = if url.contains("://") { url } else { format!("https://{url}") };
    let parsed = url::Url::parse(&candidate).map_err(|_| "La web no es válida.".to_string())?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return Err("Solo se abren webs http y https.".into());
    }
    open::that_detached(parsed.as_str()).map_err(|e| e.to_string())
}

#[tauri::command]
async fn save_attachment(state: State<'_, AppState>, id: String, name: String) -> CmdResult<bool> {
    let entry_id = entry_id(&id)?;
    let data = with_session(&state, |session| {
        let entry = session.db.entry(entry_id).ok_or_else(|| "La entrada ya no existe.".to_string())?;
        let attachment = entry.attachment_by_name(&name).ok_or_else(|| "El adjunto ya no existe.".to_string())?;
        Ok(zeroize::Zeroizing::new(attachment.data.get().clone()))
    })?;
    let Some(target) = rfd::AsyncFileDialog::new().set_title("Guardar adjunto").set_file_name(&name).save_file().await else {
        return Ok(false);
    };
    std::fs::write(target.path(), data.as_slice()).map_err(|e| format!("No se ha podido guardar el adjunto: {e}"))?;
    Ok(true)
}

/// La interfaz avisa de que se está usando (ratón o teclado dentro de la ventana).
#[tauri::command]
fn activity(state: State<'_, AppState>) {
    *state.activity.lock().unwrap() = Instant::now();
}

/// Solo en la versión de pruebas: desbloquea la base de prueba sin teclado, como Hush para Mac.
#[tauri::command]
async fn debug_autounlock(state: State<'_, AppState>) -> CmdResult<Option<model::VaultView>> {
    if !cfg!(debug_assertions) {
        return Ok(None);
    }
    let (Ok(path), Ok(password)) = (std::env::var("HUSH_TEST_VAULT"), std::env::var("HUSH_TEST_PASSWORD")) else {
        return Ok(None);
    };
    let target = PathBuf::from(path);
    let session = tauri::async_runtime::spawn_blocking(move || Session::open(&target, Credentials::new(Some(password), None)))
        .await
        .map_err(|e| e.to_string())?
        .map_err(|e| e.to_string())?;
    Ok(Some(finish_unlock(&state, session)))
}

// MARK: - Vigilante: bloqueo automático y portapapeles

fn start_watcher(app: AppHandle) {
    std::thread::spawn(move || {
        let mut last_tick = SystemTime::now();
        loop {
            std::thread::sleep(Duration::from_secs(1));
            let state = app.state::<AppState>();
            state.clipboard.tick();
            let now = SystemTime::now();
            // Un salto grande del reloj entre dos vueltas es que el equipo se ha suspendido.
            let slept = now.duration_since(last_tick).map(|d| d > Duration::from_secs(30)).unwrap_or(false);
            last_tick = now;
            if state.session.lock().unwrap().is_none() {
                continue;
            }
            let settings = state.settings.lock().unwrap().clone();
            let idle_limit = settings.auto_lock_minutes as u64 * 60;
            // Lo último entre el uso del PC y el de Hush (desbloquear cuenta como uso, aunque sea con Windows Hello).
            let in_app = state.activity.lock().unwrap().elapsed().as_secs();
            let idle = system::idle_seconds().map_or(in_app, |system| system.min(in_app));
            let idle_expired = idle_limit > 0 && idle >= idle_limit;
            let system_locked = settings.lock_on_session_lock && (slept || system::session_locked());
            if idle_expired || system_locked {
                lock_now(&app);
            }
        }
    });
}

pub fn run() {
    let settings = Settings::load();
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            // Una sola copia de Hush a la vez: así nunca hay dos guardando la misma base.
            if let Some(window) = app.get_webview_window("main") {
                let _ = window.unminimize();
                let _ = window.show();
                let _ = window.set_focus();
            }
        }))
        .manage(AppState {
            session: Mutex::new(None),
            settings: Mutex::new(settings),
            clipboard: ClipboardGuard::default(),
            activity: Mutex::new(Instant::now()),
        })
        .setup(|app| {
            start_watcher(app.handle().clone());
            Ok(())
        })
        .on_window_event(|window, event| {
            if let tauri::WindowEvent::Destroyed = event {
                lock_now(window.app_handle());
            }
        })
        .invoke_handler(tauri::generate_handler![
            app_info,
            get_settings,
            set_settings,
            recents,
            remove_recent,
            pick_database,
            pick_keyfile,
            pick_new_database,
            unlock,
            unlock_with_hello,
            create_database,
            lock,
            vault,
            reload,
            custom_icons,
            entry,
            editable_entry,
            reveal,
            totp_code,
            copy_field,
            copy_text,
            save_entry,
            toggle_favorite,
            delete_entry,
            restore_entry,
            empty_recycle_bin,
            restore_version,
            add_group,
            rename_group,
            delete_group,
            move_entry,
            generate,
            strength,
            hello_status,
            hello_enable,
            hello_disable,
            change_master_password,
            open_url,
            save_attachment,
            activity,
            debug_autounlock,
        ])
        .run(tauri::generate_context!())
        .expect("no se ha podido abrir Hush");
}
