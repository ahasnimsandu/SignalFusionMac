# Signal Fusion

![Signal Fusion icon](Resources/SignalFusionIcon-1024.png)

Signal Fusion is a native macOS app for discovering nearby Bluetooth and WiFi transmitters, estimating their distance from your Mac, and organizing them as named, saved objects on a live signal map.

It is built for the feeling of a small radio-intelligence console: your MacBook sits at the center, nearby devices appear as pins, and each object gets live signal stats, distance estimates, type guesses, rename controls, and saved-device tracking.

## What It Does

- Scans nearby Bluetooth Low Energy transmitters.
- Scans nearby WiFi networks visible to macOS.
- Estimates distance using RSSI signal strength and calibrated path-loss models.
- Combines live signal smoothing with confidence scoring.
- Shows objects as pins on a map with the MacBook in the center.
- Supports Sweep Locate mode for better inferred direction.
- Lets you rename devices and save them by Bluetooth or WiFi identifier.
- Guesses whether a signal is a router, phone hotspot, smart tag, wearable, audio device, computer, TV/media device, printer, BLE beacon, or unknown object.
- Opens a deep stats panel when you click a device.
- Ships with a polished macOS liquid-glass app icon.
- Builds into a real `.app` bundle and installable `.dmg`.

## Deep Device Stats

Click any detected device to inspect:

- RSSI in dBm
- estimated distance
- confidence score
- sample count
- first-seen duration
- last-seen status
- approaching / holding / moving-away trend
- inferred bearing
- radio type
- calibration model
- saved status
- guessed object type
- guess confidence
- manufacturer or behavior hint
- evidence used for the guess
- raw Bluetooth or WiFi identifier

## Important Reality Check

Signal Fusion does not pretend a MacBook has magic radar hardware.

macOS gives access to Bluetooth and WiFi signal strength, but a normal MacBook does not expose iPhone-style motion sensors, compass heading, or UWB direction finding. Because of that:

- Distance is an estimate from radio strength, not a ruler measurement.
- Direction is inferred, not true compass direction.
- Sweep Locate improves direction guesses by watching which manual sweep angle receives the strongest signal.
- Walls, bodies, furniture, antenna orientation, and reflections can change RSSI heavily.

That honest limitation is why the app shows confidence, evidence, signal quality, and calibration details.

## Technology Used

- Swift
- SwiftUI
- AppKit
- CoreBluetooth
- CoreWLAN
- macOS app bundle packaging
- `hdiutil` for DMG creation
- `codesign` ad-hoc signing for local installation
- Python + Pillow for generating the icon artwork
- `iconutil` for `.icns` creation

## Project Structure

```text
SignalFusionMac/
├── Package.swift
├── README.md
├── LICENSE
├── RELEASE_NOTES.md
├── TECHNICAL_NOTES.md
├── Resources/
│   ├── SignalFusion.icns
│   ├── SignalFusion.iconset/
│   └── SignalFusionIcon-1024.png
├── Sources/
│   └── SignalFusion/
│       └── main.swift
├── script/
│   ├── build_and_run.sh
│   └── make_dmg.sh
└── dist/
    ├── SignalFusion.app
    └── SignalFusion.dmg
```

## Build And Run

From this folder:

```bash
./script/build_and_run.sh
```

Build without launching:

```bash
./script/build_and_run.sh --build-only
```

Build and verify launch:

```bash
./script/build_and_run.sh --verify
```

## Create The Installer

```bash
./script/make_dmg.sh
```

The script creates:

```text
dist/SignalFusion.dmg
~/Downloads/SignalFusion.dmg
```

## Current Installer Location

```text
/Users/ahaspremakumara/Downloads/SignalFusion.dmg
```

## Repository Location

```text
/Users/ahaspremakumara/Documents/New project/SignalFusionMac
```

## macOS Permissions

The app may ask for Bluetooth access. WiFi scanning can also be restricted by macOS privacy and location/network rules depending on system settings.

If scanning is blocked, check:

- System Settings -> Privacy & Security -> Bluetooth
- System Settings -> Privacy & Security -> Location Services
- System Settings -> WiFi is enabled

## Release Status

Version: `1.0`

Status: local installable macOS app, DMG generated and verified.

