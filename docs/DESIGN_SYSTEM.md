# Diseño

- Diseño: usa los tokens de `Sources/Boveda/Theme.swift` en Mac y de `iOS/Hush/Theme.swift` en iPhone. Los tokens de iPhone son una copia de los de Mac. Cambia ambos juntos. iPhone usa SwiftUI y Liquid Glass en iOS 26.
  - Los dos usan en claro grises fríos (bordes #E6E8EC, texto #16181D) y los mismos `icon*`. Excepciones: los tokens `sidebar*` son solo de Mac; en iPhone el fondo claro es gris (#F2F3F6) con tarjetas blancas, el oscuro sigue la paleta de Budky móvil (fondo negro, tarjetas #121212) y hay un `iconPurple` más para la auditoría.
- En la interfaz no se nombran otros gestores de contraseñas.
- Ajustes del Mac: barra lateral con buscador y página con tarjetas, sin `Form` nativo. Monta cada sección con las piezas de `Sources/Boveda/SettingsKit.swift` (`SettingsPage`, `SettingsSection`, `SettingsRow`, `SettingsToggle`, `SettingsMenu`). Para un desplegable usa `SettingsMenu`, no `Picker`: el menú nativo pinta un botón de color que desentona.
- Logos de agentes (Claude, OpenAI, Gemini): vienen de Simple Icons (CC0) y están en `Resources/Assets.xcassets` como plantilla. Úsalos solo para decir con qué agente se conecta Hush.

## Barra lateral (Mac)

- Secciones plegables, en este orden: Categorías (todas, favoritos, tipos de entrada, 2FA… y la papelera al final), Grupos, Etiquetas, Auditoría y Herramientas. La cabecera es pequeña y gris, con el chevron a la izquierda y una línea fina encima. Lo plegado se recuerda.
- Iconos SF Symbols rellenos (`.fill`). Las categorías van en gris (`sidebarIcon`); los grupos, en carpeta azul (`iconBlue`); la auditoría y las herramientas, en color (`iconGreen`, `iconAmber`, `iconRed`, `iconOrange`, `iconPink`). Los `icon*` son solo para iconos, nunca para texto.
- Fondo `sidebar`. La fila elegida es una tarjeta `sidebarSelected` (blanca con sombra mínima en claro) y su texto pasa a `text` en peso medio; el resto va en `textSecondary`.
- Los números van en gris, sin cápsula. Solo las filtradas llevan píldora roja, porque es lo único urgente.

## Auditoría (iPhone)

- Una frase arriba y una tarjeta por apartado, a lo ancho: círculo de color con el icono en blanco, título, explicación corta, chevron y el número grande con «contraseñas».
- Todas las tarjetas tienen el mismo tamaño: el subtítulo reserva siempre dos líneas, aunque ocupe una. Filtradas va primero, en naranja (`iconOrange`). Después Débiles (`iconRed`), Repetidas (`iconPink`), Parecidas (`iconPurple`) y Caducadas (`iconBlue`). El color va solo en el círculo; el texto, en `text` y `textSecondary`.
- Debajo, «Ver todas con problemas» y el interruptor de buscar en filtraciones, con el mismo círculo.
- En la lista de contraseñas, las carpetas llevan `folder.fill` en `iconBlue`, como los grupos del Mac; la papelera, en gris.

## Contraseñas y búsqueda (iPhone)

- Las categorías del Mac (`iOS/Hush/Categories.swift`) también están en el iPhone, cada una con su color: Todas `iconBlue`, Favoritos `star`, Inicios de sesión `iconPurple`, Tarjetas `iconGreen`, Identidades `iconOrange`, Notas `iconAmber`, 2FA `iconPink` y Papelera en gris.
  - En «Carpetas», son píldoras encima de las carpetas: «Todas» deja ver las carpetas y las demás filtran.
  - En «Todo junto», son las mismas píldoras, seguidas de las carpetas.
  - La papelera sale si la base tiene una, aunque esté vacía.
- Para añadir hay un botón flotante redondo de tamaño normal (`AddEntryButton`), abajo a la derecha y por encima de la barra de pestañas, en Liquid Glass con `primary`. No va en la barra de arriba. Desde una categoría, crea una entrada de ese tipo. En la papelera no aparece.
- Búsqueda vacía: una cuadrícula de categorías (círculo de color, número y nombre) y debajo «Recientes».
- Al escribir, los resultados salen por relevancia (`EntrySearch` en BovedaCore) y agrupados por tipo. Se busca en los campos de tarjetas e identidades, pero nunca en contraseñas ni en campos protegidos.
