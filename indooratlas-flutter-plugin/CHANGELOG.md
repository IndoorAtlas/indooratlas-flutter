## Unreleased

* Update to latest Flutter (3.47): Dart 3, AGP 9.1, Gradle 9.3.1, Kotlin 2.4, Java 17, compileSdk 36, minSdk 24.
* Update the IndoorAtlas Android SDK to 3.8.1.
* Fix `IndoorAtlasListener` not starting positioning when it is enabled after being disabled.
* Android: request `BLUETOOTH_SCAN` (Android 12+, BLE scanning) and `NEARBY_WIFI_DEVICES` (Android 13+, Wi-Fi RTT), report the real result of the permission request, and ignore other plugins' permission requests.
* Android: implement `IndoorAtlas.setLocation` and `IAFloorplan.pointFromCoordinate` / `coordinateFromPoint`.
* iOS: update the IndoorAtlas iOS SDK to 3.8.1 and the minimum iOS version to 15.0 (Flutter 3.47).
* iOS: implement `IndoorAtlas.setLocation` and `IAFloorplan.pointFromCoordinate` / `coordinateFromPoint`.
* iOS: fix `IAFloorplan.topRight` latitude, and always send a POI / geofence payload like Android does.
* Rewrite the example app to exercise positioning, and fix the unit tests.

## 0.0.1

* TODO: Describe initial release.
