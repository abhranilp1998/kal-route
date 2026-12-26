// Run only on a consenting device. This harness consumes a single foreground
// position with the production journey stream. It never opens a map, records
// coordinates, creates a database or sends a position to any provider.
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/features/journey/data/journey_location.dart';
import 'package:commute_planner/features/journey/data/journey_path.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const consent = bool.fromEnvironment('JOURNEY_ONE_FIX');
  testWidgets('consented foreground position reaches the journey matcher', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('Kal Route · One location check'))),
      ),
    );
    final feed = await GtfsClient(realtimeUrl: '').schedule();
    final now = DateTime.now();
    final path = JourneyProgress([
      for (final id in ['rail_howrah', 'rail_bandel'])
        for (final stop in feed.stops.where((s) => s.id == id))
          JourneyStop(
            stop.name,
            (lat: stop.lat, lng: stop.lng),
            id == 'rail_howrah' ? StopKind.start : StopKind.destination,
            now,
          ),
    ]);
    expect(path.stops.length, 2);
    debugPrint('Ready for a single foreground permission grant');
    final fix = await journeyLocations()
        .where((reading) => JourneyProgress.fresh(reading, DateTime.now()))
        .timeout(const Duration(seconds: 70))
        .first;
    path.observe(fix, DateTime.now());
    expect(path.fix != null, isTrue);
    expect(path.status != AlignmentStatus.manual, isTrue);
    path.clearFix();
    expect(path.fix == null, isTrue);
    debugPrint('Fresh reading processed and cleared. Subscription closed.');
  }, skip: !consent);
}
