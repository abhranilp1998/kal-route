import 'dart:convert';

import 'package:flutter/services.dart';

import '../../../core/api/gtfs_client.dart';

class Network {
  Network(
    this.name,
    this.detail,
    this.positions, {
    this.updates,
    this.credit = '',
    this.source,
    this.license,
    this.tags = '',
    this.directory = false,
    this.nativeOnly = false,
    this.interval = 30,
  });
  final String name, detail, positions, credit, tags;
  final String? updates, source, license;
  final bool directory, nativeOnly;
  final int interval;

  factory Network.parse(Map<String, dynamic> json) {
    for (final key in ['positions', 'updates', 'source', 'license']) {
      if (json[key] != null && !validFeedUrl(json[key])) throw const FormatException('Invalid network URL');
    }
    return Network(
      json['title'],
      json['detail'],
      json['positions'],
      updates: json['updates'],
      credit: json['credit'],
      tags: json['tags'] ?? '',
      source: json['source'],
      license: json['cc'] == true ? 'https://creativecommons.org/licenses/by/4.0/' : json['license'],
      directory: json['directory'] == true,
      nativeOnly: json['nativeOnly'] == true,
      interval: json['interval'] ?? 30,
    );
  }
  bool matches(String text) => [name, detail, tags, credit].join(' ').toLowerCase().contains(text.trim().toLowerCase());
  static Future<List<Network>> list() async {
    final entries = <Network>[];
    for (final asset in ['live_networks', 'open_networks']) {
      final data = jsonDecode(await rootBundle.loadString('assets/$asset.json')) as List;
      entries.addAll(data.map((m) => Network.parse(m)));
    }
    return entries;
  }
}
