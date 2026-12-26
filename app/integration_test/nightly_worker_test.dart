// Opt-in only on a disposable Android emulator with notifications enabled.
// Test the native scheduling boundary and the headless engine, not a mock
// invocation of the Dart planning function. Refuse a nonempty database.
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/core/db/seed.dart';
import 'package:commute_planner/core/notifications/nightly_job.dart';
import 'package:commute_planner/core/notifications/notification_service.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/plan/data/plan_repository.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workmanager/workmanager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('WorkManager opens SQLite, plans a real trip and posts an Android card', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Testing nightly plan'))));
    await NotificationService.init((_) {}, requestPermission: false);
    final plugin = FlutterLocalNotificationsPlugin();
    final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()!;
    expect(await android.areNotificationsEnabled(), true, reason: 'Enable notifications on the temporary emulator');
    final db = AppDatabase();
    addTearDown(db.close);
    final places = PlaceRepository(db);
    final plans = PlanRepository(db);
    expect(await places.all(), isEmpty, reason: 'Use a fresh emulator');
    await Workmanager().initialize(callbackDispatcher);
    final home = await places.save(examplePlaces()[0]);
    final college = await places.save(examplePlaces()[1]);
    const initial = 'test_initial_plan';
    addTearDown(() async {
      await Workmanager().cancelByUniqueName(initial);
      await Workmanager().cancelByUniqueName(nightlyTask);
      await plugin.cancel(id: 2100);
      await places.delete(home.id);
      await places.delete(college.id);
    });
    final day = tomorrowDate();
    final trip = await plans.save(
      Trip(date: day, fromPlaceId: home.id, toPlaceId: college.id, arriveBy: atTime(day, 10, 0)),
    );
    await Workmanager().registerOneOffTask(
      // Use an independent trigger. isScheduledByUniqueName checks *all*
      // requests in the chain, including already completed predecessors.
      initial,
      nightlyTask,
      initialDelay: const Duration(seconds: 2),
      inputData: {'scheduledFor': DateTime.now().toIso8601String()},
      constraints: Constraints(networkType: NetworkType.connected),
    );
    final timeout = DateTime.now().add(const Duration(seconds: 90));
    while (DateTime.now().isBefore(timeout)) {
      await tester.pump(const Duration(seconds: 1));
      if ((await plugin.getActiveNotifications()).any((n) => n.id == 2100)) break;
    }
    final updated = await plans.byId(trip.id);
    expect(updated?.routeSource, 'gtfs');
    expect(updated?.status, TripStatus.notified);
    final card = (await plugin.getActiveNotifications()).singleWhere((n) => n.id == 2100);
    expect(card.title, '1 trip tomorrow');
    expect(card.body, contains('Timetable estimate'));
    expect(card.body, contains(fmtTime(updated!.leaveAt!)));
    await tester.pump(const Duration(seconds: 2));
    expect(await Workmanager().isScheduledByUniqueName(nightlyTask), true, reason: 'Next night is scheduled');
  }, skip: !const bool.fromEnvironment('DISPOSABLE_EMULATOR'));
}
