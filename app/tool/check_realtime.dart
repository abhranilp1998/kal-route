import 'dart:io';

import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// Publication check. Run only with an approved, public, keyless production URL.
/// See RELEASE_READINESS.md. No synthetic data and no fallback to the timetable.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test('Kolkata vehicle positions or predictions are fresh and advancing', () async {
    const url = GtfsClient.defaultRealtimeUrl;
    expect(validFeedUrl(url), isTrue, reason: 'Publication held. A public GTFS_RT_URL is required.');
    final client = GtfsClient();
    Future<GtfsRealtime> snapshot() async {
      final data = await client.testRealtime(url, webOrigin: 'https://abhranilp1998.github.io');
      expect(
        data.hasFreshData(DateTime.now()),
        isTrue,
        reason: 'No fresh positions or predictions matched this timetable.',
      );
      stdout.writeln(
        'Feed ${data.feedVersion} · ${data.format} · ${data.matchedTrips} trips · '
        '${data.busObservations} bus runs with positions or predictions · '
        '${data.vehicleCount} vehicles · ${data.predictionCount} predicted trips · ${data.newestObservation}',
      );
      return data;
    }

    final first = await snapshot();
    for (var attempt = 0; attempt < 3; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 30));
      final next = await snapshot();
      if (next.timestamp.isAfter(first.timestamp) && next.newestObservation!.isAfter(first.newestObservation!)) return;
    }
    fail('Publication held. No newer vehicle or prediction timestamp was observed.');
  }, timeout: const Timeout(Duration(minutes: 4)));
}
