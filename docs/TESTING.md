# Pruebas

- Tests: `swift test`. Incluyen comprobaciones contra `keepassxc-cli` (KeePassXC instalado).
- Crea una base con una contraseña desechable para la interfaz (por ejemplo `/Volumes/SSD/Proyectos/Hush/.demo-boveda/Demo.kdbx`, con la contraseña en `/Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt`, en `.demo-boveda/`, que git ignora), lanzando la versión debug con `open -g -n --env BOVEDA_TEST_PASSWORD="$(cat /Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt)" build/Hush.app`. Nunca con una base real.
- En iPhone, genera primero el proyecto con XcodeGen y ejecuta `xcodebuild test -scheme Hush` en el simulador. Para probar la interfaz con la base demo, cópiala a «En mi iPhone» y usa `--launch-args -HushTestPassword "$(cat /Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt)"` solo en debug.
- Windows: `cargo test --manifest-path windows/src-tauri/Cargo.toml` y `swift test --filter WindowsCompatTests` para la compatibilidad con el Mac. El CI de Windows compila, prueba y saca capturas en un Windows real (ver [su guía](../windows/README.md)).

## Relleno de agentes con extensión

Ejecuta `swift test --filter AgentTabsTests` y `node --test Tests/Extension/agent-fill.test.js`. Para la prueba manual usa una base desechable y un perfil de prueba con la extensión emparejada y actualizada.

1. Abre un formulario de prueba y déjalo vacío. Llama a `hush_fill` con la entrada de prueba y el motivo. Comprueba que devuelve `filled: false` y que el formulario sigue vacío.
2. Abre la URL de `open` en una pestaña normal nueva y navega en ella al mismo formulario. Repite la llamada con el mismo identificador de entrada y el `tab` devuelto. Comprueba que solo se rellena la segunda pestaña.
3. Con confirmación obligatoria, recarga la segunda pestaña mientras se pide permiso. Al aprobar, ambas deben seguir vacías. Repite con el formulario en un iframe y recarga únicamente ese marco.
4. Prueba otra web, una reserva caducada y la misma marca en dos pestañas normales. En todos los casos Hush debe dejar los formularios vacíos.
