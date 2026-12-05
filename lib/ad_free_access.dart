import 'package:proearn/firebase_user_compat.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'models.dart';

/// Cached, server-owned ad-free entitlement for the signed-in account.
class AdFreeAccess {
  AdFreeAccess._();

  static final ValueNotifier<bool> active = ValueNotifier(false);
  static StreamSubscription<User?>? _authSubscription;
  static StreamSubscription<List<Map<String, dynamic>>>? _userSubscription;
  static Timer? _expiryTimer;
  static Timer? _realtimeRetryTimer;

  static bool get isActive => active.value;

  static Future<void> initialize() async {
    _authSubscription ??= FirebaseAuth.instance.authStateChanges().listen((user) {
      unawaited(_watchUser(user?.uid));
    });
    await _watchUser(FirebaseAuth.instance.currentUser?.uid);
  }

  static Future<void> _watchUser(String? uid) async {
    _realtimeRetryTimer?.cancel();
    await _userSubscription?.cancel();
    _userSubscription = null;
    _expiryTimer?.cancel();
    if (uid == null) {
      active.value = false;
      return;
    }

    final client = Supabase.instance.client;
    try {
      final row = await client
          .from(kUsersCollection)
          .select('isAdFree,adFreeUntil')
          .eq('uid', uid)
          .maybeSingle();
      _setFromRow(row);
      _userSubscription = client
          .from(kUsersCollection)
          .stream(primaryKey: ['uid'])
          .eq('uid', uid)
          .listen(
        (rows) {
          _realtimeRetryTimer?.cancel();
          _setFromRow(rows.isEmpty ? null : rows.first);
        },
        onError: (Object error, StackTrace stackTrace) {
          // Realtime timeouts are transient. Keep the last verified
          // entitlement and retry instead of bubbling into the root zone.
          debugPrint('Ad-free realtime subscription failed: $error');
          _scheduleRealtimeRetry(uid);
        },
      );
    } catch (error) {
      debugPrint('Ad-free entitlement lookup failed: $error');
      active.value = false;
    }
  }

  static void _scheduleRealtimeRetry(String uid) {
    if (_realtimeRetryTimer?.isActive == true) return;
    _realtimeRetryTimer = Timer(const Duration(seconds: 15), () {
      unawaited(_watchUser(uid));
    });
  }

  static void _setFromRow(Map<String, dynamic>? row) {
    _expiryTimer?.cancel();
    final expiryValue = row?['adFreeUntil'];
    final expiry = expiryValue == null
        ? null
        : DateTime.tryParse(expiryValue.toString());
    final enabled = row?['isAdFree'] == true &&
        expiry != null &&
        expiry.isAfter(DateTime.now().toUtc());
    active.value = enabled;
    if (enabled && expiry != null) {
      final remaining = expiry.toUtc().difference(DateTime.now().toUtc());
      _expiryTimer = Timer(remaining, () => active.value = false);
    }
  }
}
