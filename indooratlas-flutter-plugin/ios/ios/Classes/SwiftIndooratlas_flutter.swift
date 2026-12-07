import Flutter
import UIKit
import IndoorAtlas

let jsonEncoder = JSONEncoder()

private func IAPOI2Map(poi: IAPOI) -> [String: Any] {
    var properties: [String:Any] = [
        "name": poi.name ?? "",
        "floor": poi.floor.level,
        // the Dart side expects a non-null payload string, like on Android
        "payload": "{}"
    ]
    
    if let payload = poi.payload {
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: .fragmentsAllowed) {
            properties["payload"] = String(data: jsonData, encoding: .utf8)
        }
    }
    
    return [
        "type": "Feature",
        "id": poi.identifier,
        "properties": properties,
        "geometry": [
            "type": "Point",
            "coordinates": [poi.latLngFloor.longitude, poi.latLngFloor.latitude]
        ]
    ]
}

private func IAGeofence2Map(geofence: IAGeofence) -> [String:Any] {
    var properties: [String:Any] = [
        "name": geofence.name ?? "",
        // '' when there is no payload, like on Android
        "payload": ""
    ]
    // a geofence without a floor applies to every floor
    if let floor = geofence.floor {
        properties["floor"] = floor.level
    }
    
    if let payload = geofence.payload {
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: .fragmentsAllowed) {
            properties["payload"] = String(data: jsonData, encoding: .utf8)
        }
    }

    // the SDK points are [lat, lon, lat, lon, ...], GeoJSON positions are [lon, lat]
    var ring = [[Double]]()
    for i in stride(from: 0, to: geofence.points.count - 1, by: 2) {
        ring.append([geofence.points[i + 1].doubleValue, geofence.points[i].doubleValue])
    }

    return [
        "type": "Feature",
        "id": geofence.identifier,
        "properties": properties,
        "geometry": [
            "type": "Polygon",
            "coordinates": [ring]
        ]
    ]
}

private struct InvalidArgument: Error {
    let message: String
}

// Builds a geofence from the map that IAGeofence.toMap() sends from dart
private func IAGeofenceFromMap(_ map: [String: Any]) throws -> IAPolygonGeofence {
    guard let id = map["id"] as? String, !id.isEmpty else {
        throw InvalidArgument(message: "geofence id must not be empty")
    }
    guard let coordinates = map["coordinates"] as? [Any] else {
        throw InvalidArgument(message: "geofence \(id) has no coordinates")
    }
    var points = [[Double]]()  // [lat, lon]
    for c in coordinates {
        guard let p = c as? [Any], p.count >= 2,
              let lat = (p[0] as? NSNumber)?.doubleValue,
              let lon = (p[1] as? NSNumber)?.doubleValue else {
            throw InvalidArgument(message: "geofence \(id) has an invalid coordinate")
        }
        points.append([lat, lon])
    }
    // the SDK takes unique edges, so drop a closing vertex that repeats the first one
    if points.count > 1 && points.first == points.last {
        points.removeLast()
    }
    guard points.count >= 3 else {
        throw InvalidArgument(message: "geofence \(id) needs at least 3 coordinates")
    }
    // The SDK needs the edges in clockwise order. The shoelace sum with x = lon, y = lat is
    // positive for a counter-clockwise polygon, so reverse it then.
    var area = 0.0
    for i in 0..<points.count {
        let a = points[i]
        let b = points[(i + 1) % points.count]
        area += a[1] * b[0] - b[1] * a[0]
    }
    if area > 0 {
        points.reverse()
    }
    let floor = (map["floor"] as? NSNumber).map { IAFloor(level: $0.intValue) }
    let geofence = IAPolygonGeofence(
        identifier: id,
        andFloor: floor,
        edges: points.flatMap { $0 }.map { NSNumber(value: $0) })
    geofence.name = map["name"] as? String
    if let text = map["payload"] as? String, !text.isEmpty {
        guard let payload = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw InvalidArgument(message: "the payload of geofence \(id) must be a JSON object")
        }
        geofence.payload = payload
    }
    return geofence
}

private func IAGeofenceEvent2Map(type: String, geofence: IAGeofence) -> [String: Any] {
    return [
        "type": type,
        "geofences": [IAGeofence2Map(geofence: geofence)]
    ]
}

private func IAFloorplan2Map(floorplan: IAFloorPlan) -> [String: Any] {
    return [
        "id": floorplan.floorPlanId ?? "",
        "name": floorplan.name ?? "",
        "url": floorplan.imageUrl?.absoluteString ?? "",
        "floorLevel": floorplan.floor?.level ?? 0,
        "bearing": floorplan.bearing,
        "bitmapWidth": floorplan.width,
        "bitmapHeight": floorplan.height,
        "widthMeters": floorplan.widthMeters,
        "heightMeters": floorplan.heightMeters,
        "metersToPixels": floorplan.meterToPixelConversion,
        "pixelsToMeters": floorplan.pixelToMeterConversion,
        "bottomLeft": [floorplan.bottomLeft.longitude, floorplan.bottomLeft.latitude],
        "bottomRight": [floorplan.bottomRight.longitude, floorplan.bottomRight.latitude],
        "center": [floorplan.center.longitude, floorplan.center.latitude],
        "topLeft": [floorplan.topLeft.longitude, floorplan.topLeft.latitude],
        "topRight": [floorplan.topRight.longitude, floorplan.topRight.latitude]
    ]
}

private func IAVenue2Map(venue: IAVenue) -> [String: Any] {
    var map:[String:Any] = [
        "id": venue.id,
        "name": venue.name
    ]
    let plans = venue.floorplans.map { fp in
        return IAFloorplan2Map(floorplan: fp as! IAFloorPlan)
    }
    if plans.count > 0 {
        map["floorPlans"] = plans
    }

    if let geofences = venue.geofences {
        let fences = geofences.map { fene in
            return IAGeofence2Map(geofence: fene)
        }
        if fences.count > 0 {
            map["geofences"] = fences
        }
    }

    if let venuePois = venue.pois {
        let pois = venuePois.map { poi in
            return IAPOI2Map(poi: poi)
        }
        if pois.count > 0 {
            map["pois"] = pois
        }
    }
    
    return map
}

private func IARegion2Map(region: IARegion) -> [String: Any] {
    var map:[String:Any] = [
        "regionId": region.identifier,
        "timestamp": Int64((region.timestamp?.timeIntervalSince1970 ?? 0) * 1000),
        "regionType": region.type.rawValue
    ]
    if let fp = region.floorplan {
        map["floorPlan"] = IAFloorplan2Map(floorplan:fp)
    }
    if let venue = region.venue {
        map["venue"] = IAVenue2Map(venue:venue)
    }
    return map
}

private func IALocation2Map(location: IALocation) -> [String:Any] {
    let clLoc = location.location!
    var map:[String:Any] = [
        "latitude": location.latLngFloor.latitude,
        "longitude": location.latLngFloor.longitude,
        "accuracy": clLoc.horizontalAccuracy,
        "altitude": clLoc.altitude,
        "heading": clLoc.course,
        "floorCertainty": location.floor?.certainty ?? 0,
        "flr": location.floor?.level ?? 0,
        "velocity": clLoc.speed,
        "timestamp": Int64(clLoc.timestamp.timeIntervalSince1970 * 1000)
    ]
    if let region = location.region {
        map["region"] = IARegion2Map(region:region)
        if let fp = region.floorplan {
           let point = fp.coordinate(toPoint: clLoc.coordinate)
           map["pix_x"] = point.x
           map["pix_y"] = point.y
        }
    }
    return map
}

private func IARoutePoint2Map(rp: IARoutePoint) -> [String: Any] {
    return [
        "latitude": rp.latLngFloor.latitude,
        "longitude": rp.latLngFloor.longitude,
        "floor": rp.floor
    ]
}

private func IARoute2Map(route: IARoute) -> [String:Any] {
    let legs = route.legs.map { leg in
        return [
            "begin": IARoutePoint2Map(rp: leg.begin),
            "end": IARoutePoint2Map(rp: leg.end),
            "length": leg.length,
            "direction": leg.direction,
            "edgeIndex": leg.edgeIndex
        ]
    }
    var errName: String = "NO_ERROR"
    switch(route.error) {
    case .iaRouteErrorNoError:
        break
    case .iaRouteErrorGraphNotAvailable:
        errName = "GRAPH_NOT_AVAILABLE"
    case .iaRouteErrorRoutingFailed:
        errName = "ROUTING_FAILED"
    @unknown default:
        fatalError()
    }
    return [
        "legs": legs,
        "error": errName
    ]
}

public class SwiftIAFlutterPlugin: NSObject, FlutterPlugin, IALocationManagerDelegate {
    private var _locationManager = IALocationManager.sharedInstance()
    private var _locationServiceRunning = false
    // floorplans seen in regions and locations, needed for the coordinate <-> pixel conversions
    private var _floorPlans = [String: IAFloorPlan]()
    // geofences added from the app, and whether the geofences defined in the CMS are reported.
    // The SDK monitors the CMS geofences automatically, so their events are filtered here.
    private var _geofences = [String: IAPolygonGeofence]()
    private var _cloudGeofences = false
    private static var CHANNEL:FlutterMethodChannel? = nil
    
    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "com.indooratlas.flutter", binaryMessenger: registrar.messenger())
        let instance = SwiftIAFlutterPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        SwiftIAFlutterPlugin.CHANNEL = channel
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        // TODO: use reflection way to call function
        let args = call.arguments as? [Any]
        var ret:Any? = nil
        switch(call.method) {
        case "initialize":
            initialize(pluginVersion: args?.first as! String, apiKey: args?[1] as! String, endpoint: args?[2] as! String)
        case "getTraceId":
            ret = getTraceId()
        case "setLocation":
            setLocation(lat: args?.first as! Double, lon: args?[1] as! Double, floor: args?[2] as! Int, accuracy: args?[3] as! Double)
        case "pointFromCoordinate":
            guard let point = pointFromCoordinate(id: args?.first as! String, lat: args?[1] as! Double, lon: args?[2] as! Double) else {
                result(FlutterError(code: "UNKNOWN_FLOORPLAN", message: "unknown floorplan: \(args?.first as! String)", details: nil))
                return
            }
            ret = point
        case "coordinateFromPoint":
            guard let coord = coordinateFromPoint(id: args?.first as! String, x: args?[1] as! Double, y: args?[2] as! Double) else {
                result(FlutterError(code: "UNKNOWN_FLOORPLAN", message: "unknown floorplan: \(args?.first as! String)", details: nil))
                return
            }
            ret = coord
        case "setCloudGeofences":
            _cloudGeofences = (args?.first as? Bool) ?? false
        case "addGeofences":
            do {
                try addGeofences(args?.first as? [Any] ?? [])
            } catch let error as InvalidArgument {
                result(FlutterError(code: "InvalidArgument", message: error.message, details: nil))
                return
            } catch {
                result(FlutterError(code: "Error", message: "\(error)", details: nil))
                return
            }
        case "removeGeofences":
            removeGeofences(args?.first as? [String] ?? [])
        case "lockIndoors":
            lockIndoors(locked: args?.first as! Bool)
        case "lockFloor":
            lockFloor(floor: args?.first as! Int32)
        case "unlockFloor":
            unlockFloor()
        case "setPositioningMode":
            setPositioningMode(mode: args?.first as! Int)
        case "setOutputThresholds":
            setOutputThresholds(distance: args?.first as! Double, interval: args?[1] as! Double)
        case "startPositioning":
            startPositioning()
        case "stopPositioning":
            stopPositioning()
        case "setSensitivities":
            setSensitivities(orientationSensitivity: args?.first as! Double, headingSensitivity: args?[1] as! Double)
        case "startWayfinding":
            startWayfinding(lat: args?.first as! Double, lon: args?[1] as! Double, floor: args?[2] as! Int)
        case "stopWayfinding":
            stopWayfinding()
        default:
            break
        }
        result(ret)
    }
    
    func initialize(pluginVersion: String, apiKey: String, endpoint: String) {
        assert(!pluginVersion.isEmpty)
        _locationManager.delegate = self
        _locationManager.setObject([
            "name": "flutter",
            "version": pluginVersion
        ], forKey: "IAWrapper")
        if !endpoint.isEmpty {
            _locationManager.setObject(endpoint, forKey: "IACustomEndpoint")
        }
        // setApiKey must be called last
        _locationManager.setApiKey(apiKey, andSecret: "not-used-in-the-flutter-plugin")
        _locationServiceRunning = false
        // keep the geofences of the app over a new api key (monitoring the same id replaces it)
        _geofences.values.forEach { _locationManager.startMonitoring(for: $0) }
    }

    // Adds the geofences, or replaces the ones that have the same id
    func addGeofences(_ geofences: [Any]) throws {
        // build them all first so that invalid input does not add any
        let added = try geofences.map { g -> IAPolygonGeofence in
            guard let map = g as? [String: Any] else {
                throw InvalidArgument(message: "invalid geofence")
            }
            return try IAGeofenceFromMap(map)
        }
        for geofence in added {
            _geofences[geofence.identifier] = geofence
            _locationManager.startMonitoring(for: geofence)
        }
    }

    func removeGeofences(_ ids: [String]) {
        for id in ids {
            if let geofence = _geofences.removeValue(forKey: id) {
                _locationManager.stopMonitoring(for: geofence)
            }
        }
    }
    
    func getTraceId() -> String? {
        return _locationManager.extraInfo?[kIATraceId] as? String
    }
    
    func setLocation(lat: Double, lon: Double, floor: Int, accuracy: Double) {
        let clLocation = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            altitude: 0,
            horizontalAccuracy: accuracy,
            verticalAccuracy: -1,
            timestamp: Date())
        _locationManager.location = IALocation(clLocation: clLocation, andFloor: IAFloor(level: floor))
    }

    private func rememberFloorPlans(_ region: IARegion?) {
        if let fp = region?.floorplan, let id = fp.floorPlanId {
            _floorPlans[id] = fp
        }
        for case let fp as IAFloorPlan in region?.venue?.floorplans ?? [] {
            if let id = fp.floorPlanId {
                _floorPlans[id] = fp
            }
        }
    }

    func pointFromCoordinate(id: String, lat: Double, lon: Double) -> [Double]? {
        guard let fp = _floorPlans[id] else { return nil }
        let point = fp.coordinate(toPoint: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        return [Double(point.x), Double(point.y)]
    }

    func coordinateFromPoint(id: String, x: Double, y: Double) -> [Double]? {
        guard let fp = _floorPlans[id] else { return nil }
        let coord = fp.point(toCoordinate: CGPoint(x: x, y: y))
        return [coord.latitude, coord.longitude]
    }

    func lockIndoors(locked: Bool) {
        _locationManager.lockIndoors(locked)
    }
    
    func lockFloor(floor: Int32) {
        _locationManager.lockFloor(floor)
    }
    
    func unlockFloor() {
        _locationManager.unlockFloor()
    }
    
    func setPositioningMode(mode: Int) {
        var accuracy = ia_location_accuracy.iaLocationAccuracyBest
        switch(mode) {
        case 0:
            accuracy = .iaLocationAccuracyBest
        case 1:
            accuracy = .iaLocationAccuracyLow
        case 2:
            accuracy = .iaLocationAccuracyBestForCart
        default:
            break
        }
        if _locationManager.desiredAccuracy != accuracy {
            _locationManager.desiredAccuracy = accuracy
        }
    }
    
    func setOutputThresholds(distance: Double, interval: Double) {
        if (distance < 0 || interval < 0) {
          // figure out how to return error
          return
        }
        // Never stops positioning: stopping and starting would cold-start the SDK, which loses
        // accuracy and makes e.g. the first wayfinding route fail.
        if distance >= 0 && distance != _locationManager.distanceFilter {
            _locationManager.distanceFilter = distance
        }
        if interval >= 0 && interval != _locationManager.timeFilter {
            _locationManager.timeFilter = interval
        }
    }
    
    func startPositioning() {
        // already running: starting again could restart positioning
        if _locationServiceRunning { return }
        _locationManager.startUpdatingLocation()
        _locationServiceRunning = true
    }
    
    func stopPositioning() {
        _locationManager.stopUpdatingLocation()
        _locationServiceRunning = false
    }
    
    func setSensitivities(orientationSensitivity: Double, headingSensitivity: Double) {
        _locationManager.attitudeFilter = orientationSensitivity
        _locationManager.headingFilter = headingSensitivity
    }

    func startWayfinding(lat: Double, lon: Double, floor: Int) {
        let target = IALatLngFloor(latitude: lat, andLongitude: lon, andFloor: floor)
        _locationManager.startMonitoring(forWayfinding: target)
    }
    
    func stopWayfinding() {
        _locationManager.stopMonitoringForWayfinding()
    }
        
    // MARK: IALocationManagerDelegate
    public func indoorLocationManager(_ manager: IALocationManager, statusChanged status: IAStatus) {
        var mappedStatus:Int = 0
        switch(status.type) {
        case .iaStatusServiceOutOfService:
            mappedStatus = 0
        case .iaStatusServiceUnavailable:
            mappedStatus = 1
        case .iaStatusServiceAvailable:
            mappedStatus = 2
        case .iaStatusServiceLimited:
            mappedStatus = 3
        @unknown default:
            fatalError()
        }
        SwiftIAFlutterPlugin.CHANNEL?.invokeMethod("onStatusChanged", arguments: [mappedStatus])
    }
    
    public func indoorLocationManager(_ manager: IALocationManager, didUpdateLocations locations: [Any]) {
        let iaLocations = locations as! [IALocation]
        iaLocations.forEach { rememberFloorPlans($0.region) }
        let locs = iaLocations.map { loc in
            return IALocation2Map(location: loc)
        }
        SwiftIAFlutterPlugin.CHANNEL?.invokeMethod("onLocationChanged", arguments: locs)
    }
    
    // Geofence events come as regions. Sends them to dart as geofence events, returns false when
    // the region is not a geofence. POIs are geofences in the SDK but not geofence events here.
    private func sendGeofenceEvent(_ region: IARegion, type: String) -> Bool {
        guard let geofence = region as? IAGeofence, !(region is IAPOI) else {
            return false
        }
        if geofence.isCloudGeofence && !_cloudGeofences {
            return true
        }
        SwiftIAFlutterPlugin.CHANNEL?.invokeMethod("onGeofencesTriggered", arguments: [IAGeofenceEvent2Map(type: type, geofence: geofence)])
        return true
    }

    public func indoorLocationManager(_ manager: IALocationManager, didEnter region: IARegion) {
        if sendGeofenceEvent(region, type: "enter") { return }
        rememberFloorPlans(region)
        SwiftIAFlutterPlugin.CHANNEL?.invokeMethod("onEnterRegion", arguments: [IARegion2Map(region:region)])
    }
    
    public func indoorLocationManager(_ manager: IALocationManager, didExitRegion region: IARegion) {
        if sendGeofenceEvent(region, type: "exit") { return }
        SwiftIAFlutterPlugin.CHANNEL?.invokeMethod("onExitRegion", arguments: [IARegion2Map(region:region)])
    }
    
    public func indoorLocationManager(_ manager: IALocationManager, didUpdate newAttitude: IAAttitude) {
        SwiftIAFlutterPlugin.CHANNEL?.invokeMethod("onOrientationChanged", arguments: [Int64((newAttitude.timestamp?.timeIntervalSince1970 ?? 0) * 1000), newAttitude.quaternion.w, newAttitude.quaternion.x, newAttitude.quaternion.y, newAttitude.quaternion.z ])
    }
    
    public func indoorLocationManager(_ manager: IALocationManager, didUpdate newHeading: IAHeading) {
        SwiftIAFlutterPlugin.CHANNEL?.invokeMethod("onHeadingChanged", arguments: [Int64((newHeading.timestamp?.timeIntervalSince1970 ?? 0) * 1000), newHeading.trueHeading])
    }
    
    public func indoorLocationManager(_ manager: IALocationManager, didUpdate route: IARoute) {
        SwiftIAFlutterPlugin.CHANNEL?.invokeMethod("onWayfindingUpdate", arguments: [IARoute2Map(route:route)])
    }
    
}
