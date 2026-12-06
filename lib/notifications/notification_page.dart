import 'package:proearn/firebase_user_compat.dart';


import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../models.dart';
import '../service.dart';
import '../ad_unit_ids.dart';
import '../utils.dart';
import '../navigation_shell.dart';
import '../theme/theme.dart';
import '../profile/profile_page.dart';
import '../chests/chests_page.dart';
import '../widgets/error_retry_view.dart';

class NotificationPage extends StatefulWidget {
  const NotificationPage({super.key});

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}
class _NotificationPageState extends State<NotificationPage> with WidgetsBindingObserver {
  BannerAd? _bannerAd;
  bool _isAdLoaded = false;
  Stream<List<Map<String, dynamic>>>? _notificationsStream;
  final Set<String> _resolvedFollowRequestIds = <String>{};
  final Set<String> _resolvingFollowRequestIds = <String>{};
  final Set<String> _pendingFollowRequestIds = <String>{};

  Future<void> _markAllNotificationsRead() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await Supabase.instance.client
          .from(kNotificationsCollection)
          .update({'isRead': true})
          .eq('targetOwnerId', uid)
          .eq('isRead', false);
    } catch (error) {
      debugPrint('Could not mark notifications as read: $error');
    }
  }

  Future<void> _loadPendingFollowRequests() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final rows = await Supabase.instance.client
          .from('follow_requests')
          .select('id')
          .eq('target_uid', uid)
          .eq('status', 'pending');
      if (!mounted) return;
      setState(() {
        _pendingFollowRequestIds
          ..clear()
          ..addAll(rows.map((row) => row['id'].toString()));
      });
    } catch (error) {
      debugPrint('Could not load pending follow requests: $error');
    }
  }

  Future<void> _refreshNotifications() async {
    // Notifications arrive through the persistent realtime stream; rebuilding
    // the page here would unnecessarily recreate the subscription.
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadBannerAd();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _notificationsStream = Supabase.instance.client
          .from(kNotificationsCollection)
          .stream(primaryKey: ['id'])
          .eq('targetOwnerId', uid)
          .order('timestamp', ascending: false);
    }
    _markAllNotificationsRead();
    _loadPendingFollowRequests();
    Supabase.instance.client.rpc('set_presence', params: {'p_screen': 'notifications'})
        .catchError((e) => debugPrint('set_presence failed: $e'));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      Supabase.instance.client.rpc('set_presence', params: {'p_screen': 'other'})
          .catchError((e) => debugPrint('set_presence failed: $e'));
    } else if (state == AppLifecycleState.resumed) {
      Supabase.instance.client.rpc('set_presence', params: {'p_screen': 'notifications'})
          .catchError((e) => debugPrint('set_presence failed: $e'));
    }
  }

  void _loadBannerAd() {
    _bannerAd = BannerAd(
      adUnitId: AdUnitIds.banner,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!mounted) return;
          setState(() {
            _isAdLoaded = true;
          });
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('BannerAd failed to load: $error');
          ad.dispose();
        },
      ),
    )..load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bannerAd?.dispose();
    Supabase.instance.client.rpc('set_presence', params: {'p_screen': 'other'})
        .catchError((e) => debugPrint('set_presence failed: $e'));
    super.dispose();
  }

  String _getGroupLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final aDate = DateTime(date.year, date.month, date.day);

    if (aDate == today) {
      return "Today";
    } else if (aDate == yesterday) {
      return "Yesterday";
    } else {
      return "${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}";
    }
  }

  String _formatTime(DateTime date) => formatClockTime(date);

  Future<void> _respondToFollowRequest({
    required String requestId,
    required bool accept,
  }) async {
    if (requestId.isEmpty ||
        _resolvingFollowRequestIds.contains(requestId) ||
        _resolvedFollowRequestIds.contains(requestId)) {
      return;
    }

    setState(() => _resolvingFollowRequestIds.add(requestId));
    try {
      await Supabase.instance.client.rpc(
        'respond_follow_request',
        params: {
          'p_request_id': requestId,
          'p_accept': accept,
        },
      );

      if (!mounted) return;
      setState(() {
        _resolvedFollowRequestIds.add(requestId);
        _pendingFollowRequestIds.remove(requestId);
        _resolvingFollowRequestIds.remove(requestId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(accept ? 'Follow request accepted.' : 'Follow request declined.'),
        ),
      );
    } catch (error) {
      final message = error.toString();
      final alreadyHandled = message.contains('Follow request is no longer available') ||
          message.contains('not found');

      if (!mounted) return;
      if (alreadyHandled) {
        // Old notifications can point to requests handled by another device
        // or by an earlier app version. Remove stale actions from this screen.
        setState(() {
          _resolvedFollowRequestIds.add(requestId);
          _pendingFollowRequestIds.remove(requestId);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This follow request has already been handled.')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not ${accept ? 'accept' : 'decline'} request: $message')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _resolvingFollowRequestIds.remove(requestId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = FirebaseAuth.instance.currentUser;
    final theme = Theme.of(context);

    if (currentUser == null) {
      return const Scaffold(
        body: Center(child: Text("Please login to view notifications.")),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text("Notifications", style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: Column(
        children: [
          if (_isAdLoaded && _bannerAd != null)
            Container(
              alignment: Alignment.center,
              width: _bannerAd!.size.width.toDouble(),
              height: _bannerAd!.size.height.toDouble(),
              child: AdWidget(ad: _bannerAd!),
            ),

          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _notificationsStream,
              builder: (context, notificationSnapshot) {
                if (notificationSnapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                if (notificationSnapshot.hasError) {
                  return ErrorRetryView(
                    error: notificationSnapshot.error,
                    onRetry: _refreshNotifications,
                  );
                }

                final notificationDocs = notificationSnapshot.data ?? [];

                if (notificationDocs.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: _refreshNotifications,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(
                          height: 300,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.notifications_none, size: 60, color: AppColors.textTertiary),
                              SizedBox(height: 10),
                              Text("No notifications yet.", style: TextStyle(color: AppColors.textTertiary)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }

                final Map<String, List<Map<String, dynamic>>> groupedNotifications = {};
                for (var data in notificationDocs) {
                  try {
                    final timestamp = data['timestamp'];
                    if (timestamp == null) continue; // Skip docs without valid timestamp

                    // Supabase/Postgres timestamps are typically returned in UTC. Convert to the
                    // device's local timezone before grouping into Today/Yesterday/date.
                    final DateTime date = DateTime.parse(timestamp.toString()).toLocal();
                    final String label = _getGroupLabel(date);

                    if (groupedNotifications[label] == null) {
                      groupedNotifications[label] = [];
                    }
                    groupedNotifications[label]!.add(data);
                  } catch (e) {
                    debugPrint("Notification grouping: skipped a row with a bad timestamp: $e");
                  }
                }

                return RefreshIndicator(
                  onRefresh: _refreshNotifications,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    children: groupedNotifications.entries.map((entry) {
                      final String dateHeader = entry.key;
                      final List<Map<String, dynamic>> docsInGroup = entry.value;

                      if (docsInGroup.isEmpty) {
                        return const SizedBox.shrink();
                      }

                      final validWidgets = docsInGroup.map<Widget?>((data) {
                        try {
                          final String type = data['type'] ?? '';
                          final String targetPostId = data['targetPostId'] ?? '';
                          final String senderId = data['senderId'] ?? '';
                          final String notificationCommentId = data['commentId']?.toString() ?? '';

                          final timestamp = data['timestamp'];
                          // Always display the timestamp in the user's local timezone, not UTC.
                          final String timeText = timestamp != null
                              ? _formatTime(DateTime.parse(timestamp.toString()).toLocal())
                              : '';

                          String rawMessage = data['message'] ?? '';
                          if (rawMessage.trim().isEmpty) {
                            if (type == 'like') rawMessage = 'liked your post.';
                            if (type == 'comment') rawMessage = 'commented on your post.';
                            if (type == 'follow') rawMessage = 'started following you.';
                            if (type == 'chest_ready') rawMessage = 'Your chest is ready to open! 🎁';
                          }

                          IconData leadingIcon = Icons.notifications;
                          if (type == 'like') leadingIcon = Icons.favorite;
                          if (type == 'comment') leadingIcon = Icons.comment;
                          if (type == 'follow') leadingIcon = Icons.person_add;
                          if (type == 'report_actioned') leadingIcon = Icons.verified_user;

                          final String senderName = data['senderName'] ?? 'Someone';
                          final String senderProfile = data['senderProfileUrl'] ?? '';

                          final requestId = data['requestId']?.toString() ?? '';
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 1),
                            leading: CircleAvatar(
                              backgroundColor: theme.colorScheme.surfaceContainerHighest,
                              child: ClipOval(
                                child: GlobalCachedImage(
                                  imageUrl: senderProfile,
                                  width: 40,
                                  height: 40,
                                  errorWidget: Icon(leadingIcon, color: theme.colorScheme.primary),
                                ),
                              ),
                            ),
                            title: RichText(
                              text: TextSpan(
                                style: TextStyle(color: theme.colorScheme.onSurface, fontSize: 14),
                                children: [
                                  TextSpan(text: senderName, style: const TextStyle(fontWeight: FontWeight.bold)),
                                  TextSpan(text: ' $rawMessage'),
                                ],
                              ),
                            ),
                            subtitle: Text(
                              timeText,
                              style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant.withOpacity(0.6)),
                            ),
                            trailing: type == 'follow_request' &&
                                    requestId.isNotEmpty &&
                                    _pendingFollowRequestIds.contains(requestId) &&
                                    !_resolvedFollowRequestIds.contains(requestId)
                                ? Wrap(
                                    spacing: 2,
                                    children: [
                                      TextButton(
                                        onPressed: _resolvingFollowRequestIds.contains(requestId)
                                            ? null
                                            : () => _respondToFollowRequest(
                                                  requestId: requestId,
                                                  accept: true,
                                                ),
                                        child: _resolvingFollowRequestIds.contains(requestId)
                                            ? const SizedBox(
                                                width: 14,
                                                height: 14,
                                                child: CircularProgressIndicator(strokeWidth: 2),
                                              )
                                            : const Text('Accept'),
                                      ),
                                      TextButton(
                                        onPressed: _resolvingFollowRequestIds.contains(requestId)
                                            ? null
                                            : () => _respondToFollowRequest(
                                                  requestId: requestId,
                                                  accept: false,
                                                ),
                                        child: const Text('Cancel'),
                                      ),
                                    ],
                                  )
                                : null,
                            onTap: () {
                              if (type == 'comment' && targetPostId.trim().isNotEmpty) {
                                ReelsAutoTrigger.targetPostId = targetPostId.trim();
                                ReelsAutoTrigger.highlightCommentId =
                                    notificationCommentId.isNotEmpty ? notificationCommentId : null;
                                Navigator.pushAndRemoveUntil(
                                  context,
                                  MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
                                  (route) => false,
                                );
                              } else if (type == 'chest_ready') {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const ChestsPage(),
                                  ),
                                );
                              } else if ((type == 'follow' ||
                                      type == 'follow_request' ||
                                      type == 'like') &&
                                  senderId.isNotEmpty) {
                                final isMe = senderId == currentUser.id;
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => ProfilePage(
                                      isOwnProfile: isMe,
                                      otherUser: isMe ? null : senderId,
                                    ),
                                  ),
                                );
                              }
                            },
                          );
                        } catch (_) {
                          return null;
                        }
                      }).whereType<Widget>().toList();

                      if (validWidgets.isEmpty) {
                        return const SizedBox.shrink();
                      }

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: 16.0, top: 14.0, bottom: 6.0),
                            child: Text(
                              dateHeader,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.primary,
                                fontSize: 13,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                          ...validWidgets,
                        ],
                      );
                    }).toList(),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
