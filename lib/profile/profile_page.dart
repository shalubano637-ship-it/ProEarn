

import 'dart:async';
import 'package:universal_io/universal_io.dart';

import 'package:flutter/material.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import '../service.dart';
import '../ad_unit_ids.dart';
import '../ad_free_access.dart';
import '../social_feed.dart';
import '../theme/theme.dart';
import '../social/follow_list_page.dart';
import '../widgets/error_retry_view.dart';
import '../messaging/chat_page.dart';
import '../messaging/chat_settings_page.dart';
import '../bag_page.dart';
import 'edit_profile_page.dart';
import 'analytics_page.dart';
import '../social/contribution_page.dart';

class ProfilePage extends StatefulWidget {
  final bool isOwnProfile;
  final String? otherUser;

  const ProfilePage({super.key, this.isOwnProfile = true, this.otherUser});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}
class _ProfilePageState extends State<ProfilePage> {
  bool selectionMode = false;
  bool _followActionInProgress = false;
  List<String> selectedPosts = [];
  
  BannerAd? _bannerAd;
  bool _isAdLoaded = false;

  Future<Map<String, dynamic>?>? _profileFuture;
  String? _loadedTargetUid;
  Stream<List<Map<String, dynamic>>>? _postsStream;

  @override
  void initState() {
    super.initState();
    AdFreeAccess.active.addListener(_handleAdEntitlementChanged);
    _loadAds();
  }

  void _handleAdEntitlementChanged() {
    if (AdFreeAccess.isActive) {
      _bannerAd?.dispose();
      _bannerAd = null;
      if (mounted) setState(() => _isAdLoaded = false);
    } else if (_bannerAd == null) {
      _loadAds();
    }
  }

  void _loadAds() {
    if (AdFreeAccess.isActive || _bannerAd != null) return;
    _bannerAd = BannerAd(
      adUnitId: AdUnitIds.banner,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!mounted || AdFreeAccess.isActive) {
            ad.dispose();
            return;
          }
          setState(() {
            _isAdLoaded = true;
          });
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('Top BannerAd failed: $error');
          ad.dispose();
        },
      ),
    )..load();

  }

  @override
  void dispose() {
    AdFreeAccess.active.removeListener(_handleAdEntitlementChanged);
    _bannerAd?.dispose();
    super.dispose();
  }

  Future<void> deleteSelectedPosts() async {
    final postIdsToDelete = List<String>.from(selectedPosts);
    try {
      await Supabase.instance.client
          .from(kPostsCollection)
          .delete()
          .inFilter('id', postIdsToDelete);

      if (!mounted) return;
      setState(() {
        selectionMode = false;
      });
      selectedPosts.clear();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Selected posts deleted successfully!")),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't delete post — please try again.")),
      );
    }
  }

  Future<Map<String, dynamic>?> _loadProfileData(String uid) async {
    // These reads are independent; run them together to avoid serial network latency.
    final viewerUid = FirebaseAuth.instance.currentUser?.uid;
    final results = await Future.wait<dynamic>([
      Supabase.instance.client.from('public_profiles').select().eq('uid', uid).maybeSingle(),
      Supabase.instance.client.rpc('get_follow_relationships', params: {'p_target_id': uid}),
      if (viewerUid != null && viewerUid != uid)
        Supabase.instance.client.rpc('is_blocked_by_user', params: {'p_target_uid': uid})
      else
        Future.value(false),
      if (viewerUid != null && viewerUid != uid)
        Supabase.instance.client.from(kUsersCollection).select('blockedUsers').eq('uid', viewerUid).maybeSingle()
      else
        Future.value(null),
      if (viewerUid != null && viewerUid != uid)
        Supabase.instance.client.rpc('get_follow_request_status', params: {'p_target_uid': uid})
      else
        Future.value('none'),
    ]);
    final profile = results[0] as Map<String, dynamic>?;
    if (profile == null) return null;
    final relationshipData = results[1];
    final relationships = relationshipData is Map
        ? Map<String, dynamic>.from(relationshipData)
        : <String, dynamic>{};
    return {
      ...profile,
      'followers': relationships['followers'] ?? const [],
      'following': relationships['following'] ?? const [],
      // A target who blocked the viewer hides relationship lists. A block
      // made by the viewer does not hide the target's followers/following.
      'canViewRelationships': results[2] != true,
      'viewerBlockedTarget': ((results[3]?['blockedUsers'] as List?)?.cast<String>() ?? const <String>[]).contains(uid),
      'followRequestStatus': results[4]?.toString() ?? 'none',
    };
  }

  Future<void> _refreshProfile() async {
    final targetUid = _loadedTargetUid;
    if (targetUid == null || targetUid.isEmpty) return;
    final profileFuture = _loadProfileData(targetUid);
    final postsStream = Supabase.instance.client
        .from(kPostsCollection)
        .stream(primaryKey: ['id'])
        .eq(kPostOwnerUidField, targetUid);
    if (mounted) {
      setState(() {
        _profileFuture = profileFuture;
        _postsStream = postsStream;
      });
    }
    await profileFuture;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentUser = FirebaseAuth.instance.currentUser;
    
    final String targetUid = widget.isOwnProfile
        ? (currentUser?.uid ?? '')
        : (widget.otherUser ?? '');

    if (_profileFuture == null || _loadedTargetUid != targetUid) {
      _loadedTargetUid = targetUid;
      _profileFuture = _loadProfileData(targetUid);
      _postsStream = Supabase.instance.client
          .from(kPostsCollection)
          .stream(primaryKey: ['id'])
          .eq(kPostOwnerUidField, targetUid);
    }

    return Scaffold(
      appBar: AppBar(
        title: FutureBuilder<Map<String, dynamic>?>(
          future: _profileFuture,
          builder: (context, snapshot) {
            String appBarTitle = "Profile";
            if (snapshot.hasData && snapshot.data != null) {
              appBarTitle = snapshot.data!['userName'] ?? "User";
            }
            return Text(
              appBarTitle,
              style: const TextStyle(fontWeight: FontWeight.bold),
            );
          },
        ),
        actions: [
          if (selectionMode && widget.isOwnProfile) ...[
            IconButton(
              icon: const Icon(Icons.delete, color: AppColors.error),
              tooltip: "Delete selected posts",
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text("Delete Posts"),
                    content: Text("Are you sure you want to delete ${selectedPosts.length} selected post(s)?"),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(context);
                          deleteSelectedPosts();
                        },
                        child: const Text("Delete", style: TextStyle(color: AppColors.error)),
                      ),
                    ],
                  ),
                );
              },
            ),
            IconButton(
              tooltip: "Cancel selection",
              onPressed: () {
                setState(() {
                  selectionMode = false;
                  selectedPosts.clear();
                });
              },
              icon: const Icon(Icons.close),
            ),
          ],
          if (!selectionMode) ...[
            IconButton(
              icon: const Icon(Icons.volunteer_activism_outlined),
              tooltip: "Contribution",
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ContributionPage(userUid: targetUid),
                  ),
                );
              },
            ),
            IconButton(
              icon: const Icon(Icons.share_outlined),
              tooltip: "Share profile",
              onPressed: () async {
                final profile = await Supabase.instance.client
                    .from('public_profiles')
                    .select('userName')
                    .eq('uid', targetUid)
                    .maybeSingle();
                final name = profile?['userName'] ?? 'this user';
                Share.share('Check out @$name\'s profile on ProSN!\nProfile Link: app://profile/$targetUid');
              },
            ),
            if (!widget.isOwnProfile)
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: "Chat settings",
                onPressed: () async {
                  final profile = await Supabase.instance.client
                      .from('public_profiles')
                      .select('userName')
                      .eq('uid', targetUid)
                      .maybeSingle();
                  final name = profile?['userName'] ?? 'User';
                  if (context.mounted) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => ChatSettingsPage(otherUid: targetUid, otherUserName: name)),
                    );
                  }
                },
              ),
          ],
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>?>(
        future: _profileFuture,
        builder: (context, userSnapshot) {
          String displayUsername = "Loading...";
          String displayBio = "Creative AI Artist";
          String profileUrl = "";
          
          List<String> userFollowersList = [];
          List<String> userFollowingList = [];
          bool isPrivateAccount = false;

          if (userSnapshot.hasData && userSnapshot.data != null) {
            final uData = userSnapshot.data!;
            displayUsername = uData['userName'] ?? "User";
            displayBio = uData['bio'] ?? "No Bio Yet";
            profileUrl = uData['profileUrl'] ?? "";
            isPrivateAccount = uData['isPrivateAccount'] == true;

            if (uData['followers'] != null) {
              userFollowersList = List<String>.from(uData['followers']);
            }
            if (uData['following'] != null) {
              userFollowingList = List<String>.from(uData['following']);
            }

            if (widget.isOwnProfile) {
              currentUserName = displayUsername;
              currentUserBio = displayBio;
              currentUserProfile = profileUrl;
            }
          }

          final bool viewerIsFollowing = currentUser != null && userFollowersList.contains(currentUser.uid);
          final bool viewerBlockedTarget = userSnapshot.data?['viewerBlockedTarget'] == true;
          final bool canSeePrivateProfile = widget.isOwnProfile || !isPrivateAccount || viewerIsFollowing || viewerBlockedTarget;
          final bool canViewRelationships = widget.isOwnProfile ||
              (userSnapshot.data?['canViewRelationships'] != false);

          return RefreshIndicator(
            onRefresh: _refreshProfile,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: Column(
              children: [
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '@$displayUsername',
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 8),
                            Text(displayBio),
                            const SizedBox(height: 15),
                            Row(
                              children: [
                                if (canSeePrivateProfile && canViewRelationships) ...[
                                  GestureDetector(
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => FollowListPage(
                                            title: "Followers",
                                            users: userFollowersList,
                                            allowRemoveFollowers: widget.isOwnProfile,
                                          ),
                                        ),
                                      ).then((_) {
                                        if (mounted && widget.isOwnProfile) {
                                          _refreshProfile();
                                        }
                                      });
                                    },
                                    child: Column(
                                      children: [
                                        Text(userFollowersList.length.toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                                        const Text("Followers"),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 30),
                                  GestureDetector(
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => FollowListPage(title: "Following", users: userFollowingList),
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        Text(userFollowingList.length.toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                                        const Text("Following"),
                                      ],
                                    ),
                                  ),
                                ],
                                if (!canSeePrivateProfile || !canViewRelationships)
                                  Text(
                                    !canViewRelationships ? 'Followers and following are unavailable' : 'Private account',
                                    style: TextStyle(color: AppColors.textTertiary),
                                  ),
                              ],
                            )
                          ],
                        ),
                      ),
                      Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: theme.colorScheme.primary,
                                width: 2.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: theme.colorScheme.primary.withValues(alpha: 0.35),
                                  blurRadius: 12,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                            child: CircleAvatar(
                              radius: 42,
                              backgroundColor: theme.colorScheme.surfaceContainerHighest,
                              backgroundImage: profileUrl.isNotEmpty
                                  ? CachedNetworkImageProvider(
                                      profileUrl,
                                      cacheManager: CustomImageCacheManager.instance,
                                    )
                                  : null,
                              child: profileUrl.isEmpty
                                  ? const Icon(Icons.person, size: 45)
                                  : null,
                            ),
                          ),
                        ],
                      )
                    ],
                  ),
                ),
                const SizedBox(height: 25),
                
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      if (widget.isOwnProfile)
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(backgroundColor: theme.colorScheme.primary, foregroundColor: theme.colorScheme.onPrimary),
                            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EditProfilePage())),
                            child: const Text("Edit Profile"),
                          ),
                        ),
                      if (!widget.isOwnProfile)
                        Expanded(
                          child: currentUser == null
                              ? const SizedBox.shrink()
                              : Builder(
                                  builder: (context) {
                                    bool isFollowing = userFollowersList.contains(currentUser.uid);
                                    final requestStatus = userSnapshot.data?['followRequestStatus']?.toString() ?? 'none';
                                    final isPending = isPrivateAccount && requestStatus == 'pending';

                                    return ElevatedButton(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: (isFollowing || isPending)
                                            ? theme.colorScheme.surfaceContainerHighest
                                            : theme.colorScheme.primary,
                                        foregroundColor: (isFollowing || isPending)
                                            ? theme.colorScheme.onSurface
                                            : theme.colorScheme.onPrimary,
                                      ),
                                      onPressed: _followActionInProgress ? null : () async {
                                        setState(() => _followActionInProgress = true);
                                        try {
                                          final blockStatus = await Future.wait<dynamic>([
                                            Supabase.instance.client
                                                .from(kUsersCollection)
                                                .select('blockedUsers')
                                                .eq('uid', currentUser.uid)
                                                .maybeSingle(),
                                            Supabase.instance.client.rpc(
                                              'is_blocked_by_user',
                                              params: {'p_target_uid': targetUid},
                                            ),
                                          ]);
                                          final myBlocked = (blockStatus[0]?['blockedUsers'] as List?)?.cast<String>() ?? const <String>[];
                                          if (!isFollowing && myBlocked.contains(targetUid)) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('You blocked this user. Please unblock them first.')),
                                              );
                                            }
                                            return;
                                          }
                                          if (!isFollowing && blockStatus[1] == true) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text("You can't follow this user.")),
                                              );
                                            }
                                            return;
                                          }
                                          if (isPending) {
                                            await Supabase.instance.client.rpc('cancel_follow_request', params: {'p_target_uid': targetUid});
                                            final updatedProfile = Map<String, dynamic>.from(userSnapshot.data!)..['followRequestStatus'] = 'none';
                                            if (mounted) {
                                              setState(() {
                                                _profileFuture = Future.value(updatedProfile);
                                              });
                                            }
                                            return;
                                          }
                                          if (!isFollowing && isPrivateAccount) {
                                            final requestStatus = await Supabase.instance.client.rpc(
                                              'request_private_follow',
                                              params: {'p_target_uid': targetUid},
                                            );
                                            final status = requestStatus?.toString() ?? 'pending';
                                            if (status == 'following') {
                                              final updatedFollowers = List<String>.from(userFollowersList);
                                              if (!updatedFollowers.contains(currentUser.uid)) {
                                                updatedFollowers.add(currentUser.uid);
                                              }
                                              final updatedProfile = Map<String, dynamic>.from(userSnapshot.data!)
                                                ..['followers'] = updatedFollowers
                                                ..['followRequestStatus'] = 'following';
                                              if (mounted) {
                                              setState(() {
                                                _profileFuture = Future.value(updatedProfile);
                                              });
                                            }
                                            } else {
                                              final updatedProfile = Map<String, dynamic>.from(userSnapshot.data!)
                                                ..['followRequestStatus'] = 'pending';
                                              if (mounted) {
                                              setState(() {
                                                _profileFuture = Future.value(updatedProfile);
                                              });
                                            }
                                              if (context.mounted && status == 'pending') {
                                                ScaffoldMessenger.of(context).showSnackBar(
                                                  const SnackBar(content: Text('Follow request sent.')),
                                                );
                                              }
                                            }
                                            // request_private_follow creates the notification atomically.
                                            // Do not insert a second follow_request notification here.
                                            return;
                                          }
                                          await Supabase.instance.client.rpc('toggle_follow', params: {
                                            'p_follower_id': currentUser.uid,
                                            'p_target_id': targetUid,
                                            'p_follow': !isFollowing,
                                          });

                                          // Update the relationship locally instead of reloading the
                                          // entire profile and recreating its posts realtime stream.
                                          final updatedFollowers = List<String>.from(userFollowersList);
                                          if (isFollowing) {
                                            updatedFollowers.remove(currentUser.uid);
                                          } else {
                                            updatedFollowers.add(currentUser.uid);
                                          }
                                          final updatedProfile = Map<String, dynamic>.from(userSnapshot.data!)
                                            ..['followers'] = updatedFollowers;
                                          if (mounted) {
                                            setState(() {
                                              _profileFuture = Future.value(updatedProfile);
                                            });
                                          }
                                          if (!isFollowing) {
                                            // Notifications must not delay the Follow button response.
                                            sendNotification(
                                              targetOwnerId: targetUid,
                                              type: 'follow',
                                              message: 'started following you.',
                                            ).catchError((notificationError) {
                                              debugPrint("Follow notification failed: $notificationError");
                                            });
                                          }
                                        } catch (e) {
                                          debugPrint("Follow action failed: $e");
                                          if (context.mounted) {
                                            final errorText = e.toString();
                                            final userMessage = errorText.contains('Too many follow')
                                                ? 'You are following too quickly. Please wait a minute and try again.'
                                                : errorText.contains('Private account requires a follow request')
                                                    ? 'This is a private account. Send a follow request instead.'
                                                    : errorText.contains('Not authorized')
                                                        ? 'Your session expired. Please sign in again.'
                                                        : errorText.contains('Follow is not allowed') ||
                                                                errorText.contains('Blocked users')
                                                            ? 'You cannot follow this user because of a block.'
                                                            : "Couldn't update follow status: $errorText";
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text(userMessage),
                                                backgroundColor: AppColors.error,
                                              ),
                                            );
                                            // Reload authoritative state after a failed follow action;
                                            // the UI must not remain on an optimistic stale state.
                                            unawaited(_refreshProfile());
                                          }
                                        } finally {
                                          if (mounted) {
                                            setState(() => _followActionInProgress = false);
                                          }
                                        }
                                      },
                                      child: _followActionInProgress
                                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                          : Text(isFollowing ? "Unfollow" : (isPending ? "Requested" : "Follow")),
                                    );
                                  },
                                ),
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: theme.colorScheme.surfaceContainerHighest, foregroundColor: theme.colorScheme.onSurface),
                          onPressed: () {
                            if (widget.isOwnProfile) {
                              Navigator.push(context, MaterialPageRoute(builder: (_) => const AnalyticsPage()));
                            } else {
                              Navigator.push(
                                context,
                                MaterialPageRoute(builder: (_) => ChatPage(otherUid: targetUid, otherUserName: displayUsername)),
                              );
                            }
                          },
                          child: Text(widget.isOwnProfile ? "Analytics" : "Message"),
                        ),
                      ),
                      const SizedBox(width: 10),
                      IconButton(
                        icon: const Icon(Icons.shopping_bag_outlined),
                        tooltip: widget.isOwnProfile ? "Your Bag" : "$displayUsername's received gifts",
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => widget.isOwnProfile
                                  ? const BagPage()
                                  : BagPage(viewUid: targetUid, initialTabIndex: 1),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                
                const SizedBox(height: 15),

                if (!canSeePrivateProfile)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(24, 35, 24, 50),
                    child: Text(
                      'This is a private account. Send a follow request to see their posts and follower/following lists.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textTertiary),
                    ),
                  ),

                if (!AdFreeAccess.isActive && canSeePrivateProfile && _isAdLoaded && _bannerAd != null)
                  Container(
                    alignment: Alignment.center,
                    width: _bannerAd!.size.width.toDouble(),
                    height: _bannerAd!.size.height.toDouble(),
                    margin: const EdgeInsets.only(bottom: 10),
                    child: AdWidget(ad: _bannerAd!),
                  ),

                if (canSeePrivateProfile)
                  StreamBuilder<List<Map<String, dynamic>>>(
                  stream: _postsStream,
                  builder: (context, postSnapshot) {
                    if (postSnapshot.connectionState == ConnectionState.waiting) {
                      return const Padding(padding: EdgeInsets.all(20.0), child: Center(child: CircularProgressIndicator()));
                    }
                    if (postSnapshot.hasError) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 30),
                        child: ErrorRetryView(
                          error: postSnapshot.error,
                          onRetry: () => setState(() {}),
                        ),
                      );
                    }
                    if (!postSnapshot.hasData || postSnapshot.data!.isEmpty) {
                      return const Padding(padding: EdgeInsets.only(top: 50), child: Center(child: Text("No Posts Yet", style: TextStyle(color: AppColors.textTertiary))));
                    }
                    
                    final userPostDocs = postSnapshot.data!;

                    final totalItemCount = userPostDocs.length;

                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: totalItemCount,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 2,
                        mainAxisSpacing: 2,
                      ),
                      itemBuilder: (context, index) {
                        final postIndex = index;

                        final pData = userPostDocs[postIndex];
                        final String currentPostId = pData['id'].toString();
                        final String imgUrl = pData['imageUrl'] ?? '';
                        final selected = selectedPosts.contains(currentPostId);

                        return GestureDetector(
                          onTap: () {
                            if (selectionMode) {
                              setState(() {
                                if (selected) {
                                  selectedPosts.remove(currentPostId);
                                  if (selectedPosts.isEmpty) selectionMode = false;
                                } else {
                                  selectedPosts.add(currentPostId);
                                }
                              });
                            } else {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => SingleReelScreen(initialIndex: postIndex, allDocs: userPostDocs),
                                ),
                              );
                            }
                          },
                          onLongPress: () {
                            if (!widget.isOwnProfile) return;
                            setState(() {
                              selectionMode = true;
                              if (selected) {
                                selectedPosts.remove(currentPostId);
                                if (selectedPosts.isEmpty) selectionMode = false;
                              } else {
                                selectedPosts.add(currentPostId);
                              }
                            });
                          },
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: imgUrl.startsWith('http') 
                                    ? GlobalCachedImage(imageUrl: imgUrl, fit: BoxFit.cover) 
                                    : Image.file(File(imgUrl), fit: BoxFit.cover),
                              ),
                              if (selected)
                                Positioned.fill(
                                  child: Container(
                                    color: AppColors.overlay,
                                    child: const Center(child: Icon(Icons.check_circle, color: Colors.white, size: 35)),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                )
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
