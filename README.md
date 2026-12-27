# PowerHonk

A native [Navidrome](https://www.navidrome.org) music player for PowerPC Macs
running Mac OS X 10.4 Tiger.

PowerHonk streams your own music library over your home network to a Mac from
2003. It is a real Cocoa application, laid out like the iTunes of its day, and
light enough for a G4: decoding a 320k MP3 takes about 1.4% of a 1 GHz
processor, and a CD-quality FLAC about 0.9%.

## Features

**Playing**
- MP3 and FLAC are decoded on the Mac itself, without loss of quality on the
  way. Other formats are converted to MP3 by the server.
- Gapless playback, for live albums and anything that runs together.
- Seeking, shuffle, and repeat (all or one song).
- Random Mix (up to 500 songs from the whole library) and Shuffle All Songs.
- Media keys, plus shortcuts of your choice that work while another program is
  in front.

**Your library**
- Browse albums with cover art, or search the whole library by song.
- Playlists: create, rename, delete, add songs, reorder and remove them.
- Stars, shared with Navidrome and its other apps, and a list of starred songs.
- Plays are reported to Navidrome (scrobbling), so play counts stay right.
- File details for the selected song: format, bit rate, size and so on.

Everything works with a one-button mouse. Nothing is hidden in a right-click
menu.

## Requirements

- A Mac with a PowerPC G4 processor and Mac OS X 10.4 Tiger.
- A Navidrome server that the Mac can reach over plain HTTP.

It is developed for and tested on one machine: an iMac G4 (1 GHz, 1.25 GB of
memory) with 10.4.11, against a library of about 2,000 albums. A G5, Mac OS X
10.5, and other servers that speak the Subsonic API may work, but nobody has
tried them yet. Reports are welcome. It will not run on a G3.

## Installing

1. Download `PowerHonk-1.0.dmg` from the
   [releases page](https://github.com/swordfishdata/powerhonk/releases).
   Tiger's own browsers can no longer open GitHub, so grab something like Aquafox,
   or download it on a newer computer and copy it over with a USB stick or
   your network.
2. Open the disk image and drag PowerHonk onto the Applications folder.
3. Open PowerHonk and enter your server's address, such as `10.0.0.5:4533`,
   with your Navidrome user name and password.

To use another server or account later, choose *Connect to Server...* from the
PowerHonk menu.

## Using it

| To do this | Do this |
|---|---|
| Play | Double-click a song, or press Return |
| Switch between albums and playlists | Command-1, Command-2 |
| Search the library | Command-F |
| Play or pause | Space or Command-P |
| Next or previous song | Command-Right, Command-Left |
| Star | Command-D, or click the star |
| Shuffle on or off | Command-S |
| Shuffle all songs | Shift-Command-S |
| New playlist | Command-N, or the + button |
| New playlist from the selected songs | Shift-Command-N |
| Add songs to a playlist | Drag them onto it |
| Reorder a playlist | Drag its songs up or down |
| Rename or delete a playlist, or remove songs | The File menu (the Delete key also works) |
| Choose shortcuts that work in any program | *Keyboard Shortcuts...* in the PowerHonk menu |

Playlists that belong to another Navidrome user can be played but not changed.
That is Navidrome's rule, not PowerHonk's.

## Privacy and security

PowerHonk connects only to the server you enter. It does not check for updates,
collect statistics or report crashes. If you enter a name instead of a number
for the server, the Mac looks that name up through DNS, as any program would.

- Your password is stored in the Mac's Keychain. It is never sent as readable
  text: each request carries a salted MD5 token instead, as the Subsonic API
  defines.
- **The connection is not encrypted.** PowerHonk does not support HTTPS. Anyone
  who can listen on the network can see what you play, and can reuse a token to
  reach your account. Use it on a home network you trust, not across the open
  internet. A separate Navidrome account without administrator rights is a good
  idea.
- Navidrome itself may contact other services, such as Last.fm, depending on
  its settings.

## Known limits

- No HTTPS (see above).
- Nothing is stored for offline listening.
- The Mac does not go to sleep by itself while music is playing.

## Building

PowerHonk is cross-compiled on Linux. You need Docker, `make`, `curl`, and a C
compiler for the tests.

```
make toolchain   # once: downloads the inputs and builds the Docker image
make             # build/PowerHonk.app, a .tar.gz and a .dmg
make test        # runs the core's tests on Linux, with sanitizers
```

`make toolchain` builds [osxcross](https://github.com/tpoechtrager/osxcross)
(its `ppc-test` branch), Apple's GCC 4.2.1 and
[libdmg-hfsplus](https://github.com/planetbeing/libdmg-hfsplus) from source,
with every download checked against a pinned checksum. It also downloads the
Mac OS X 10.4u SDK. That SDK belongs to Apple and is not part of this
repository; check that Apple's license terms allow your use of it.

### How it is put together

- `core/`: portable C with no Mac dependencies. HTTP, JSON, the Subsonic API,
  decoding, and the player, which decodes on its own thread into a lock-free
  buffer. It is tested on Linux.
- `app/`: the Cocoa interface and CoreAudio output, in Objective-C 1.0 using
  only what Tiger offers. The interface is built in code, because the tool that
  compiles Mac interface files does not exist on Linux.
- `tests/`, `tools/`: the tests, and small programs for checking audio, speed
  and streaming on the Mac.
- `toolchain/`: everything needed to build for a PowerPC Mac on Linux.

`toolchain/check-tiger.sh` runs on every build and rejects a program that
Tiger's loader could not start.

## Credits

- [minimp3](https://github.com/lieff/minimp3) decodes MP3 (CC0).
- [dr_flac](https://github.com/mackron/dr_libs) by David Reid decodes FLAC
  (public domain or MIT-0).
- [Navidrome](https://www.navidrome.org) does all the work on the other end.
- Written with the help of Claude, Anthropic's AI model.

PowerHonk is an independent project, not connected with Navidrome or Apple.

## License

PowerHonk is free software under the [GNU General Public License, version
3](LICENSE). It comes with no warranty.

