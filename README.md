# Device Batteries

Glanceable **accessory battery** in the macOS menu bar. Control Centre already knows AirPods and some pads; this puts a short % back on the bar so you do not have to open anything.

| Menu bar | Meaning |
|----------|---------|
| `🎧84` | AirPods connected; the lower bud |
| `P41` | PlayStation controller connected |
| `🎧84 P41` | both |
| `—` | neither connected |

Turns orange under ~35% and red under ~20. Hover for a one-line tooltip. Click for left / right / case on AirPods, and charge state on the pad.

AirPods % is what macOS already cached for Bluetooth (the same store Control Centre uses). Pad % is the public Game Controller framework. Not a drain-time estimate, and not a promise for Sony/Bose headsets.

Works on a laptop or a desktop. Universal binary (Intel + Apple Silicon). macOS 12+.

## Install

Prebuilt app. No Xcode, no Homebrew, no sudo. User-space only (`~/Applications` + a login LaunchAgent).

**[Download the latest release](https://github.com/hologram2016/macos-device-batteries/releases/latest)**

Or install in one step:

```bash
curl -fsSL https://raw.githubusercontent.com/hologram2016/macos-device-batteries/main/install.sh | bash
```

Prefer to read it first:

```bash
curl -fsSL https://raw.githubusercontent.com/hologram2016/macos-device-batteries/main/install.sh -o /tmp/install-device-batteries.sh
less /tmp/install-device-batteries.sh
bash /tmp/install-device-batteries.sh
```

Starts at every login after boot. Connect the AirPods or pad — the dash should become a percentage within about 15 seconds. When a newer release exists, the menu shows **Update to …** — click to download and restart.

```bash
device-batteries            # status
device-batteries stop
device-batteries start
device-batteries uninstall
```

## Notes

- macOS can still show AirPods in Control Centre / the Bluetooth menu. This is the glance; that is the system UI.
- Percentages are live readouts, not a time-to-empty. The glance uses the weaker AirPod so one dead bud is obvious.
- Serial number and machine identity are not shown or logged.
