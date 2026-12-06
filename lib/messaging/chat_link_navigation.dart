import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models.dart';
import '../profile/profile_page.dart';
import '../feed/single_reel_screen.dart';

/// Common navigation for app://post/... and app://profile/... links in all chats.
Future<void> openProSNChatLink(BuildContext context, String rawLink) async {
  final uri = Uri.tryParse(rawLink.trim());
  if (uri == null || uri.scheme.toLowerCase() != 'app') return;

  final linkType = uri.host.toLowerCase();
  final identifier = uri.pathSegments.isEmpty
      ? ''
      : Uri.decodeComponent(uri.pathSegments.first);
  if (identifier.isEmpty) return;

  if (linkType == 'profile') {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    if (!context.mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfilePage(
          isOwnProfile: identifier == currentUid,
          otherUser: identifier == currentUid ? null : identifier,
        ),
      ),
    );
    return;
  }

  if (linkType != 'post') return;

  try {
    final client = Supabase.instance.client;
    final canonicalLink = 'app://post/$identifier';
    final linkMatches = await client
        .from(kPostsCollection)
        .select()
        .eq('link', canonicalLink)
        .limit(1);
    Map<String, dynamic>? post = linkMatches.isEmpty
        ? null
        : Map<String, dynamic>.from(linkMatches.first as Map);

    // Older links may point directly to the post ID rather than its saved link.
    if (post == null) {
      post = await client
          .from(kPostsCollection)
          .select()
          .eq('id', identifier)
          .maybeSingle();
    }

    if (!context.mounted) return;
    if (post == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This post is unavailable or has been removed.')),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SingleReelScreen(initialIndex: 0, allDocs: [post!]),
      ),
    );
  } catch (error) {
    debugPrint('Failed to open ProSN chat link: $error');
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open this post. Please try again.')),
    );
  }
}
