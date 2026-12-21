# Pruebas

- Tests: `swift test`. Incluyen comprobaciones contra `keepassxc-cli` (KeePassXC instalado).
- Crea una base con una contraseña desechable para la interfaz (por ejemplo `/Volumes/SSD/Proyectos/Hush/.demo-boveda/Demo.kdbx`, con la contraseña en `/Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt`, en `.demo-boveda/`, que git ignora), lanzando la versión debug con `open -g -n --env BOVEDA_TEST_PASSWORD="$(cat /Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt)" build/Hush.app`. Nunca con una base real.
- En iPhone, genera primero el proyecto con XcodeGen y ejecuta `xcodebuild test -scheme Hush` en el simulador. Para probar la interfaz con la base demo, cópiala a «En mi iPhone» y usa `--launch-args -HushTestPassword "$(cat /Volumes/SSD/Proyectos/Hush/.demo-boveda/password.txt)"` solo en debug.
- Windows: `cargo test --manifest-path windows/src-tauri/Cargo.toml` y `swift test --filter WindowsCompatTests` para la compatibilidad con el Mac. El CI de Windows compila, prueba y saca capturas en un Windows real (ver [su guía](../windows/README.md)).
