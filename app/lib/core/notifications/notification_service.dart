import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NotificationService {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static const _channelId = 'nightly_plan';
  static bool _ready = false;

  /// On web this is a no-op; the app shows an in-app banner instead.
  static Future<void> init(void Function(String?) onTap, {bool requestPermission = false}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || _ready) return;
    const android = AndroidInitializationSettings('ic_notification');
    await _plugin.initialize(
      settings: const InitializationSettings(android: android),
      onDidReceiveNotificationResponse: (r) => onTap(r.payload),
    );
    if (requestPermission) {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    }
    _ready = true;
  }

  static Future<bool> enabled({bool prompt = false}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return false;
    if (await android.areNotificationsEnabled() != true &&
        (!prompt || await android.requestNotificationsPermission() != true)) {
      return false;
    }
    final channels = await android.getNotificationChannels();
    return channels?.any((c) => c.id == _channelId && c.importance == Importance.none) != true;
  }

  /// True when submitted to Android. Never prompt for permission from a worker.
  static Future<bool> show({required String title, required String body, String? payload}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    if (!_ready) await init((_) {}, requestPermission: false);
    if (!await enabled()) return false;
    await _plugin.show(
      id: 2100,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          "Tomorrow's plan",
          channelDescription: 'One card every night with tomorrow\'s trips',
          importance: Importance.high,
          priority: Priority.high,
          styleInformation: BigTextStyleInformation(body),
        ),
      ),
      payload: payload,
    );
    return true;
  }
}
