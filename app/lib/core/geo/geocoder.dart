abstract interface class Geocoder {
  Future<List<GeoResult>> search(String query, {int limit = 6});
  Future<GeoResult?> reverse(double lat, double lng);
}

/// A geocoding hit (search result or reverse-geocoded pin).
class GeoResult {
  const GeoResult({required this.lat, required this.lng, required this.displayName, required this.shortName});
  final double lat, lng;

  /// Full descriptive label for a search result.
  final String displayName;

  /// Compact "Road, Neighbourhood" label used as the saved address.
  final String shortName;

  @override
  String toString() => 'GeoResult($shortName @ $lat,$lng)';
}

class GeocodingException implements Exception {
  GeocodingException(this.message);
  final String message;
  @override
  String toString() => message;
}
