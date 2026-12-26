import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'app/providers.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/db/app_database.dart';
import 'core/api/gtfs_client.dart';
import 'core/db/legacy_import.dart';
import 'core/db/seed.dart';
import 'core/notifications/nightly_job.dart';
import 'core/notifications/notification_service.dart';
import 'features/guide/trip_guide.dart';
import 'features/plan/data/trip_planner.dart';
import 'features/settings/data/prefs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(await bootstrap());
}

/// Production starts empty. Only test callers opt into sample journeys.
/// Integration tests call this with their own [db].
Future<Widget> bootstrap({AppDatabase? db, bool seed = false, bool background = true}) async {
  final database = db ?? AppDatabase();
  final sp = await SharedPreferences.getInstance();
  final prefs = await PrefsStore.load();
  await importLegacyPrefsData(database, sp);
  final directions = directionsFromEnv();
  if (directions is GtfsClient) await directions.loadSettings();
  if (seed) await seedIfNeeded(database, directions, prefs, sp: sp);

  if (background && backgroundJobsSupported) {
    await Workmanager().initialize(callbackDispatcher);
    await NotificationService.init((payload) {
      if (payload == 'tomorrow') router.go('/tomorrow');
    }, requestPermission: false);
    await ensureScheduled(prefs.notifyHour, prefs.notifyMinute);
  }

  return ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(database),
      initialPrefsProvider.overrideWithValue(prefs),
      guideInitiallySeen.overrideWithValue(sp.getBool(guideSeenKey) ?? false),
      directionsProvider.overrideWithValue(directions),
    ],
    child: App(db: database),
  );
}

class App extends ConsumerStatefulWidget {
  const App({super.key, required this.db});
  final AppDatabase db;
  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The nightly job runs in a separate Flutter engine and writes the same
    // SQLite file; on resume, re-run watch queries so the UI shows its writes.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(tomorrowProvider);
        widget.db.markTablesUpdated([widget.db.trips, widget.db.places]);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'Kal Route',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    darkTheme: buildTheme(),
    themeMode: ThemeMode.dark,
    routerConfig: router,
  );
}
