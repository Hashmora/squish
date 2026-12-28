<div align="center">
  <img src="Squish/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="128" height="128" alt="Squish icon">

  # Squish

  **Create ZIP archives in Finder with one keyboard shortcut.**

  A small, native macOS utility with a parallel compression engine and an adaptive resource scheduler.

  ![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)
  ![macOS 12+](https://img.shields.io/badge/macOS-12%2B-000000.svg)
  ![Universal binary](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-555555.svg)

  [Download for macOS](https://github.com/Hashmora/squish/releases/latest) ·
  [Build from source](#build-from-source)
</div>

## Features

- **One shortcut:** select files or folders in Finder and press **⌘L**.
- **Native experience:** a compact, cancellable progress panel in the upper-right corner of your screen; no Dock icon while running in the background.
- **Fast ZIP creation:** a C engine using macOS's built-in zlib, with parallel compression across large files and independent entries.
- **Adaptive scheduling:** Auto adjusts useful worker counts to the workload and responds to macOS memory pressure. Manual limits of 1, 2, 4, 6, or 8 workers are also available.
- **Standard ZIP/ZIP64:** supports Unicode names, empty directories, large files and archives with more than 65,535 entries.
- **Safe output:** creates archives beside the input files, never overwrites an existing archive, and removes unfinished temporary files on graceful cancellation.

## Getting started

**Requirements:** macOS 12 Monterey or later. The download contains a universal binary for Apple Silicon and Intel Macs.

1. Download `Squish-1.3.dmg` from the [latest release](https://github.com/Hashmora/squish/releases/latest).
2. Open the disk image and drag Squish into **Applications**. Quit an older copy before replacing it.
3. Launch Squish and allow Finder automation if macOS asks for permission.
4. Select some items in Finder, then press **⌘L**. The resulting ZIP appears alongside the selected items.

The distributed build is locally ad-hoc signed, **not notarized by Apple**. macOS may display a Gatekeeper warning on first launch. If you have verified the download and choose to trust it, open **System Settings → Privacy & Security** and use **Open Anyway** when offered. No system-wide security changes are needed.

Open Squish again to access its settings. Closing the settings window leaves it running; choose **Quit Squish** in settings to stop it. Settings also provide an optional launch-at-login toggle on macOS 13 or later.

## Compression and worker settings

| Setting | Behavior |
| --- | --- |
| **Fast** (default) | DEFLATE level 1; checks samples of larger files and uses ZIP STORE for effectively incompressible data instead of wasting time recompressing it. |
| **Balanced** | DEFLATE level 6 for stronger compression. Select it when archive size matters more than speed. |
| **Auto** (default) | Estimates work from file size, sampled compressibility, and type hints. Tiny jobs avoid idle threads, while larger compressible jobs can use up to eight workers. |
| **Manual** | Caps the shared worker pool at 1, 2, 4, 6, or 8 workers. The scheduler still uses only the workers it needs. |

Squish limits temporary memory usage and automatically reduces concurrency when macOS reports memory pressure.

## Performance

Squish compresses independent files and large-file blocks in parallel using a shared, adaptive worker pool. Smaller jobs avoid unnecessary threading, heavier jobs use more available CPU cores, and incompressible files can be stored directly instead of being recompressed.

In representative synthetic tests, Squish's Fast mode was around **6–7× faster** than macOS's built-in `zip` at its default compression level, and up to **12× faster** on selected workloads.

## How it works

The interface is written in Swift using AppKit and SwiftUI. The native ZIP engine compresses independent entries and 2 MiB raw-DEFLATE chunks using a bounded, ordered queue. Large streams share the previous block's 32 KiB dictionary to retain DEFLATE compatibility. CRC32 combination and standard ZIP/ZIP64 headers produce archives readable by other ZIP tools.

Squish preserves ordinary Unix file modes, modification times, directory entries, and symbolic links as links. It does not serialize arbitrary extended attributes, ACLs, or resource forks. Special files such as FIFOs are rejected. Fast mode's sampling heuristic may occasionally favor STORE for heterogeneous files; choose Balanced when stronger compression is important.

## Build from source

You need macOS, Xcode, and its command-line tools. No third-party runtime libraries are bundled.

```bash
git clone https://github.com/Hashmora/squish.git
cd squish

xcodebuild -project Squish.xcodeproj -scheme Squish -configuration Release \
  -derivedDataPath .build CODE_SIGNING_ALLOWED=NO 'ARCHS=arm64 x86_64' \
  ONLY_ACTIVE_ARCH=NO ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO build

codesign --force --sign - --entitlements Squish/Squish.entitlements \
  .build/Build/Products/Release/Squish.app
```

The resulting app is located in `.build/Build/Products/Release/`. Alternatively, open `Squish.xcodeproj` in Xcode and build the Squish scheme.

## Tests

Run the native engine integration suite with Python 3 and the Xcode command-line tools:

```bash
python3 Tests/test_engine.py --zip64
```

The tests cover ZIP extraction integrity (streamed SHA-256 and macOS `unzip`), Unicode, timestamps, modes, symlinks, cancellation, no-clobber behavior, all worker settings, adaptive STORE, and ZIP64 files larger than 4 GiB. Additional tests cover the ZIP64 count boundary and adaptive scheduling under simulated memory pressure.

See [VERIFICATION.md](VERIFICATION.md) for exact verification scope. The universal build and archive engine have been verified; desktop interaction and Intel runtime behavior still require interactive validation.

## License

Squish is open source under the [MIT License](LICENSE).
