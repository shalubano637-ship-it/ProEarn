import 'package:supabase_flutter/supabase_flutter.dart' hide User;
import 'package:proearn/firebase_user_compat.dart';
import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/foundation.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint('FCM background message: ${message.messageId}');
}

class FcmService {
  static StreamSubscription<String>? _tokenSubscription;
  static StreamSubscription<User?>? _authSubscription;
  static StreamSubscription<RemoteMessage>? _messageSubscription;
  static bool _initialized = false;
  static String? lastEnableError;
  static String? lastTokenSaveError;
  static final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();
  static const AndroidNotificationChannel _foregroundChannel = AndroidNotificationChannel(
    'prosn_default_notifications',
    'ProSN notifications',
    description: 'ProSN push notifications',
    importance: Importance.max,
    playSound: true,
  );

  static void initialize() {
    if (_initialized) return;
    _initialized = true;
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    unawaited(FirebaseMessaging.instance.setAutoInitEnabled(true));
    unawaited(_initializeLocalNotifications());

    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user != null) {
        unawaited(syncForCurrentUser());
      }
    });
    _tokenSubscription = FirebaseMessaging.instance.onTokenRefresh.listen(
      (token) => unawaited(_saveToken(token)),
      onError: (error) => debugPrint('FCM token refresh error: $error'),
    );
    _messageSubscription = FirebaseMessaging.onMessage.listen((message) {
      debugPrint('FCM foreground message: ${message.messageId}');
      unawaited(_showForegroundNotification(message));
    });
  }


  static Future<void> _initializeLocalNotifications() async {
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _localNotifications.initialize(settings);
    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(_foregroundChannel);
  }

  static Future<void> _showForegroundNotification(RemoteMessage message) async {
    final title = message.notification?.title ??
        message.data['title']?.toString() ??
        'ProSN';
    final body = message.notification?.body ??
        message.data['body']?.toString() ??
        'You have a new notification';
    try {
      await _localNotifications.show(
        message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            _foregroundChannel.id,
            _foregroundChannel.name,
            channelDescription: _foregroundChannel.description,
            importance: Importance.max,
            priority: Priority.high,
            icon: '@mipmap/ic_launcher',
            playSound: true,
          ),
        ),
        payload: message.data.toString(),
      );
    } catch (error, stackTrace) {
      debugPrint('Could not show foreground notification: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  // Silent startup sync: save the device token without showing a permission prompt.
  static Future<void> syncForCurrentUser() async {
    if (FirebaseAuth.instance.currentUser == null) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) {
        debugPrint('FCM startup sync: Firebase returned an empty token.');
        return;
      }
      await _saveToken(token);
    } catch (error, stackTrace) {
      debugPrint('FCM startup sync failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  // Explicit login/settings action: request permission and persist preference.
  static Future<bool> enableForCurrentUser() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      debugPrint('FCM registration skipped: no signed-in Firebase user.');
      return false;
    }
    var stage = 'checking notification permission';
    lastEnableError = null;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      final allowed =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      debugPrint('FCM notification authorization: ${settings.authorizationStatus}');

      if (!allowed) {
        lastEnableError = 'Android notification permission status: ${settings.authorizationStatus}. Check app notification permission.';
        return false;
      }

      stage = 'generating Firebase token';
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) {
        lastEnableError = 'Firebase returned an empty FCM token.';
        debugPrint(lastEnableError);
        return false;
      }

      stage = 'saving FCM token to Supabase';
      if (!await _saveToken(token)) {
        lastEnableError = lastTokenSaveError ?? 'FCM token generated, but Supabase did not save it.';
        return false;
      }

      stage = 'saving notification preference';
      await Supabase.instance.client.from('users').update({
        'pushNotificationsEnabled': allowed,
        'notifyLikes': true,
        'notifyComments': true,
        'notifyGets': true,
        'notifyFollow': true,
        'notifyMessages': true,
        'notifyChestReady': true,
      }).eq('uid', user.uid);

      debugPrint('FCM registration and preference update succeeded.');
      return true;
    } catch (error, stackTrace) {
      lastEnableError = '$stage failed: $error';
      debugPrint('FCM registration failed at $stage: $error');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }

  static Future<bool> _saveToken(String token) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || token.isEmpty) {
      lastTokenSaveError = 'No authenticated Firebase user or empty FCM token.';
      return false;
    }
    lastTokenSaveError = null;
    try {
      final saved = await Supabase.instance.client
          .from('users')
          .update({'fcmToken': token})
          .eq('uid', user.uid)
          .select('uid')
          .maybeSingle();
      if (saved == null) {
        lastTokenSaveError = 'Profile UPDATE matched 0 rows for the Firebase UID. Check public.users.uid and Firebase JWT sub.';
        debugPrint('FCM token save failed: $lastTokenSaveError');
        return false;
      }
      debugPrint('FCM token saved successfully.');
      return true;
    } catch (error, stackTrace) {
      lastTokenSaveError = 'Supabase token UPDATE error: $error';
      debugPrint('FCM token save failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }


  // Remove this device from the current account before signing out.
  // Keep the user's notification preference unchanged so it works again
  // automatically the next time this account is signed in.
  static Future<void> unlinkCurrentUserToken() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    await Supabase.instance.client
        .from('users')
        .update({'fcmToken': null})
        .eq('uid', user.uid);
    debugPrint('FCM token unlinked from user ${user.uid} before sign out.');
  }

  static Future<void> signOutAndUnlink() async {
    // Remote token cleanup is best-effort: a network/RLS failure must never
    // prevent the user from signing out locally.
    try {
      await unlinkCurrentUserToken();
    } catch (error) {
      debugPrint('FCM token unlink skipped during sign-out: $error');
    }
    // Clear both identity sessions. Firebase sign-out alone leaves the
    // GoogleSignIn plugin's cached account session available for the next login.
    try {
      await GoogleSignIn().signOut();
    } catch (error) {
      debugPrint('Google session sign-out failed: $error');
    }
    await FirebaseAuth.instance.signOut();
  }

  static String? lastDisableError;

  static Future<bool> disableForCurrentUser() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      lastDisableError = 'No signed-in user.';
      return false;
    }

    lastDisableError = null;
    try {
      await Supabase.instance.client
          .from('users')
          .update({'pushNotificationsEnabled': false, 'fcmToken': null})
          .eq('uid', user.uid);
      return true;
    } catch (error, stackTrace) {
      lastDisableError = 'Could not disable push notifications: $error';
      debugPrint(lastDisableError);
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }

  static Future<void> dispose() async {
    await _tokenSubscription?.cancel();
    await _authSubscription?.cancel();
    await _messageSubscription?.cancel();
    _tokenSubscription = null;
    _authSubscription = null;
    _messageSubscription = null;
    _initialized = false;
  }
}
