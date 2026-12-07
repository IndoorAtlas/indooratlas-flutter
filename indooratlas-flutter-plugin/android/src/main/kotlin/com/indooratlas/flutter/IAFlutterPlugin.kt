package com.indooratlas.flutter

import androidx.annotation.NonNull
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.PointF
import android.Manifest
import android.util.Log
import org.json.JSONObject

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry.RequestPermissionsResultListener

import com.indooratlas.android.sdk.IALocation
import com.indooratlas.android.sdk.IALocationRequest
import com.indooratlas.android.sdk.IAOrientationRequest
import com.indooratlas.android.sdk.IALocationListener
import com.indooratlas.android.sdk.IALocationManager
import com.indooratlas.android.sdk.IARegion
import com.indooratlas.android.sdk.IARoute
import com.indooratlas.android.sdk.IAOrientationListener
import com.indooratlas.android.sdk.IAWayfindingListener
import com.indooratlas.android.sdk.IAWayfindingRequest
import com.indooratlas.android.sdk.IAGeofence
import com.indooratlas.android.sdk.IAGeofenceEvent
import com.indooratlas.android.sdk.IAGeofenceListener
import com.indooratlas.android.sdk.IAGeofenceRequest
import com.indooratlas.android.sdk.IAPOI
import com.indooratlas.android.sdk.resources.IAFloorPlan
import com.indooratlas.android.sdk.resources.IALatLng
import com.indooratlas.android.sdk.resources.IAVenue

class IAFlutterResult {
}

private fun IAPOI2Map(poi: IAPOI): Map<String, Any> {
  return mapOf(
    "type" to "Feature",
    "id" to poi.id,
    "properties" to mapOf(
      "name" to poi.name,
      "floor" to poi.floor,
      "payload" to poi.payload.toString()
    ),
    "geometry" to mapOf(
      "type" to "Point",
      "coordinates" to listOf(poi.location.longitude, poi.location.latitude)
    )
  )
}

private fun IAGeofence2Map(geofence: IAGeofence): Map<String, Any> {
  // the SDK edges are {lat, lon}, GeoJSON positions are [lon, lat]
  val ring: List<List<Double>> = geofence.edges.map { listOf(it[1], it[0]) }
  val properties = mutableMapOf<String, Any>(
    "name" to (geofence.name ?: ""),
    "payload" to (if (geofence.hasPayload()) geofence.payload.toString() else "")
  )
  // a geofence without a floor applies to every floor
  if (geofence.hasFloor()) properties["floor"] = geofence.floor
  return mapOf(
    "type" to "Feature",
    "id" to geofence.id,
    "properties" to properties,
    "geometry" to mapOf(
      "type" to "Polygon",
      "coordinates" to listOf(ring)
    )
  )
}

private fun IAGeofenceEvent2Map(event: IAGeofenceEvent): Map<String, Any> {
  return mapOf(
    "type" to (if (event.geofenceTransition == IAGeofence.GEOFENCE_TRANSITION_ENTER) "enter" else "exit"),
    "geofences" to event.triggeringGeofences.map { IAGeofence2Map(it) }
  )
}

// Builds a geofence from the map that IAGeofence.toMap() sends from dart
private fun IAGeofenceFromMap(map: Map<*, *>): IAGeofence {
  val builder = IAGeofence.Builder()
    .withId(map["id"] as String)
    .withName(map["name"] as String)
    .withEdges((map["coordinates"] as List<*>).map { c ->
      val position = c as List<*>
      doubleArrayOf((position[0] as Number).toDouble(), (position[1] as Number).toDouble())
    })
  (map["floor"] as? Int)?.let { builder.withFloor(it) }
  val payload = map["payload"] as? String
  if (!payload.isNullOrEmpty()) builder.withPayload(JSONObject(payload))
  return builder.build()
}

private fun IAFloorplan2Map(floorplan: IAFloorPlan): Map<String, Any> {
  return mapOf(
    "id" to floorplan.id,
    "name" to floorplan.name,
    "url" to floorplan.url,
    "floorLevel" to floorplan.floorLevel,
    "bearing" to floorplan.bearing,
    "bitmapWidth" to floorplan.bitmapWidth,
    "bitmapHeight" to floorplan.bitmapHeight,
    "widthMeters" to floorplan.widthMeters,
    "heightMeters" to floorplan.heightMeters,
    "metersToPixels" to floorplan.metersToPixels,
    "pixelsToMeters" to floorplan.pixelsToMeters,
    "bottomLeft" to listOf(floorplan.bottomLeft.longitude, floorplan.bottomLeft.latitude),
    "bottomRight" to listOf(floorplan.bottomRight.longitude, floorplan.bottomRight.latitude),
    "center" to listOf(floorplan.center.longitude, floorplan.center.latitude),
    "topLeft" to listOf(floorplan.topLeft.longitude, floorplan.topLeft.latitude),
    "topRight" to listOf(floorplan.topRight.longitude, floorplan.topRight.latitude)
  )
}

private fun IAVenue2Map(venue: IAVenue): Map<String, Any> {
  var map = mutableMapOf<String, Any>(
    "id" to venue.id,
    "name" to venue.name
  )
  var plans: List<Map<String, Any>> = venue.floorPlans.map { IAFloorplan2Map(it) }
  if (plans.isNotEmpty()) map["floorPlans"] = plans
  var fences: List<Map<String, Any>> = venue.geofences.map { IAGeofence2Map(it) }
  if (fences.isNotEmpty()) map["geofences"] = fences
  var pois: List<Map<String, Any>> = venue.poIs.map { IAPOI2Map(it) }
  if (pois.isNotEmpty()) map["pois"] = pois
  return map
}

private fun IARegion2Map(region: IARegion): Map<String, Any> {
  var map = mutableMapOf<String, Any>(
    "regionId" to region.id,
    "timestamp" to region.timestamp,
    "regionType" to region.type
  )
  if (region.floorPlan != null) {
    map["floorPlan"] = IAFloorplan2Map(region.floorPlan);
  }
  if (region.venue != null) {
    map["venue"] = IAVenue2Map(region.venue);
  }
  return map
}

private fun IALocation2Map(location: IALocation): Map<String, Any> {
  var map = mutableMapOf<String, Any>(
    "latitude" to location.latitude,
    "longitude" to location.longitude,
    "accuracy" to location.accuracy,
    "altitude" to location.altitude,
    "heading" to location.bearing,
    "floorCertainty" to location.floorCertainty,
    "flr" to location.floorLevel,
    "velocity" to location.toLocation().speed,
    "timestamp" to location.time
  )
  if (location.region != null) {
    map["region"] = IARegion2Map(location.region)
    if (location.region.floorPlan != null) {
      val point = location.region.floorPlan.coordinateToPoint(location.latLngFloor)
      map["pix_x"] = point.x
      map["pix_y"] = point.y
    }
  }
  return map
}

private fun IARoutePoint2Map(rp: IARoute.Point): Map<String, Any> {
   return mapOf(
      "latitude" to rp.latitude,
      "longitude" to rp.longitude,
      "floor" to rp.floor
   )
}

private fun IARoute2Map(route: IARoute): Map<String, Any> {
   var legs: List<Map<String, Any>> = route.legs.map { leg ->
     mapOf(
         "begin" to IARoutePoint2Map(leg.begin),
         "end" to IARoutePoint2Map(leg.end),
         "length" to leg.length,
         "direction" to leg.direction,
         "edgeIndex" to (leg.edgeIndex ?: -1))
   }
   return mapOf(
      "legs" to legs,
      "error" to route.error.name
   )
}

// Separated from IAFlutterPlugin to avoid requiring java dependency in the app that uses this plugin
// (Causes compiler failure)
class IAFlutterEngine (context: Context, channel: MethodChannel): IALocationListener, IARegion.Listener, IAOrientationListener, IAWayfindingListener, IAGeofenceListener, RequestPermissionsResultListener {
  var activityBinding: ActivityPluginBinding? = null
    get() = field
    set(value) {
      if (field != null) {
        val old = field as ActivityPluginBinding
        old.removeRequestPermissionsResultListener(this)
      }
      if (value != null) {
        value.addRequestPermissionsResultListener(this)
      }
      field = value
    }

  private val _handler = Handler(Looper.getMainLooper())
  private val _context: Context = context
  private val _channel: MethodChannel = channel
  private var _locationManager: IALocationManager? = null
  private var _locationRequest = IALocationRequest.create()
  private var _orientationRequest = IAOrientationRequest(1.0, 1.0)
  private var _locationServiceRunning = false
  // floorplans seen in regions and locations, needed for the coordinate <-> pixel conversions
  private val _floorPlans = mutableMapOf<String, IAFloorPlan>()
  // geofences added from the app, and whether the geofences defined in the CMS are monitored
  private val _geofences = LinkedHashMap<String, IAGeofence>()
  private var _cloudGeofences = false
  private var _geofencesRegistered = false

  private val PERMISSION_REQUEST_CODE = 444444

  // BLUETOOTH_SCAN (Android 12, API 31) and NEARBY_WIFI_DEVICES (Android 13, API 33) are runtime
  // permissions. The IndoorAtlas SDK uses them for BLE scanning and Wi-Fi RTT ranging when the app
  // targets those API levels (normal Wi-Fi scanning only needs location). They are in the same
  // "Nearby devices" permission group, so the user sees one prompt. A denial does not block
  // positioning, but the SDK then lacks that signal.
  // https://github.com/IndoorAtlas/android-sdk/pull/609
  private val PERMISSIONS: Array<String> = buildList {
    add(Manifest.permission.CHANGE_WIFI_STATE)
    add(Manifest.permission.ACCESS_WIFI_STATE)
    add(Manifest.permission.ACCESS_COARSE_LOCATION)
    add(Manifest.permission.ACCESS_FINE_LOCATION)
    add(Manifest.permission.INTERNET)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      add(Manifest.permission.BLUETOOTH_SCAN)
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      add(Manifest.permission.NEARBY_WIFI_DEVICES)
    }
  }.toTypedArray()

  override fun onStatusChanged(@NonNull provider: String, status: Int, bundle: Bundle?) {
    var mappedStatus = 0;
    if (status == IALocationManager.STATUS_OUT_OF_SERVICE) {
       mappedStatus = 0;
    } else if (status == IALocationManager.STATUS_TEMPORARILY_UNAVAILABLE) {
       mappedStatus = 1;
    } else if (status == IALocationManager.STATUS_AVAILABLE) {
       mappedStatus = 2;
    } else if (status == IALocationManager.STATUS_LIMITED) {
       mappedStatus = 3;
    } else {
      // figure out how to return error
    }
    _channel.invokeMethod("onStatusChanged", listOf(mappedStatus))
  }

  private fun rememberFloorPlans(region: IARegion?) {
    region?.floorPlan?.let { _floorPlans[it.id] = it }
    region?.venue?.floorPlans?.forEach { _floorPlans[it.id] = it }
  }

  override fun onLocationChanged(@NonNull location: IALocation) {
    rememberFloorPlans(location.region)
    _channel.invokeMethod("onLocationChanged", listOf(IALocation2Map(location)))
  }

  override fun onEnterRegion(@NonNull region: IARegion) {
    rememberFloorPlans(region)
    _channel.invokeMethod("onEnterRegion", listOf(IARegion2Map(region)))
  }

  override fun onExitRegion(@NonNull region: IARegion) {
    _channel.invokeMethod("onExitRegion", listOf(IARegion2Map(region)))
  }

  override fun onOrientationChange(timestamp: Long, @NonNull quaternion: DoubleArray) {
    _channel.invokeMethod("onOrientationChanged", listOf(timestamp, quaternion[0], quaternion[1], quaternion[2], quaternion[3]))
  }

  override fun onHeadingChanged(timestamp: Long, heading: Double) {
    _channel.invokeMethod("onHeadingChanged", listOf(timestamp, heading))
  }

  override fun onWayfindingUpdate(route: IARoute) {
    _channel.invokeMethod("onWayfindingUpdate", listOf(IARoute2Map(route)))
  }

  override fun onGeofencesTriggered(event: IAGeofenceEvent) {
    _channel.invokeMethod("onGeofencesTriggered", listOf(IAGeofenceEvent2Map(event)))
  }

  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray): Boolean {
    // results of other plugins' or the app's own permission requests are not ours to report
    if (requestCode != PERMISSION_REQUEST_CODE) return false
    // Positioning needs fine location. The other permissions (BLUETOOTH_SCAN, NEARBY_WIFI_DEVICES)
    // only add BLE/Wi-Fi RTT signals, so a denial must not block positioning.
    // An empty result means that the request was interrupted/cancelled.
    val index = permissions.indexOf(Manifest.permission.ACCESS_FINE_LOCATION)
    val granted = index >= 0 && index < grantResults.size &&
      grantResults[index] == PackageManager.PERMISSION_GRANTED
    _channel.invokeMethod("onPermissionsGranted", listOf(granted))
    return true
  }

  fun detach() {
    _handler.post {
      if (_locationManager != null) {
        _locationManager?.destroy()
        _locationManager = null;
      }
    }
    _channel.setMethodCallHandler(null)
  }

  fun requestPermissions() {
    if (activityBinding == null) return
    activityBinding?.getActivity()?.requestPermissions(PERMISSIONS, PERMISSION_REQUEST_CODE)
  }

  fun initialize(@NonNull pluginVersion: String, @NonNull apiKey: String, @NonNull endpoint: String) {
   assert(pluginVersion.length > 0) { "plugin version should not be empty" }
    _handler.post {
      val bundle = Bundle(2)
      bundle.putString(IALocationManager.EXTRA_API_KEY, apiKey)
      bundle.putString(IALocationManager.EXTRA_API_SECRET, "not-used-in-the-flutter-plugin")
      bundle.putString("com.indooratlas.android.sdk.intent.extras.wrapperName", "flutter")
      bundle.putString("com.indooratlas.android.sdk.intent.extras.wrapperVersion", pluginVersion)
      if (endpoint.length > 0) {
        bundle.putString("com.indooratlas.android.sdk.intent.extras.restEndpoint", endpoint);
      }
      if (_locationManager != null) {
        _locationManager?.destroy()
      }
      requestPermissions()
      _locationServiceRunning = false
      _locationManager = IALocationManager.create(_context, bundle)
      // the new manager does not know the geofences yet
      _geofencesRegistered = false
      updateGeofences()
    }
  }

  // (Re)registers the cloud and app geofences to the SDK. Call on the main thread.
  private fun updateGeofences() {
    val manager = _locationManager ?: return
    if (_geofencesRegistered) {
      manager.removeGeofenceUpdates(this)
      _geofencesRegistered = false
    }
    if (!_cloudGeofences && _geofences.isEmpty()) return
    val request = IAGeofenceRequest.Builder()
      .withCloudGeofences(_cloudGeofences)
      .withGeofences(_geofences.values.toList())
      .build()
    manager.addGeofences(request, this)
    _geofencesRegistered = true
  }

  fun setCloudGeofences(enabled: Boolean?) {
    val value = enabled == true
    _handler.post {
      if (value == _cloudGeofences) return@post
      _cloudGeofences = value
      updateGeofences()
    }
  }

  // Adds the geofences, or replaces the ones that have the same id
  fun addGeofences(geofences: ArrayList<*>?) {
    // build them before posting so that invalid input is reported back to dart
    val added = geofences!!.map { IAGeofenceFromMap(it as Map<*, *>) }
    _handler.post {
      added.forEach { _geofences[it.id] = it }
      updateGeofences()
    }
  }

  fun removeGeofences(ids: ArrayList<*>?) {
    val removed = ids!!.map { it as String }
    _handler.post {
      removed.forEach { _geofences.remove(it) }
      _locationManager?.removeGeofences(removed)
      updateGeofences()
    }
  }

  fun getTraceId(): String {
    if (_locationManager == null) return ""
    // FIXME: store the traceid somewhere else and return that?
    //        (we aren't calling this on main thread here maybe)
    return _locationManager?.getExtraInfo()?.traceId ?: ""
  }

  fun setLocation(lat: Double?, lon: Double?, floor: Int?, accuracy: Double?) {
    _handler.post {
      val location = IALocation.Builder()
        .withLatitude(lat!!)
        .withLongitude(lon!!)
        .withFloorLevel(floor!!)
        .withAccuracy(accuracy!!.toFloat())
        .build()
      _locationManager?.setLocation(location)
    }
  }

  private fun floorPlan(id: String): IAFloorPlan {
    return _floorPlans[id] ?: throw IllegalArgumentException("unknown floorplan: $id")
  }

  fun pointFromCoordinate(id: String, lat: Double?, lon: Double?): List<Double> {
    val point = floorPlan(id).coordinateToPoint(IALatLng(lat!!, lon!!))
    return listOf(point.x.toDouble(), point.y.toDouble())
  }

  fun coordinateFromPoint(id: String, x: Double?, y: Double?): List<Double> {
    val coordinate = floorPlan(id).pointToCoordinate(PointF(x!!.toFloat(), y!!.toFloat()))
    return listOf(coordinate.latitude, coordinate.longitude)
  }

  fun lockIndoors(locked: Boolean?) {
    _handler.post {
      if (_locationManager != null) {
        _locationManager?.lockIndoors(locked!!)
      }
    }
  }

  fun lockFloor(floor: Int?) {
    _handler.post {
      if (_locationManager != null) {
        _locationManager?.lockFloor(floor!!)
      }
    }
  }

  fun unlockFloor() {
    _handler.post {
      if (_locationManager != null) {
        _locationManager?.unlockFloor()
      }
    }
  }

  // The values set in _locationRequest, to skip the calls that do not change them.
  //
  // The SDK reads the request when positioning starts. Changed values can not be applied to running
  // positioning: requestLocationUpdates ignores a listener that is already registered, and the
  // positioning service keeps the request of the first listener until all the listeners have been
  // removed. Removing the listener to apply them would cold-start the SDK, which loses accuracy and
  // makes e.g. the first wayfinding route fail. So on Android the values apply when positioning
  // starts again (iOS applies them at once). See the README.
  private var _priority: Int? = null
  private var _smallestDisplacement: Float? = null
  private var _fastestIntervalMs: Long? = null

  private fun warnNotApplied(setting: String) {
    if (_locationServiceRunning) {
      Log.w("IndoorAtlasFlutter", "$setting changed while positioning is running: not applied " +
        "until positioning is started again (remove all the listeners first)")
    }
  }

  fun setPositioningMode(mode: Int?) {
    var prio = 0
    when (mode) {
      0 -> prio = IALocationRequest.PRIORITY_HIGH_ACCURACY
      1 -> prio = IALocationRequest.PRIORITY_LOW_POWER
      2 -> prio = IALocationRequest.PRIORITY_CART_MODE
    }
    _handler.post {
      if (prio == _priority) return@post
      _priority = prio
      _locationRequest.setPriority(prio)
      warnNotApplied("positioningMode")
    }
  }

  fun setOutputThresholds(distance: Double?, interval: Double?) {
    if (distance!! < 0 || interval!! < 0) {
      // figure out how to return error
      return
    }
    val displacement = distance.toFloat()
    val intervalMs = (interval * 1000 /* s -> ms */).toLong()
    _handler.post {
      if (displacement == _smallestDisplacement && intervalMs == _fastestIntervalMs) return@post
      _smallestDisplacement = displacement
      _fastestIntervalMs = intervalMs
      _locationRequest.setSmallestDisplacement(displacement)
      _locationRequest.setFastestInterval(intervalMs)
      warnNotApplied("output thresholds")
    }
  }

  fun setSensitivities(orientationSensitivity: Double?, headingSensitivity: Double?) {
    _orientationRequest = IAOrientationRequest(headingSensitivity!!, orientationSensitivity!!)
    _handler.post {
      if (_locationManager != null) {
        _locationManager?.unregisterOrientationListener(this)
        _locationManager?.registerOrientationListener(_orientationRequest, this)
      }
    }
  }

  fun startPositioning() {
    _handler.post {
      // already running: requesting again could restart positioning
      if (_locationManager != null && !_locationServiceRunning) {
        _locationManager?.registerRegionListener(this)
        _locationManager?.registerOrientationListener(_orientationRequest, this)
        _locationManager?.requestLocationUpdates(_locationRequest, this)
        _locationServiceRunning = true
      }
    }
  }

  fun stopPositioning() {
    _handler.post {
      if (_locationManager != null) {
        _locationManager?.removeLocationUpdates(this)
        _locationManager?.unregisterOrientationListener(this)
        _locationManager?.unregisterRegionListener(this)
        _locationServiceRunning = false
      }
    }
  }

  fun startWayfinding(lat: Double?, lon: Double?, floor: Int?) {
    _handler.post {
      if (_locationManager != null) {
        val request = IAWayfindingRequest.Builder().withLatitude(lat!!).withLongitude(lon!!).withFloor(floor!!).build()
        _locationManager?.requestWayfindingUpdates(request, this)
      }
    }
  }

  fun stopWayfinding() {
    _handler.post {
      if (_locationManager != null) {
        _locationManager?.removeWayfindingUpdates()
      }
    }
  }
}

class IAFlutterPlugin: FlutterPlugin, MethodCallHandler, ActivityAware {
  private lateinit var _engine: IAFlutterEngine

  override fun onAttachedToEngine(@NonNull flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
    val context = flutterPluginBinding.applicationContext
    val channel = MethodChannel(flutterPluginBinding.binaryMessenger, "com.indooratlas.flutter")
    channel.setMethodCallHandler(this)
    _engine = IAFlutterEngine(context, channel)
  }

  override fun onAttachedToActivity(activityPluginBinding: ActivityPluginBinding) {
    _engine.activityBinding = activityPluginBinding
  }

  override fun onDetachedFromActivityForConfigChanges() {
    _engine.activityBinding = null
  }

  override fun onReattachedToActivityForConfigChanges(activityPluginBinding: ActivityPluginBinding) {
    _engine.activityBinding = activityPluginBinding
  }

  override fun onDetachedFromActivity() {
    _engine.activityBinding = null
  }

  override fun onMethodCall(@NonNull call: MethodCall, @NonNull result: Result) {
    val types = mutableListOf<java.lang.Class<*>>()
    if (call.arguments != null) {
      if (call.arguments is List<*>) {
        for (arg in call.arguments as List<java.lang.Object>) {
          types.add(arg.getClass())
        }
      } else {
        types.add((call.arguments as java.lang.Object).getClass())
      }
    }

    val method = _engine.javaClass.getDeclaredMethod(call.method, *types.toTypedArray())
    if (method == null) {
      result.notImplemented()
      return
    }

    try {
      var ret: Any? = null
      method.setAccessible(true)
      if (call.arguments is List<*>) {
        ret = method.invoke(_engine, *(call.arguments as List<*>).toTypedArray())
      } else if (call.arguments != null) {
        ret = method.invoke(_engine, call.arguments)
      } else {
        ret = method.invoke(_engine)
      }
      if (ret is IAFlutterResult) {
        // ((IAFlutterResult)ret).excute(result)
      } else {
        result.success(ret)
      }
    } catch (e: Exception) {
      e.printStackTrace()
      // reflection wraps the exception thrown by the method, and it has no message itself
      val cause = (e as? java.lang.reflect.InvocationTargetException)?.targetException ?: e
      result.error(cause.javaClass.simpleName, cause.message, Log.getStackTraceString(cause))
    }
  }

  override fun onDetachedFromEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
    _engine.detach();
    _engine.activityBinding = null
  }
}
