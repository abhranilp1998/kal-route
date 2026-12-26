// This test only runs on an explicitly selected disposable emulator.
// Supply a simulated GPS fix for Sealdah and foreground permission first.
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:commute_planner/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_flow_test.dart' show pumpFor, pumpUntil, tapVisible;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('foreground Sealdah fix is opt-in, shared and cleared on disable', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(AppDatabase.openConnection(name: 'gps_${DateTime.now().millisecondsSinceEpoch}'));
    addTearDown(db.close);
    await tester.pumpWidget(await bootstrap(db: db, background: false));
    await pumpUntil(tester, find.text('Nearby stops'));
    expect(find.textContaining('NEAR YOU'), findsNothing);
    await tapVisible(tester, find.text('Nearby stops'));
    final toggle = find.byKey(const Key('prefetch-nearby'));
    await pumpUntil(tester, toggle);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    // Flutter can reinstall the APK and remove permissions during setup.
    debugPrint('Ready for simulated foreground location');
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (await Geolocator.checkPermission() == LocationPermission.denied && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(
      await Geolocator.checkPermission(),
      LocationPermission.whileInUse,
      reason: 'Grant foreground location on the disposable emulator first.',
    );
    await tapVisible(tester, toggle);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    final end = DateTime.now().add(const Duration(seconds: 40));
    while (find.byType(LinearProgressIndicator).evaluate().isNotEmpty && DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(
      find.byKey(const ValueKey('rail_sealdah')),
      findsOneWidget,
      reason: tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).take(10).join(' · '),
    );
    expect((await PrefsStore.load()).prefetchNearby, isTrue);
    await tapVisible(tester, find.byTooltip('Close').first);
    await pumpUntil(tester, find.text('View stops'));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.textContaining('Sealdah · Under 50 m'), findsOneWidget);
    await tapVisible(tester, find.text('View stops'));
    await pumpUntil(tester, toggle);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tapVisible(tester, toggle);
    await pumpUntil(tester, find.byKey(const Key('nearby-gps')));
    expect((await PrefsStore.load()).prefetchNearby, isFalse);
    await tapVisible(tester, find.byTooltip('Close').first);
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(find.textContaining('NEAR YOU'), findsNothing);
    expect(await PlaceRepository(db).all(), isEmpty);
  }, skip: !const bool.fromEnvironment('DISPOSABLE_EMULATOR'));
}
