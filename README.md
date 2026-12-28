# Squish 1.2

Native macOS Finder ZIP shortcut (macOS 12+, universal Apple Silicon + Intel).
Select files or directories in Finder and press **⌘L**. The original upper-right progress panel remains unchanged in layout. Reopen Squish to show its settings; closing settings leaves it running as an agent without a Dock icon.

## Compression modes
- **Fast** (default): parallel DEFLATE level 1; sample three portions of files ≥256 KiB and choose ZIP STORE if all samples are effectively incompressible. It does not depend on file extensions. Sampling can occasionally misclassify heterogeneous files; choose Balanced if achieving a smaller archive matters more.
- **Balanced**: parallel level 6 DEFLATE for nonempty regular files, preserving stronger compression.
- **Auto** (default): up to eight workers on large inputs; fewer on small jobs. Manually choose 1, 2, 4, 6, or 8 workers in Settings. Archive jobs are queued so multiple requests do not create unbounded pools.

The native C engine uses system zlib, bounded in-order batches of independent file entries and 2 MiB raw-DEFLATE chunks, previous-block 32 KiB dictionaries, CRC32 combination, and standard ZIP/ZIP64 records. It makes one metadata enumeration off the main thread. The UI shows source bytes completed, not an elapsed-time guess. Symlinks are stored as links instead of followed; directory entries, Unicode names, Unix modes and modification times are preserved. Resource forks, ACLs and arbitrary extended attributes are not serialized by this ZIP engine. Special files such as FIFOs are rejected. An exclusive temporary file and an atomic no-clobber rename protect existing archives. Graceful cancellation removes incomplete output.

## Build
Open Squish.xcodeproj with Xcode, choose Release, or run:
```sh
xcodebuild -project Squish.xcodeproj -scheme Squish -configuration Release \
  -derivedDataPath .build CODE_SIGNING_ALLOWED=NO 'ARCHS=arm64 x86_64' \
  ONLY_ACTIVE_ARCH=NO ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO build
codesign --force --sign - --entitlements Squish/Squish.entitlements \
  .build/Build/Products/Release/Squish.app
```
The supplied app uses an ad-hoc local signature and is not notarized. The previous installation remains untouched during development. Quit the old version before replacing it. Finder access will be requested if macOS requires reauthorization.

## Tests
```sh
python3 Tests/test_engine.py --zip64
```
This compiles and exercises the exact ZIP engine using a command-line harness. Set SQUISH_ENGINE_OBJECT to a native-architecture ZipEngine.o from Xcode to test that object directly. The suite validates SHA-256, system unzip, worker counts, Unicode filenames, symlinks, permissions, timestamps, empty directories, adaptive STORE, cancellation, no-clobber, special-file rejection and >4 GiB ZIP64 uncompressed sizes. Tests/extended_zip64.py additionally tests the ZIP64 count boundary using the harness.

The settings and progress views are native SwiftUI/AppKit. Actual GUI launch/reopen, Finder Apple Events permission dialog, hotkey, login item and Intel runtime behavior require an interactive smoke test on the target Mac; the build and archive engine tests do not exercise GUI interaction.
