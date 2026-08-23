# Release Notes

## 1.0

Initial installable macOS release.

### Added

- Native SwiftUI macOS app.
- Bluetooth Low Energy scanning.
- WiFi network scanning.
- Signal map with MacBook centered.
- Distance estimation from RSSI.
- Live scan smoothing.
- Sweep Locate mode for stronger direction inference.
- Device pins with signal halos and range rings.
- Rename and save device controls.
- Advanced device stats inspector.
- Object type guessing with confidence and evidence.
- Local saved-device storage.
- Custom liquid-glass macOS app icon.
- App bundle generation.
- DMG installer generation.

### Known Limits

- Distance is approximate because RSSI is affected by walls, reflections, and antenna direction.
- Direction is inferred unless the user performs Sweep Locate calibration.
- WiFi and Bluetooth scanning may require macOS permissions.

