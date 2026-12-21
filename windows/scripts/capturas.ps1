# Abre la versión de pruebas de Hush en un Windows de verdad, la usa con el teclado y saca capturas.
# La usa el CI (windows.yml). Uso: pwsh scripts/capturas.ps1 <hush.exe> <base.kdbx> <contraseña> <carpeta>
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $Vault,
    [Parameter(Mandatory)] [string] $Password,
    [Parameter(Mandatory)] [string] $Out
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Ventana {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    // Windows solo deja pasar al frente con un clic de verdad: se hace en la barra del título.
    public static void Focus(IntPtr hWnd) {
        RECT r; GetWindowRect(hWnd, out r);
        SetCursorPos((r.Left + r.Right) / 2, r.Top + 12);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }
}
"@
New-Item -ItemType Directory -Force -Path $Out | Out-Null

function Shot([string] $name) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $bitmap.Save((Join-Path $Out "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose(); $bitmap.Dispose()
    Write-Host "Captura: $name"
}

function Start-Hush {
    $process = Start-Process -FilePath $Exe -PassThru
    Start-Sleep -Seconds 12
    if ($process.HasExited) { throw "Hush se ha cerrado al abrir (código $($process.ExitCode))" }
    $process.Refresh()
    [Ventana]::Focus($process.MainWindowHandle)
    Start-Sleep -Seconds 1
    return $process
}

function Keys([string] $keys, [int] $wait = 2) {
    [System.Windows.Forms.SendKeys]::SendWait($keys)
    Start-Sleep -Seconds $wait
}

# Ajustes y copias en una carpeta aparte: no toca nada del equipo.
$env:HUSH_DATA_DIR = Join-Path $env:RUNNER_TEMP "hush-datos"

# 1. Primera vez: pantalla de bienvenida.
$hush = Start-Hush
Shot "1-bienvenida"
Stop-Process -Id $hush.Id -Force
Start-Sleep -Seconds 2

# 2. Base escrita por Hush para Mac, abierta en Windows.
$env:HUSH_TEST_VAULT = $Vault
$env:HUSH_TEST_PASSWORD = $Password
$hush = Start-Hush
Shot "2-base-abierta"

# 3. Búsqueda.
Keys "^f"
Keys "git"
Shot "3-busqueda"
Keys "{ESC}"

# 4. Bloquear con Ctrl+L.
Keys "^l"
Shot "4-bloqueada"

# 5. Contraseña incorrecta: avisa y no abre.
Keys "incorrecta{ENTER}" 3
Shot "5-contrasena-incorrecta"

# 6. Contraseña buena: vuelve a abrir.
Keys "^a{BACKSPACE}"
$escaped = ($Password -replace '([+^%~(){}\[\]])', '{$1}')
Keys "$escaped{ENTER}" 4
Shot "6-desbloqueada"

if ($hush.HasExited) { throw "Hush se ha cerrado durante la prueba" }
Stop-Process -Id $hush.Id -Force
