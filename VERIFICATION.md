# Squish 1.3 verification

Platform: Apple M1, 8 GiB RAM, macOS 15.7.1. Universal arm64/x86_64 Release built with native C -O3, Swift -Osize. Benchmarks used the native ARM64 objects linked from the Xcode Release builds of Squish 1.2 and 1.3 in the same CLI harness.

## Scheduler workloads

Three alternating-order runs; median seconds, 64 MiB big inputs and 1,200 tiny files. Synthetic data, backend only; short measurements fluctuate with I/O and other system activity. ZIP SHA-256 matched exactly between engines on all eight workloads (plus verified file contents and Apple system unzip).

| Workload | 1.2 | 1.3 | 1.3 peak additional workers |
|---|---:|---:|---:|
| Small input | .0064 | .0078 | 0 |
| 1,200 tiny files | .0311 | .0306 | 0 |
| 1,000 independent 16 KiB | .0786 | .0643 | 4 |
| Unknown moderately compressible | .1634 | .1664 | 8 |
| Random / STORE | .1414 | .1481 | 1 |
| Very compressible / Balanced | .0425 | .0424 | 8 |
| 16 independent files | .1641 | .1383 | 8 |
| Mixed size/type archive | .2478 | .2529 | 8 |

The main improvement is appropriate use of resources, not guaranteed further speedup on every workload. The many-independent-files measurements improved by roughly 16–18%; the other heavy workloads stayed close to baseline.

An additional targeted five-run check on 1,000 moderately compressible independent 16 KiB files gave 1.2 median .07816 s versus 1.3 .06055 s, four additional workers, 9,444,608 bytes estimated queue reservation, byte-identical ZIP. Micro-files ≤1 KiB can run inline; up to four selected entries ≤16 KiB also qualify.

## Admission / pressure
- Auto normal: 8 workers, 66,753,120 bytes maximum estimated outstanding transient queue allocation (<64 MiB).
- Auto warning: 4 workers, 33,376,560 bytes (<32 MiB).
- Auto critical: 1 worker, 4,768,080 bytes (<8 MiB).
- Manual 2 normal and manual 4 warning: 2 workers, 19,072,320 bytes.
- Forced transition from normal to critical after 8 MiB processed: 18 normal and 14 critical admissions. Critical reservations fell to 4,768,080 bytes after existing work retired. The archive was valid and the payload verified.
- Tiny files run inline; random STORE jobs used one additional worker and roughly 16 MiB of estimated outstanding queue allocation.
- These are scheduler reservations/observed worker counts, not measured process RSS, energy impact, or total OS memory use. Pressure delivery is integrated through a native DispatchSource; pressure behavior was tested via the same native C callback with injected states rather than intentionally stressing the user's live system.

The full native-engine suite passed Unicode, timestamps, modes, symlinks, directory entries, collision protection, cancellation and all configured worker counts, plus 4 GiB + 123 B ZIP64 and the ZIP64 count boundary of 65,537 entries. Integrity was checked via the system unzip and streamed SHA-256.

## Integration
Upper-right progress panel source and icon unchanged. GUI launch, Finder hotkey, reopen settings, login item, and Intel runtime were not interactively exercised; the existing installed application was left untouched. Installer DMG has verified HFS+ image checksum, Finder icon/background metadata, universal binary, and valid ad-hoc code signature; it is not notarized.
