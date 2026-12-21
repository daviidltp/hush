//! Desbloqueo con Windows Hello (cara, huella o PIN), el equivalente a Touch ID en Mac.
//!
//! La clave de la base se guarda cifrada con AES-256-GCM. La llave de ese cifrado sale de una
//! firma que solo hace la credencial de Windows Hello de este usuario (vive en el TPM y pide
//! verificación cada vez), y el registro entero va además protegido con DPAPI, así que no sirve
//! en otro equipo ni con otro usuario de Windows. Si se borra o cambia el Hello, el registro deja
//! de valer y hay que volver a escribir la contraseña maestra.

use std::fs;
use std::path::{Path, PathBuf};

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Nonce};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use crate::vault::Credentials;

#[derive(Debug, PartialEq)]
pub enum HelloError {
    Unavailable(String),
    Cancelled,
    Invalidated,
    Corrupted,
}

impl std::fmt::Display for HelloError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            HelloError::Unavailable(reason) => write!(f, "Windows Hello no está disponible: {reason}"),
            HelloError::Cancelled => write!(f, "Has cancelado Windows Hello."),
            HelloError::Invalidated => write!(
                f,
                "Ha cambiado Windows Hello en este equipo. Escribe la contraseña maestra para volver a activarlo."
            ),
            HelloError::Corrupted => write!(f, "Los datos de Windows Hello no son válidos. Escribe la contraseña maestra."),
        }
    }
}

#[derive(Serialize, Deserialize)]
struct Record {
    version: u32,
    salt: String,
    nonce: String,
    sealed: String,
    created: String,
}

#[derive(Serialize, Deserialize)]
struct Secret {
    password: Option<String>,
    keyfile: Option<String>,
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(text: &str) -> Option<Vec<u8>> {
    if text.len() % 2 != 0 {
        return None;
    }
    (0..text.len()).step_by(2).map(|i| u8::from_str_radix(text.get(i..i + 2)?, 16).ok()).collect()
}

/// Identificador estable de cada base: la ruta, sin distinguir mayúsculas en Windows.
fn database_key(path: &Path) -> String {
    let text = path.to_string_lossy().into_owned();
    if cfg!(windows) { text.to_lowercase() } else { text }
}

fn directory() -> PathBuf {
    crate::settings::app_dir().join("WindowsHello")
}

fn record_path(path: &Path) -> PathBuf {
    directory().join(format!("{}.json", hex(&Sha256::digest(database_key(path).as_bytes())[..16])))
}

pub fn is_enrolled(path: &Path) -> bool {
    record_path(path).exists()
}

pub fn forget(path: &Path) {
    let _ = fs::remove_file(record_path(path));
}

/// La llave de cifrado: SHA-256 de la firma de Hello junto con la sal y la base.
fn derive_key(signature: &[u8], salt: &[u8], path: &Path) -> Zeroizing<[u8; 32]> {
    let mut hasher = Sha256::new();
    hasher.update(b"hush-windows-hello-v1\0");
    hasher.update(signature);
    hasher.update(salt);
    hasher.update(database_key(path).as_bytes());
    Zeroizing::new(hasher.finalize().into())
}

fn challenge(salt: &[u8]) -> Vec<u8> {
    let mut hasher = Sha256::new();
    hasher.update(b"hush-windows-hello-challenge-v1\0");
    hasher.update(salt);
    hasher.finalize().to_vec()
}

/// Activa Windows Hello para esta base. Pide Hello (para crear la credencial la primera vez y para firmar).
pub fn enroll(path: &Path, credentials: &Credentials) -> Result<(), HelloError> {
    let mut salt = [0u8; 32];
    let mut nonce = [0u8; 12];
    getrandom::fill(&mut salt).map_err(|e| HelloError::Unavailable(e.to_string()))?;
    getrandom::fill(&mut nonce).map_err(|e| HelloError::Unavailable(e.to_string()))?;
    let signature = platform::sign(&challenge(&salt), true)?;
    let key = derive_key(&signature, &salt, path);
    let secret = Zeroizing::new(
        serde_json::to_vec(&Secret {
            password: credentials.password.as_ref().map(|p| p.to_string()),
            keyfile: credentials.keyfile.as_ref().map(|k| hex(k)),
        })
        .map_err(|_| HelloError::Corrupted)?,
    );
    let cipher = Aes256Gcm::new_from_slice(key.as_slice()).map_err(|_| HelloError::Corrupted)?;
    let sealed = cipher.encrypt(Nonce::from_slice(&nonce), secret.as_slice()).map_err(|_| HelloError::Corrupted)?;
    let record = Record {
        version: 1,
        salt: hex(&salt),
        nonce: hex(&nonce),
        sealed: hex(&sealed),
        created: chrono::Utc::now().to_rfc3339(),
    };
    let json = serde_json::to_vec(&record).map_err(|_| HelloError::Corrupted)?;
    let protected = platform::protect(&json)?;
    fs::create_dir_all(directory()).map_err(|e| HelloError::Unavailable(e.to_string()))?;
    crate::vault::write_atomic(&record_path(path), &protected).map_err(|e| HelloError::Unavailable(e.to_string()))
}

/// Pide Windows Hello y devuelve la clave para abrir la base.
pub fn unlock(path: &Path) -> Result<Credentials, HelloError> {
    let protected = fs::read(record_path(path)).map_err(|_| HelloError::Corrupted)?;
    let json = platform::unprotect(&protected).inspect_err(|_| forget(path))?;
    let record: Record = serde_json::from_slice(&json).map_err(|_| HelloError::Corrupted)?;
    let (salt, nonce, sealed) = match (unhex(&record.salt), unhex(&record.nonce), unhex(&record.sealed)) {
        (Some(s), Some(n), Some(c)) if n.len() == 12 => (s, n, c),
        _ => return Err(HelloError::Corrupted),
    };
    let signature = platform::sign(&challenge(&salt), false)?;
    let key = derive_key(&signature, &salt, path);
    let cipher = Aes256Gcm::new_from_slice(key.as_slice()).map_err(|_| HelloError::Corrupted)?;
    let plain = match cipher.decrypt(Nonce::from_slice(&nonce), sealed.as_slice()) {
        Ok(p) => Zeroizing::new(p),
        Err(_) => {
            // La credencial de Hello ya no es la misma con la que se activó.
            forget(path);
            return Err(HelloError::Invalidated);
        }
    };
    let secret: Secret = serde_json::from_slice(&plain).map_err(|_| HelloError::Corrupted)?;
    Ok(Credentials::new(secret.password, secret.keyfile.as_deref().and_then(unhex)))
}

pub fn is_available() -> bool {
    platform::is_available()
}

#[cfg(windows)]
mod platform {
    use super::HelloError;
    use windows::core::HSTRING;
    use windows::Security::Credentials::{KeyCredentialCreationOption, KeyCredentialManager, KeyCredentialStatus};
    use windows::Security::Cryptography::CryptographicBuffer;
    use windows::Win32::Foundation::{HLOCAL, LocalFree};
    use windows::Win32::Security::Cryptography::{
        CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };
    use windows::Win32::System::WinRT::{RoInitialize, RO_INIT_MULTITHREADED};

    /// Nombre de la credencial de Hello de Hush en este usuario.
    fn account() -> HSTRING {
        HSTRING::from("Hush")
    }

    fn init() {
        // Cada hilo que usa WinRT necesita su apartamento; si ya lo tiene, no pasa nada.
        unsafe {
            let _ = RoInitialize(RO_INIT_MULTITHREADED);
        }
    }

    pub fn is_available() -> bool {
        init();
        KeyCredentialManager::IsSupportedAsync().and_then(|op| op.get()).unwrap_or(false)
    }

    fn status_error(status: KeyCredentialStatus) -> HelloError {
        match status {
            KeyCredentialStatus::UserCanceled => HelloError::Cancelled,
            KeyCredentialStatus::NotFound => HelloError::Invalidated,
            KeyCredentialStatus::UserPrefersPassword => HelloError::Cancelled,
            KeyCredentialStatus::SecurityDeviceLocked => {
                HelloError::Unavailable("demasiados intentos fallidos. Escribe la contraseña.".into())
            }
            _ => HelloError::Unavailable(format!("error {}", status.0)),
        }
    }

    pub fn sign(challenge: &[u8], create: bool) -> Result<Vec<u8>, HelloError> {
        init();
        if !is_available() {
            return Err(HelloError::Unavailable("configura Windows Hello en Configuración → Cuentas → Opciones de inicio de sesión".into()));
        }
        let _focus = crate::system::bring_hello_prompt_forward();
        let result = if create {
            KeyCredentialManager::RequestCreateAsync(&account(), KeyCredentialCreationOption::FailIfExists)
                .and_then(|op| op.get())
                .map_err(|e| HelloError::Unavailable(e.message()))?
        } else {
            KeyCredentialManager::OpenAsync(&account()).and_then(|op| op.get()).map_err(|e| HelloError::Unavailable(e.message()))?
        };
        let mut status = result.Status().map_err(|e| HelloError::Unavailable(e.message()))?;
        let mut result = result;
        if create && status == KeyCredentialStatus::CredentialAlreadyExists {
            result = KeyCredentialManager::OpenAsync(&account()).and_then(|op| op.get()).map_err(|e| HelloError::Unavailable(e.message()))?;
            status = result.Status().map_err(|e| HelloError::Unavailable(e.message()))?;
        }
        if status != KeyCredentialStatus::Success {
            return Err(status_error(status));
        }
        let credential = result.Credential().map_err(|e| HelloError::Unavailable(e.message()))?;
        let buffer = CryptographicBuffer::CreateFromByteArray(challenge).map_err(|e| HelloError::Unavailable(e.message()))?;
        // La firma RSA de Hello es determinista: el mismo reto da siempre la misma firma.
        let signed = credential.RequestSignAsync(&buffer).and_then(|op| op.get()).map_err(|e| HelloError::Unavailable(e.message()))?;
        let status = signed.Status().map_err(|e| HelloError::Unavailable(e.message()))?;
        if status != KeyCredentialStatus::Success {
            return Err(status_error(status));
        }
        let signature = signed.Result().map_err(|e| HelloError::Unavailable(e.message()))?;
        let mut bytes = windows::core::Array::<u8>::new();
        CryptographicBuffer::CopyToByteArray(&signature, &mut bytes).map_err(|e| HelloError::Unavailable(e.message()))?;
        Ok(bytes.to_vec())
    }

    fn dpapi(data: &[u8], protect: bool) -> Result<Vec<u8>, HelloError> {
        let input = CRYPT_INTEGER_BLOB { cbData: data.len() as u32, pbData: data.as_ptr() as *mut u8 };
        let mut output = CRYPT_INTEGER_BLOB::default();
        let entropy_bytes = b"hush-windows-hello-v1".to_vec();
        let entropy = CRYPT_INTEGER_BLOB { cbData: entropy_bytes.len() as u32, pbData: entropy_bytes.as_ptr() as *mut u8 };
        unsafe {
            let result = if protect {
                CryptProtectData(&input, None, Some(&entropy), None, None, CRYPTPROTECT_UI_FORBIDDEN, &mut output)
            } else {
                CryptUnprotectData(&input, None, Some(&entropy), None, None, CRYPTPROTECT_UI_FORBIDDEN, &mut output)
            };
            result.map_err(|_| if protect { HelloError::Unavailable("DPAPI".into()) } else { HelloError::Invalidated })?;
            let bytes = std::slice::from_raw_parts(output.pbData, output.cbData as usize).to_vec();
            let _ = LocalFree(Some(HLOCAL(output.pbData as _)));
            Ok(bytes)
        }
    }

    pub fn protect(data: &[u8]) -> Result<Vec<u8>, HelloError> {
        dpapi(data, true)
    }

    pub fn unprotect(data: &[u8]) -> Result<Vec<u8>, HelloError> {
        dpapi(data, false)
    }
}

#[cfg(not(windows))]
mod platform {
    use super::HelloError;

    pub fn is_available() -> bool {
        false
    }

    pub fn sign(_challenge: &[u8], _create: bool) -> Result<Vec<u8>, HelloError> {
        Err(HelloError::Unavailable("solo existe en Windows".into()))
    }

    pub fn protect(_data: &[u8]) -> Result<Vec<u8>, HelloError> {
        Err(HelloError::Unavailable("solo existe en Windows".into()))
    }

    pub fn unprotect(_data: &[u8]) -> Result<Vec<u8>, HelloError> {
        Err(HelloError::Unavailable("solo existe en Windows".into()))
    }
}

#[cfg(all(test, windows))]
mod tests {
    #[test]
    fn dpapi_round_trip() {
        let sealed = super::platform::protect(b"registro de prueba").unwrap();
        assert_ne!(sealed, b"registro de prueba");
        assert_eq!(super::platform::unprotect(&sealed).unwrap(), b"registro de prueba");
    }
}
