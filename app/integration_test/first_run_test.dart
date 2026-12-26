import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/features/guide/trip_guide.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/plan/data/plan_repository.dart';
import 'package:commute_planner/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_flow_test.dart' show pumpUntil, tapVisible;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('empty install → skip → replay → compare → start a real plan without demo data', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(AppDatabase.openConnection(name: 'it_guide_${DateTime.now().millisecondsSinceEpoch}'));
    addTearDown(db.close);
    await tester.pumpWidget(await bootstrap(db: db, background: false));

    Future<void> press(Finder target) async {
      await pumpUntil(tester, target);
      await tapVisible(tester, target);
      await tester.pumpAndSettle();
    }

    await press(find.text('Try a sample trip'));
    await press(find.text('Skip'));
    expect(find.text('Try a sample trip'), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool(guideSeenKey), isTrue);
    await press(find.descendant(of: find.byType(NavigationBar), matching: find.text('Settings')));
    await press(find.text('Replay walkthrough'));
    await press(find.text('09:30'));
    await press(find.text('See routes'));
    await press(find.byTooltip('Next route'));
    await press(find.text('View journey'));
    expect(find.text('8:13'), findsOneWidget);
    await press(find.byTooltip('Back'));
    await press(find.byTooltip('Previous route'));
    await press(find.text('View journey'));
    expect(find.text('8:28'), findsOneWidget);
    await press(find.text('Next'));
    await press(find.text('Plan my trip'));
    await pumpUntil(tester, find.byKey(const Key('place-name')));
    expect(find.text('Search or pick on map'), findsOneWidget);
    // A thumb tap on the old tab position must not change the page behind
    // the place editor, including on the transition back from Settings.
    expect(find.byType(NavigationBar).hitTestable(), findsNothing);
    expect(await PlaceRepository(db).all(), isEmpty);
    expect(await PlanRepository(db).all(), isEmpty);
    expect((await SharedPreferences.getInstance()).getString('prefs_v1'), isNull);
  });
}
