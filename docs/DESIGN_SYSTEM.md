# Diseño

- Diseño: usa los tokens de `Sources/Boveda/Theme.swift` en Mac y de `iOS/Hush/Theme.swift` en iPhone. Los tokens de iPhone son una copia de los de Mac. Cambia ambos juntos. iPhone usa SwiftUI y Liquid Glass en iOS 26.
- En la interfaz no se nombran otros gestores de contraseñas.
- Ajustes del Mac: barra lateral con buscador y página con tarjetas, sin `Form` nativo. Monta cada sección con las piezas de `Sources/Boveda/SettingsKit.swift` (`SettingsPage`, `SettingsSection`, `SettingsRow`, `SettingsToggle`, `SettingsMenu`). Para un desplegable usa `SettingsMenu`, no `Picker`: el menú nativo pinta un botón de color que desentona.
- Logos de agentes (Claude, OpenAI, Gemini): vienen de Simple Icons (CC0) y están en `Resources/Assets.xcassets` como plantilla. Úsalos solo para decir con qué agente se conecta Hush.
