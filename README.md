# Elgato Light Controller (Free Pascal / Lazarus)

A Linux GUI for controlling one or more Elgato Ring Light / Key Light devices over your local network. Lights are saved between runs and polled automatically to stay in sync with hardware button changes.

## Features

- **Multi-light support** — add as many lights as you want, control them individually or all at once
- **Persistent config** — light list (IP, name, last state) saved to `~/.config/elgato-light-controller/config.ini`
- **Two discovery methods:**
  - **Avahi/Zeroconf** — fast, finds lights advertising `_elg._tcp`
  - **Subnet scan** — reads the actual interface netmask via `ip addr` (works with /16, /20, /24, /28, etc.) and probes every host on port 9123. Capped at 4094 hosts for sanity.
- **Auto-connect on add** — reads current brightness/temperature from each light when first added
- **Live polling** — timer reads light state every 3 seconds, so the UI updates if someone changes settings via the hardware buttons or phone app
- **Linked mode** — toggle to control all lights together or individually
- **Custom names** — rename lights to "Key Light", "Fill Left", etc.
- **Presets** — Warm (3200K/60%), Neutral (5000K/70%), Cool (6500K/70%), Max Brightness (5000K/100%)
- **Keyboard shortcuts:**
  - `Ctrl+T` — Toggle power
  - `Ctrl+Up/Down` — Brightness ±5%
  - `Ctrl+Left/Right` — Color temperature ±10 mireds
  - `Ctrl+N` — Add new light
  - `Ctrl+D` — Discover (Avahi)
  - `Ctrl+R` — Reconnect all
- **Window position remembered** between runs

## Requirements

- **Lazarus IDE** (includes Free Pascal compiler)
  - Debian/Ubuntu: `sudo apt install lazarus`
  - Fedora: `sudo dnf install lazarus`
  - Arch: `sudo pacman -S lazarus`
- **avahi-utils** (optional, for Avahi discovery): `sudo apt install avahi-utils`

## Building

### Command line

```bash
cd elgato_light
lazbuild elgato_light.lpi
./elgato_light
```

### From Lazarus IDE

1. Open `elgato_light.lpi`
2. Press `F9` (Run) or `Ctrl+F9` (Compile)

## Usage

1. Launch `./elgato_light`
2. Click **Discover (Avahi)** or **Scan Local Network** to find lights automatically
3. Or click **Add...** to enter an IP/hostname manually
4. Lights are saved automatically — they'll be there next time you launch
5. Select a light in the list and use the controls on the right
6. Check **Link all** to control every light at once
7. Click **Clear All Lights** to wipe the saved list and start fresh

## Config file

Stored at `~/.config/elgato-light-controller/config.ini`:

```ini
[App]
LinkedMode=True
PollInterval=3000
LightCount=2

[Light0]
Name=Key Light
Address=192.168.1.42
Port=9123
On=True
Brightness=70
Temperature=200

[Light1]
Name=Fill Right
Address=192.168.1.43
Port=9123
On=True
Brightness=50
Temperature=250
```

Edit `PollInterval` (in ms) to change how often the app reads from the lights. Set to 0 to disable polling.

## Elgato REST API reference

All lights expose an HTTP API on port 9123:

| Endpoint | Method | Description |
|---|---|---|
| `/elgato/lights` | GET | Current state (on, brightness, temperature) |
| `/elgato/lights` | PUT | Set state |
| `/elgato/accessory-info` | GET | Product name, serial number, firmware |

Temperature uses **mireds**: 143 = 7000K (cool), 344 = 2900K (warm).

## Tips

- Assign static IPs to your lights via your router's DHCP settings
- DNS hostnames work too (e.g. `ringlight.local` if mDNS is configured)
- The subnet scan reads your actual netmask — it works on /16, /20, /24, /28, whatever your network uses
- Large subnets (bigger than /20) are capped at 4094 hosts to keep scan time reasonable
- Avahi is much faster than subnet scanning if available

## License

MIT
