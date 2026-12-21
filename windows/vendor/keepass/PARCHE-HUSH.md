# Parche de Hush sobre keepass 0.18.9

Copia de [keepass-rs](https://github.com/sseemayer/keepass-rs) 0.18.9 (MIT) con seis cambios. Si se actualiza, hay que repetirlos y pasar `cargo test` en `windows/src-tauri`.

1. `History::add_entry` añade la versión al final y no al principio. KeePass, KeePassXC y Hush para Mac guardan el historial del más antiguo al más nuevo: al revés, las otras apps lo enseñaban desordenado y recortaban la versión más nueva.
2. `EntryMut::trim_history(limit)` deja como mucho `limit` versiones, quitando las más antiguas, y suelta los adjuntos que solo usaban esas versiones (el límite es el `HistoryMaxItems` de la base).
3. `Database::sync_custom_icon_refs`: al cambiar el historial se rehacen las referencias a los iconos propios, igual que ya se hacía con los adjuntos.
4. Los valores de `CustomData` del XML se leen siempre como texto. Antes, uno que pareciera base64 (como `card`, la marca de tarjeta de Hush) se leía como binario.
5. El final de la cabecera exterior se escribe con `\r\n\r\n`, como KeePass. Vacío, Hush para Mac (KDBXKit) no abría el archivo.
6. Con ChaCha20, la clave del cifrado interno mide 64 bytes, como en KeePass. Con 32, Hush para Mac (KDBXKit) no abría el archivo.
