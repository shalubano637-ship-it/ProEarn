import 'package:proearn/firebase_user_compat.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../service.dart';
import '../theme/theme.dart';
import '../profile/profile_page.dart';

class FollowListPage extends StatefulWidget {
  final String title;
  final List<String> users;
  final bool allowRemoveFollowers;

  const FollowListPage({
    super.key,
    required this.title,
    required this.users,
    this.allowRemoveFollowers = false,
  });

  @override
  State<FollowListPage> createState() => _FollowListPageState();
}

class _FollowListPageState extends State<FollowListPage> {
  late Future<List<Map<String, dynamic>>> _profilesFuture;
  bool _selectionMode = false;
  bool _isRemoving = false;
  final Set<String> _selectedUserIds = <String>{};
  final Set<String> _removedUserIds = <String>{};

  @override
  void initState() {
    super.initState();
    _profilesFuture = _loadProfiles();
  }

  Future<List<Map<String, dynamic>>> _loadProfiles() async {
    final ids = widget.users.toSet().toList();
    if (ids.isEmpty) return [];
    final rows = await Supabase.instance.client
        .from('public_profiles')
        .select('uid,userName,profileUrl')
        .inFilter('uid', ids);
    final byId = {for (final row in rows) row['uid'] as String: Map<String, dynamic>.from(row)};
    // Keep the original follower/following order while avoiding one query per row.
    return ids.where(byId.containsKey).map((id) => byId[id]!).toList();
  }

  Future<void> _removeSelectedFollowers() async {
    if (_selectedUserIds.isEmpty || _isRemoving) return;

    final selectedIds = List<String>.from(_selectedUserIds);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove followers?'),
        content: Text(
          'Remove ${selectedIds.length} selected follower${selectedIds.length == 1 ? '' : 's'}? '
          'They will no longer follow your account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _isRemoving = true);
    try {
      await Supabase.instance.client.rpc(
        'remove_followers',
        params: {'p_follower_uids': selectedIds},
      );
      if (!mounted) return;
      setState(() {
        _removedUserIds.addAll(selectedIds);
        _selectedUserIds.clear();
        _selectionMode = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${selectedIds.length} follower${selectedIds.length == 1 ? '' : 's'} removed.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not remove selected followers. Please try again.')),
      );
      debugPrint('Remove followers failed: $error');
    } finally {
      if (mounted) setState(() => _isRemoving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentAuthUser = FirebaseAuth.instance.currentUser;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, style: const TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          if (widget.allowRemoveFollowers)
            IconButton(
              tooltip: _selectionMode ? 'Cancel selection' : 'Select followers to remove',
              onPressed: _isRemoving
                  ? null
                  : () => setState(() {
                        _selectionMode = !_selectionMode;
                        _selectedUserIds.clear();
                      }),
              icon: Icon(_selectionMode ? Icons.close : Icons.edit_outlined),
            ),
        ],
      ),
      body: widget.users.isEmpty
          ? Center(child: Text("No ${widget.title} yet.", style: const TextStyle(color: AppColors.textTertiary, fontSize: 15)))
          : FutureBuilder<List<Map<String, dynamic>>>(
              future: _profilesFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () => setState(() => _profilesFuture = _loadProfiles()),
                      child: const Text('Could not load users. Tap to retry.'),
                    ),
                  );
                }
                final profiles = (snapshot.data ?? [])
                    .where((profile) => !_removedUserIds.contains(profile['uid']?.toString()))
                    .toList(growable: false);
                if (profiles.isEmpty) {
                  return Center(child: Text("No ${widget.title} yet."));
                }
                return Column(
                  children: [
                    Expanded(
                      child: ListView.builder(
                        itemCount: profiles.length,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemBuilder: (context, index) {
                          final targetData = profiles[index];
                          final targetUid = targetData['uid'] as String;
                          final username = targetData['userName'] ?? 'Unknown User';
                          final profileUrl = targetData['profileUrl'] ?? '';
                          final selected = _selectedUserIds.contains(targetUid);
                          final avatar = CircleAvatar(
                            backgroundColor: theme.colorScheme.surfaceContainerHighest,
                            backgroundImage: profileUrl.isNotEmpty
                                ? CachedNetworkImageProvider(
                                    profileUrl,
                                    cacheManager: CustomImageCacheManager.instance,
                                  )
                                : null,
                            child: profileUrl.isEmpty ? const Icon(Icons.person) : null,
                          );

                          return ListTile(
                            minLeadingWidth: _selectionMode ? 88 : null,
                            horizontalTitleGap: _selectionMode ? 12 : null,
                            leading: _selectionMode
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Checkbox(
                                        visualDensity: VisualDensity.compact,
                                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        value: selected,
                                        onChanged: _isRemoving
                                            ? null
                                            : (value) => setState(() {
                                                  if (value == true) {
                                                    _selectedUserIds.add(targetUid);
                                                  } else {
                                                    _selectedUserIds.remove(targetUid);
                                                  }
                                                }),
                                      ),
                                      avatar,
                                    ],
                                  )
                                : avatar,
                            title: Text(
                              "@$username",
                              style: const TextStyle(fontWeight: FontWeight.w500),
                            ),
                            trailing: _selectionMode
                                ? null
                                : const Icon(Icons.arrow_forward_ios, size: 16),
                            onTap: () {
                              if (_selectionMode) {
                                setState(() {
                                  if (selected) {
                                    _selectedUserIds.remove(targetUid);
                                  } else {
                                    _selectedUserIds.add(targetUid);
                                  }
                                });
                                return;
                              }
                              final isMe = currentAuthUser != null && targetUid == currentAuthUser.id;
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ProfilePage(
                                    isOwnProfile: isMe,
                                    otherUser: isMe ? null : targetUid,
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                    if (_selectionMode)
                      SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _selectedUserIds.isEmpty || _isRemoving
                                  ? null
                                  : _removeSelectedFollowers,
                              icon: _isRemoving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.person_remove_outlined),
                              label: Text(
                                _isRemoving
                                    ? 'Removing...'
                                    : 'Remove ${_selectedUserIds.length} follower${_selectedUserIds.length == 1 ? '' : 's'}',
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
