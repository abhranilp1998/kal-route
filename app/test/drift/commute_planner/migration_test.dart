// Schema/migration safety net (drift_dev schema tooling).
//
// drift_schemas/commute_planner/drift_schema_vN.json snapshots every released
// schema. When schemaVersion is bumped: run
//   dart run drift_dev make-migrations
// which snapshots the new version, regenerates `generated/`, and this test then
// checks every upgrade path (vN -> latest) produces exactly the expected schema.
import 'package:commute_planner/core/db/app_database.dart';
import 'package:drift/drift.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';
import 'generated/schema_v1.dart' as v1;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('current schema matches the latest snapshot', () async {
    final schema = await verifier.schemaAt(GeneratedHelper.versions.last);
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, db.schemaVersion);
    await db.close();
  });

  test('v1 upgrade preserves both places, trip, route and reminder, defaulting to no break', () async {
    final schema = await verifier.schemaAt(1);
    final old = v1.DatabaseAtV1(schema.newConnection());
    final a = await old.into(old.places).insert(v1.PlacesCompanion.insert(name: 'Home', lat: 22.51, lng: 88.31));
    final b = await old.into(old.places).insert(v1.PlacesCompanion.insert(name: 'Work', lat: 22.52, lng: 88.32));
    final id = await old
        .into(old.trips)
        .insert(
          v1.TripsCompanion.insert(
            date: 1798137000,
            fromPlaceId: a,
            toPlaceId: b,
            arriveBy: 1798173000,
            leaveAt: const Value(1798169400),
            bufferMinutes: const Value(5),
            status: const Value('notified'),
            routeJson: const Value('{"legs":[]}'),
            routeFetchedAt: const Value(1798130000),
            routeSource: const Value('gtfs'),
          ),
        );
    await old.close();
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, db.schemaVersion);
    expect((await db.select(db.places).get()).map((p) => p.name), ['Home', 'Work']);
    final trip = await db.select(db.trips).getSingle();
    expect((trip.id, trip.fromPlaceId, trip.toPlaceId), (id, a, b));
    expect((trip.viaPlaceId, trip.breakMinutes), (null, 0));
    expect((trip.bufferMinutes, trip.status.name), (5, 'notified'));
    expect((trip.routeJson, trip.routeSource), ('{"legs":[]}', 'gtfs'));
    expect(trip.leaveAt!.millisecondsSinceEpoch, 1798169400000);
    expect(trip.arriveBy.millisecondsSinceEpoch, 1798173000000);
    expect(trip.routeFetchedAt!.millisecondsSinceEpoch, 1798130000000);
    expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
  });

  test('every snapshot version upgrades to the current schema', () async {
    for (final from in GeneratedHelper.versions) {
      final schema = await verifier.schemaAt(from);
      final db = AppDatabase(schema.newConnection());
      await verifier.migrateAndValidate(db, db.schemaVersion);
      await db.close();
    }
  });
}
