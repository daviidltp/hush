//! Copiar al portapapeles sin dejar rastro: en Windows lo copiado no entra en el historial del
//! portapapeles (Win+V) ni se sube a la nube, y se borra a los segundos elegidos si sigue ahí.

use std::sync::Mutex;
use std::time::{Duration, Instant};

#[derive(Default)]
pub struct ClipboardGuard {
    /// Marca de lo último que copiamos: el número de secuencia en Windows, una huella en el resto.
    ours: Mutex<Option<(u64, Instant)>>,
}

impl ClipboardGuard {
    pub fn copy(&self, text: &str, clear_after: u32) -> Result<(), String> {
        let mark = platform::set(text)?;
        let deadline = Instant::now() + Duration::from_secs(if clear_after == 0 { u64::MAX / 4 } else { clear_after as u64 });
        *self.ours.lock().unwrap() = Some((mark, deadline));
        Ok(())
    }

    /// Lo llama el vigilante cada segundo: borra lo nuestro cuando caduca.
    pub fn tick(&self) {
        let mut ours = self.ours.lock().unwrap();
        if let Some((mark, deadline)) = *ours {
            if Instant::now() >= deadline {
                platform::clear_if(mark);
                *ours = None;
            }
        }
    }

    /// Al bloquear: borra lo que pusimos nosotros, si nadie lo ha cambiado después.
    pub fn clear_now(&self) {
        if let Some((mark, _)) = self.ours.lock().unwrap().take() {
            platform::clear_if(mark);
        }
    }
}

#[cfg(windows)]
mod platform {
    use windows::core::w;
    use windows::Win32::Foundation::{HANDLE, HGLOBAL};
    use windows::Win32::System::DataExchange::{
        CloseClipboard, EmptyClipboard, GetClipboardSequenceNumber, OpenClipboard, RegisterClipboardFormatW, SetClipboardData,
    };
    use windows::Win32::System::Memory::{GlobalAlloc, GlobalLock, GlobalUnlock, GMEM_MOVEABLE};

    const CF_UNICODETEXT: u32 = 13;

    unsafe fn put(format: u32, bytes: &[u8]) -> Result<(), String> {
        let handle: HGLOBAL = GlobalAlloc(GMEM_MOVEABLE, bytes.len().max(1)).map_err(|e| e.message())?;
        let target = GlobalLock(handle) as *mut u8;
        if target.is_null() {
            return Err("sin memoria para el portapapeles".into());
        }
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), target, bytes.len());
        let _ = GlobalUnlock(handle);
        // El portapapeles pasa a ser dueño de la memoria.
        SetClipboardData(format, Some(HANDLE(handle.0))).map(|_| ()).map_err(|e| e.message())
    }

    fn open() -> Result<(), String> {
        // Otro programa puede tenerlo abierto un instante: se reintenta un poco.
        for _ in 0..10 {
            if unsafe { OpenClipboard(None) }.is_ok() {
                return Ok(());
            }
            std::thread::sleep(std::time::Duration::from_millis(15));
        }
        Err("el portapapeles está ocupado por otra app".into())
    }

    pub fn set(text: &str) -> Result<u64, String> {
        open()?;
        let result = unsafe {
            (|| -> Result<(), String> {
                EmptyClipboard().map_err(|e| e.message())?;
                let wide: Vec<u16> = text.encode_utf16().chain(Some(0)).collect();
                let bytes = std::slice::from_raw_parts(wide.as_ptr() as *const u8, wide.len() * 2);
                put(CF_UNICODETEXT, bytes)?;
                let zero = 0u32.to_le_bytes();
                // Formatos que Windows respeta para no guardar el contenido en Win+V ni en la nube.
                put(RegisterClipboardFormatW(w!("ExcludeClipboardContentFromMonitorProcessing")), &zero)?;
                put(RegisterClipboardFormatW(w!("CanIncludeInClipboardHistory")), &zero)?;
                put(RegisterClipboardFormatW(w!("CanUploadToCloudClipboard")), &zero)?;
                Ok(())
            })()
        };
        unsafe {
            let _ = CloseClipboard();
        }
        result?;
        Ok(unsafe { GetClipboardSequenceNumber() } as u64)
    }

    pub fn clear_if(mark: u64) {
        if unsafe { GetClipboardSequenceNumber() } as u64 != mark {
            return; // alguien ha copiado otra cosa después: no la tocamos
        }
        if open().is_ok() {
            unsafe {
                let _ = EmptyClipboard();
                let _ = CloseClipboard();
            }
        }
    }
}

#[cfg(not(windows))]
mod platform {
    use sha2::{Digest, Sha256};

    fn mark(text: &str) -> u64 {
        let digest = Sha256::digest(text.as_bytes());
        u64::from_le_bytes(digest[..8].try_into().unwrap())
    }

    pub fn set(text: &str) -> Result<u64, String> {
        let mut clipboard = arboard::Clipboard::new().map_err(|e| e.to_string())?;
        clipboard.set_text(text.to_string()).map_err(|e| e.to_string())?;
        Ok(mark(text))
    }

    pub fn clear_if(ours: u64) {
        if let Ok(mut clipboard) = arboard::Clipboard::new() {
            if clipboard.get_text().map(|t| mark(&t) == ours).unwrap_or(false) {
                let _ = clipboard.clear();
            }
        }
    }
}
