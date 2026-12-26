import 'dart:convert';
import 'dart:math' as math;

typedef Point = ({double lat, double lng});

// Equirectangular approximation for short connectors at any latitude.
double longitudeScale(double latitude) => 111200 * math.cos(latitude * math.pi / 180);
double longitudeDelta(double a, double b) {
  final delta = b - a;
  return delta.abs() <= 180 ? delta : delta - 360 * delta.sign;
}

double metres(Point a, Point b) {
  final x = longitudeDelta(a.lng, b.lng) * longitudeScale((a.lat + b.lat) / 2), y = (b.lat - a.lat) * 111200;
  return math.sqrt(x * x + y * y);
}

/// Straight-line walks are estimates. Block links through the Hooghly and
/// require a mapped nearby crossing for canals. This is not street navigation.
class WalkLinks {
  WalkLinks();
  final _edges = <(Point, Point, bool)>[];
  final _bridges = <Point>[];

  WalkLinks.fromJson(String text) {
    final data = jsonDecode(text) as Map;
    for (final key in ['rv', 'wc']) {
      for (final encoded in data[key] as List) {
        Point? prev;
        for (final point in _decode(encoded)) {
          if (prev != null) _edges.add((prev, point, key == 'rv'));
          prev = point;
        }
      }
    }
    for (final b in data['wb'] as List) {
      _bridges.add((lat: (b[0] as num).toDouble(), lng: (b[1] as num).toDouble()));
    }
  }

  static Iterable<Point> _decode(String s) sync* {
    var index = 0, lat = 0, lng = 0;
    int delta() {
      var bits = 0, shift = 0;
      while (true) {
        final v = s.codeUnitAt(index++) - 63;
        bits |= (v & 31) << shift;
        if (v < 32) return bits.isOdd ? ~(bits >> 1) : bits >> 1;
        shift += 5;
      }
    }

    while (index < s.length) {
      lat += delta();
      lng += delta();
      yield (lat: lat / 1e5, lng: lng / 1e5);
    }
  }

  static double _side(Point a, Point b, Point c) =>
      (b.lng - a.lng) * (c.lat - a.lat) - (b.lat - a.lat) * (c.lng - a.lng);

  int? minutes(Point a, Point b, {double limit = 1200}) {
    var distance = metres(a, b);
    if (distance > limit) return null;
    if (distance < 5) return 0;
    for (final (c, d, river) in _edges) {
      if (_side(a, b, c) * _side(a, b, d) >= 0 || _side(c, d, a) * _side(c, d, b) >= 0) continue;
      if (river) return null;
      var detour = double.infinity;
      for (final bridge in _bridges) {
        final length = metres(a, bridge) + metres(bridge, b);
        if (length < detour && metres(c, bridge) + metres(bridge, d) < metres(c, d) + 70) detour = length;
      }
      if (detour > limit) return null;
      distance = math.max(distance, detour);
    }
    // Allow 30% for the street layout at 4.5 km/h.
    return (distance * 1.3 / 75).ceil();
  }
}
