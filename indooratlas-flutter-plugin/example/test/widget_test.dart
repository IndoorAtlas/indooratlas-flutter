import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:indooratlas_example/main.dart';

void main() {
  const channel = MethodChannel('com.indooratlas.flutter');
  const apiKey = '00000000-0000-0000-0000-000000000000';

  final calls = <String>[];
  // the arguments of the last call of each method
  final arguments = <String, Object?>{};
  // set to make the reply of addGeofences wait, or removeGeofences fail
  Completer<Object?>? addReply;
  var removeFails = false;
  // responses of the pointFromCoordinate calls, consumed in order
  final pointResponses = <Future<Object?>>[];

  setUp(() {
    calls.clear();
    arguments.clear();
    pointResponses.clear();
    addReply = null;
    removeFails = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call.method);
          arguments[call.method] = call.arguments;
          if (call.method == 'addGeofences' && addReply != null) {
            return addReply!.future;
          }
          if (call.method == 'removeGeofences' && removeFails) {
            throw PlatformException(code: 'failed');
          }
          if (call.method == 'pointFromCoordinate') {
            return pointResponses.removeAt(0);
          }
          if (call.method == 'coordinateFromPoint') return [60.5, 24.5];
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('Shows the idle state', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('Start positioning'), findsOneWidget);
    expect(find.text('Status: - '), findsOneWidget);
  });

  testWidgets('Rejects an API key of the wrong length', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    await tester.enterText(find.byKey(const Key('apiKeyField')), 'too-short');
    await tester.tap(find.byKey(const Key('toggleButton')));
    await tester.pump();

    expect(calls, isEmpty);
    expect(find.text('Start positioning'), findsOneWidget);
    expect(find.text('Enter a valid 36-character API key.'), findsOneWidget);
  });

  testWidgets(
    'The checks page needs a valid API key and opens from the idle page',
    (WidgetTester tester) async {
      await tester.pumpWidget(const MyApp());

      await tester.tap(find.byKey(const Key('checksButton')));
      await tester.pump();
      expect(find.text('Enter a valid 36-character API key.'), findsOneWidget);
      expect(find.byKey(const Key('run_firstRoute')), findsNothing);

      await tester.enterText(find.byKey(const Key('apiKeyField')), apiKey);
      await tester.tap(find.byKey(const Key('checksButton')));
      await tester.pumpAndSettle();
      // a button for each check
      expect(find.byKey(const Key('run_firstRoute')), findsOneWidget);
      expect(find.byKey(const Key('run_floorLock')), findsOneWidget);
      // nothing runs until the checks are started
      expect(calls, isEmpty);
    },
  );

  testWidgets('Stop and start again restarts positioning', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    await tester.enterText(find.byKey(const Key('apiKeyField')), apiKey);

    Future<void> toggle() async {
      await tester.tap(find.byKey(const Key('toggleButton')));
      await tester.pump();
    }

    await toggle(); // start
    expect(calls, contains('startPositioning'));
    expect(
      calls.lastIndexOf('startPositioning'),
      greaterThan(calls.lastIndexOf('stopPositioning')),
    );

    await toggle(); // stop
    expect(calls.last, isNot('startPositioning'));
    expect(calls, contains('stopPositioning'));

    calls.clear();
    await toggle(); // start again with the same key
    expect(calls, contains('startPositioning'));
    expect(
      calls.lastIndexOf('startPositioning'),
      greaterThan(calls.lastIndexOf('stopPositioning')),
    );
  });

  group('native events', () {
    Map<String, Object?> location(double latitude) => {
      'latitude': latitude,
      'longitude': 24.0,
      'accuracy': 3.0,
      'altitude': 0.0,
      'heading': 90.0,
      'floorCertainty': 1.0,
      'flr': 2,
      'velocity': 0.0,
      'timestamp': 1000,
      'pix_x': 1.0,
      'pix_y': 2.0,
      'region': {
        'regionId': 'fp-1',
        'regionType': 1,
        'timestamp': 1000,
        'floorPlan': {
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
        },
      },
    };

    // delivers an event from the native side to the plugin
    Future<void> nativeEvent(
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

    Future<void> native(WidgetTester tester, Map<String, Object?> loc) =>
        nativeEvent(tester, 'onLocationChanged', loc);

    Map<String, Object?> geoJson(String id, String name) => {
      'type': 'Feature',
      'id': id,
      'properties': {'name': name, 'payload': ''},
      'geometry': {
        'type': 'Polygon',
        'coordinates': [
          [
            [24.0, 60.0],
            [24.01, 60.0],
            [24.01, 60.01],
            [24.0, 60.01],
          ],
        ],
      },
    };

    Future<void> start(WidgetTester tester) async {
      // tall enough to build the buttons at the bottom of the list
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MyApp());
      await tester.enterText(find.byKey(const Key('apiKeyField')), apiKey);
      await tester.tap(find.byKey(const Key('toggleButton')));
      await tester.pump();
    }

    testWidgets('shows the conversion of the current location', (
      WidgetTester tester,
    ) async {
      await start(tester);
      pointResponses.add(Future.value([7.0, 8.0]));
      await native(tester, location(60.0));
      await tester.pump();

      expect(find.text('Pixel: 7.0, 8.0'), findsOneWidget);
      expect(find.text('Round trip: 60.500000, 24.500000'), findsOneWidget);
    });

    testWidgets('clears the conversion for a location without a floorplan', (
      WidgetTester tester,
    ) async {
      await start(tester);
      pointResponses.add(Future.value([7.0, 8.0]));
      await native(tester, location(60.0));
      await tester.pump();
      expect(find.text('Pixel: 7.0, 8.0'), findsOneWidget);

      final outdoors = location(60.1)..remove('region');
      await native(
        tester,
        outdoors
          ..remove('pix_x')
          ..remove('pix_y'),
      );
      await tester.pump();

      expect(find.text('Pixel: -'), findsOneWidget);
      expect(find.text('Round trip: -'), findsOneWidget);
    });

    testWidgets('clears the conversion when the next conversion fails', (
      WidgetTester tester,
    ) async {
      await start(tester);
      pointResponses.add(Future.value([7.0, 8.0]));
      await native(tester, location(60.0));
      await tester.pump();
      expect(find.text('Pixel: 7.0, 8.0'), findsOneWidget);

      pointResponses.add(Future.error(PlatformException(code: 'failed')));
      await native(tester, location(60.1));
      await tester.pump();

      expect(find.text('Pixel: -'), findsOneWidget);
      expect(find.text('Round trip: -'), findsOneWidget);
    });

    testWidgets('ignores a conversion that finishes after a newer location', (
      WidgetTester tester,
    ) async {
      await start(tester);
      final slow = Completer<Object?>();
      pointResponses.add(slow.future); // for the first location
      pointResponses.add(Future.value([7.0, 8.0])); // for the second one
      await native(tester, location(60.0));
      await native(tester, location(60.1));
      await tester.pump();
      expect(find.text('Pixel: 7.0, 8.0'), findsOneWidget);

      slow.complete([1.0, 2.0]); // the stale result arrives last
      await tester.pump();
      await tester.pump();

      expect(find.text('Pixel: 7.0, 8.0'), findsOneWidget);
      expect(find.text('Pixel: 1.0, 2.0'), findsNothing);
    });

    testWidgets('ignores a conversion that finishes after stopping', (
      WidgetTester tester,
    ) async {
      await start(tester);
      final slow = Completer<Object?>();
      pointResponses.add(slow.future);
      await native(tester, location(60.0));

      await tester.tap(find.byKey(const Key('toggleButton'))); // stop
      await tester.pump();
      slow.complete([1.0, 2.0]);
      await tester.pump();
      await tester.pump();

      expect(find.text('Pixel: -'), findsOneWidget);
      expect(find.text('Round trip: -'), findsOneWidget);
    });

    testWidgets('passes the CMS geofences option to the plugin', (
      WidgetTester tester,
    ) async {
      await start(tester); // starts with the option off
      await tester.tap(find.byKey(const Key('toggleButton'))); // stop
      await tester.pump();
      arguments.clear();

      await tester.tap(find.byKey(const Key('cloudGeofencesSwitch')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('toggleButton'))); // start again
      await tester.pump();

      expect(arguments['setCloudGeofences'], [true]);
    });

    testWidgets('adds a geofence around the current location and removes it', (
      WidgetTester tester,
    ) async {
      await start(tester);
      pointResponses.add(Future.value([7.0, 8.0]));
      await native(tester, location(60.0));
      await tester.pump();

      await tester.tap(find.byKey(const Key('addGeofenceButton')));
      await tester.pump();
      await tester.pump();

      final sent = (arguments['addGeofences'] as List).single as List;
      final geofence = sent.single as Map;
      expect(geofence['id'], 'example-geofence');
      expect(geofence['floor'], 2);
      final coordinates = (geofence['coordinates'] as List).cast<List>();
      expect(coordinates, hasLength(4));
      final lats = coordinates.map((c) => c[0] as double);
      final lons = coordinates.map((c) => c[1] as double);
      // the location (60.0, 24.0) is inside the square
      expect(lats.reduce(min), lessThan(60.0));
      expect(lats.reduce(max), greaterThan(60.0));
      expect(lons.reduce(min), lessThan(24.0));
      expect(lons.reduce(max), greaterThan(24.0));
      expect(find.text('Remove geofence'), findsOneWidget);

      await tester.tap(find.byKey(const Key('addGeofenceButton')));
      await tester.pump();
      await tester.pump();

      expect(arguments['removeGeofences'], [
        ['example-geofence'],
      ]);
      expect(find.text('Add geofence here'), findsOneWidget);
    });

    testWidgets('shows the geofence events', (WidgetTester tester) async {
      await start(tester);

      await nativeEvent(tester, 'onGeofencesTriggered', {
        'type': 'enter',
        'geofences': [geoJson('g1', 'Lobby')],
      });
      // the time of the event and its age in seconds
      expect(
        find.textContaining(
          RegExp(r'^Geofence event: enter Lobby \(\d\d:\d\d:\d\d \d+s\)$'),
        ),
        findsOneWidget,
      );

      await nativeEvent(tester, 'onGeofencesTriggered', {
        'type': 'exit',
        'geofences': [geoJson('g1', 'Lobby')],
      });
      expect(
        find.textContaining(
          RegExp(r'^Geofence event: exit Lobby \(\d\d:\d\d:\d\d \d+s\)$'),
        ),
        findsOneWidget,
      );
      // dispose the page: the timer that updates the age must be cancelled
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('removes the geofence when positioning stops', (
      WidgetTester tester,
    ) async {
      await start(tester);
      pointResponses.add(Future.value([7.0, 8.0]));
      await native(tester, location(60.0));
      await tester.pump();
      await tester.tap(find.byKey(const Key('addGeofenceButton')));
      await tester.pump();
      await tester.pump();
      arguments.remove('removeGeofences');

      await tester.tap(find.byKey(const Key('toggleButton'))); // stop
      await tester.pump();

      expect(arguments['removeGeofences'], [
        ['example-geofence'],
      ]);
      expect(find.text('Geofence event: -'), findsOneWidget);
    });

    testWidgets('removes a geofence whose addition finished after stopping', (
      WidgetTester tester,
    ) async {
      await start(tester);
      pointResponses.add(Future.value([7.0, 8.0]));
      await native(tester, location(60.0));
      await tester.pump();

      addReply = Completer<Object?>();
      await tester.tap(find.byKey(const Key('addGeofenceButton'))); // pending
      await tester.pump();
      await tester.tap(find.byKey(const Key('toggleButton'))); // stop
      await tester.pump();
      // stopping did not know about the geofence that was being added
      expect(arguments.containsKey('removeGeofences'), isFalse);

      addReply!.complete(null);
      await tester.pump();
      await tester.pump();

      expect(arguments['removeGeofences'], [
        ['example-geofence'],
      ]);
    });

    testWidgets('keeps the geofence when removing it fails', (
      WidgetTester tester,
    ) async {
      await start(tester);
      pointResponses.add(Future.value([7.0, 8.0]));
      await native(tester, location(60.0));
      await tester.pump();
      await tester.tap(find.byKey(const Key('addGeofenceButton')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Remove geofence'), findsOneWidget);

      removeFails = true;
      await tester.tap(find.byKey(const Key('addGeofenceButton')));
      await tester.pump();
      await tester.pump();
      // still offered, so that the removal can be retried
      expect(find.text('Remove geofence'), findsOneWidget);

      removeFails = false;
      await tester.tap(find.byKey(const Key('addGeofenceButton')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Add geofence here'), findsOneWidget);
    });
  });
}
