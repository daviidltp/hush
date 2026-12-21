//! Abrir, crear y guardar un archivo KDBX con las mismas garantías que Hush para Mac:
//! nunca se escribe algo que no se vuelva a abrir, siempre hay copia de la versión anterior
//! y no se pisa el archivo si otra app (el móvil, la nube) lo ha cambiado mientras tanto.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

use keepass::db::{DatabaseOpenError, Database};
use keepass::error::DatabaseKeyError;
use keepass::DatabaseKey;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use crate::backup::BackupStore;

#[derive(Debug, PartialEq, Eq)]
pub enum VaultError {
    WrongCredentials,
    Unreadable(String),
    ChangedOnDisk,
    VerificationFailed,
    WriteFailed(String),
}

impl std::fmt::Display for VaultError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            VaultError::WrongCredentials => write!(f, "Contraseña o archivo de clave incorrectos."),
            VaultError::Unreadable(reason) => write!(f, "No se ha podido abrir la base de datos: {reason}"),
            VaultError::ChangedOnDisk => write!(
                f,
                "El archivo ha cambiado fuera de la app (por ejemplo, desde el móvil). Recarga antes de guardar para no perder esos cambios."
            ),
            VaultError::VerificationFailed => write!(f, "La copia nueva no se ha podido verificar. No se ha guardado nada."),
            VaultError::WriteFailed(reason) => write!(f, "No se ha podido guardar: {reason}"),
        }
    }
}

impl std::error::Error for VaultError {}

/// Lo que abre la base: contraseña maestra, archivo de clave o los dos. Se borra de memoria al soltarlo.
#[derive(Clone, Default)]
pub struct Credentials {
    pub password: Option<Zeroizing<String>>,
    pub keyfile: Option<Zeroizing<Vec<u8>>>,
}

impl Credentials {
    pub fn new(password: Option<String>, keyfile: Option<Vec<u8>>) -> Self {
        Credentials {
            password: password.filter(|p| !p.is_empty()).map(Zeroizing::new),
            keyfile: keyfile.map(Zeroizing::new),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.password.is_none() && self.keyfile.is_none()
    }

    pub fn key(&self) -> Result<DatabaseKey, VaultError> {
        let mut key = DatabaseKey::new();
        if let Some(password) = &self.password {
            key = key.with_password(password);
        }
        if let Some(keyfile) = &self.keyfile {
            key = key
                .with_keyfile(&mut keyfile.as_slice())
                .map_err(|e| VaultError::Unreadable(e.to_string()))?;
        }
        Ok(key)
    }
}

/// Una base abierta. La clave vive en memoria solo mientras está desbloqueada.
pub struct Session {
    pub path: PathBuf,
    pub db: Database,
    credentials: Credentials,
    /// Huella del archivo tal y como estaba al abrirlo o guardarlo: sirve para detectar cambios externos.
    fingerprint: [u8; 32],
}

pub fn fingerprint(bytes: &[u8]) -> [u8; 32] {
    Sha256::digest(bytes).into()
}

fn map_open_error(error: DatabaseOpenError) -> VaultError {
    match error {
        DatabaseOpenError::Key(DatabaseKeyError::IncorrectKey) => VaultError::WrongCredentials,
        // Con una clave incorrecta, el bloque cifrado no pasa la comprobación de integridad.
        DatabaseOpenError::Cryptography(_) => VaultError::WrongCredentials,
        other => VaultError::Unreadable(other.to_string()),
    }
}

impl Session {
    pub fn open(path: &Path, credentials: Credentials) -> Result<Session, VaultError> {
        if credentials.is_empty() {
            return Err(VaultError::WrongCredentials);
        }
        let bytes = fs::read(path).map_err(|e| VaultError::Unreadable(e.to_string()))?;
        let db = Database::parse(&bytes, credentials.key()?).map_err(map_open_error)?;
        Ok(Session { path: path.to_path_buf(), db, credentials, fingerprint: fingerprint(&bytes) })
    }

    /// Crea un archivo nuevo vacío, con la papelera ya preparada, y lo deja abierto.
    pub fn create(path: &Path, name: &str, credentials: Credentials) -> Result<Session, VaultError> {
        if credentials.is_empty() {
            return Err(VaultError::WrongCredentials);
        }
        if path.exists() {
            return Err(VaultError::WriteFailed("ya existe un archivo con ese nombre".into()));
        }
        let mut db = Database::new();
        db.meta.database_name = Some(name.to_string());
        db.meta.generator = Some("Hush".into());
        db.meta.recyclebin_enabled = Some(true);
        db.root_mut().name = name.to_string();
        let bytes = serialize(&db, &credentials)?;
        verify(&bytes, &db, &credentials)?;
        write_atomic(path, &bytes).map_err(|e| VaultError::WriteFailed(e.to_string()))?;
        Session::open(path, credentials)
    }

    pub fn name(&self) -> String {
        if let Some(name) = self.db.meta.database_name.as_ref().filter(|n| !n.is_empty()) {
            return name.clone();
        }
        self.path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default()
    }

    pub fn credentials(&self) -> &Credentials {
        &self.credentials
    }

    /// Si el archivo en disco ya no es el que abrimos (otra app lo ha guardado).
    pub fn changed_on_disk(&self) -> bool {
        match fs::read(&self.path) {
            Ok(bytes) => fingerprint(&bytes) != self.fingerprint,
            Err(_) => false,
        }
    }

    /// Guarda de forma segura: verifica que la copia nueva se abre, comprueba que nadie ha cambiado
    /// el archivo, guarda una copia de la versión anterior y reemplaza el archivo de una vez.
    pub fn save(&mut self, backups: &BackupStore) -> Result<(), VaultError> {
        // Se guarda siempre en KDBX 4.1 (las bases KDBX 3 y 4.0 pasan a 4.1), como KeePassXC.
        self.db.upgrade().map_err(|e| VaultError::WriteFailed(e.to_string()))?;
        let bytes = serialize(&self.db, &self.credentials)?;
        // Nunca escribimos algo que no sepamos volver a abrir.
        verify(&bytes, &self.db, &self.credentials)?;

        let current = fs::read(&self.path).map_err(|e| VaultError::WriteFailed(e.to_string()))?;
        if fingerprint(&current) != self.fingerprint {
            return Err(VaultError::ChangedOnDisk);
        }
        backups.store(&current, &self.path)?;
        write_atomic(&self.path, &bytes).map_err(|e| VaultError::WriteFailed(e.to_string()))?;
        // Se lee de nuevo para confirmar que lo que hay en disco es justo lo verificado.
        let written = fs::read(&self.path).map_err(|e| VaultError::WriteFailed(e.to_string()))?;
        if written != bytes {
            return Err(VaultError::VerificationFailed);
        }
        self.fingerprint = fingerprint(&bytes);
        Ok(())
    }

    /// Vuelve a leer el archivo (por ejemplo, tras guardarlo el móvil) con la misma clave.
    pub fn reload(&mut self) -> Result<(), VaultError> {
        let fresh = Session::open(&self.path, self.credentials.clone())?;
        *self = fresh;
        Ok(())
    }

    /// Cambia la clave con la que se cifrará a partir del próximo guardado.
    pub fn change_credentials(&mut self, credentials: Credentials) {
        self.credentials = credentials;
        self.db.meta.master_key_changed = Some(keepass::db::Times::now());
    }
}

fn serialize(db: &Database, credentials: &Credentials) -> Result<Vec<u8>, VaultError> {
    let mut bytes = Vec::new();
    db.save(&mut bytes, credentials.key()?).map_err(|e| VaultError::WriteFailed(e.to_string()))?;
    Ok(bytes)
}

fn verify(bytes: &[u8], db: &Database, credentials: &Credentials) -> Result<(), VaultError> {
    let reopened = Database::parse(bytes, credentials.key()?).map_err(|_| VaultError::VerificationFailed)?;
    let same = reopened.root().id() == db.root().id()
        && reopened.num_entries() == db.num_entries()
        && reopened.num_groups() == db.num_groups()
        && reopened.num_attachments() == db.num_attachments();
    if same {
        Ok(())
    } else {
        Err(VaultError::VerificationFailed)
    }
}

/// Escribe en un temporal al lado y lo pone en su sitio de una vez: si se corta la luz a mitad,
/// el archivo de antes sigue entero.
pub fn write_atomic(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let dir = path.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or(Path::new("."));
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| "base.kdbx".into());
    let temp = dir.join(format!(".{name}.hush-{}.tmp", uuid::Uuid::new_v4().simple()));
    {
        let mut file = fs::File::create(&temp)?;
        file.write_all(bytes)?;
        file.sync_all()?;
    }
    let result = replace(&temp, path);
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}

#[cfg(windows)]
fn replace(temp: &Path, path: &Path) -> std::io::Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows::core::PCWSTR;
    use windows::Win32::Storage::FileSystem::{MoveFileExW, MOVEFILE_REPLACE_EXISTING, MOVEFILE_WRITE_THROUGH};
    let wide = |p: &Path| p.as_os_str().encode_wide().chain(Some(0)).collect::<Vec<u16>>();
    let (from, to) = (wide(temp), wide(path));
    // MoveFileEx con REPLACE_EXISTING es atómico en el mismo volumen y no deja el archivo a medias.
    unsafe { MoveFileExW(PCWSTR(from.as_ptr()), PCWSTR(to.as_ptr()), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) }
        .map_err(|e| std::io::Error::other(e.message()))
}

#[cfg(not(windows))]
fn replace(temp: &Path, path: &Path) -> std::io::Result<()> {
    fs::rename(temp, path)
}
