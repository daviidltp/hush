//! Lo que Hush necesita saber del sistema para bloquearse solo: cuánto llevas sin tocar el
//! ordenador y si Windows está bloqueado.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

/// Segundos desde la última tecla o movimiento de ratón en todo el sistema (None si no se sabe).
#[cfg(windows)]
pub fn idle_seconds() -> Option<u64> {
    use windows::Win32::System::SystemInformation::GetTickCount;
    use windows::Win32::UI::Input::KeyboardAndMouse::{GetLastInputInfo, LASTINPUTINFO};
    let mut info = LASTINPUTINFO { cbSize: std::mem::size_of::<LASTINPUTINFO>() as u32, dwTime: 0 };
    unsafe {
        if !GetLastInputInfo(&mut info).as_bool() {
            return None;
        }
        Some((GetTickCount().wrapping_sub(info.dwTime) / 1000) as u64)
    }
}

#[cfg(not(windows))]
pub fn idle_seconds() -> Option<u64> {
    None
}

/// Si la sesión de Windows está bloqueada (Win+L, salvapantallas con contraseña…).
#[cfg(windows)]
pub fn session_locked() -> bool {
    use windows::Win32::System::RemoteDesktop::{
        WTSFreeMemory, WTSQuerySessionInformationW, WTSSessionInfoEx, WTSINFOEXW, WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION,
    };
    const WTS_SESSIONSTATE_LOCK: i32 = 0;
    unsafe {
        let mut buffer = windows::core::PWSTR::null();
        let mut bytes = 0u32;
        if WTSQuerySessionInformationW(Some(WTS_CURRENT_SERVER_HANDLE), WTS_CURRENT_SESSION, WTSSessionInfoEx, &mut buffer, &mut bytes).is_err()
            || buffer.is_null()
        {
            return false;
        }
        let info = &*(buffer.0 as *const WTSINFOEXW);
        let locked = info.Level == 1 && info.Data.WTSInfoExLevel1.SessionFlags == WTS_SESSIONSTATE_LOCK;
        WTSFreeMemory(buffer.0 as _);
        locked
    }
}

#[cfg(not(windows))]
pub fn session_locked() -> bool {
    false
}

/// Mientras vive, trae al frente la ventana de Windows Hello, que en apps de escritorio a veces
/// se abre detrás de la nuestra.
pub struct FocusGuard(Arc<AtomicBool>);

impl Drop for FocusGuard {
    fn drop(&mut self) {
        self.0.store(true, Ordering::Relaxed);
    }
}

pub fn bring_hello_prompt_forward() -> FocusGuard {
    let stop = Arc::new(AtomicBool::new(false));
    #[cfg(windows)]
    {
        let stop = stop.clone();
        std::thread::spawn(move || {
            use windows::core::w;
            use windows::Win32::UI::WindowsAndMessaging::{FindWindowW, SetForegroundWindow};
            for _ in 0..100 {
                if stop.load(Ordering::Relaxed) {
                    return;
                }
                if let Ok(window) = unsafe { FindWindowW(w!("Credential Dialog Xaml Host"), None) } {
                    if !window.is_invalid() {
                        unsafe {
                            let _ = SetForegroundWindow(window);
                        }
                        return;
                    }
                }
                std::thread::sleep(std::time::Duration::from_millis(100));
            }
        });
    }
    FocusGuard(stop)
}
