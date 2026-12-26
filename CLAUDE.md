# PowerHonk

Native Cocoa Navidrome/Subsonic player for an iMac G4 (1 GHz, 1.25 GB RAM)
running Mac OS X 10.4.11. Plain HTTP on the LAN.

## Constraints
- Cross-compiled on Linux in Docker against the **10.4u SDK, not 10.5**.
- Objective-C 1.0 only: no properties, fast enumeration, `@autoreleasepool`,
  ARC or blocks. Manual retain/release. No `NSInteger`/`CGFloat` (10.5+).
- Audio output is a CoreAudio AudioUnit. No AudioQueue or AudioFileStream.
- Portable C core, tested natively on Linux, under a thin Cocoa layer. The
  target is big-endian and 32-bit; the Linux host is neither.
- UI is built in code; there is no nib compiler on Linux.

## Build
- `make toolchain` once: downloads pinned inputs, builds the Docker image.
- `make`: builds `build/PowerHonk.app` and `build/PowerHonk.tar.gz`, and runs
  `toolchain/check-tiger.sh`, which rejects load commands newer than 10.4.
- `make test`: core tests on Linux with sanitizers. `make` also builds
  `build/ph-test` (same tests), `build/ph-ls` (library lister) and
  `build/ph-tone` (audio check) to run on the iMac.
- The test tools read the login from `navidrome.conf` (gitignored; never
  print or commit it).

## Toolchain
- osxcross `ppc-test` for cctools/ld64, plus Apple GCC 4.2.1 (5575.11), C and
  Objective-C only. libgcc is Apple's binary from the SDK.
- `toolchain/patch-ld64.sh` carries two ld64 fixes needed to link the SDK's
  `crt1.o`. The `-mlong-branch` warning about `crt1.o` is harmless.
- The SDK is Apple's: `toolchain/tarballs/` is gitignored, never commit it.
