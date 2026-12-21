# Contributing / Contribuir

Thanks for helping. Hush is a personal project maintained in spare time, so reviews may take a while.

- **Discuss first** for anything big (new features, dependencies, network requests): open an issue.
- **Small, focused pull requests.** They are merged with *squash*, so one PR = one commit in `main`.
- Run the [test guide](docs/TESTING.md) before opening a pull request. CI runs the suite on macOS.
- Spanish is the source language of the UI (each Spanish text is its own translation key) and code comments are mostly Spanish. English is fine in issues and PRs.
- Security-sensitive code (vault reading/writing, crypto, Touch ID, `Extension/`, `Sources/HushBridge`, `Sources/Boveda/BrowserBridge.swift`) gets an extra review. Explain the security impact in the PR.
- No telemetry, no analytics, no new third-party services.
- The UI never names other password managers.

Build and run: see the [README](README.md#build).

---

La [guía de pruebas](docs/TESTING.md) recoge los pasos para comprobar cambios con una base de demostración.

## Translations

- Every UI text in Swift goes through `Text("…")`, `Button("…")`… or `L("…")`. The compiler extracts them.
- Translations are plain JSON: `Resources/i18n/<language>.json`, mapping the Spanish text to the translation. Keep the placeholders (`%@`, `%lld`) as they are.
- `python3 scripts/i18n.py extract` collects the texts, `check` lists what is missing in each language and `audit` finds Spanish texts that are not marked for translation. CI runs all three.
- New language: create `Resources/i18n/<code>.json` with `{}`, run `check` and fill in what it lists.

## Publicar una versión (solo el mantenedor)

1. Sube el número en `VERSION` (por ejemplo `0.4.0`) en una PR y fusiónala.
2. Crea y sube la etiqueta: `git tag v0.4.0 && git push origin v0.4.0`.
3. El flujo `Release` compila, firma con Developer ID, notariza y deja un **borrador** con el `.dmg`, `appcast.xml` y `SHA256SUMS`.
4. Revisa el borrador y publícalo. Hasta entonces nadie lo ve ni le llega como actualización.

Secretos del repositorio: `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_KEY` (clave .p8 de App Store Connect en base64), `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` y `SPARKLE_PRIVATE_KEY`. La clave pública de Sparkle está en `Resources/sparkle-public-key.txt`.

### Actualizaciones (Sparkle)

- La app busca versión nueva como mucho una vez por hora (al abrirse, mientras está abierta y al despertar el Mac). Por defecto la descarga sola y ofrece «Reiniciar para actualizar»; en Ajustes › General se puede cambiar para que solo avise. Mientras una versión espera al reinicio no se buscan otras; se instala igualmente al salir de Hush.
- El flujo `Release` crea el appcast con `generate_appcast`: lo firma con `SPARKLE_PRIVATE_KEY` y añade deltas contra las tres últimas versiones publicadas. Después `scripts/verify-appcast.py` lo comprueba con la clave **pública** de la app (`Resources/sparkle-public-key.txt`): si la clave del secreto no es la de la app, el flujo falla en vez de publicar algo que ningún Mac aceptaría. También falla si la versión no es mayor que la última publicada.
- No edites `appcast.xml` a mano: la firma dejaría de valer y las apps lo rechazarían (`SURequireSignedFeed`).
- Una versión de seguridad que nadie debe saltarse (por ejemplo, 0.5.2): añade `--critical-update-version 0.5.2` a `generate_appcast` en esa versión **y en las siguientes**. El appcast solo lleva la última versión, así que si la quitas, quien venga de antes de 0.5.2 recibiría la siguiente como una normal. Hush no la deja en el aviso discreto: la enseña la ventana de Sparkle. Para soltar una versión normal por tandas: `--phased-rollout-interval 86400` (Sparkle no aplica las tandas a las críticas).
- Si se pierde o se filtra `SPARKLE_PRIVATE_KEY`:
  1. Crea una clave nueva con `generate_keys`, pon la pública en `Resources/sparkle-public-key.txt` y guarda la privada en el secreto.
  2. Antes de etiquetar, pon la variable del repositorio `SPARKLE_MAX_DELTAS` a `0` (Settings › Secrets and variables › Actions › Variables) y publica con el mismo certificado Developer ID, en el `.dmg` notarizado de siempre. Sparkle solo acepta el cambio de clave EdDSA en un `.dmg` notarizado firmado con el mismo certificado, nunca en un delta. Nunca cambies a la vez la clave EdDSA y el certificado.
  3. Deja `SPARKLE_MAX_DELTAS` en `0` hasta que las tres últimas versiones publicadas lleven la clave nueva; después bórrala (vuelve a 3). Si no, el delta desde una versión con la clave vieja no pasaría la comprobación.
  4. Cuenta con la espera: las apps instaladas rechazan el appcast firmado con la clave nueva y solo lo aceptan cuando pasan **20 días** desde el primer rechazo (`SUSignedFeedFailureExpirationInterval`). Si hay prisa (por ejemplo, la clave se filtró), avisa para que se descargue el `.dmg` a mano desde la página de versiones.
