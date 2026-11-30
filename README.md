<p align="center">
  <img src="Resources/AppIcon.png" width="160" alt="Mektum icon">
</p>

<h1 align="center">Mektum</h1>

<p align="center">
  <b>An open-source, password-protected encrypted vault for macOS.</b><br>
  <i>Mektûm</i> (Ottoman Turkish, مکتوم): concealed, kept secret, never told.
</p>

<p align="center">
  <a href="https://github.com/KaplanHalil/mektum/actions/workflows/ci.yml"><img src="https://github.com/KaplanHalil/mektum/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+">
  <img src="https://img.shields.io/badge/encryption-AES--256--GCM-1B2A4A" alt="AES-256-GCM">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License"></a>
</p>

---

Drop videos, PDFs, images and documents into Mektum. Every file is encrypted with **AES-256-GCM** and kept
in a hidden vault. You open files inside the app, where they are decrypted in memory only. An unencrypted
copy is **never written to disk**, and nothing shows up in Finder, Spotlight, Recent Items or a media player's
history.

## Contents

- [Features](#features)
- [Install](#install)
- [Using Mektum](#using-mektum)
- [Security design](#security-design)
- [Known limitations](#known-limitations)
- [Development](#development)
- [Contributing and security reports](#contributing-and-security-reports)
- [License](#license)

## Features

| | |
| --- | --- |
| 🔐 **Master password** | Asked on every launch. Keys are derived with PBKDF2-HMAC-SHA256 (600,000 rounds). |
| 🧊 **AES-256-GCM** | Every file gets its own random 256-bit key. Tampering is detected. |
| 🙈 **Invisible in Finder** | Hidden folder, random UUID file names, encrypted file names, excluded from Spotlight. |
| 🎬 **Private playback** | The built-in video and audio player streams the encrypted file and decrypts it chunk by chunk in RAM. Nothing reaches QuickTime/IINA history, Recent Items or Now Playing. |
| 📄 **Built-in viewers** | PDF, images and text. JSON can be shown formatted or raw. All decrypted in memory only. |
| 📁 **Folders** | Create, rename and delete folders. Drag files onto a folder to move them, or drop files from Finder onto a folder to import them into it. |
| 🏷 **Tags** | Tag files, filter by tag in the sidebar, search by name or tag. |
| 🚨 **Panic shortcut ⌃⌥⌘H** | Works from any app. Stops playback, locks the vault and hides (or quits) Mektum. Needs no Accessibility permission. |
| 🔒 **Auto-lock** | Locks on sleep, screen lock, user switch, after inactivity, and optionally when the app goes to the background. |
| 📵 **Capture protection** | The window doesn't appear in screenshots, screen recordings or screen sharing. |
| 🔑 **Password change** | Change the master password without re-encrypting your files. |

## Install

Mektum is built from source. It needs macOS 13 or later and Swift 5.9 or later. Full Xcode works, and so do
the Command Line Tools on their own (`xcode-select --install`).

```bash
git clone https://github.com/KaplanHalil/mektum.git
cd mektum
./build.sh --test                  # runs the self-tests, then builds build/Mektum.app
cp -R build/Mektum.app /Applications/
open /Applications/Mektum.app
```

The app is ad-hoc signed. If macOS blocks it the first time, right-click the app, choose **Open**, then
confirm.

## Using Mektum

1. **First launch:** choose a master password (at least 8 characters). **It can't be recovered**, so store
   it in your password manager.
2. **Add files:** drag them into the window, or press **⌘O**. Folders are imported recursively. Afterwards
   Mektum offers to permanently delete the unencrypted originals.
3. **Organise:** create folders with **⇧⌘N**. Right-click a file to move it, tag it, rename it or export it.
4. **View:** select a file to open it in the built-in viewer.
5. **Lock:** press **⌘L**, or **⌃⌥⌘H** from anywhere to lock and hide Mektum instantly.

| Shortcut | Action |
| --- | --- |
| ⌘O | Add files or folders |
| ⇧⌘N | New folder |
| ⌘L | Lock the vault |
| ⌃⌥⌘H | Panic: lock and hide, from any app |
| ⌘F | Find inside a text or JSON file |
| ⌘, | Settings (auto-lock, background lock, panic options, change password) |

## Security design

```
password ──PBKDF2-HMAC-SHA256 (600k rounds, 16-byte salt)──► KEK
KEK ──AES-256-GCM wraps──► DEK (random 256-bit master key)
DEK ──AES-256-GCM──► index.bin    (file names, sizes, folders, tags, per-file keys)
per-file key ──AES-256-GCM, 1 MiB chunks──► blobs/<uuid>
```

- **Location:** `~/Library/Application Support/Mektum/.vault`, a hidden folder with `700`/`600` permissions
  that Spotlight doesn't index.
- **`vault.json`** only holds the salt, the round count and the wrapped DEK. It contains nothing secret.
  A wrong password fails GCM authentication when unwrapping the DEK.
- **Chunked format:** each 1 MiB chunk has its own nonce and GCM tag. The AAD binds the file ID, the chunk
  index and a last-chunk flag, so modified, reordered, swapped or truncated chunks are rejected, and the file
  size must match the header. Fixed-size chunks allow random access, so seeking in a video decrypts only the
  chunks it needs. Details: [`ChunkedCipher.swift`](Sources/MektumCore/ChunkedCipher.swift).
- **Playback:** AVPlayer loads a `mektum://<uuid>` URL through an `AVAssetResourceLoaderDelegate`. It asks
  for byte ranges, and the matching chunks are decrypted in memory. The URL contains no file name.
- **Locking** drops the keys and the decrypted chunk cache from memory, then returns to the lock screen.
- **Hardening:** no window-state restoration, no Recent Items entries, no Now Playing info, no AirPlay,
  and the window is excluded from screen capture.
- **Brute force:** besides the cost of PBKDF2, the lock screen adds a growing delay after repeated wrong
  passwords.

## Known limitations

- **If you forget your password, your files cannot be recovered.** There is no back door.
- The player only handles formats macOS plays natively (MP4, MOV, M4V, MP3, M4A, WAV…). MKV and AVI files
  are stored safely but can't be played inside the app.
- *Delete originals* overwrites the files and then deletes them, but on SSD/APFS that does **not guarantee**
  the data is physically gone. Keep **FileVault** turned on.
- While you view a file, its content is unencrypted in RAM. macOS may swap memory to disk under pressure
  (with FileVault on, swap is encrypted too).
- With *Lock when switching to another app* turned on, dragging files in from Finder locks the vault. Use
  ⌘O instead.
- Mektum hasn't had an independent security audit.

## Development

```bash
swift run MektumSelfTest                                  # crypto, vault, folders/tags, text, video streaming
MEKTUM_VAULT_PATH=/tmp/mektum-test/.vault swift run Mektum  # run against a throwaway vault
swift Scripts/make_icon.swift                             # regenerate Resources/AppIcon.icns
```

| Path | Contents |
| --- | --- |
| `Sources/MektumCore` | Crypto, chunked file format, vault, folders/tags, text decoding, video stream loader |
| `Sources/Mektum` | SwiftUI app, viewers, settings, panic hot key, macOS hardening |
| `Sources/MektumSelfTest` | Standalone test runner (XCTest isn't available with the Command Line Tools alone) |
| `Scripts/make_icon.swift` | Draws the app icon in code |
| `build.sh` | Release build, `.app` bundle and ad-hoc signature |
| `.github/workflows/ci.yml` | Runs the self-tests and builds the app on every push |

> In the macOS 27 SDK, SwiftUI's `@State` is a macro whose plugin ships only with Xcode. So that the project
> still builds with just the Command Line Tools, the code uses `@ViewState`, an alias for `SwiftUI.State`.

## Contributing and security reports

Issues and pull requests are welcome. Please run `./build.sh --test` before opening a pull request.

If you find a security problem, please don't open a public issue. Use GitHub's
[private vulnerability reporting](https://github.com/KaplanHalil/mektum/security/advisories/new) instead.

## License

[MIT](LICENSE) © Mektum contributors
