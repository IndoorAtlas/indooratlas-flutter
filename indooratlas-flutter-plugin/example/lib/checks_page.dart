import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:indooratlas/indooratlas.dart';

// On-device checks of how the plugin drives native positioning. They need a real API key, and a
// device inside a mapped venue, so they can't run as unit tests. See ChecksPage.

enum Verdict { pass, fail, inconclusive }

// Each check has its own button, and runs in its own positioning session
enum Check {
  traceId('Trace id over a restart'),
  firstRoute('First wayfinding route after start'),
  listeners('Listeners and wayfinding'),
  thresholds('Output thresholds'),
  positioningMode('Positioning mode'),
  floorLock('Floor lock');

  const Check(this.title);
  final String title;
}

// HH-MM-SS
String formatTime(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}-${two(time.minute)}-${two(time.second)}';
}

class CheckResult {
  final String name;
  final Verdict verdict;
  final String details;
  final DateTime? start;
  final DateTime? end;
  const CheckResult(
    this.name,
    this.verdict,
    this.details, {
    this.start,
    this.end,
  });

  CheckResult withTimes(DateTime start, DateTime end) =>
      CheckResult(name, verdict, details, start: start, end: end);

  String get label => switch (verdict) {
    Verdict.pass => 'OK',
    Verdict.fail => 'FAIL',
    Verdict.inconclusive => 'INCONCLUSIVE',
  };

  // "HH-MM-SS - HH-MM-SS", empty when the check did not run
  String get period => start == null || end == null
      ? ''
      : '${formatTime(start!)} - ${formatTime(end!)}';
}

class _Cancelled implements Exception {}

// Runs one check in a positioning session of its own, and reports the result. Each check starts
// positioning and stops it, so that the native log of each check is separate.
//
// Restarting native positioning cold-starts the SDK. It could be detected by the trace id, if the
// SDK renewed it for every positioning session. The trace id check finds out whether it does on
// this platform: if it does not, the "not restarted" results of the other checks can't prove
// anything and are reported as inconclusive.
class PositioningChecks {
  PositioningChecks({required this.apiKey, required this.log});

  final String apiKey;
  final void Function(String message) log;
  bool cancelled = false;

  late final IAConfiguration base = IAConfiguration(apiKey: apiKey);

  // what the listener has received
  final _times = <DateTime>[];
  final _locations = <IALocation>[];
  final _routes = <IARoute>[];
  int _statuses = 0;
  IAFloorplan? _floorplan;
  late IAWayfindingRequest _request;
  // whether a restart shows in the trace id, found out by the trace id check or the first route
  // check, and kept for the checks that run later
  static bool _detectorWorks = false;

  late final _listener = IACallbackListener(
    name: 'checks',
    onStatusCb: (status, message) => _statuses++,
    onLocationCb: (location) {
      _times.add(DateTime.now());
      _locations.add(location);
      log(
        'location ${_locations.length}: floor ${location.floor}, '
        'accuracy ${location.accuracy.toStringAsFixed(1)} m',
      );
    },
    onVenueCb: null,
    onFloorplanCb: (enter, floorplan) {
      if (enter) _floorplan = floorplan;
    },
    onWayfindingRouteCb: (route, request) {
      // the empty route that is sent when wayfinding stops has no request
      if (request != null) _routes.add(route);
    },
    onOrientationCb: null,
    onHeadingCb: null,
  );

  IACallbackListener _otherListener() => IACallbackListener(
    name: 'checks-other',
    onStatusCb: null,
    onLocationCb: null,
    onVenueCb: null,
    onFloorplanCb: null,
    onWayfindingRouteCb: null,
    onOrientationCb: null,
    onHeadingCb: null,
  );

  Future<bool> _until(bool Function() condition, Duration timeout) async {
    final end = DateTime.now().add(timeout);
    while (!condition()) {
      if (cancelled) throw _Cancelled();
      if (DateTime.now().isAfter(end)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return true;
  }

  Future<void> _sleep(Duration duration) =>
      _until(() => false, duration).then((_) {});

  // Applies the configuration while positioning runs
  void _configure(String what, IAConfiguration options) {
    log('configure: $what');
    IndoorAtlas.configure(options);
  }

  // Waits for [count] more locations
  Future<bool> _waitLocations(
    int count, {
    Duration timeout = const Duration(seconds: 30),
  }) {
    final target = _times.length + count;
    return _until(() => _times.length >= target, timeout);
  }

  // Seconds between the last [count] + 1 locations, on average
  double _averageInterval(int count) {
    final t = _times.sublist(_times.length - count - 1);
    return t.last.difference(t.first).inMilliseconds / 1000 / count;
  }

  // Waits for [locations] more locations, and returns what shows that positioning was restarted
  // since the trace id and the status count were read, or null.
  Future<String?> _restartProblem(
    String? traceBefore,
    int statusesBefore, {
    int locations = 3,
  }) async {
    if (!await _waitLocations(locations)) {
      return 'no locations arrived afterwards';
    }
    // the trace id is refreshed when the native side calls, give it a moment
    await _sleep(const Duration(milliseconds: 500));
    final trace = IndoorAtlas.traceId;
    log('trace id $traceBefore -> $trace');
    final problems = <String>[];
    if (_detectorWorks &&
        traceBefore != null &&
        trace != null &&
        trace != traceBefore) {
      problems.add('the trace id changed ($traceBefore -> $trace)');
    }
    // A status change alone is circumstantial, it counts only when the trace id can't tell
    if (_statuses != statusesBefore &&
        (problems.isNotEmpty || !_detectorWorks)) {
      problems.add('${_statuses - statusesBefore} status change(s)');
    }
    return problems.isEmpty ? null : problems.join(', ');
  }

  // [nativeEvidence] is why no restart is certain even if the trace id can't tell one
  CheckResult _notRestarted(
    String name,
    String? problem,
    String details, {
    String? nativeEvidence,
  }) {
    if (problem != null) {
      return CheckResult(
        name,
        Verdict.fail,
        'positioning restarted: $problem. $details',
      );
    }
    if (!_detectorWorks && nativeEvidence != null) {
      return CheckResult(name, Verdict.pass, '$details $nativeEvidence');
    }
    if (!_detectorWorks) {
      return CheckResult(
        name,
        Verdict.inconclusive,
        'a restart can not be told from here (the trace id does not tell it, or the trace id '
        'check has not been run), look at the native log. $details',
      );
    }
    return CheckResult(name, Verdict.pass, details);
  }

  Future<void> run(
    Check check,
    void Function(CheckResult result) report,
  ) async {
    try {
      IndoorAtlas.configure(base);
      IndoorAtlas.subscribe(_listener);
      log('waiting for a location and a floorplan');
      final ready = await _until(
        () => _floorplan != null && _locations.isNotEmpty,
        const Duration(seconds: 90),
      );
      if (!ready) {
        report(
          const CheckResult(
            'Setup',
            Verdict.inconclusive,
            'No location inside a floorplan in 90 s. Go inside a mapped venue and run again.',
          ),
        );
        return;
      }
      final fp = _floorplan!;
      _updateRequest();
      log('venue floorplan "${fp.name}" found');

      final start = DateTime.now();
      final result = await switch (check) {
        Check.traceId => _traceIdOverRestart(),
        Check.firstRoute => _firstRoute(),
        Check.listeners => _noRestartOnListenersAndWayfinding(),
        Check.thresholds => _thresholds(),
        Check.positioningMode => _positioningMode(),
        Check.floorLock => _floorLock(),
      };
      report(result.withTimes(start, DateTime.now()));
    } on _Cancelled {
      report(const CheckResult('Checks', Verdict.inconclusive, 'cancelled'));
    } finally {
      IndoorAtlas.stopWayfinding();
      IndoorAtlas.configure(base);
      IndoorAtlas.unsubscribe(_listener);
    }
  }

  // Reads the trace id after each of [count] locations
  Future<List<String?>> _traceIds(int count) async {
    final ids = <String?>[];
    for (var i = 0; i < count; i++) {
      await _waitLocations(1);
      // the trace id is refreshed after the native side calls
      await _sleep(const Duration(milliseconds: 300));
      ids.add(IndoorAtlas.traceId);
      log('trace id after location ${_locations.length}: ${ids.last}');
    }
    return ids;
  }

  // For finding out what the trace id tells: stops positioning, starts it again, and compares
  // the trace ids of the locations before and after. The first part of the id (before the
  // first dot) is the one that could identify a positioning session.
  Future<CheckResult> _traceIdOverRestart() async {
    const name = 'The trace id over a restart of positioning';
    final before = await _traceIds(4);

    IndoorAtlas.unsubscribe(_listener);
    log('positioning stopped');
    await _sleep(const Duration(seconds: 5));
    log('trace id while stopped: ${IndoorAtlas.traceId}');
    IndoorAtlas.subscribe(_listener);
    log('positioning started');
    final after = await _traceIds(4);

    String? session(String? id) => id?.split('.').first;
    final sessionsBefore = before.map(session).toSet();
    final sessionsAfter = after.map(session).toSet();
    final fullBefore = before.toSet().length;
    final fullAfter = after.toSet().length;
    final details =
        'Before: ${before.length} locations, ${sessionsBefore.length} distinct first part(s), '
        '$fullBefore distinct full id(s). After: ${after.length} locations, '
        '${sessionsAfter.length} distinct first part(s), $fullAfter distinct full id(s). '
        'First part before: ${sessionsBefore.join(', ')}; after: ${sessionsAfter.join(', ')}.';
    final sessionChanged =
        sessionsBefore.length == 1 &&
        sessionsAfter.length == 1 &&
        !sessionsBefore.containsAll(sessionsAfter);
    _detectorWorks = sessionChanged;
    if (sessionChanged) {
      return CheckResult(
        name,
        Verdict.pass,
        'The first part of the trace id is stable during positioning and changes in a restart. '
        '$details',
      );
    }
    return CheckResult(
      name,
      Verdict.inconclusive,
      'For information, the trace id does not tell a restart. $details',
    );
  }

  // The wayfinding destination is a fixed point of the test venue.
  // NOTE: to run the wayfinding checks in another venue, set the coordinates and the floor
  // below to a point of that venue that is reachable in its wayfinding graph. Otherwise the
  // route request fails.
  void _updateRequest() {
    _request = const IAWayfindingRequest(
      destination: IACoordinate(65.052516, 25.439245),
      floor: 1,
    );
    log('the wayfinding destination is 65.052516, 25.439245 on floor 1');
  }

  // Stops positioning and starts it again. The wayfinding route is requested at once, as an
  // app that navigates right after start does. Also finds out whether the trace id tells a
  // restart.
  Future<CheckResult> _firstRoute() async {
    const name = 'The first wayfinding route right after start';
    _updateRequest();
    IndoorAtlas.stopWayfinding();
    final traceBefore = IndoorAtlas.traceId;
    IndoorAtlas.unsubscribe(_listener);
    log('positioning stopped');
    await _sleep(const Duration(seconds: 3));

    _routes.clear();
    final started = DateTime.now();
    IndoorAtlas.subscribe(_listener);
    IndoorAtlas.startWayfindingTo(_request);
    log('positioning started and the route requested');
    final got = await _until(
      () => _routes.isNotEmpty,
      const Duration(seconds: 40),
    );
    final seconds = DateTime.now().difference(started).inMilliseconds / 1000;
    final first = got ? _routes.first : null;
    final firstText = first == null
        ? 'no route in 40 s'
        : '${first.error}, ${first.legs.length} leg(s), ${seconds.toStringAsFixed(1)} s after start';
    log('first route: $firstText');

    // the route requested again 5 s after the first request, as a new request object
    await _until(
      () => DateTime.now().difference(started) >= const Duration(seconds: 5),
      const Duration(seconds: 10),
    );
    _routes.clear();
    final secondStarted = DateTime.now();
    IndoorAtlas.startWayfindingTo(
      IAWayfindingRequest(
        destination: _request.destination,
        floor: _request.floor,
      ),
    );
    log('the route requested again');
    final gotSecond = await _until(
      () => _routes.isNotEmpty,
      const Duration(seconds: 40),
    );
    final secondSeconds =
        DateTime.now().difference(secondStarted).inMilliseconds / 1000;
    final second = gotSecond ? _routes.first : null;
    final secondText = second == null
        ? 'no route in 40 s'
        : '${second.error}, ${second.legs.length} leg(s), ${secondSeconds.toStringAsFixed(1)} s after the request';
    log('second route: $secondText');

    await _waitLocations(1);
    await _sleep(const Duration(milliseconds: 500));
    final traceAfter = IndoorAtlas.traceId;

    IndoorAtlas.stopWayfinding();
    await _waitLocations(3);
    await _sleep(const Duration(milliseconds: 500));
    // The trace id tells a restart only if it stays the same while positioning just runs. On
    // iOS it is the id of the latest location, and changes with every location.
    final traceQuiet = IndoorAtlas.traceId;
    final stable = traceQuiet == traceAfter;
    _detectorWorks =
        stable &&
        traceBefore != null &&
        traceAfter != null &&
        traceAfter != traceBefore;
    log(
      'trace id $traceBefore -> $traceAfter, and $traceQuiet some locations later: '
      '${stable ? 'stable' : 'it changes without a restart'}, restart '
      '${_detectorWorks ? 'is' : 'is NOT'} detected by it',
    );

    final details = 'First request: $firstText. Second request: $secondText.';
    if (second == null) {
      return CheckResult(
        name,
        Verdict.fail,
        'No route from the second request. $details',
      );
    }
    if (second.error == 'NO_ERROR' && second.legs.isNotEmpty) {
      return CheckResult(name, Verdict.pass, details);
    }
    if (second.error == 'GRAPH_NOT_AVAILABLE') {
      return CheckResult(
        name,
        Verdict.inconclusive,
        'The venue has no wayfinding graph, use a venue that has one. $details',
      );
    }
    return CheckResult(name, Verdict.fail, 'The second route failed. $details');
  }

  Future<CheckResult> _noRestartOnListenersAndWayfinding() async {
    const name = 'Listeners and wayfinding do not restart positioning';
    final problems = <String>[];

    Future<void> step(String what, Future<void> Function() action) async {
      final trace = IndoorAtlas.traceId;
      final statuses = _statuses;
      log('$what');
      await action();
      final problem = await _restartProblem(trace, statuses);
      log('$what: ${problem ?? 'not restarted'}');
      if (problem != null) problems.add('$what: $problem');
    }

    await step('another listener subscribed and left', () async {
      final other = _otherListener();
      IndoorAtlas.subscribe(other);
      await _sleep(const Duration(seconds: 1));
      IndoorAtlas.unsubscribe(other);
    });
    await step('wayfinding started', () async {
      _routes.clear();
      IndoorAtlas.startWayfindingTo(_request);
      await _until(() => _routes.isNotEmpty, const Duration(seconds: 20));
    });
    await step('wayfinding stopped', () async {
      IndoorAtlas.stopWayfinding();
    });

    return _notRestarted(
      name,
      problems.isEmpty ? null : problems.join('; '),
      'Subscribing and leaving a listener, starting and stopping wayfinding.',
      nativeEvidence: defaultTargetPlatform == TargetPlatform.iOS
          ? 'The trace id does not tell a restart on iOS, but the iOS plugin does not call '
                'startUpdatingLocation or stopUpdatingLocation for these (a running positioning '
                'is not started again), and the native log shows no restart.'
          : null,
    );
  }

  // The time filter is observable: the interval of the locations follows it.
  Future<CheckResult> _thresholds() async {
    const name = 'Changed output thresholds apply while positioning runs';
    _configure(
      'minChangeMeters 0, minIntervalSeconds 2',
      base.copyWith(minChangeMeters: 0, minIntervalSeconds: 2),
    );
    await _waitLocations(2);
    if (!await _waitLocations(4, timeout: const Duration(seconds: 60))) {
      return const CheckResult(name, Verdict.fail, 'No locations.');
    }
    final before = _averageInterval(3);
    log('interval with a 2 s filter: ${before.toStringAsFixed(1)} s');

    final trace = IndoorAtlas.traceId;
    final statuses = _statuses;
    _configure(
      'minChangeMeters 0, minIntervalSeconds 6',
      base.copyWith(minChangeMeters: 0, minIntervalSeconds: 6),
    );
    // the first locations after the change may still follow the old filter
    await _waitLocations(2, timeout: const Duration(seconds: 60));
    if (!await _waitLocations(3, timeout: const Duration(seconds: 90))) {
      return const CheckResult(
        name,
        Verdict.fail,
        'No locations after the change.',
      );
    }
    final after = _averageInterval(2);
    log('interval with a 6 s filter: ${after.toStringAsFixed(1)} s');
    final problem = await _restartProblem(trace, statuses, locations: 0);

    _configure('the default thresholds', base);
    await _waitLocations(2);

    final details =
        'The interval of the locations was ${before.toStringAsFixed(1)} s with a 2 s '
        'filter, and ${after.toStringAsFixed(1)} s after changing it to 6 s.';
    if (after < before * 1.8) {
      return CheckResult(
        name,
        Verdict.fail,
        'The new filter was not applied to running positioning. $details Restart positioning '
        'when a threshold changes, only then.',
      );
    }
    return _notRestarted(
      name,
      problem,
      details,
      nativeEvidence: defaultTargetPlatform == TargetPlatform.iOS
          ? 'The trace id does not tell a restart on iOS, but the iOS plugin only sets '
                'distanceFilter and timeFilter and never stops positioning, and the native log '
                'shows no restart.'
          : null,
    );
  }

  // Low power gives a larger estimate radius: the mode was applied if the accuracy of the
  // locations right after the change is more than [_modeAccuracyChange] m larger than during 10 s
  // of the normal mode. Also checks that the change does not restart positioning.
  static const _modeAccuracyChange = 3.0;

  Future<CheckResult> _positioningMode() async {
    const name =
        'A changed positioning mode applies and does not restart positioning';
    await _waitLocations(1);
    final firstBefore = _locations.length;
    await _sleep(const Duration(seconds: 10));
    final before = _locations
        .sublist(firstBefore)
        .map((l) => l.accuracy)
        .toList();
    if (before.isEmpty) {
      return const CheckResult(name, Verdict.fail, 'No locations in 10 s.');
    }
    final accuracyBefore = before.reduce((a, b) => a + b) / before.length;
    log(
      'accuracy in the normal mode: mean ${accuracyBefore.toStringAsFixed(1)} m '
      'of ${before.length} locations',
    );

    final trace = IndoorAtlas.traceId;
    final statuses = _statuses;
    final firstAfter = _locations.length;
    _configure(
      'positioning mode low power',
      base.copyWith(positioningMode: IAPositioningMode.lowPower),
    );
    // the locations right after the change
    if (!await _waitLocations(3)) {
      return const CheckResult(
        name,
        Verdict.fail,
        'No locations after the change.',
      );
    }
    final after = _locations
        .sublist(firstAfter)
        .take(3)
        .map((l) => l.accuracy)
        .toList();
    final accuracyAfter = after.reduce((a, b) => a > b ? a : b);
    final problem = await _restartProblem(trace, statuses, locations: 0);
    log(
      'accuracy right after the change: max ${accuracyAfter.toStringAsFixed(1)} m of '
      '${after.length} locations',
    );
    _configure('positioning mode high accuracy', base);
    await _waitLocations(3);

    final increase = accuracyAfter - accuracyBefore;
    final details =
        'The estimate radius was ${accuracyBefore.toStringAsFixed(1)} m in the normal mode, and '
        '${accuracyAfter.toStringAsFixed(1)} m right after changing to low power '
        '(${increase >= 0 ? '+' : ''}${increase.toStringAsFixed(1)} m).';
    if (increase <= _modeAccuracyChange) {
      return CheckResult(
        name,
        Verdict.fail,
        'The mode does not seem to be applied: the radius did not grow by more than '
        '${_modeAccuracyChange.toStringAsFixed(0)} m. $details'
        '${problem == null ? '' : ' Positioning restarted: $problem.'}',
      );
    }
    return _notRestarted(
      name,
      problem,
      details,
      nativeEvidence: defaultTargetPlatform == TargetPlatform.iOS
          ? 'The trace id does not tell a restart on iOS, but the native log shows no restart.'
          : null,
    );
  }

  Future<CheckResult> _floorLock() async {
    const name = 'A floor lock applies while positioning runs';
    await _waitLocations(2);
    final floor = _locations.last.floor;
    // always floor 1, so the device has to be on another floor to see the lock
    const locked = 1;
    if (floor == locked) {
      return const CheckResult(
        name,
        Verdict.inconclusive,
        'The device is already on floor 1, so the lock can not be seen. Go to another floor.',
      );
    }
    final trace = IndoorAtlas.traceId;
    final statuses = _statuses;
    _configure('floor lock $locked', base.copyFloorLocked(locked));
    final applied = await _until(
      () => _locations.last.floor == locked,
      const Duration(seconds: 30),
    );
    log('floor lock $locked: ${applied ? 'applied' : 'NOT applied'}');
    final problem = await _restartProblem(trace, statuses, locations: 1);

    _configure('floor unlocked', base.copyFloorLocked(null));
    final released = await _until(
      () => _locations.last.floor == floor,
      const Duration(seconds: 40),
    );
    log(
      'floor unlocked: ${released ? 'back on $floor' : 'still on ${_locations.last.floor}'}',
    );

    final details =
        'Locked floor $locked from floor $floor'
        '${released ? ', and it returned to $floor after unlocking.' : ', but after unlocking the '
                  'floor did not return to $floor within 40 s (positioning may need longer).'}';
    if (!applied) {
      return CheckResult(
        name,
        Verdict.fail,
        'The floor of the locations did not become $locked in 30 s (the venue may have no floor '
        '$locked, then the lock can not apply). $details',
      );
    }
    return _notRestarted(
      name,
      problem,
      details,
      nativeEvidence: defaultTargetPlatform == TargetPlatform.iOS
          ? 'The trace id does not tell a restart on iOS, but the iOS plugin only calls '
                'lockFloor and unlockFloor and never stops positioning, and the native log shows '
                'no restart.'
          : null,
    );
  }
}

class ChecksPage extends StatefulWidget {
  const ChecksPage({Key? key, required this.apiKey}) : super(key: key);

  final String apiKey;

  @override
  State<ChecksPage> createState() => _ChecksPageState();
}

class _ChecksPageState extends State<ChecksPage> {
  PositioningChecks? _checks;
  final _results = <CheckResult>[];
  final _log = <String>[];

  bool get _running => _checks != null;

  @override
  void dispose() {
    _checks?.cancelled = true;
    super.dispose();
  }

  void _addLog(String message) {
    final line = '${formatTime(DateTime.now())} $message';
    // also to the console: Xcode, flutter run, or the device log
    debugPrint('[checks] $line');
    if (!mounted) return;
    setState(() => _log.add(line));
  }

  // The results and the log as text
  String _report() {
    final b = StringBuffer();
    for (final r in _results) {
      b.writeln('${r.period} ${r.label}: ${r.name}');
      b.writeln('  ${r.details}');
    }
    b.writeln();
    _log.forEach(b.writeln);
    return b.toString();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _report()));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Results and log copied')));
  }

  Future<void> _start(Check check) async {
    final checks = PositioningChecks(apiKey: widget.apiKey, log: _addLog);
    setState(() {
      _checks = checks;
      _results.clear();
      _log.clear();
    });
    _addLog('check: ${check.title}');
    await checks.run(check, (result) {
      _addLog('${result.period} ${result.label}: ${result.name}');
      _addLog('  ${result.details}');
      if (mounted) setState(() => _results.add(result));
    });
    if (mounted) setState(() => _checks = null);
  }

  IconData _icon(Verdict verdict) => switch (verdict) {
    Verdict.pass => Icons.check_circle,
    Verdict.fail => Icons.cancel,
    Verdict.inconclusive => Icons.help,
  };

  Color _color(Verdict verdict) => switch (verdict) {
    Verdict.pass => Colors.green,
    Verdict.fail => Colors.red,
    Verdict.inconclusive => Colors.orange,
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Positioning checks'),
        actions: [
          IconButton(
            key: const Key('copyChecksButton'),
            tooltip: 'Copy the results and the log',
            icon: const Icon(Icons.copy),
            onPressed: _results.isEmpty && _log.isEmpty ? null : _copy,
          ),
        ],
      ),
      body: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Run these inside a mapped venue that has a wayfinding graph, with the real API '
              'key. Keep the device still. Each button starts positioning, runs one check and '
              'stops positioning, so the native log of each check is separate. The wayfinding '
              'target is a fixed point of the test venue: set its coordinates and floor in '
              '_updateRequest in checks_page.dart before running the wayfinding checks in '
              'another venue.',
            ),
            const SizedBox(height: 16),
            for (final check in Check.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FilledButton(
                  key: Key('run_${check.name}'),
                  onPressed: _running ? null : () => _start(check),
                  child: Text(check.title),
                ),
              ),
            if (_running)
              OutlinedButton(
                key: const Key('cancelChecksButton'),
                onPressed: () => _checks!.cancelled = true,
                child: const Text('Cancel'),
              ),
            const SizedBox(height: 16),
            for (final r in _results)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(_icon(r.verdict), color: _color(r.verdict)),
                title: Text('${r.label}: ${r.name}'),
                subtitle: Text(
                  r.period.isEmpty ? r.details : '${r.period}\n${r.details}',
                ),
              ),
            if (_running) const LinearProgressIndicator(),
            const SizedBox(height: 16),
            for (final line in _log)
              Text(
                line,
                style: const TextStyle(fontFamily: 'Courier', fontSize: 11),
              ),
          ],
        ),
      ),
    );
  }
}
