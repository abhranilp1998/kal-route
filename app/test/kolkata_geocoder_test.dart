import 'dart:convert';

import 'package:commute_planner/core/geo/geocoding_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const index = '''
{"meta":{"types":["Area","Street"]},"p":[
  ["Beniapukur",22.54,88.4,0,4,-1],
  ["North Park Street",22.56,88.39,1,9,-1],
  ["Mother Teresa Sarani",22.545,88.364,1,6,0,"Park Street|Park St"],
  ["Park Street East",22.55,88.39,1,3,-1],
  ["Park Street West",22.55,88.35,1,8,-1],
  ["Park Street",91,88.35,1,9,-1],
  ["Park Street",22.55,-181,1,9,-1],
  ["বাজার",22.55,88.32,99,8,200],
  null, ["bad"]
]}''';

http.Response response() => http.Response.bytes(utf8.encode(index), 200);

void main() {
  test('local index by default, dedicated Nominatim endpoint only on explicit configuration', () {
    expect(geocoderFromEnv(nominatimUrl: ''), isA<KolkataGeocoder>());
    expect(geocoderFromEnv(nominatimUrl: 'https://geo.example.org'), isA<NominatimGeocoder>());
  });

  test(
    'matches primary names, aliases and UTF-8, skips broken rows, ranks specific matches ahead of partials',
    () async {
      final g = KolkataGeocoder(client: MockClient((_) async => response()));
      final places = await g.search(' PARK-Street,  Kolkata ');
      expect(places.map((r) => r.shortName), [
        'Mother Teresa Sarani, Beniapukur',
        'Park Street West',
        'Park Street East',
        'North Park Street',
      ]);
      expect(places.first.displayName, contains('Street'));
      expect((await g.search('Park St', limit: 1)).single.shortName, places.first.shortName);
      expect((await g.search('বাজার')).single.shortName, 'বাজার');
      expect(await g.search('does not exist'), isEmpty);
    },
  );

  test('search and nearby pin labels share one download with no query or pin data', () async {
    var calls = 0;
    final g = KolkataGeocoder(
      client: MockClient((r) async {
        calls++;
        expect(r.url, KolkataGeocoder.indexUrl);
        expect(r.url.hasQuery, isFalse);
        expect(r.body, isEmpty);
        return response();
      }),
    );
    final search = g.search('Park Street');
    final pin = await g.reverse(22.54498, 88.3635);
    expect(pin!.shortName, 'Near Mother Teresa Sarani, Beniapukur');
    expect(pin.lat, 22.54498);
    expect(pin.lng, 88.3635);
    expect((await search).first.lat, 22.545);
    expect(await g.reverse(22.7, 88.3), isNull);
    expect(calls, 1);
  });

  test('does not request data for invalid coordinates, short queries or zero results requested', () async {
    final g = KolkataGeocoder(client: MockClient((_) async => fail('Unexpected download')));
    expect(await g.search('  Fo  '), isEmpty);
    expect(await g.search('Howrah', limit: 0), isEmpty);
    for (final bad in [double.nan, double.infinity, -91.0, 95.0]) {
      await expectLater(g.reverse(bad, 88.3), throwsA(isA<GeocodingException>()));
    }
    await expectLater(g.reverse(22.5, 180.1), throwsA(isA<GeocodingException>()));
  });

  test('can retry after an outage, malformed JSON, empty or incompatible feed', () async {
    var calls = 0;
    final g = KolkataGeocoder(
      client: MockClient(
        (_) async => switch (calls++) {
          0 => http.Response('Unavailable', 503),
          1 => http.Response('Invalid', 200),
          2 => http.Response('{"meta":{"types":[]},"p":[]}', 200),
          3 => http.Response('{"unknown":true}', 200),
          _ => response(),
        },
      ),
    );
    for (var i = 0; i < 4; i++) {
      await expectLater(g.search('Park Street'), throwsA(isA<Exception>()));
    }
    expect(await g.search('Park Street'), hasLength(4));
    expect(calls, 5);
  });

  if (const bool.fromEnvironment('LIVE_FEEDS')) {
    test('live Calcutta Transport index locates Park Street and labels a nearby pin', () async {
      final g = KolkataGeocoder();
      final place = (await g.search('Park Street, Kolkata')).first;
      expect(place.lat, closeTo(22.55, 0.05));
      expect(place.lng, closeTo(88.35, 0.05));
      final nearby = await g.reverse(place.lat - 0.0006, place.lng + 0.0004);
      expect(nearby?.shortName, startsWith('Near '));
    });
  }
}
