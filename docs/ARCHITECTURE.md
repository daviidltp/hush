# Arquitectura

- La app para Mac usa Swift y SwiftUI como paquete SPM. Consulta la [compilación y firma](../README.md#build).
- `Sources/BovedaCore`: lógica (abrir/guardar, árbol, 2FA, generador, Touch ID). `Sources/Boveda`: interfaz.
- Agentes: `Sources/HushAgent` es el servidor MCP (`hush-agent` dentro de la app) y solo reenvía peticiones a la app por un socket local. `Boveda/AgentBridge.swift` comprueba quién llama y pide permiso; `BovedaCore/AgentAccess.swift` decide qué ve un agente (la marca de privado va en los datos propios de la entrada o del grupo, `Hush_SinAgentes`). Los agentes nunca reciben contraseñas: `hush_fill` hace que `BrowserBridge` mande a la extensión un mensaje `push: "agent-fill"`, y la extensión rellena la pestaña de esa web con el «fill» normal (que comprueba la web) y solo contesta si ha rellenado.
- Formato KDBX: copia local de KDBXKit en `Vendor/KDBXKit` con un parche de fechas (ver [parche de fechas](../Vendor/KDBXKit/PARCHE-BOVEDA.md)). No actualizarla sin repetir el parche y los tests.
- El proyecto iOS se genera con `cd iOS && xcodegen generate` a partir de `project.yml`. `Hush.xcodeproj` queda fuera de Git. Comparte `BovedaCore` con el Mac, y el grupo `group.com.david.hush` comparte bases y Face ID con la extensión `iOS/HushAutoFill`.
