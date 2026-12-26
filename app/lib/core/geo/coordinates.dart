/// Reject non-finite values (including NaN) as well as out-of-range pins.
bool validCoordinates(double? lat, double? lng) => lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180;
