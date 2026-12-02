# IndoorAtlas Flutter Plugin

IndoorAtlas SDK for flutter/dart, easily develop cross-platform applications

This project is still under development

Easily integratable UI and map widgets will come later

## Getting Started

Add this to your `pubspec.yaml`
```
indooratlas:
  git:
      url: https://github.com/IndoorAtlas/indooratlas-flutter.git
      ref: develop
      path: indooratlas-flutter-plugin
```

Requirements: Flutter 3.47 or newer (Dart 3.13+). The Android side is built with
AGP 9, Gradle 9 and Java 17, and needs `minSdk` 24 or higher (the Flutter default).

Declare these permissions in your app's `android/app/src/main/AndroidManifest.xml`:
`INTERNET`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_STATE`, `ACCESS_COARSE_LOCATION`,
`ACCESS_FINE_LOCATION`, `BLUETOOTH_SCAN` (Android 12+) and `NEARBY_WIFI_DEVICES` (Android 13+).
When your app targets API 31 / 33 or higher, the IndoorAtlas SDK uses BLE scanning
(`BLUETOOTH_SCAN`) and Wi-Fi RTT (`NEARBY_WIFI_DEVICES`) only if these are granted; normal Wi-Fi
scanning needs only location. The plugin requests them at runtime. See `example/` for a working app.

On iOS the minimum version is 15.0 (the Flutter 3.47 default). Add these usage descriptions to your
`ios/Runner/Info.plist`: `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`,
`NSLocationAlwaysUsageDescription`, `NSBluetoothAlwaysUsageDescription`, `NSBluetoothPeripheralUsageDescription`
and `NSMotionUsageDescription`. The IndoorAtlas SDK warns about missing keys and positioning may be degraded.

## Geofences

Geofence enter/exit events are delivered as an `IAGeofenceEvent` (the transition and the
geofences) to `IAListener.onGeofence`, or to the `onGeofence` callback of `IndoorAtlasListener`.
There are two sources of geofences. Currently they are supported on Android only.

- The geofences defined in the IndoorAtlas CMS: set `cloudGeofences: true` in `IAConfiguration`
  (off by default).
- Geofences added from the app: `IndoorAtlas.addGeofences` and `IndoorAtlas.removeGeofences`.
  A geofence is a polygon of at least 3 coordinates. With `floor: null` it applies to every
  floor, and the optional payload is a JSON object as text. Adding a geofence that has the same
  id replaces the old one.

```dart
IndoorAtlas.configure(IAConfiguration(apiKey: key, cloudGeofences: true));

await IndoorAtlas.addGeofences([
  IAGeofence(
    id: 'lobby',
    name: 'Lobby',
    floor: 1,
    coordinates: [
      IACoordinate(60.0, 24.0),
      IACoordinate(60.0, 24.001),
      IACoordinate(60.001, 24.001),
      IACoordinate(60.001, 24.0),
    ],
  ),
]);

IndoorAtlasListener(
  name: 'geofences',
  onGeofence: (event) => print('${event.transition.name} ${event.geofences.map((g) => g.name)}'),
);
```

This project is a starting point for a Flutter
[plug-in package](https://flutter.dev/developing-packages/),
a specialized package that includes platform-specific implementation code for
Android and/or iOS.

For help getting started with Flutter, view our
[online documentation](https://flutter.dev/docs), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

