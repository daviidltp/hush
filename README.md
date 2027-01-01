<p align="center"><img src="docs/logo/llave/icono.png" width="128" alt=""></p>

<p align="center">English · <a href="docs/README_ES.md">Español</a></p>

# Hush

A native macOS password manager (Swift and SwiftUI) built on **KDBX** files, the open KeePass format. Your vault is an encrypted file you keep wherever you want (iCloud Drive, Dropbox, a USB stick) and can also open with other compatible apps on your Mac or phone. No accounts, no servers, no subscription.

> **Beta.** I use it every day, but it has not had an external security audit. Back up your vault before trying it.

## Features

- Unlock with a master password, a key file or Touch ID (backed by the Secure Enclave).
- Several vaults open at once, search, favorites, groups, recycle bin and entry history with compare and restore.
- 2FA codes (TOTP), cards, secure notes, attachments and field references.
- Password and passphrase generator.
- Audit: breached passwords (Have I Been Pwned with k-anonymity: only 5 characters of the hash leave your Mac), reused, similar and weak passwords, and sites that support 2FA.
- Quick search with a global shortcut (⇧⌘Space) and a menu bar icon.
- Browser autofill (Chrome, Brave, Edge, Arc, Helium, Ardia, Vivaldi, Opera, Firefox and Zen).
- Passkeys: create them and sign in with them from the browser, confirming each time in Hush. They are stored in the KeePass passkey format (`KPEX_PASSKEY_*`), so they also work in compatible mobile apps.
- Import from other apps: CSV or unencrypted JSON exports from Bitwarden, 1Password, Apple Passwords, Proton Pass, Chrome/Edge/Brave, Firefox and KeePass-compatible apps (plus any CSV with a header row). Folders, favorites, tags, 2FA and cards are kept; duplicates are skipped.
- Export to CSV or .zip with attachments, with a warning that they are not encrypted.
- Emergency kit: a printable PDF with everything needed to recover the vault and a blank space to write the master password by hand.

## Install

Download `Hush-x.y.z.dmg` from [Releases](https://github.com/daviidltp/hush/releases), open it and drag Hush to Applications. Every release is signed with a Developer ID and notarized by Apple, so macOS opens it without warnings. Hush then updates itself (Hush → Check for Updates…); updates are verified with an EdDSA signature before installing.

To check a download: compare it with `SHA256SUMS` from the same release, or verify where it was built with `gh attestation verify Hush-x.y.z.dmg -R daviidltp/hush`.

## Build

Requires macOS 15 or later and the Xcode command line tools (Swift 6.1+).

```sh
./build-app.sh                  # build, sign and install to ~/Applications/Hush.app
CONFIG=debug ./build-app.sh     # test build in build/, not installed
```

To sign, put your certificate name in the `SIGN_IDENTITY` variable or in a `.sign-identity` file (ignored by git). Without one the app is signed ad hoc: it runs, but Touch ID and the Keychain need a stable signature.

Run tests using the [test guide](docs/TESTING.md).

The Windows app (same KDBX files and design) lives in [`windows/`](windows/README.md).

## Browser extension

Hush copies the extension to `~/Library/Application Support/Hush/Extension` and registers the native messaging bridge in the installed browsers. Instructions are in **Ajustes → Navegadores** (Settings → Browsers).

- **Chrome and Chromium-based browsers:** load the `chromium` folder as an unpacked extension (developer mode).
- **Firefox and Zen:** install `Hush.xpi` from *Add-ons → Install Add-on From File*. It is not signed by Mozilla yet, so `xpinstall.signatures.required` must be `false` (Zen, Firefox Developer Edition or Nightly).

The extension is not in the Chrome or Firefox stores yet. Until then, any program running as your user could modify its files: keep that in mind.

## AI agents (MCP)

Claude Code, Codex and other agents can look up your logins and sign in with them through `hush-agent`, an MCP server inside the app. It is off until you turn it on in **Ajustes → Agentes** (Settings → Agents), which also shows the command to connect each agent.

- Agents see everything except what you mark as private: right-click an entry or group → **Ocultar a los agentes** (Hide from agents). The trash is never shared, and of a card they only see its title, brand and last four digits.
- Agents use passwords and protected fields (API keys, PINs…) without seeing them. Reading an entry gives its username, current 2FA code (never the seed), notes and non-secret fields. To log in on a website, the agent opens the login page with `browse` or with Ardia's `ardia browse` and calls `hush_fill` with that tab (in Ardia, its `tab-…` id from `ardia browse tab list`): Hush checks that the tab and the frame holding the form (an iframe too, like Apple's sign-in) belong to a website saved in the entry and types the username and password there itself, through that same command, so the password goes straight into the page and the agent is only told which fields were filled. The password reaches the command on its standard input, never in a command-line argument or a file. Hush only runs the `ardia` command that carries Ardia's own signature, and finds by itself which open Ardia has the tab, also when agents use a separate one with its own data folder. With the paired Hush extension, calling `hush_fill` without `tab` only reserves a destination for five minutes. Open the returned `open` URL in a new regular background tab, navigate that same tab to the login form, then call again with the same entry and the returned `hush:` identifier. Hush checks the site and both documents before writing. It never searches other tabs for a match. Anywhere else (terminal, scripts, ssh…), `hush_secret` gives the agent a single-use pipe it reads inside the command that needs it (`"$(cat path)"`): the secret reaches that program without showing up in the conversation, and the pipe disappears after one read or two minutes. In Settings → Agents, you can authorize automatic use for each trusted agent with Touch ID. Otherwise approval lasts 10 minutes per account and field. Mark an account to always require Touch ID, or hide it to deny access. Every use is logged in Settings.
- Agents can fill a saved card in a checkout without Hush ever giving them the number or CVV: they call `hush_fill` with the card and the `browse` or Ardia tab. Every fill asks for Touch ID, showing the real website and the card, even for agents with automatic use, and is good for one attempt. Hush only fills on `https`, in the page itself or in frames of the same site or a known payment provider (Stripe, Adyen, Redsys…), sends each frame only the data it asks for, hides the number and CVV behind dots, never uses the PIN and never presses Pay. Once typed, the website can read the card, and so could a malicious agent that controls that browser: approve only purchases you asked for.
- Agents can also write without seeing secrets: `hush_save` creates a login, secure note or card in an «Agents» group (created the first time), `hush_update` changes an entry they can see, and `hush_delete` moves it to the recycle bin. Passwords and protected fields go as paths to files that Hush reads itself (for example the file from a secure secret prompt), and files to keep, like an App Store `.p8` key, go as attachments (up to 20 MB each). Every write asks for Touch ID, naming the agent and the entry, and nothing is lost: changes keep the previous version in the entry's history and deletions go to the recycle bin (never permanent).

## Security

- Your vault never leaves your Mac unencrypted. Hush has no server.
- Before saving, Hush checks that the new file opens again. If a save fails, changes are kept in a separate encrypted copy.
- Locking wipes the key and data from memory, the clipboard (if Hush put something there) and opened attachments.
- The extension stores no passwords: it asks Hush at fill time. It only offers accounts for the open site (registrable domain according to the [Public Suffix List](https://publicsuffix.org)) and, unless you turn it off in Settings, for sites that share accounts with it according to [Apple’s list](https://github.com/apple/password-manager-resources) (https only; never for passkeys), never sends an https password to an http page and ignores events synthesized by the page.
- Hush only accepts the bridge when it was launched by a browser signed by its vendor and is connected directly to it. Each browser is paired with your permission, and one that goes unused for 30 days is disconnected.
- Passkeys: the origin comes from the browser, not the page; the site can only use passkeys for its own domain (never a public suffix), only over https, only in the top frame, and every creation or sign-in asks for confirmation in Hush. The private key is stored as a protected field in the vault.
- Agents: Hush only accepts its own `hush-agent`, run by your user. Each agent program (identified by its code signature, or its path if unsigned) needs your approval once with Touch ID or your Mac password, so an agent that drives apps cannot approve itself. Every Touch ID prompt an agent triggers shows the reason it gives; Hush cannot verify it, so it is always quoted as the agent’s own words. Agents never unlock Hush on their own or keep it from auto-locking, and `{REF:…}` references never reveal private entries.
- What Hush does **not** protect against: a Mac already infected with malware running as your user.

Found a security issue? See [SECURITY.md](SECURITY.md). Want to contribute? See [CONTRIBUTING.md](CONTRIBUTING.md).

## Languages

Hush follows your Mac’s language: English, Spanish, German, French, Italian and Portuguese (Brazil). Translations live in `Resources/i18n/<language>.json`; to add or fix one, see [CONTRIBUTING.md](CONTRIBUTING.md#translations).

## Credits

- [KDBXKit](https://github.com/shadone/KDBXKit) (BSD 2-Clause), vendored in `Vendor/KDBXKit` with a date patch.
- [Sparkle](https://sparkle-project.org) (MIT) for updates.
- Argon2 (CC0 / Apache 2.0), included in KDBXKit.
- [Public Suffix List](https://publicsuffix.org) (MPL 2.0), in `Sources/BovedaCore/PublicSuffixData.swift`.
- [EFF Large Wordlist](https://www.eff.org/dice) (CC BY 3.0 US) for English passphrases, and the [diceware](https://github.com/ulif/diceware) Spanish list.

## License

[MIT](LICENSE)
