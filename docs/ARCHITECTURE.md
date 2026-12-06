# Arquitectura

- La app para Mac usa Swift y SwiftUI como paquete SPM. Consulta la [compilación y firma](../README.md#build).
- `Sources/BovedaCore`: lógica (abrir/guardar, árbol, 2FA, generador, Touch ID). `Sources/Boveda`: interfaz.
- Formato KDBX: copia local de KDBXKit en `Vendor/KDBXKit` con un parche de fechas (ver [parche de fechas](../Vendor/KDBXKit/PARCHE-BOVEDA.md)). No actualizarla sin repetir el parche y los tests.
- El proyecto iOS se genera con `cd iOS && xcodegen generate` a partir de `project.yml`. `Hush.xcodeproj` queda fuera de Git. Comparte `BovedaCore` con el Mac, y el grupo `group.com.david.hush` comparte bases y Face ID con la extensión `iOS/HushAutoFill`.
- Guardar en el iPhone (iOS 26.2 o posterior): al entrar o registrarte, iOS pregunta dónde guardar la contraseña. Si eliges Hush, la extensión abre la base y decide con `SaveLogin`, igual que el Mac: no hace nada si ya está, ofrece actualizar si cambió y ofrece guardar si es nueva. Lo que rellena Hush no lo vuelve a preguntar iOS.
