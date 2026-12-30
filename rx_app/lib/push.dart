import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'screens/inbox.dart';
import 'state.dart';

final navigator = GlobalKey<NavigatorState>();

/// Turns on push notifications when the build has Firebase settings.
Future<void> startPush(Session session) async {
  if (kIsWeb || Config.isDemo || Config.firebaseAppId.isEmpty) return;
  try {
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: Config.firebaseApiKey,
        appId: Config.firebaseAppId,
        messagingSenderId: Config.firebaseSenderId,
        projectId: Config.firebaseProjectId,
      ),
    );
    final messaging = FirebaseMessaging.instance;

    String? sentFor;
    Future<void> register() async {
      final device = session.api.token;
      if (device == null || device == sentFor) return;
      sentFor = device;
      try {
        // Asked only after signing in, when there is something to be told about.
        await messaging.requestPermission();
        // The server sends to registration tokens, so the newer installation id API does not fit yet.
        // ignore: deprecated_member_use
        final token = await messaging.getToken();
        if (token != null) await session.api.post('account.save_push_token', {'push_token': token});
      } catch (_) {
        sentFor = null; // tried again the next time the session changes
      }
    }

    session.addListener(register);
    // ignore: deprecated_member_use
    messaging.onTokenRefresh.listen((_) {
      sentFor = null;
      register();
    });
    void show(RemoteMessage m) => openMessage(navigator.currentState, m.data);
    FirebaseMessaging.onMessageOpenedApp.listen(show);
    await register();
    final first = await messaging.getInitialMessage();
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => show(first));
  } catch (e) {
    debugPrint('Push notifications are off: $e');
  }
}
