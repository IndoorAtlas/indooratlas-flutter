## Unreleased

* Update to latest Flutter (3.47): Dart 3, AGP 9.1, Gradle 9.3.1, Kotlin 2.4, Java 17, compileSdk 36, minSdk 24.
* Update the IndoorAtlas Android SDK to 3.8.1.
* Fix `IndoorAtlasListener` not starting positioning when it is enabled after being disabled.
* Android: request `BLUETOOTH_SCAN` (Android 12+, BLE scanning) and `NEARBY_WIFI_DEVICES` (Android 13+, Wi-Fi RTT), report the real result of the permission request, and ignore other plugins' permission requests.
* Android: implement `IndoorAtlas.setLocation` and `IAFloorplan.pointFromCoordinate` / `coordinateFromPoint`.
* Rewrite the example app to exercise positioning, and fix the unit tests.

## 0.0.1

* TODO: Describe initial release.
