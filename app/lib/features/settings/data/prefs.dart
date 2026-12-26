import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class Prefs {
  Prefs({
    this.notifyHour = 21,
    this.notifyMinute = 0,
    this.bufferMinutes = 5,
    this.avoidLongWalks = false,
    this.prefetchNearby = false,
    this.priority = 'fastest',
  });

  int notifyHour;
  int notifyMinute;
  int bufferMinutes; // tea break, slack
  bool avoidLongWalks;
  bool prefetchNearby;
  String priority; // fastest, cheapest, least_changes

  Prefs copyWith({
    int? notifyHour,
    int? notifyMinute,
    int? bufferMinutes,
    bool? avoidLongWalks,
    bool? prefetchNearby,
    String? priority,
  }) => Prefs(
    notifyHour: notifyHour ?? this.notifyHour,
    notifyMinute: notifyMinute ?? this.notifyMinute,
    bufferMinutes: bufferMinutes ?? this.bufferMinutes,
    avoidLongWalks: avoidLongWalks ?? this.avoidLongWalks,
    prefetchNearby: prefetchNearby ?? this.prefetchNearby,
    priority: priority ?? this.priority,
  );

  Map<String, dynamic> toJson() => {
    'notifyHour': notifyHour,
    'notifyMinute': notifyMinute,
    'bufferMinutes': bufferMinutes,
    'avoidLongWalks': avoidLongWalks,
    'prefetchNearby': prefetchNearby,
    'priority': priority,
  };

  factory Prefs.fromJson(Map<String, dynamic> j) => Prefs(
    notifyHour: (j['notifyHour'] as int? ?? 21).clamp(0, 23),
    notifyMinute: (j['notifyMinute'] as int? ?? 0).clamp(0, 59),
    bufferMinutes: (j['bufferMinutes'] as int? ?? 5).clamp(0, 30),
    avoidLongWalks: j['avoidLongWalks'] as bool? ?? false,
    prefetchNearby: j['prefetchNearby'] == true,
    priority: switch (j['priority']) {
      'cheapest' => 'cheapest',
      'least_changes' => 'least_changes',
      _ => 'fastest',
    },
  );
}

class PrefsStore {
  static const _key = 'prefs_v1';

  static Future<Prefs> load() async {
    final sp = await SharedPreferences.getInstance();
    try {
      final raw = sp.getString(_key);
      return raw == null ? Prefs() : Prefs.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on FormatException {
      return Prefs();
    } on TypeError {
      return Prefs();
    }
  }

  static Future<void> save(Prefs p) async {
    final sp = await SharedPreferences.getInstance();
    if (!await sp.setString(_key, jsonEncode(p.toJson()))) {
      throw StateError('Could not save preferences');
    }
  }
}
