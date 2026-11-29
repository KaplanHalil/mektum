<p align="center"><img src="Resources/AppIcon.png" width="128" alt="Mektum icon"></p>

# Mektum

> *Mektûm* (Ottoman Turkish, مکتوم): **concealed, kept secret, never told.**

**An open-source, password-protected encrypted vault for macOS.**

Drop videos, PDFs, images and documents into Mektum. Every file is encrypted with
**AES-256-GCM** and stored in a hidden vault. Files are viewed inside the app, decrypted
in memory, so an unencrypted copy is **never written to disk**.

## Features

- 🔐 **Master password** asked on every launch (created on first launch)
- 🧊 **AES-256-GCM** encryption, PBKDF2-HMAC-SHA256 key derivation (600,000 rounds)
- 🙈 **Invisible in Finder**: hidden folder, random UUID file names, encrypted file names, excluded from Spotlight
- 🎬 **Built-in video and audio player** that streams the encrypted file and decrypts it chunk by chunk in RAM.
  Nothing shows up in QuickTime/IINA history, Recent Items or Now Playing
- 📄 Built-in **PDF, image and text** viewers, all in memory
- 📁 **Folders**: create, rename and delete them. Move files with the context menu or by dragging them onto a folder.
  Dropping files from Finder onto a folder imports them straight into it
- 🏷 **Tags**: add or remove tags on any file, filter by tag in the sidebar, search names and tags
- 🚨 **Panic shortcut ⌃⌥⌘H**, system-wide, works from any app: stops playback, locks the vault and hides
  Mektum (it can also quit instead). No Accessibility permission needed
- 🔒 **Auto-lock** when the Mac sleeps, the screen locks, you switch users, or after inactivity (1/5/15/30 min)
- 🌙 **Background lock** option: *Never*, *When hidden or minimized*, or *When switching to another app*
- 📵 The window doesn't appear in screenshots, screen recordings or screen sharing
- 🔑 Change the master password without re-encrypting your files

## Install

Requires macOS 13+ and Swift 5.9+ (Xcode **or** just the Command Line Tools).

```bash
git clone <repo-url> Mektum && cd Mektum
./build.sh --test                 # runs the self-tests and builds build/Mektum.app
cp -R build/Mektum.app /Applications/
```

## Security design

```
password ──PBKDF2(600k, 16-byte salt)──► KEK ──AES-GCM wraps──► DEK (random 256-bit)
DEK ──AES-GCM──► index.bin   (file names, sizes, folders, tags, each file's own key)
file key ──AES-GCM, 1 MiB chunks──► blobs/<uuid>
```

- Vault location: `~/Library/Application Support/Mektum/.vault` (permissions `700/600`).
- `vault.json` only holds the salt, the round count and the wrapped key. It contains nothing secret.
- Each chunk has its own nonce and GCM tag. The AAD is the file ID, the chunk index and a last-chunk flag,
  so modified, reordered or truncated chunks are detected. The file size is also checked against the header.
- Video playback goes through an `AVAssetResourceLoaderDelegate` on a custom `mektum://` scheme. AVPlayer asks
  for byte ranges, and only the matching chunks are decrypted.
- Locking drops the keys and the decrypted cache from memory.
- Vaults created by earlier versions (*GizliKasa*, *Hushbox*) are moved over automatically on first launch.

File format details: [`Sources/MektumCore/ChunkedCipher.swift`](Sources/MektumCore/ChunkedCipher.swift)

## Known limitations

- **If you forget your password, your files cannot be recovered.** There is no back door.
- The player only handles formats macOS supports natively (MP4, MOV, M4V, MP3, M4A, WAV…).
  MKV and AVI files are stored safely but can't be played inside the app.
- "Delete originals" overwrites and deletes the files, but on SSD/APFS this does **not guarantee** the data is
  physically gone. Keep FileVault turned on.
- Content on screen is unencrypted in RAM while you view it. macOS may swap it to disk under memory pressure
  (with FileVault on, swap is encrypted too).
- With *Lock when switching to another app*, dragging files in from Finder locks the vault. Use ⌘O instead.
- The app is ad-hoc signed. On another Mac you may need to right-click → Open the first time.

## Development

```bash
swift run MektumSelfTest                                   # crypto, vault, folders/tags, video streaming
MEKTUM_VAULT_PATH=/tmp/test/.vault swift run Mektum       # run against a throwaway vault
swift Scripts/make_icon.swift                               # regenerate Resources/AppIcon.icns
```

| Path | Contents |
| --- | --- |
| `Sources/MektumCore` | Crypto, chunked file format, vault, folders/tags, video stream loader |
| `Sources/Mektum` | SwiftUI app, viewers, panic hot key, macOS hardening |
| `Sources/MektumSelfTest` | Standalone test runner (XCTest isn't available with the Command Line Tools alone) |
| `Scripts/make_icon.swift` | Draws the app icon in code |
| `build.sh` | Release build, `.app` bundle and ad-hoc signature |

Note: in the macOS 27 SDK, SwiftUI's `@State` is a macro whose plugin only ships with Xcode. To keep the
project buildable with the Command Line Tools, the code uses `@ViewState`, an alias for `SwiftUI.State`.

## License

MIT. See [LICENSE](LICENSE).
