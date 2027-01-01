# arduino-cli (not in git)

The signed `arduino-cli.exe` binary (about 40 MB) is **not** stored in
this git repository. It is bundled in the Release zip downloads
instead, so a Release build works out of the box on Windows.

If you build from source:

- either download a Release zip and copy `arduino-cli.exe` into this
  folder (`app/assets/arduino-cli/`) before building, or
- install arduino-cli yourself (https://arduino.github.io/arduino-cli/)
  and point Ardestan at it in File > Preferences, or put it on PATH
  (the only option on macOS/Linux).

arduino-cli is GPL-3.0 software by Arduino; Ardestan runs it as a
separate program. See ../../../../THIRD-PARTY-NOTICES.md.
