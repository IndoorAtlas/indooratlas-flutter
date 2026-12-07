## Unreleased

* Update to latest Flutter (3.47): Dart 3, AGP 9.1, Gradle 9.3.1, Kotlin 2.4, Java 17, compileSdk 36, minSdk 24.
* Update the IndoorAtlas Android SDK to 3.8.1.
* Fix `IndoorAtlasListener` not starting positioning when it is enabled after being disabled.
* Android: request `BLUETOOTH_SCAN` (Android 12+, BLE scanning) and `NEARBY_WIFI_DEVICES` (Android 13+, Wi-Fi RTT), report the real result of the permission request, and ignore other plugins' permission requests.
* Android: implement `IndoorAtlas.setLocation` and `IAFloorplan.pointFromCoordinate` / `coordinateFromPoint`.
* iOS: update the IndoorAtlas iOS SDK to 3.8.1 and the minimum iOS version to 15.0 (Flutter 3.47).
* iOS: implement `IndoorAtlas.setLocation` and `IAFloorplan.pointFromCoordinate` / `coordinateFromPoint`.
* iOS: fix `IAFloorplan.topRight` latitude, and always send a POI / geofence payload like Android does.
* Android and iOS: geofence events. `IAListener.onGeofence` / `IndoorAtlasListener.onGeofence` receive an `IAGeofenceEvent` when the device enters or exits a geofence. The geofences of the IndoorAtlas CMS are monitored with `IAConfiguration.cloudGeofences` (off by default), and geofences can be added from the app with `IndoorAtlas.addGeofences` / `removeGeofences`.
* `IAGeofence.floor` is now nullable (null: every floor) and defaults to null instead of 0. Fix the polygon of the geofences of a venue, which only had its first vertex (also on iOS, where the floor of a geofence without a floor was 0).
* iOS: the SDK monitors the CMS geofences automatically, so with `cloudGeofences: false` their events are dropped by the plugin.
* Android: an error thrown by a native method now reaches dart as a `PlatformException` with the exception type as the code, its message, and the stack trace as the details.
* Document that a changed positioning mode or output filter is not applied to running positioning on Android (iOS applies it at once), and how to change them: remove all the listeners, configure, and subscribe again. Android logs a warning when it ignores such a change.
* Rewrite the example app to exercise positioning, and fix the unit tests.
* Re-applying unchanged options, or changing the output thresholds or positioning mode, no longer restarts native positioning (a restart cold-starts the SDK, which loses accuracy and fails the first wayfinding route). Android and iOS.

## 0.0.1

* TODO: Describe initial release.
