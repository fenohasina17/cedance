import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'store.dart';
import 'widgets.dart';

/// Notifications push (Android et iOS) via Firebase Cloud Messaging.
///
/// Les identifiants Firebase sont donnés à la compilation, par exemple :
/// `flutter run --dart-define-from-file=firebase.json` (voir firebase.example.json).
/// Sans eux, ou si le serveur n'a pas FCM_SERVICE_ACCOUNT, l'application fonctionne sans push.
class Push {
  static const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const _androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
  static const _iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
  static const _iosBundleId = String.fromEnvironment('FIREBASE_IOS_BUNDLE_ID');

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  static String get _appId => _android ? _androidAppId : (_ios ? _iosAppId : '');

  /// Vrai si cette version de l'application peut recevoir des notifications push.
  static bool get configured => (_android || _ios) && _apiKey.isNotEmpty && _projectId.isNotEmpty && _appId.isNotEmpty;

  static bool _init = false;
  static String? _token;
  static AppState? _state;
  static GlobalKey<NavigatorState>? _nav;

  static Future<void> start(AppState s, GlobalKey<NavigatorState> nav) async {
    _state = s;
    _nav = nav;
    if (!configured || !(s.boot?.push ?? false)) return;
    try {
      if (!_init) {
        await Firebase.initializeApp(
          options: FirebaseOptions(
            apiKey: _apiKey,
            appId: _appId,
            messagingSenderId: _senderId,
            projectId: _projectId,
            iosBundleId: _iosBundleId.isEmpty ? null : _iosBundleId,
          ),
        );
        _init = true;
        // Jeton FCM classique (la cible « token » de l'API HTTP v1 utilisée par le serveur).
        // ignore: deprecated_member_use
        FirebaseMessaging.instance.onTokenRefresh.listen(_register);
        FirebaseMessaging.onMessageOpenedApp.listen(_open);
        FirebaseMessaging.onMessage.listen((_) => _state?.refresh());
        final first = await FirebaseMessaging.instance.getInitialMessage();
        if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => _open(first));
      }
      final perm = await FirebaseMessaging.instance.requestPermission();
      if (perm.authorizationStatus == AuthorizationStatus.denied) return;
      // ignore: deprecated_member_use
      final t = await FirebaseMessaging.instance.getToken();
      if (t != null) await _register(t);
    } catch (e) {
      debugPrint('Notifications push indisponibles : $e');
    }
  }

  static Future<void> _register(String token) async {
    _token = token;
    final api = _state?.api;
    if (api?.token == null) return;
    try {
      await api!.post('/api/devices', {'token': token, 'platform': _ios ? 'ios' : 'android'});
    } catch (e) {
      debugPrint('Appareil non enregistré : $e');
    }
  }

  static void _open(RemoteMessage m) {
    final id = int.tryParse('${m.data['task'] ?? ''}');
    final c = _nav?.currentContext;
    if (id != null && c != null && (_state?.signedIn ?? false)) openTask(c, id);
  }

  /// À la déconnexion : l'appareil ne reçoit plus les alertes de ce compte.
  static Future<void> stop(Api api) async {
    final t = _token;
    if (t == null) return;
    try {
      await api.delete('/api/devices', {'token': t});
    } catch (_) {}
  }
}
