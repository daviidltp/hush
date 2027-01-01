<p align="center"><img src="logo/llave/icono.png" width="128" alt=""></p>

<p align="center"><a href="../README.md">English</a> · Español</p>

# Hush

Gestor de contraseñas para macOS, nativo (Swift y SwiftUI), sobre archivos **KDBX**: el formato abierto de KeePass. Tu base es un archivo cifrado que guardas donde quieras (iCloud Drive, Dropbox, un USB) y que puedes abrir también con otras apps compatibles, en el Mac o en el móvil. Sin cuentas, sin servidores y sin suscripción.

> **Beta.** Lo uso a diario, pero no ha pasado una auditoría externa. Haz copias de tu base antes de probarlo.

## Qué hace

- Desbloqueo con contraseña maestra, archivo de clave o Touch ID (con el Secure Enclave).
- Varias bases abiertas a la vez, búsqueda, favoritos, grupos, papelera e historial de cambios con comparar y restaurar.
- Códigos 2FA (TOTP), tarjetas, notas seguras, adjuntos y referencias entre entradas.
- Generador de contraseñas y frases (en español o en inglés, según el idioma de la app).
- Auditoría: contraseñas filtradas (Have I Been Pwned con k-anonimato: solo salen 5 caracteres del hash), repetidas, parecidas, débiles y webs que admiten 2FA.
- Búsqueda rápida con atajo global (⇧⌘Espacio) e icono en la barra de menús.
- Autorrelleno en el navegador (Chrome, Brave, Edge, Arc, Helium, Ardia, Vivaldi, Opera, Firefox y Zen).
- Claves de acceso (passkeys): créalas y entra con ellas desde el navegador, confirmando cada vez en Hush. Se guardan en el formato de passkeys de KeePass (`KPEX_PASSKEY_*`), así que también sirven en apps compatibles del móvil.
- Importar desde otras apps: exportaciones CSV o JSON sin cifrar de Bitwarden, 1Password, Contraseñas de Apple, Proton Pass, Chrome/Edge/Brave, Firefox y apps compatibles con KeePass (y cualquier CSV con cabecera). Mantiene carpetas, favoritos, etiquetas, 2FA y tarjetas, y se salta los duplicados.
- Exportar a CSV o .zip con adjuntos, con aviso de que van sin cifrar.
- Kit de emergencia: un PDF para imprimir con lo necesario para recuperar la base y un hueco para escribir a mano la contraseña maestra.

## Instalar

Descarga `Hush-x.y.z.dmg` de [Releases](https://github.com/daviidltp/hush/releases), ábrelo y arrastra Hush a Aplicaciones. Cada versión va firmada con Developer ID y notarizada por Apple, así que macOS la abre sin avisos. Después Hush se actualiza solo (Hush → Buscar actualizaciones…); cada actualización se comprueba con una firma EdDSA antes de instalarse.

Para comprobar una descarga: compárala con `SHA256SUMS` de la misma versión, o verifica dónde se compiló con `gh attestation verify Hush-x.y.z.dmg -R daviidltp/hush`.

## Compilar

Requiere macOS 15 o posterior y las herramientas de línea de comandos de Xcode (Swift 6.1).

```sh
./build-app.sh                  # compila, firma e instala en ~/Applications/Hush.app
CONFIG=debug ./build-app.sh     # versión de pruebas en build/, sin instalar
```

Para firmar, pon tu certificado en la variable `SIGN_IDENTITY` o en un archivo `.sign-identity` (no se sube a git). Sin certificado se firma ad hoc: la app funciona, pero Touch ID y el llavero necesitan una firma estable.

Sigue la [guía de pruebas](TESTING.md).

## Extensión del navegador

Hush copia la extensión en `~/Library/Application Support/Hush/Extension` y registra el puente de mensajería nativa en los navegadores instalados. Las instrucciones están en **Ajustes → Navegadores**.

- **Chrome y derivados:** carga la carpeta `chromium` como extensión sin empaquetar (modo desarrollador).
- **Firefox y Zen:** instala `Hush.xpi` desde *Complementos → Instalar complemento desde archivo*. Como aún no está firmada por Mozilla, hay que poner `xpinstall.signatures.required` en `false` (Zen, Firefox Developer Edition o Nightly).

Si en alguna web usas otro gestor de contraseñas, pulsa **Desactivar en esta web** en la extensión (o añádela en **Ajustes → Navegadores**): ahí Hush no sugiere, no rellena ni ofrece guardar.

La extensión todavía no está en las tiendas de Chrome ni de Firefox. Hasta entonces, cualquier programa con tu usuario podría modificar sus archivos: tenlo en cuenta.

## Agentes (MCP)

Claude Code, Codex y otros agentes pueden buscar tus cuentas y entrar con ellas con `hush-agent`, un servidor MCP que va dentro de la app. Está apagado hasta que lo enciendes en **Ajustes → Agentes**, donde también está la orden para conectar cada agente.

- Los agentes ven todo menos lo que marques como privado: clic derecho en una entrada o un grupo → **Ocultar a los agentes**. La papelera nunca se da, y de una tarjeta solo ven el título, la marca y las cuatro últimas cifras.
- Los agentes usan las contraseñas y los campos protegidos (claves de API, PIN…) sin verlos. Al leer una entrada se da el usuario, el código 2FA del momento (nunca la semilla), las notas y los campos que no son secretos. Para entrar en una web, el agente abre la página de acceso con `browse` o con `ardia browse`, la orden de Ardia, y llama a `hush_fill` con esa pestaña (en Ardia, su identificador `tab-…`, que sale en `ardia browse tab list`): Hush comprueba que la pestaña y el marco del formulario (también un iframe, como el de Apple) son de una web guardada en la entrada y escribe él mismo el usuario y la contraseña con esa misma orden, así que la contraseña va directa a la página y al agente solo se le dice qué campos se han rellenado. La contraseña llega a la orden por su entrada estándar, nunca en un argumento ni en un archivo. Hush solo ejecuta la orden `ardia` que lleva la firma de Ardia y encuentra por su cuenta qué Ardia abierta tiene la pestaña, también si los agentes usan una aparte con su propia carpeta de datos. Con la extensión de Hush emparejada, llamar a `hush_fill` sin `tab` solo reserva un destino durante cinco minutos. El agente abre la dirección de `open` en una pestaña normal nueva en segundo plano, navega en ella al formulario y repite la llamada con la misma entrada y el identificador `hush:` recibido. Hush comprueba la web y ambos documentos antes de escribir. Nunca busca otra pestaña de esa web. En cualquier otro sitio (Terminal, scripts, ssh…), `hush_secret` le da una tubería de un solo uso que lee dentro de la orden que la necesita (`"$(cat ruta)"`): el secreto llega a ese programa sin aparecer en la conversación, y la tubería desaparece tras leerla una vez o a los dos minutos. En Ajustes → Agentes, activa «Uso automático» con Touch ID para cada agente de confianza. Sin activarlo, el permiso dura 10 minutos por cuenta y campo. En la ficha puedes pedir Touch ID siempre u ocultar la cuenta por completo. Cada uso queda apuntado en Ajustes.
- Los agentes pueden rellenar una tarjeta guardada en una compra sin que Hush les dé nunca el número ni el CVV: llaman a `hush_fill` con la tarjeta y la pestaña de `browse` o de Ardia. Cada relleno pide Touch ID, enseñando la web real y la tarjeta, también a los agentes con uso automático, y vale para un solo intento. Hush solo rellena en `https`, en la propia página o en marcos de la misma web o de una pasarela conocida (Stripe, Adyen, Redsys…), manda a cada marco solo los datos que pide, tapa con puntos el número y el CVV, no usa nunca el PIN y nunca pulsa «Pagar». Una vez escrita, la web puede leer la tarjeta, y también podría un agente malicioso que controle ese navegador: aprueba solo compras que hayas pedido.
- Los agentes también pueden escribir sin ver lo secreto: `hush_save` crea un inicio de sesión, una nota segura o una tarjeta en el grupo «Agentes» (lo crea la primera vez), `hush_update` cambia una entrada que pueden ver y `hush_delete` la manda a la papelera. La contraseña y los campos protegidos van como rutas a archivos que lee Hush (por ejemplo el de la tarjeta segura de la conversación), y los archivos que quieras guardar, como una clave `.p8` del App Store, van como adjuntos (hasta 20 MB cada uno). Cada escritura pide Touch ID con el nombre del agente y de la entrada, y nada se pierde: los cambios dejan la versión anterior en el historial y lo borrado va a la papelera (nunca se elimina del todo).

## Seguridad

- La base nunca sale de tu Mac sin cifrar. Hush no tiene servidor.
- Antes de guardar, comprueba que el archivo nuevo se vuelve a abrir. Si un guardado falla, los cambios se dejan en una copia cifrada aparte.
- Al bloquear se borran de memoria la clave y los datos, el portapapeles (si lo puso Hush) y los adjuntos abiertos.
- La extensión no guarda contraseñas: las pide a Hush en el momento de rellenar. Solo ofrece las cuentas de la web abierta (dominio registrable según la [Public Suffix List](https://publicsuffix.org)) y, si no lo apagas en Ajustes, las de webs que comparten cuenta con ella según la [lista de Apple](https://github.com/apple/password-manager-resources) (solo en https; nunca para claves de acceso), nunca da una contraseña de https a una página http e ignora los eventos que fabrica la página.
- Hush solo acepta el puente del navegador si lo ha abierto un navegador firmado por su fabricante y conectado directamente a él. Cada navegador se empareja con tu permiso, y el que pasa 30 días sin usarse se desconecta.
- Claves de acceso: el origen lo da el navegador, no la página; una web solo puede usar claves de su propio dominio (nunca de un sufijo público), solo en https y en la ventana principal, y cada vez que se crea o se usa una Hush pide confirmación. La clave privada va como campo protegido dentro de la base.
- Agentes: Hush solo acepta su propio `hush-agent`, ejecutado por tu usuario. Cada programa agente (reconocido por su firma, o por su ruta si no está firmado) necesita tu permiso una vez con Touch ID o la contraseña del Mac, así que un agente que maneja apps no puede aprobarse solo. Cada aviso de Touch ID que pide un agente enseña el motivo que da; Hush no puede comprobarlo, así que siempre sale citado como palabras suyas. Los agentes nunca desbloquean Hush por su cuenta ni impiden que se bloquee sola, y las referencias `{REF:…}` nunca destapan entradas privadas.
- Lo que Hush **no** protege: un Mac ya infectado con malware que corre con tu usuario.

Si encuentras un fallo de seguridad, mira [SECURITY.md](../SECURITY.md). Para contribuir, [CONTRIBUTING.md](../CONTRIBUTING.md).

## Idiomas

Hush usa el idioma del Mac: español, inglés, alemán, francés, italiano y portugués (Brasil). Las traducciones están en `Resources/i18n/<idioma>.json`; para añadir o corregir una, mira [CONTRIBUTING.md](../CONTRIBUTING.md#translations).

## Créditos

- [KDBXKit](https://github.com/shadone/KDBXKit) (BSD 2-Clause), copia en `Vendor/KDBXKit` con un parche de fechas.
- [Sparkle](https://sparkle-project.org) (MIT) para las actualizaciones.
- Argon2 (CC0 / Apache 2.0), incluido en KDBXKit.
- [Public Suffix List](https://publicsuffix.org) (MPL 2.0), en `Sources/BovedaCore/PublicSuffixData.swift`.
- [EFF Large Wordlist](https://www.eff.org/dice) (CC BY 3.0 US) para las frases en inglés, y la lista en español de [diceware](https://github.com/ulif/diceware).

## Licencia

[MIT](../LICENSE) · [English](../README.md)
