import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:indooratlas/indooratlas.dart';

import 'checks_page.dart';

// Pass the API key at build time:
//   flutter run --dart-define=INDOORATLAS_API_KEY=<your key>
// or enter it in the text field in the app.
const _defaultApiKey = String.fromEnvironment('INDOORATLAS_API_KEY');

// The plugin rejects keys of any other length.
const _apiKeyLength = 36;

const _geofenceId = 'example-geofence';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IndoorAtlas Flutter example',
      theme: ThemeData(colorSchemeSeed: Colors.blue, useMaterial3: true),
      home: const ExamplePage(),
    );
  }
}

class ExamplePage extends StatefulWidget {
  const ExamplePage({Key? key}) : super(key: key);

  @override
  State<ExamplePage> createState() => _ExamplePageState();
}

class _ExamplePageState extends State<ExamplePage> {
  final _keyController = TextEditingController(text: _defaultApiKey);
  bool _running = false;
  IAStatus? _status;
  String _statusMessage = '';
  IALocation? _location;
  IAVenue? _venue;
  IAFloorplan? _floorplan;
  double? _heading;
  IAPoint? _pixel;
  IACoordinate? _roundTrip;
  bool _cloudGeofences = false;
  bool _geofenceAdded = false;
  String _geofenceEvent = '-';
  DateTime? _geofenceEventTime;
  // updates the age of the geofence event, runs only while an event is shown
  Timer? _ticker;

  @override
  void dispose() {
    _ticker?.cancel();
    _keyController.dispose();
    super.dispose();
  }

  // Converts the location to a floorplan pixel and back using the native conversions.
  Future<void> _convert(IALocation location) async {
    try {
      final floorplan = location.floorplan;
      if (floorplan == null) return;
      final pixel = await floorplan.pointFromCoordinate(location);
      final roundTrip = await floorplan.coordinateFromPoint(pixel);
      // The conversions are async: drop the result if positioning was stopped or a newer
      // location has arrived in the meantime.
      if (!mounted || !_running || !identical(_location, location)) return;
      setState(() {
        _pixel = pixel;
        _roundTrip = roundTrip;
      });
    } catch (e) {
      debugPrint('floorplan conversion failed: $e');
    }
  }

  // Adds a square of about 20 m around the location, on its floor, and monitors it.
  Future<void> _addGeofence(IALocation location) async {
    const halfSide = 10.0; // meters
    final dLat = halfSide / 111320;
    final dLon = halfSide / (111320 * cos(location.latitude * pi / 180));
    final geofence = IAGeofence(
      id: _geofenceId,
      name: 'Example geofence',
      floor: location.floor,
      payload: '{"source":"example"}',
      coordinates: [
        IACoordinate(location.latitude - dLat, location.longitude - dLon),
        IACoordinate(location.latitude - dLat, location.longitude + dLon),
        IACoordinate(location.latitude + dLat, location.longitude + dLon),
        IACoordinate(location.latitude + dLat, location.longitude - dLon),
      ],
    );
    try {
      await IndoorAtlas.addGeofences([geofence]);
    } catch (e) {
      debugPrint('adding the geofence failed: $e');
      return;
    }
    if (!mounted) return;
    if (_running) {
      setState(() => _geofenceAdded = true);
      return;
    }
    // Positioning was stopped while the geofence was being added, so stopping did not know
    // about it. Remove it again, and if that fails keep it known so the removal can be retried.
    try {
      await IndoorAtlas.removeGeofences([_geofenceId]);
    } catch (e) {
      debugPrint('removing the geofence failed: $e');
      if (mounted) setState(() => _geofenceAdded = true);
    }
  }

  Future<void> _removeGeofence() async {
    try {
      await IndoorAtlas.removeGeofences([_geofenceId]);
      if (mounted) setState(() => _geofenceAdded = false);
    } catch (e) {
      // The geofence is still registered: keep the flag so that removing it can be retried.
      debugPrint('removing the geofence failed: $e');
    }
  }

  // " (18:30:31 13s)": the time of the geofence event and how long ago it was
  String _geofenceEventAge() {
    final time = _geofenceEventTime;
    if (time == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    final seconds = DateTime.now().difference(time).inSeconds;
    return ' (${two(time.hour)}:${two(time.minute)}:${two(time.second)} ${seconds}s)';
  }

  // Opens the on-device checks of native positioning, see checks_page.dart
  void _openChecks() {
    final apiKey = _keyController.text.trim();
    if (apiKey.length != _apiKeyLength) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid $_apiKeyLength-character API key.'),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ChecksPage(apiKey: apiKey)),
    );
  }

  void _toggle() {
    final apiKey = _keyController.text.trim();
    if (!_running && apiKey.length != _apiKeyLength) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid $_apiKeyLength-character API key.'),
        ),
      );
      return;
    }
    setState(() {
      _running = !_running;
      if (_running) {
        IndoorAtlas.configure(
          IAConfiguration(apiKey: apiKey, cloudGeofences: _cloudGeofences),
        );
      } else {
        if (_geofenceAdded) _removeGeofence();
        _geofenceEvent = '-';
        _geofenceEventTime = null;
        _ticker?.cancel();
        _ticker = null;
        _status = null;
        _location = null;
        _venue = null;
        _floorplan = null;
        _heading = null;
        _pixel = null;
        _roundTrip = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = _location;
    final rows = <String>[
      'Status: ${_status?.name ?? '-'} $_statusMessage',
      'Trace ID: ${IndoorAtlas.traceId ?? '-'}',
      'Location: ${loc == null ? '-' : '${loc.latitude.toStringAsFixed(6)}, '
                '${loc.longitude.toStringAsFixed(6)}'}',
      'Accuracy: ${loc?.accuracy.toStringAsFixed(1) ?? '-'} m',
      'Floor: ${loc?.floor ?? '-'}',
      'Heading: ${_heading?.toStringAsFixed(1) ?? '-'}',
      'Venue: ${_venue?.name ?? '-'}',
      'Floorplan: ${_floorplan?.name ?? '-'}',
      'Pixel: ${_pixel == null ? '-' : '${_pixel!.x.toStringAsFixed(1)}, '
                '${_pixel!.y.toStringAsFixed(1)}'}',
      'Round trip: ${_roundTrip == null ? '-' : '${_roundTrip!.latitude.toStringAsFixed(6)}, '
                '${_roundTrip!.longitude.toStringAsFixed(6)}'}',
      'Geofence event: $_geofenceEvent${_geofenceEventAge()}',
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('IndoorAtlas Flutter example')),
      body: IndoorAtlasListener(
        name: 'com.indooratlas.flutter.example',
        enabled: _running,
        onStatus: (status, message) => setState(() {
          _status = status;
          _statusMessage = message;
        }),
        onLocation: (location) {
          // the conversion belongs to one location: clear it until this one has been converted
          setState(() {
            _location = location;
            _pixel = null;
            _roundTrip = null;
          });
          _convert(location);
        },
        onVenue: (enter, venue) =>
            setState(() => _venue = enter ? venue : null),
        onFloorplan: (enter, floorplan) =>
            setState(() => _floorplan = enter ? floorplan : null),
        onHeading: (heading) => setState(() => _heading = heading),
        onGeofence: (event) => setState(() {
          final names = event.geofences
              .map((g) => g.name.isEmpty ? g.id : g.name)
              .join(', ');
          _geofenceEvent = '${event.transition.name} $names';
          _geofenceEventTime = DateTime.now();
          _ticker ??= Timer.periodic(
            const Duration(seconds: 1),
            (_) => setState(() {}),
          );
        }),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              key: const Key('apiKeyField'),
              controller: _keyController,
              enabled: !_running,
              decoration: const InputDecoration(labelText: 'API key'),
            ),
            SwitchListTile(
              key: const Key('cloudGeofencesSwitch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Monitor the geofences of the CMS'),
              value: _cloudGeofences,
              onChanged: _running
                  ? null
                  : (value) => setState(() => _cloudGeofences = value),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('toggleButton'),
              onPressed: _toggle,
              child: Text(_running ? 'Stop positioning' : 'Start positioning'),
            ),
            if (!_running)
              OutlinedButton(
                key: const Key('checksButton'),
                onPressed: _openChecks,
                child: const Text('Positioning checks'),
              ),
            const SizedBox(height: 16),
            for (final row in rows) Text(row, key: Key(row.split(':')[0])),
            if (_running) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                key: const Key('setLocationButton'),
                onPressed: loc == null
                    ? null
                    : () => IndoorAtlas.setLocation(loc),
                child: const Text('Set location to current'),
              ),
              OutlinedButton(
                key: const Key('addGeofenceButton'),
                onPressed: _geofenceAdded
                    ? _removeGeofence
                    : (loc == null ? null : () => _addGeofence(loc)),
                child: Text(
                  _geofenceAdded ? 'Remove geofence' : 'Add geofence here',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
