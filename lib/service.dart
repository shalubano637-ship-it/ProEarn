import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:universal_io/universal_io.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'fcm_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:cached_network_image/cached_network_image.dart';

import 'cloudflare_media_service.dart';
import 'models.dart';
import 'theme/theme.dart';

Future<void> ensureUserDocumentExists() async {
  final currentUser = FirebaseAuth.instance.currentUser;
  if (currentUser == null) return;

  final client = Supabase.instance.client;

  try {
    final existing = await client
        .from(kUsersCollection)
        .select('uid')
        .eq('uid', currentUser.uid)
        .maybeSingle();

    if (existing == null) {
      String defaultUsername = currentUser.email != null
          ? currentUser.email!.split('@')[0]
          : "user_${currentUser.uid.substring(0, 5)}";

      await client.from(kUsersCollection).insert({
        'uid': currentUser.uid,
        'userName': defaultUsername,
        'bio': 'No Bio Yet',
        'link': 'No Link',
        'profileUrl': '',
        'profileSetupCompleted': false,
      });
      debugPrint("Supabase user row repaired successfully.");
    }
  } catch (e) {
    debugPrint("Error repairing missing user context: $e");
  }
}

class PushService {
  static Future<void> togglePushNotificationStatus(bool isEnabled) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    final client = Supabase.instance.client;
    try {
      if (isEnabled) {
        final fcmEnabled = await FcmService.enableForCurrentUser();
        if (!fcmEnabled) {
          debugPrint('Push notifications were not enabled: ${FcmService.lastEnableError ?? 'FCM setup failed.'}');
          return;
        }

        // FcmService already persists pushNotificationsEnabled=true.
        // Only the category defaults are written here.
        try {
          await client.from(kUsersCollection).update({
            'notifyLikes': true,
            'notifyComments': true,
            'notifyGets': true,
            'notifyFollow': true,
            'notifyMessages': true,
          }).eq('uid', currentUser.uid);
        } catch (error) {
          debugPrint('Could not reset notification category preferences: $error');
        }
        debugPrint('Push notifications enabled with FCM.');
      } else {
        final disabled = await FcmService.disableForCurrentUser();
        if (!disabled) {
          debugPrint('Push notifications could not be disabled because Supabase was unavailable.');
        }
      }
    } catch (error, stackTrace) {
      debugPrint('Push notification setting update failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  static Future<void> updateSinglePreference(String fieldKey, bool value) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    try {
      await Supabase.instance.client
          .from(kUsersCollection)
          .update({fieldKey: value})
          .eq('uid', currentUser.uid);
    } catch (error, stackTrace) {
      debugPrint('Could not update notification preference $fieldKey: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
}

Future<void> loadUserDataOnStartup() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user != null) {
    currentUserId = user.uid;
    currentUserEmail = user.email ?? "";

    try {
      final data = await Supabase.instance.client
          .from(kUsersCollection)
          .select()
          .eq('uid', user.uid)
          .maybeSingle();
      if (data != null) {
        currentUserName = data['userName'] ?? user.email!.split("@")[0];
        currentUserBio = data['bio'] ?? "";
        currentUserProfile = data['profileUrl'] ?? "";
      }
    } catch (e) {
      debugPrint("Startup Profile context loading fail recovery pipeline trigger: $e");
    }
  }
}

Future<bool> isCurrentUserBanned() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return false;

  try {
    final data = await Supabase.instance.client
        .from(kUsersCollection)
        .select('isBanned')
        .eq('uid', user.uid)
        .maybeSingle();
    if (data != null && data['isBanned'] == true) {
      await FcmService.signOutAndUnlink();
      resetLocalUserState();
      return true;
    }
  } catch (e) {
    debugPrint("Ban check failed (treating as not banned): $e");
  }
  return false;
}

Future<void> sendNotification({
  required String targetOwnerId,
  required String type,
  required String message,
  String targetPostId = '',
}) async {
  final currentUser = FirebaseAuth.instance.currentUser;
  if (currentUser == null) return;
  if (currentUser.uid == targetOwnerId && type != 'chest_ready') return;

  try {
    await Supabase.instance.client.functions.invoke(
      'notify',
      body: {
        'targetOwnerId': targetOwnerId,
        'type': type,
        'message': message,
        'targetPostId': targetPostId,
      },
    );
  } catch (e) {
    debugPrint("Notification send error: $e");
  }
}

Future<String?> uploadImageBytesToMediaGateway(
  Uint8List bytes, {
  String folder = 'posts',
}) async {
  try {
    return await CloudflareMediaService.uploadImageBytes(
      bytes,
      folder: folder,
    );
  } catch (e) {
    debugPrint("Cloudflare R2 upload failed: $e");
    return null;
  }
}

Future<String?> uploadImageToMediaGateway(
  File imageFile, {
  String folder = 'posts',
  void Function(int sent, int total)? onProgress,
}) async {
  try {
    return await CloudflareMediaService.uploadImage(
      imageFile,
      folder: folder,
      onProgress: onProgress,
    );
  } catch (e) {
    debugPrint("Cloudflare R2 upload failed: $e");
    return null;
  }
}

Future<Map<String, dynamic>> createPostThroughCloudflareBytes({
  required Uint8List bytes,
  required String contentType,
  required String caption,
  required String prompt,
  required String link,
  void Function(int sent, int total)? onProgress,
}) async {
  final url = await CloudflareMediaService.uploadImageBytes(
    bytes,
    folder: 'posts',
    contentType: contentType,
    caption: caption,
    prompt: prompt,
    link: link,
    onProgress: onProgress,
  );
  if (url.isEmpty) throw StateError('R2 did not return a post image URL');
  return {'url': url};
}

Future<Map<String, dynamic>> createPostThroughCloudflare({
  required File imageFile,
  required String caption,
  required String prompt,
  required String link,
  void Function(int sent, int total)? onProgress,
}) async {
  final url = await CloudflareMediaService.uploadImage(
    imageFile,
    folder: 'posts',
    caption: caption,
    prompt: prompt,
    link: link,
    onProgress: onProgress,
  );
  if (url.isEmpty) throw StateError('R2 did not return a post image URL');
  return {'url': url};
}

class CustomImageCacheManager {
  static const key = 'customCacheKey';
  static CacheManager instance = CacheManager(
    Config(
      key,
      stalePeriod: const Duration(days: 7),
      maxNrOfCacheObjects: 300,
    ),
  );
}

class GlobalCachedImage extends StatelessWidget {
  final String imageUrl;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? errorWidget;
  final FilterQuality filterQuality;

  const GlobalCachedImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.errorWidget,
    this.filterQuality = FilterQuality.high,
  });

  static const Map<String, String> _imageHeaders = {
    'User-Agent': 'ProSN/1.0 (Android)',
    'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
  };

  Widget _error(BuildContext context, {Object? error}) {
    return SizedBox(
      width: width,
      height: height,
      child: this.errorWidget ??
          const Center(
            child: Icon(Icons.broken_image, color: AppColors.textTertiary),
          ),
    );
  }


  @override
  Widget build(BuildContext context) {
    if (imageUrl.isEmpty ||
        (!imageUrl.startsWith('http://') &&
            !imageUrl.startsWith('https://'))) {
      return _error(context);
    }

    // Direct browser/native pipeline on web.
    if (kIsWeb) {
      return Image.network(
        imageUrl,
        width: width,
        height: height,
        fit: fit,
        filterQuality: filterQuality,
        gaplessPlayback: true,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return Container(
            width: width,
            height: height,
            color: AppColors.surfaceElevated,
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        },
        errorBuilder: (context, error, stackTrace) =>
            _error(context, error: error),
      );
    }

    return CachedNetworkImage(
      imageUrl: imageUrl,
      httpHeaders: _imageHeaders,
      width: width,
      height: height,
      fit: fit,
      filterQuality: filterQuality,
      // Keep disk caching with the package's default cache manager.
      useOldImageOnUrlChange: true,
      placeholder: (context, url) => Container(
        width: width,
        height: height,
        color: AppColors.surfaceElevated,
        child: const Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ),
      errorWidget: (context, url, error) => _error(context, error: error),
    );
  }
}
