import 'dart:typed_data';

import 'package:archive/archive.dart';

/// A synthetic timetable in the same ZIP format as the Kolkata feed.
const gtfsTables = {
  'agency': 'agency_id,agency_timezone\nsample,Asia/Kolkata\n',
  'feed_info': 'feed_start_date,feed_end_date,feed_version\n20260101,20261231,001\n',
  'stops':
      '\ufeffstop_id,stop_lat,stop_lon,stop_name\r\n'
      '001,22.50,88.30,"Test, ""Central"""\r\n'
      '1,22.52,88.31,ঘাট\r\n',
  'calendar':
      'service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\n'
      'weekdays,1,1,1,1,1,0,0,20260101,20261231\n',
  'calendar_dates': 'service_id,date,exception_type\nweekdays,20261225,2\nweekdays,20261226,1\n',
  'routes': 'route_id,route_type,route_short_name,route_long_name\nferry_test,4,,Test Ferry\n',
  'trips': 'service_id,route_id,trip_headsign,trip_id\nweekdays,ferry_test,East,01\n',
  'stop_times':
      'trip_id,stop_id,arrival_time,departure_time,stop_sequence\n'
      '01,1,24:12:20,24:12:20,20\n'
      '01,001,23:58:00,23:59:00,10\n',
  'frequencies':
      'trip_id,start_time,end_time,headway_secs,exact_times\n'
      '01,9:00:00,12:00:00,600,0\n'
      '01,6:00:00,09:00:00,900,0\n',
  'transfers': 'from_stop_id,to_stop_id,transfer_type,min_transfer_time\n001,1,2,240\n',
  'fare_attributes': 'fare_id,price,currency_type\nf1,6.00,INR\n',
  'fare_rules': 'fare_id,route_id\nf1,ferry_test\n',
};

Uint8List gtfsSample({Map<String, String?> overrides = const {}}) {
  final archive = Archive();
  for (final entry in {...gtfsTables, ...overrides}.entries) {
    if (entry.value != null) archive.add(ArchiveFile.string('${entry.key}.txt', entry.value!));
  }
  return ZipEncoder().encodeBytes(archive);
}
