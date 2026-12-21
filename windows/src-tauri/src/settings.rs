//! Ajustes y bases recientes, en %APPDATA%\Hush\ajustes.json. Nunca se guarda aquí nada secreto.

use std::fs;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};

pub fn app_dir() -> PathBuf {
    if let Ok(dir) = std::env::var("HUSH_DATA_DIR") {
        if cfg!(debug_assertions) || cfg!(test) {
            return PathBuf::from(dir);
        }
    }
    dirs::data_dir().unwrap_or_else(std::env::temp_dir).join("Hush")
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    pub recents: Vec<String>,
    /// Minutos sin usar el ordenador antes de bloquear (0 = nunca).
    pub auto_lock_minutes: u32,
    /// Segundos hasta borrar del portapapeles lo copiado (0 = nunca).
    pub clipboard_seconds: u32,
    /// Bloquear al bloquear Windows o suspender el equipo.
    pub lock_on_session_lock: bool,
    /// "system", "light" o "dark".
    pub appearance: String,
    pub hide_usernames: bool,
    pub collapsed_sections: Vec<String>,
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            recents: Vec::new(),
            auto_lock_minutes: 5,
            clipboard_seconds: 30,
            lock_on_session_lock: true,
            appearance: "system".into(),
            hide_usernames: false,
            collapsed_sections: Vec::new(),
        }
    }
}

impl Settings {
    fn path() -> PathBuf {
        app_dir().join("ajustes.json")
    }

    pub fn load() -> Settings {
        fs::read(Self::path())
            .ok()
            .and_then(|bytes| serde_json::from_slice(&bytes).ok())
            .unwrap_or_default()
    }

    pub fn save(&self) {
        let path = Self::path();
        if let Some(dir) = path.parent() {
            let _ = fs::create_dir_all(dir);
        }
        if let Ok(bytes) = serde_json::to_vec_pretty(self) {
            let _ = crate::vault::write_atomic(&path, &bytes);
        }
    }

    pub fn remember(&mut self, path: &str) {
        self.recents.retain(|p| !same_path(p, path));
        self.recents.insert(0, path.to_string());
        self.recents.truncate(10);
    }

    pub fn forget(&mut self, path: &str) {
        self.recents.retain(|p| !same_path(p, path));
    }
}

/// En Windows las rutas no distinguen mayúsculas.
pub fn same_path(a: &str, b: &str) -> bool {
    if cfg!(windows) {
        a.eq_ignore_ascii_case(b)
    } else {
        a == b
    }
}
