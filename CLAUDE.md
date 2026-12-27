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

## Layout
- `core/`: portable C. HTTP, JSON, Subsonic API, MP3/FLAC decoder, and the
  player (worker thread decoding into a lock-free ring buffer), and `ph_queue`
  (shuffle order, and when a play counts for scrobbling).
- `app/`: Cocoa UI (`PHController`), login sheet and Keychain (`PHLogin`), name sheet (`PHName`),
  media keys and global shortcuts (`PHKeys`),
  display and cover art views (`PHDisplay`), AudioUnit output (`ph_audio`).
  `ph_audio` enlarges the hardware buffer on purpose: with the default, a
  screenshot stalled the machine and the output looped as a loud honk. Network calls run on detached threads; replies
  carry a request number so stale ones are dropped.
- `app/icon/`: `goose.svg` and the committed `PowerHonk.icns` made from it by
  `make-icns.py` (Tiger needs the old run-length formats, up to 128 px).
- `third_party/`: unmodified minimp3 and dr_flac. Other formats are converted
  to MP3 by the server.

## Build
- `make toolchain` once: downloads pinned inputs, builds the Docker image.
- `make`: builds `build/PowerHonk.app`, a `.tar.gz` and a `.dmg` of it, and runs
  `toolchain/check-tiger.sh`, which rejects load commands newer than 10.4.
- `make test`: core tests on Linux with sanitizers. `make` also builds
  `build/ph-*` tools to run on the iMac: `test` (core tests), `ls` (library
  lister), `tone` (audio check), `bench` (decode speed), `play` (streaming).
- The test tools read the login from `navidrome.conf` (gitignored; never
  print or commit it).
- MP3 checksums from `ph-bench` differ between machines because of fused
  multiply-add rounding; `ph-bench-exact` matches a scalar Linux build. FLAC
  must always match.

## Toolchain
- osxcross `ppc-test` for cctools/ld64, plus Apple GCC 4.2.1 (5575.11), C and
  Objective-C only. libgcc is Apple's binary from the SDK.
- `toolchain/patch-ld64.sh` carries two ld64 fixes needed to link the SDK's
  `crt1.o`. The `-mlong-branch` warning about `crt1.o` is harmless.
- `toolchain/make-dmg.sh` makes the disk image with libdmg-hfsplus. The version
  in `app/Info.plist` names it; `app/Credits.rtf` is shown in the About window.
- The SDK is Apple's: `toolchain/tarballs/` is gitignored, never commit it.
