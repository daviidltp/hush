//! Copias de la versión anterior de cada base, antes de cada guardado (las 30 últimas por base).

use std::fs;
use std::path::{Path, PathBuf};

use crate::vault::VaultError;

pub struct BackupStore {
    pub directory: PathBuf,
    pub keep: usize,
}

impl BackupStore {
    pub fn new(directory: PathBuf) -> Self {
        BackupStore { directory, keep: 30 }
    }

    pub fn default_store() -> Self {
        BackupStore::new(crate::settings::app_dir().join("Copias"))
    }

    pub fn store(&self, bytes: &[u8], database: &Path) -> Result<(), VaultError> {
        let fail = |e: std::io::Error| VaultError::WriteFailed(format!("no se pudo hacer la copia de seguridad ({e})"));
        fs::create_dir_all(&self.directory).map_err(fail)?;
        let base = base_name(database);
        let stamp = chrono::Local::now().format("%Y-%m-%d %H.%M.%S%.3f");
        let target = self.directory.join(format!("{base} {stamp}.kdbx"));
        crate::vault::write_atomic(&target, bytes).map_err(fail)?;
        self.prune(&base);
        Ok(())
    }

    pub fn backups(&self, database: &Path) -> Vec<PathBuf> {
        let base = base_name(database);
        let mut items: Vec<PathBuf> = fs::read_dir(&self.directory)
            .map(|dir| dir.filter_map(|e| e.ok().map(|e| e.path())).collect())
            .unwrap_or_default();
        items.retain(|p| {
            let name = p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
            name.starts_with(&format!("{base} ")) && name.ends_with(".kdbx")
        });
        items.sort_by(|a, b| b.file_name().cmp(&a.file_name()));
        items
    }

    fn prune(&self, base: &str) {
        for old in self.backups(Path::new(&format!("{base}.kdbx"))).into_iter().skip(self.keep) {
            let _ = fs::remove_file(old);
        }
    }
}

fn base_name(path: &Path) -> String {
    path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_else(|| "Base".into())
}
