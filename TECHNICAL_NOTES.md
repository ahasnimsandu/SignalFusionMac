# Technical Notes

## Signal Inputs

Signal Fusion uses two macOS radio APIs:

- `CoreBluetooth` for nearby Bluetooth Low Energy discovery.
- `CoreWLAN` for WiFi network scanning.

Each visible device is normalized into one internal `SignalDevice` model with:

- stable identifier
- radio kind
- display name
- RSSI
- TX power when advertised
- estimated distance
- confidence
- inferred bearing
- sample count
- trend
- first seen and last seen timestamps
- saved state

## Distance Estimation

Distance is calculated from RSSI using a path-loss model:

```text
distance = 10 ^ ((txPower - rssi) / (10 * pathLoss))
```

The app uses different defaults for Bluetooth and WiFi because the radios behave differently indoors.

## Smoothing

Live RSSI jumps a lot. Signal Fusion smooths distance values over time so objects do not jump around violently on the map.

Precision smoothing favors stability. Fast mode favors responsiveness.

## Direction Strategy

A normal MacBook does not provide a public macOS API for compass, UWB angle, or iPhone-style motion data. `CMMotionManager` is unavailable on macOS.

Signal Fusion therefore uses two practical strategies:

- Stable inferred slots for normal map placement.
- Sweep Locate mode, where the user slowly rotates or moves the MacBook and the app records which sweep angle had the strongest signal for each object.

This gives a useful tracking workflow without lying about hardware capability.

## Device Type Guessing

The app guesses object type from:

- radio kind
- SSID or Bluetooth advertised name
- identifier shape
- TX power presence
- RSSI strength
- common device keywords

The guess panel shows confidence and evidence so the user can decide whether to trust or override it.

## Saved Devices

Saved devices are stored locally in:

```text
~/Library/Application Support/SignalFusion/saved-devices.json
```

Saved records include:

- custom name
- selected category

The app also supports older saved-ID-only records and upgrades them automatically.

