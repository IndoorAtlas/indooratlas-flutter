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
}
