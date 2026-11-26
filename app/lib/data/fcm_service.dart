import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'local_db.dart';

const String kOutageChannelId = 'server_outage_channel';

@pragma('vm:entry-point')
Future<void> sentinelFcmBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
  if (message.data.isNotEmpty) {
    final db = LocalDb();
    await db.applyFcmPayload(message.data);
    await db.close();
  }
}

class FcmService {
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  // shortcut: Silently skips live FCM when google-services.json is not bundled yet (e.g. local tests).
  static Future<void> initialize({
    required Future<void> Function(String token) onToken,
    required Future<void> Function(Map<String, dynamic> data) onMessage,
  }) async {
    if (_initialized) return;
    try {
      await Firebase.initializeApp();
      _initialized = true;
    } catch (_) {
      return;
    }

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    await _localNotifications.initialize(const InitializationSettings(android: androidInit));

    const channel = AndroidNotificationChannel(
      kOutageChannelId,
      'Server Outage Alerts',
      description: 'High-priority Dead-Man Switch outage and recovery alerts',
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
    );
    await _localNotifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);

    final messaging = FirebaseMessaging.instance;
    await messaging.requestPermission(alert: true, sound: true, badge: true);
    FirebaseMessaging.onBackgroundMessage(sentinelFcmBackgroundHandler);

    FirebaseMessaging.onMessage.listen((message) async {
      final title = message.notification?.title ?? 'SentinelNode Alert';
      final body = message.notification?.body ?? 'Server status changed';
      await _localNotifications.show(
        message.hashCode,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            kOutageChannelId,
            'Server Outage Alerts',
            importance: Importance.max,
            priority: Priority.high,
            playSound: true,
          ),
        ),
      );
      if (message.data.isNotEmpty) {
        await onMessage(message.data);
      }
    });

    final token = await messaging.getToken();
    if (token != null && token.isNotEmpty) {
      await onToken(token);
    }
    messaging.onTokenRefresh.listen((newToken) async {
      if (newToken.isNotEmpty) await onToken(newToken);
    });
  }
}
