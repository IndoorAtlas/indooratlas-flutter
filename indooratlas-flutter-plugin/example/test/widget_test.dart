import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:indooratlas_example/main.dart';

void main() {
  const channel = MethodChannel('com.indooratlas.flutter');
  const apiKey = '00000000-0000-0000-0000-000000000000';

  final calls = <String>[];
  // responses of the pointFromCoordinate calls, consumed in order
  final pointResponses = <Future<Object?>>[];

  setUp(() {
    calls.clear();
    pointResponses.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call.method);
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

  group('floorplan conversion', () {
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
    Future<void> native(WidgetTester tester, Map<String, Object?> loc) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('onLocationChanged', [loc]),
        ),
        (_) {},
      );
      await tester.pump();
    }

    Future<void> start(WidgetTester tester) async {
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
  });
}
