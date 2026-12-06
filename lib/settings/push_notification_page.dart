

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../fcm_service.dart';

import '../models.dart';
import '../theme/theme.dart';

       class PushNotificationPage extends StatefulWidget {
  const PushNotificationPage({super.key});

  @override
  State<PushNotificationPage> createState() => _PushNotificationPageState();
}
class _PushNotificationPageState extends State<PushNotificationPage> with WidgetsBindingObserver {
  final String _currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
  bool _isDevicePermissionGranted = false;
  bool _isUpdatingPush = false;
  bool? _pushEnabled;
  Stream<List<Map<String, dynamic>>>? _userStream;

  @override
  void initState() {
    super.initState();
    if (_currentUid.isNotEmpty) {
      _userStream = Supabase.instance.client
          .from(kUsersCollection)
          .stream(primaryKey: ['uid'])
          .eq('uid', _currentUid);
    }
    WidgetsBinding.instance.addObserver(this);
    _checkCurrentDevicePermission();
    _loadPushPreference();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkCurrentDevicePermission();
    }
  }

  Future<void> _checkCurrentDevicePermission() async {
    try {
      final settings = await FirebaseMessaging.instance.getNotificationSettings();
      final granted =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (mounted) setState(() => _isDevicePermissionGranted = granted);
    } catch (error) {
      debugPrint('Could not read notification permission: $error');
      if (mounted) setState(() => _isDevicePermissionGranted = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_currentUid.isEmpty) {
      return const Scaffold(
        body: Center(child: Text("Please login")),
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: const Icon(Icons.notifications),
        title: const Text("Notification Settings"),
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _userStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          bool dbPushEnabled = false;
          bool likes = true;
          bool comments = true;
          bool gets = true;
          bool follow = true;
          bool messages = true;
          bool chestReady = true;

          if (snapshot.hasData && snapshot.data!.isNotEmpty) {
            var userData = snapshot.data!.first;
            dbPushEnabled = userData['pushNotificationsEnabled'] ?? false;
            likes = userData['notifyLikes'] ?? true;
            comments = userData['notifyComments'] ?? true;
            gets = userData['notifyGets'] ?? true;
            follow = userData['notifyFollow'] ?? true;
            messages = userData['notifyMessages'] ?? true;
            chestReady = userData['notifyChestReady'] ?? true;
          }

          finalPushState = _pushEnabled ?? dbPushEnabled;

          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 10),
            children: [
              buildSwitch(
                "Push Notifications", 
                Icons.notifications_active,
                finalPushState, 
                (v) async => await togglePushNotificationStatus(v, _isDevicePermissionGranted),
              ),
              const Divider(),
              if (finalPushState) ...[
                buildSwitch(
                  "Likes", 
                  Icons.favorite,
                  likes, 
                  (v) async => await updateSinglePreference('notifyLikes', v),
                ),
                buildSwitch(
                  "Comments", 
                  Icons.comment,
                  comments, 
                  (v) async => await updateSinglePreference('notifyComments', v),
                ),
               
                buildSwitch(
                  "Follow", 
                  Icons.person_add,
                  follow, 
                  (v) async => await updateSinglePreference('notifyFollow', v),
                ),
                buildSwitch(
                  "Messages",
                  Icons.chat_bubble_outline,
                  messages,
                  (v) async => await updateSinglePreference('notifyMessages', v),
                ),
                buildSwitch(
                  "Chest Ready",
                  Icons.card_giftcard,
                  chestReady,
                  (v) async => await updateSinglePreference('notifyChestReady', v),
                ),
              ]
            ],
          );
        },
      ),
    );
  }

  bool finalPushState = false;

  Future<void> _loadPushPreference() async {
    try {
      final row = await Supabase.instance.client
          .from(kUsersCollection)
          .select('pushNotificationsEnabled')
          .eq('uid', _currentUid)
          .maybeSingle();
      if (mounted) setState(() => _pushEnabled = row?['pushNotificationsEnabled'] == true);
    } catch (_) {}
  }

  Widget buildSwitch(String title, IconData icon, bool value, Function(bool) onChanged) {
    return SwitchListTile(
      secondary: Icon(icon, color: AppColors.info),
      value: value,
      title: Text(title),
      onChanged: onChanged,
    );
  }

  void _showPreferenceError(Object error) {
    if (!mounted) return;
    final details = error.toString().toLowerCase();
    final isNetworkError = details.contains('socketexception') ||
        details.contains('failed host lookup') ||
        details.contains('no address associated with hostname') ||
        details.contains('network is unreachable') ||
        details.contains('connection refused');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isNetworkError
              ? 'Internet connection is unavailable. Please check your network and try again.'
              : 'Could not update notification settings. Please try again.',
        ),
      ),
    );
  }

  Future<void> togglePushNotificationStatus(bool isEnabled, bool isDeviceGranted) async {
    if (_isUpdatingPush) return;

    final client = Supabase.instance.client;
    final previous = _pushEnabled ?? finalPushState;
    if (mounted) {
      setState(() {
        _isUpdatingPush = true;
        _pushEnabled = isEnabled;
      });
    }

    try {
      if (isEnabled) {
        final enabled = await FcmService.enableForCurrentUser();
        if (!enabled) {
          throw StateError(
            FcmService.lastEnableError ?? 'Notifications could not be enabled.',
          );
        }

        // FcmService already saves the main enabled flag. This second update
        // only restores the default per-category preferences and is best-effort.
        try {
          await client.from(kUsersCollection).update({
            'notifyLikes': true,
            'notifyComments': true,
            'notifyGets': true,
            'notifyFollow': true,
            'notifyMessages': true,
            'notifyChestReady': true,
          }).eq('uid', _currentUid);
        } catch (error) {
          debugPrint('Notification category preferences could not be reset: $error');
          _showPreferenceError(error);
        }
      } else {
        final disabled = await FcmService.disableForCurrentUser();
        if (!disabled) {
          throw StateError('Notification settings could not be saved. Please check your connection.');
        }
      }

      await _checkCurrentDevicePermission();
      await _loadPushPreference();
    } catch (error, stackTrace) {
      debugPrint('Push notification preference update failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) setState(() => _pushEnabled = previous);
      _showPreferenceError(error);
    } finally {
      if (mounted) setState(() => _isUpdatingPush = false);
    }
  }

  Future<void> updateSinglePreference(String fieldKey, bool value) async {
    try {
      await Supabase.instance.client
          .from(kUsersCollection)
          .update({fieldKey: value})
          .eq('uid', _currentUid);
    } catch (error, stackTrace) {
      debugPrint('Could not update notification preference $fieldKey: $error');
      debugPrintStack(stackTrace: stackTrace);
      _showPreferenceError(error);
    }
  }
}
