# Pruebas

- Tests: `swift test`. Incluyen comprobaciones contra `keepassxc-cli` (KeePassXC instalado).
- Crea una base con una contraseña desechable para la interfaz (por ejemplo `/Volumes/SSD/Proyectos/Hush/.demo-boveda/Demo.kdbx`, con la contraseña en `/Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt`, en `.demo-boveda/`, que git ignora), lanzando la versión debug con `open -g -n --env BOVEDA_TEST_PASSWORD="$(cat /Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt)" build/Hush.app`. Nunca con una base real.
- En iPhone, genera primero el proyecto con XcodeGen y ejecuta `xcodebuild test -scheme Hush` en el simulador. Para probar la interfaz con la base demo, cópiala a «En mi iPhone» y usa `--launch-args -HushTestPassword "$(cat /Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt)"` solo en debug.
- Windows: `cargo test --manifest-path windows/src-tauri/Cargo.toml` y `swift test --filter WindowsCompatTests` para la compatibilidad con el Mac. El CI de Windows compila, prueba y saca capturas en un Windows real (ver [su guía](../windows/README.md)).

## Relleno de agentes en Ardia

Ejecuta `swift test --filter 'BrowseFillTests|CardFillTests'`. Para la prueba manual abre una Ardia oculta y vacía, con la misma `ARDIA_DATA_DIR` al llamar a `ardia`. Hush la encuentra aunque haya otra abierta:

`open -g -n --env ARDIA_BACKGROUND=1 --env ARDIA_TELEMETRY=0 --env ARDIA_DATA_DIR="$HOME/.hush-prueba" /Applications/Ardia.app`

Abre el formulario con `ardia browse open`, saca su `tab-…` con `ardia browse tab list` y llama a `hush_fill`. Prueba un formulario normal, uno en un iframe de otro subdominio, uno en dos pasos y otra web, que debe quedar vacía. Repítelo con `browse`. La extensión se carga con `ardia browse cdp Extensions.loadUnpacked '{"path":"…/Extension/chromium"}' --target browser` y necesita el manifiesto de mensajería nativa en `Chromium/NativeMessagingHosts` de esa carpeta. Al acabar, cierra esa Ardia y borra su carpeta.

## Relleno de agentes con extensión

Ejecuta `swift test --filter AgentTabsTests` y `node --test Tests/Extension/agent-fill.test.js`. Para la prueba manual usa una base desechable y un perfil de prueba con la extensión emparejada y actualizada.

1. Abre un formulario de prueba y déjalo vacío. Llama a `hush_fill` con la entrada de prueba y el motivo. Comprueba que devuelve `filled: false` y que el formulario sigue vacío.
2. Abre la URL de `open` en una pestaña normal nueva y navega en ella al mismo formulario. Repite la llamada con el mismo identificador de entrada y el `tab` devuelto. Comprueba que solo se rellena la segunda pestaña.
3. Con confirmación obligatoria, recarga la segunda pestaña mientras se pide permiso. Al aprobar, ambas deben seguir vacías. Repite con el formulario en un iframe y recarga únicamente ese marco.
4. Prueba otra web, una reserva caducada y la misma marca en dos pestañas normales. En todos los casos Hush debe dejar los formularios vacíos.
