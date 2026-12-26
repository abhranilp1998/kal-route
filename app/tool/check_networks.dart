// Opt-in, two public snapshots, never contacts directory or rider-only feeds.
// flutter test tool/check_networks.dart --reporter expanded
import 'dart:io';

import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/features/live/data/networks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test('check public vehicle positions and same-run predictions', () async {
    final networks = (await Network.list()).where((n) => !n.directory);
    final client = GtfsClient();
    int advancing = 0, matched = 0;
    await Future.wait(
      networks.map((network) async {
        Future<NetworkBoard> read(String url) => client.board(
          url,
          source: network.positions,
          webOrigin: network.nativeOnly ? null : 'https://abhranilp1998.github.io',
        );
        try {
          final first = await read(network.positions);
          await Future<void>.delayed(Duration(seconds: network.interval + 2));
          final second = await read(network.positions);
          final prior = {for (final v in first.vehicles) v.id: v};
          var changed = 0, moved = 0;
          for (final v in second.vehicles) {
            final last = prior[v.id];
            if (last != null && v.observedAt.isAfter(last.observedAt)) {
              changed++;
              if (v.lat != last.lat || v.lng != last.lng) moved++;
            }
          }
          stdout.writeln(
            '${network.name} · ${second.timestamp.toIso8601String()} · ${second.vehicles.length} fresh, $changed advanced, $moved moved',
          );
          if (changed > 0 && second.timestamp.isAfter(first.timestamp)) advancing++;
          if (network.updates != null) {
            final next = await read(network.updates!);
            final hits = second.vehicles.where((v) => next.match(v, DateTime.now())?.calls.isNotEmpty == true).length;
            matched += hits;
            stdout.writeln('${network.name} · $hits exact runs with stop reports');
          }
        } catch (e) {
          stdout.writeln('${network.name} · ${e.runtimeType} · ${feedMessage(e)}');
        }
      }),
    );
    expect(advancing, greaterThan(0));
    expect(matched, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
