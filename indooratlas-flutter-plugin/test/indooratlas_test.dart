import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indooratlas/indooratlas.dart';

void main() {
  const MethodChannel channel = MethodChannel('com.indooratlas.flutter');

  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <MethodCall>[];
  final results = <String, Object?>{};

  setUp(() {
    calls.clear();
    results.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
          calls.add(methodCall);
          return results[methodCall.method];
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('configure initializes the native side with the api key', () {
    const apiKey = '00000000-0000-0000-0000-000000000000';
    IndoorAtlas.configure(const IAConfiguration(apiKey: apiKey));

    expect(calls.first.method, 'initialize');
    expect(calls.first.arguments, ['0.0.1', apiKey, '']);
    expect(IndoorAtlas.configuration.apiKey, apiKey);
  });

  group('IndoorAtlasListener', () {
    const apiKey = '00000000-0000-0000-0000-000000000000';

    Widget listener({required bool enabled}) => Directionality(
      textDirection: TextDirection.ltr,
      child: IndoorAtlasListener(name: 'test', enabled: enabled),
    );

    List<String> methods() => calls.map((c) => c.method).toList();

    testWidgets('starts positioning when enabled after being disabled', (
      WidgetTester tester,
    ) async {
      IndoorAtlas.configure(const IAConfiguration(apiKey: apiKey));
      await tester.pumpWidget(listener(enabled: false));
      expect(methods(), isNot(contains('startPositioning')));

      calls.clear();
      await tester.pumpWidget(listener(enabled: true));
      expect(methods(), contains('startPositioning'));

      // a rebuild of an already enabled listener must not touch the native side
      calls.clear();
      await tester.pumpWidget(listener(enabled: true));
      expect(methods(), isEmpty);

      calls.clear();
      await tester.pumpWidget(listener(enabled: false));
      expect(methods(), contains('stopPositioning'));
      expect(methods(), isNot(contains('startPositioning')));
    });
  });

  group('native calls', () {
    const apiKey = '00000000-0000-0000-0000-000000000000';

    final floorplan = IAFloorplan.fromMap({
      'id': 'fp-1',
      'name': 'plan',
      'url': 'https://example.com/plan.png',
      'floorLevel': 2,
      'bearing': 0.0,
      'bitmapWidth': 100,
      'bitmapHeight': 50,
      'widthMeters': 10.0,
      'heightMeters': 5.0,
      'metersToPixels': 10.0,
      'pixelsToMeters': 0.1,
      'bottomLeft': [24.0, 60.0],
      'bottomRight': [24.1, 60.0],
      'center': [24.05, 60.05],
      'topLeft': [24.0, 60.1],
      'topRight': [24.1, 60.1],
    });

    setUp(() => IndoorAtlas.configure(const IAConfiguration(apiKey: apiKey)));

    test('pointFromCoordinate converts through the native side', () async {
      // the native side returns whole numbers as ints
      results['pointFromCoordinate'] = [12, 34.5];
      final point = await floorplan.pointFromCoordinate(
        IACoordinate(60.0, 24.0),
      );

      expect(point.x, 12.0);
      expect(point.y, 34.5);
      final call = calls.lastWhere((c) => c.method == 'pointFromCoordinate');
      expect(call.arguments, ['fp-1', 60.0, 24.0]);
    });

    test('coordinateFromPoint converts through the native side', () async {
      results['coordinateFromPoint'] = [60.5, 24];
      final coord = await floorplan.coordinateFromPoint(IAPoint(1.5, 2.5));

      expect(coord.latitude, 60.5);
      expect(coord.longitude, 24.0);
      final call = calls.lastWhere((c) => c.method == 'coordinateFromPoint');
      expect(call.arguments, ['fp-1', 1.5, 2.5]);
    });

    test('setLocation sends the location to the native side', () {
      IndoorAtlas.setLocation(
        IALocation(
          latitude: 60.0,
          longitude: 24.0,
          floor: 3,
          accuracy: 5.0,
          timestamp: DateTime.now(),
        ),
      );

      final call = calls.lastWhere((c) => c.method == 'setLocation');
      expect(call.arguments, [60.0, 24.0, 3, 5.0]);
    });
  });

  // Restarting native positioning cold-starts the SDK, which loses accuracy.
  group('native positioning is not restarted', () {
    const apiKey = '00000000-0000-0000-0000-000000000000';
    late IACallbackListener listener;

    IACallbackListener make(String name) => IACallbackListener(
      name: name,
      onStatusCb: null,
      onLocationCb: null,
      onVenueCb: null,
      onFloorplanCb: null,
      onWayfindingRouteCb: null,
      onOrientationCb: null,
      onHeadingCb: null,
    );

    List<String> methods() => calls.map((c) => c.method).toList();

    setUp(() {
      IndoorAtlas.configure(const IAConfiguration(apiKey: apiKey));
      listener = make('positioning');
      IndoorAtlas.subscribe(listener);
      calls.clear();
    });

    tearDown(() {
      IndoorAtlas.stopWayfinding();
      IndoorAtlas.unsubscribe(listener);
    });

    test('starting and stopping wayfinding sends only the wayfinding calls', () {
      final request = IAWayfindingRequest(
        destination: IACoordinate(60.0, 24.0),
        floor: 2,
      );
      IndoorAtlas.startWayfindingTo(request);
      expect(methods(), ['startWayfinding']);
      expect(calls.single.arguments, [60.0, 24.0, 2]);

      calls.clear();
      IndoorAtlas.stopWayfindingTo(request);
      expect(methods(), ['stopWayfinding']);
    });

    test('another listener subscribing or leaving sends nothing', () {
      IndoorAtlas.startWayfindingTo(
        IAWayfindingRequest(destination: IACoordinate(60.0, 24.0), floor: 2),
      );
      calls.clear();

      final other = make('other');
      IndoorAtlas.subscribe(other);
      IndoorAtlas.unsubscribe(other);
      // in particular, no startWayfinding: the route is not requested again
      expect(methods(), isEmpty);
    });

    test('configuring the same options again sends nothing', () {
      IndoorAtlas.configure(const IAConfiguration(apiKey: apiKey));
      expect(methods(), isEmpty);
    });

    test('changed settings are sent without stopping positioning', () {
      IndoorAtlas.configure(
        const IAConfiguration(
          apiKey: apiKey,
          minChangeMeters: 2,
          positioningMode: IAPositioningMode.lowPower,
          floorLock: 3,
        ),
      );
      expect(methods(), [
        'setOutputThresholds',
        'setPositioningMode',
        'lockFloor',
      ]);
      expect(calls.first.arguments, [2.0, 2.0]);

      calls.clear();
      IndoorAtlas.configure(const IAConfiguration(apiKey: apiKey));
      expect(methods(), [
        'setOutputThresholds',
        'setPositioningMode',
        'unlockFloor',
      ]);
    });

    test('after the last listener left, starting again sends all settings', () {
      IndoorAtlas.unsubscribe(listener);
      expect(methods(), ['stopPositioning']);

      calls.clear();
      IndoorAtlas.subscribe(listener);
      expect(methods(), [
        'setOutputThresholds',
        'setPositioningMode',
        'lockIndoors',
        'unlockFloor',
        // after all the settings
        'startPositioning',
      ]);
    });
  });

  group('IALocation.fromMap', () {
    final base = {
      'latitude': 60.0,
      'longitude': 24.0,
      'accuracy': 3.0,
      'altitude': 0.0,
      'heading': 90.0,
      'floorCertainty': 1.0,
      'flr': 2,
      'velocity': 0.0,
      'timestamp': 1000,
    };

    test('has no floorplan and pixel for a location without a region', () {
      final location = IALocation.fromMap(base);

      // reading them must not throw LateInitializationError
      expect(location.floorplan, isNull);
      expect(location.pixel, isNull);
      expect(location.floor, 2);
    });

    test('has a pixel but no floorplan for a region without a floorplan', () {
      final location = IALocation.fromMap({
        ...base,
        'region': {'regionId': 'v', 'regionType': 2, 'timestamp': 1000},
        'pix_x': 1.5,
        'pix_y': 2.5,
      });

      expect(location.floorplan, isNull);
      expect(location.pixel!.x, 1.5);
      expect(location.pixel!.y, 2.5);
    });
  });

  group('geofences', () {
    const apiKey = '00000000-0000-0000-0000-000000000000';

    IAGeofence square(String id, {int? floor, String payload = ''}) =>
        IAGeofence(
          id: id,
          name: 'name $id',
          floor: floor,
          payload: payload,
          coordinates: [
            IACoordinate(60.0, 24.0),
            IACoordinate(60.0, 24.01),
            IACoordinate(60.01, 24.01),
            IACoordinate(60.01, 24.0),
          ],
        );

    Map<String, Object?> geoJson(String id, {int? floor}) => {
      'type': 'Feature',
      'id': id,
      'properties': {
        'name': 'name $id',
        'payload': '{"a":1}',
        if (floor != null) 'floor': floor,
      },
      'geometry': {
        'type': 'Polygon',
        'coordinates': [
          // GeoJSON positions are [lon, lat]
          [
            [24.0, 60.0],
            [24.01, 60.0],
            [24.01, 60.01],
            [24.0, 60.01],
          ],
        ],
      },
    };

    Future<void> native(
      WidgetTester tester,
      String method,
      Map<String, Object?> arg,
    ) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, [arg])),
        (_) {},
      );
      await tester.pump();
    }

    setUp(() => IndoorAtlas.configure(const IAConfiguration(apiKey: apiKey)));

    test('addGeofences sends the geofences to the native side', () async {
      await IndoorAtlas.addGeofences([
        square('a', floor: 2, payload: '{"x":1}'),
        square('b'),
      ]);

      final call = calls.lastWhere((c) => c.method == 'addGeofences');
      final sent = (call.arguments as List).single as List;
      expect(sent, hasLength(2));
      expect(sent[0], {
        'id': 'a',
        'name': 'name a',
        'floor': 2,
        'payload': '{"x":1}',
        // [lat, lon], which is what the SDK expects
        'coordinates': [
          [60.0, 24.0],
          [60.0, 24.01],
          [60.01, 24.01],
          [60.01, 24.0],
        ],
      });
      expect((sent[1] as Map)['floor'], isNull);
    });

    test(
      'addGeofences rejects invalid geofences without calling native',
      () async {
        calls.clear();
        await expectLater(
          IndoorAtlas.addGeofences([square('')]),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          IndoorAtlas.addGeofences([square('a'), square('a')]),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          IndoorAtlas.addGeofences([
            IAGeofence(id: 'few', coordinates: [IACoordinate(1, 2)]),
          ]),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          IndoorAtlas.addGeofences([square('a', payload: 'nope')]),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          IndoorAtlas.addGeofences([square('a', payload: '[1]')]),
          throwsA(isA<ArgumentError>()),
        );
        expect(calls.where((c) => c.method == 'addGeofences'), isEmpty);
      },
    );

    test('removeGeofences sends the ids to the native side', () async {
      await IndoorAtlas.removeGeofences(['a', 'b']);

      final call = calls.lastWhere((c) => c.method == 'removeGeofences');
      expect(call.arguments, [
        ['a', 'b'],
      ]);
    });

    test('configuring cloudGeofences is sent to the native side', () {
      IndoorAtlas.configure(
        const IAConfiguration(apiKey: apiKey, cloudGeofences: true),
      );

      final call = calls.lastWhere((c) => c.method == 'setCloudGeofences');
      expect(call.arguments, [true]);
      expect(IndoorAtlas.configuration.cloudGeofences, isTrue);
      expect(
        IndoorAtlas.configuration.copyWith(indoorLock: false).cloudGeofences,
        isTrue,
      );
    });

    test('a geofence of the CMS without a floor applies to every floor', () {
      final withFloor = IAGeofence.fromGeoJson(geoJson('f', floor: 3));
      final without = IAGeofence.fromGeoJson(geoJson('g'));

      expect(withFloor.floor, 3);
      expect(without.floor, isNull);
      // all the vertices are read, as latitude / longitude
      expect(without.coordinates, hasLength(4));
      expect(without.coordinates[1].latitude, 60.0);
      expect(without.coordinates[1].longitude, 24.01);
    });

    testWidgets('native events are sent to the listeners', (
      WidgetTester tester,
    ) async {
      final events = <IAGeofenceEvent>[];
      final listener = IACallbackListener(
        name: 'geofence test',
        onStatusCb: null,
        onLocationCb: null,
        onVenueCb: null,
        onFloorplanCb: null,
        onWayfindingRouteCb: null,
        onOrientationCb: null,
        onHeadingCb: null,
        onGeofenceCb: events.add,
      );
      IndoorAtlas.subscribe(listener);
      addTearDown(() => IndoorAtlas.unsubscribe(listener));

      await native(tester, 'onGeofencesTriggered', {
        'type': 'enter',
        'geofences': [geoJson('a', floor: 1), geoJson('b')],
      });
      await native(tester, 'onGeofencesTriggered', {
        'type': 'exit',
        'geofences': [geoJson('a', floor: 1)],
      });

      expect(events, hasLength(2));
      expect(events[0].transition, IAGeofenceTransition.enter);
      expect(events[0].geofences.map((g) => g.id), ['a', 'b']);
      expect(events[0].geofences[0].floor, 1);
      expect(events[1].transition, IAGeofenceTransition.exit);
    });

    testWidgets('listeners that do not handle geofences are not affected', (
      WidgetTester tester,
    ) async {
      final locations = <IALocation>[];
      final listener = IACallbackListener(
        name: 'no geofence callback',
        onStatusCb: null,
        onLocationCb: locations.add,
        onVenueCb: null,
        onFloorplanCb: null,
        onWayfindingRouteCb: null,
        onOrientationCb: null,
        onHeadingCb: null,
      );
      IndoorAtlas.subscribe(listener);
      addTearDown(() => IndoorAtlas.unsubscribe(listener));

      await native(tester, 'onGeofencesTriggered', {
        'type': 'enter',
        'geofences': [geoJson('a')],
      });

      expect(locations, isEmpty);
    });
  });
}
