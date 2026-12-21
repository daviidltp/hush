# Hush para Windows

App de escritorio para Windows 10 y 11 que abre, edita y guarda las mismas bases KDBX que Hush para Mac e iPhone, con su mismo diseño.

- `src-tauri/`: núcleo en Rust con Tauri 2. Abre y guarda KDBX con una copia de `keepass-rs` en `vendor/keepass` (parches en [PARCHE-HUSH.md](vendor/keepass/PARCHE-HUSH.md): no la actualices sin repetirlos ni pasar las pruebas).
- `src/`: interfaz en Svelte 5. Los textos se traducen con los mismos archivos que el Mac (`Resources/i18n`) y, para lo que solo existe en Windows, con `src/i18n/<idioma>.json`.

## Compilar y probar

Requiere Node 22 y Rust estable. En Windows, además, WebView2 (viene con Windows 11) y las herramientas de compilación de C++ de Visual Studio.

```sh
cd windows
npm ci
npx tauri dev                    # versión de pruebas con recarga en caliente
npx tauri build                  # instaladores NSIS y MSI en src-tauri/target/release/bundle
cargo test --manifest-path src-tauri/Cargo.toml
```

`npx tauri dev` también funciona en el Mac para trabajar la interfaz; Windows Hello, el portapapeles sin rastro y el bloqueo al bloquear Windows solo funcionan en Windows.

Para probar sin teclear, la versión de pruebas abre sola la base de `HUSH_TEST_VAULT` con la contraseña de `HUSH_TEST_PASSWORD`, y guarda ajustes y copias en `HUSH_DATA_DIR`. Las tres variables se ignoran en la versión final. Usa siempre una base demo, nunca una real.

El CI (`.github/workflows/windows.yml`) lo compila y prueba en un Windows de verdad, abre la base `Tests/BovedaCoreTests/Fixtures/hush-mac.kdbx`, la usa con el teclado y deja capturas e instaladores como artefactos. No publica nada.

Compatibilidad con el Mac: `cargo test` abre y edita la base escrita por el Mac, y `swift test --filter WindowsCompatTests` comprueba que el Mac abre las escritas por Windows (`Fixtures/hush-windows.kdbx` y `hush-mac-edited-on-windows.kdbx`). Para rehacerlas, `HUSH_WRITE_FIXTURE=1` en las dos pruebas.

## Seguridad

- La contraseña maestra y los secretos nunca llegan a la interfaz salvo cuando pides verlos. Copiar se hace desde Rust.
- Guardar es como en el Mac: comprueba que el archivo nuevo se abre igual, no sobrescribe si otro dispositivo cambió la base (la recarga antes de cada cambio), guarda una copia de seguridad (30 por base, en `%APPDATA%\Hush\Copias`) y escribe de forma atómica. Si algo falla, deja una copia en `%APPDATA%\Hush\Sin guardar`. Guarda siempre en KDBX 4.1.
- Windows Hello: al activarlo, Hush crea una clave de Windows Hello para la base y cifra con ella la contraseña maestra (AES-256-GCM, con una clave que sale de una firma de Windows Hello que solo se puede pedir con tu cara, huella o PIN). El resultado se guarda además protegido por Windows (DPAPI) en `%APPDATA%\Hush\WindowsHello`. Si cambias la contraseña maestra o Windows Hello, se desactiva y hay que activarlo con la contraseña.
- Portapapeles: lo copiado no entra en el historial de Windows (Win+V) ni en el portapapeles en la nube, y se borra a los segundos elegidos si nadie ha copiado otra cosa.
- Se bloquea tras los minutos sin usar el PC elegidos, al bloquear Windows, al suspender el equipo y al cerrar la ventana.

## Aún no está en Windows

Extensión del navegador, agentes (MCP), crear claves de acceso, comprobar filtraciones, importar y exportar, y actualizaciones automáticas.
