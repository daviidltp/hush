# Diseño

- Diseño: usa los tokens de `Sources/Boveda/Theme.swift` en Mac y de `iOS/Hush/Theme.swift` en iPhone. Los tokens de iPhone son una copia de los de Mac. Cambia ambos juntos. iPhone usa SwiftUI y Liquid Glass en iOS 26.
  - Excepción: en Mac, el tema claro usa grises fríos (`fill`/`field` #F0F2F5, bordes #E6E8EC, texto #16181D) y los tokens de la barra lateral (`sidebar*`, `icon*`) son solo de Mac. El iPhone conserva su paleta.
- En la interfaz no se nombran otros gestores de contraseñas.

## Barra lateral (Mac)

- Secciones plegables, en este orden: Categorías (todas, favoritos, tipos de entrada, 2FA… y la papelera al final), Grupos, Etiquetas, Auditoría y Herramientas. La cabecera es pequeña y gris, con el chevron a la izquierda y una línea fina encima. Lo plegado se recuerda.
- Iconos SF Symbols rellenos (`.fill`). Las categorías van en gris (`sidebarIcon`); los grupos, en carpeta azul (`iconBlue`); la auditoría y las herramientas, en color (`iconGreen`, `iconAmber`, `iconRed`, `iconOrange`, `iconPink`). Los `icon*` son solo para iconos, nunca para texto.
- Fondo `sidebar`. La fila elegida es una tarjeta `sidebarSelected` (blanca con sombra mínima en claro) y su texto pasa a `text` en peso medio; el resto va en `textSecondary`.
- Los números van en gris, sin cápsula. Solo las filtradas llevan píldora roja, porque es lo único urgente.
