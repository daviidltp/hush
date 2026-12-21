//! Pruebas que solo tienen sentido en un Windows de verdad (las corre el CI en windows-latest):
//! el portapapeles sin rastro, el borrado automático y las funciones del sistema del bloqueo.
#![cfg(windows)]

use std::thread::sleep;
use std::time::Duration;

use hush_lib::clipboard::ClipboardGuard;
use windows::core::w;
use windows::Win32::Foundation::HGLOBAL;
use windows::Win32::System::DataExchange::{
    CloseClipboard, GetClipboardData, IsClipboardFormatAvailable, OpenClipboard, RegisterClipboardFormatW,
};
use windows::Win32::System::Memory::{GlobalLock, GlobalUnlock};

const CF_UNICODETEXT: u32 = 13;

/// El portapapeles es uno para todo el equipo: las pruebas que lo usan van de una en una.
static CLIPBOARD: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn read_text() -> Option<String> {
    unsafe {
        OpenClipboard(None).ok()?;
        let text = GetClipboardData(CF_UNICODETEXT).ok().and_then(|handle| {
            let memory = HGLOBAL(handle.0);
            let pointer = GlobalLock(memory) as *const u16;
            if pointer.is_null() {
                return None;
            }
            let mut len = 0;
            while *pointer.add(len) != 0 {
                len += 1;
            }
            let text = String::from_utf16_lossy(std::slice::from_raw_parts(pointer, len));
            let _ = GlobalUnlock(memory);
            Some(text)
        });
        let _ = CloseClipboard();
        text
    }
}

fn has_format(name: windows::core::PCWSTR) -> bool {
    unsafe { IsClipboardFormatAvailable(RegisterClipboardFormatW(name)).is_ok() }
}

#[test]
fn copies_without_history_and_clears_itself() {
    let _turn = CLIPBOARD.lock().unwrap_or_else(|e| e.into_inner());
    let guard = ClipboardGuard::default();
    guard.copy("secreto-de-prueba", 1).unwrap();
    assert_eq!(read_text().as_deref(), Some("secreto-de-prueba"));
    // Windows no lo guarda en Win+V ni lo sube a la nube.
    assert!(has_format(w!("ExcludeClipboardContentFromMonitorProcessing")));
    assert!(has_format(w!("CanIncludeInClipboardHistory")));
    assert!(has_format(w!("CanUploadToCloudClipboard")));

    sleep(Duration::from_millis(1200));
    guard.tick();
    assert_eq!(read_text(), None, "lo copiado debe borrarse al caducar");
}

#[test]
fn never_clears_what_someone_copied_later() {
    let _turn = CLIPBOARD.lock().unwrap_or_else(|e| e.into_inner());
    let guard = ClipboardGuard::default();
    guard.copy("secreto-de-prueba", 1).unwrap();
    // Otra app copia algo después: no hay que tocarlo.
    ClipboardGuard::default().copy("otra cosa", 0).unwrap();
    sleep(Duration::from_millis(1200));
    guard.tick();
    guard.clear_now();
    assert_eq!(read_text().as_deref(), Some("otra cosa"));
    ClipboardGuard::default().copy("", 0).unwrap();
}

#[test]
fn system_signals_for_auto_lock_work() {
    assert!(hush_lib::system::idle_seconds().is_some(), "Windows debe dar el tiempo sin usar el equipo");
    assert!(!hush_lib::system::session_locked(), "la sesión del CI no está bloqueada");
    // Sin Windows Hello configurado (como en el CI) no debe fallar, solo decir que no está.
    let _ = hush_lib::hello::is_available();
}
