import 'package:proearn/firebase_user_compat.dart';


import 'dart:async';
import 'package:universal_io/universal_io.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:image_picker/image_picker.dart';

import '../models.dart';
import '../service.dart';
import '../cloudflare_media_service.dart';
import '../user_profile_features.dart';
import '../theme/theme.dart';
import '../utils.dart';
import '../utils/friendly_error.dart';
import '../messaging/chat_image_preview_page.dart';
import '../messaging/chat_multi_image_preview_page.dart';
import 'comment_gift_sheet.dart';

  class CommentScreen extends StatefulWidget {
  final String postId;
  final String? highlightCommentId; 

  const CommentScreen({super.key, required this.postId, this.highlightCommentId});

  @override
  State<CommentScreen> createState() => _CommentScreenState();
}
List<List<Map<String, dynamic>>> _groupConsecutiveImageComments(List<Map<String, dynamic>> comments) {
  bool isPlainImage(Map<String, dynamic> c) =>
      (c['imageUrl'] as String?)?.isNotEmpty == true &&
      ((c['commentText'] ?? '') as String).isEmpty &&
      (c['parentCommentId'] == null || c['parentCommentId'].toString().isEmpty);

  final groups = <List<Map<String, dynamic>>>[];
  for (final c in comments) {
    if (groups.isNotEmpty && isPlainImage(c)) {
      final lastGroup = groups.last;
      final lastC = lastGroup.last;
      final sameSender = lastC['userId'] == c['userId'];
      final closeInTime = DateTime.parse(c['timestamp'].toString())
          .difference(DateTime.parse(lastC['timestamp'].toString()))
          .abs() <= const Duration(seconds: 10);
      if (isPlainImage(lastC) && sameSender && closeInTime) {
        lastGroup.add(c);
        continue;
      }
    }
    groups.add([c]);
  }
  return groups;
}

class _CommentScreenState extends State<CommentScreen> {
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ImagePicker _picker = ImagePicker();
  String? _currentlyHighlightedId;
  late final Stream<List<Map<String, dynamic>>> _commentsStream;
  final ScrollController _commentsScrollController = ScrollController();
  final GlobalKey _highlightAnchorKey = GlobalKey();
  Timer? _highlightTimer;
  bool _didAutoScrollToHighlight = false;

  String? _replyingToUserId;
  String? _replyingToUsername;
  String? _replyingToCommentId; // This acts as parentCommentId
  String? _editingCommentId; // non-null while the input bar is editing an existing comment instead of posting a new one

  final Set<String> _expandedCommentIds = {};

  final Map<String, Future<Map<String, dynamic>?>> _userProfileCache = {};

  Future<Map<String, dynamic>?> _getUserProfile(String uid) {
    if (uid.isEmpty) {
      return Future.value(null);
    }

    if (!_userProfileCache.containsKey(uid)) {
      _userProfileCache[uid] = Supabase.instance.client
          .from('public_profiles')
          .select()
          .eq('uid', uid)
          .maybeSingle();
    }
    return _userProfileCache[uid]!;
  }

    
  String? _postOwnerId; // fetched once — decides who sees Delete/Report on someone ELSE's comment

  @override
  void initState() {
    super.initState();
    _currentlyHighlightedId = widget.highlightCommentId;
    _commentsStream = Supabase.instance.client
        .from(kCommentsCollection)
        .stream(primaryKey: ['id'])
        .eq('postId', widget.postId)
        .order('timestamp', ascending: false);
    
    Supabase.instance.client
        .from(kPostsCollection)
        .select(kPostOwnerUidField)
        .eq('id', widget.postId)
        .maybeSingle()
        .then((row) {
      if (mounted) setState(() { _postOwnerId = row?[kPostOwnerUidField] as String?; });
    }).catchError((e) => debugPrint("Couldn't load post owner for comment permissions: $e"));
  }

  void _scrollToHighlightedComment(
    List<Map<String, dynamic>> allDocs,
    List<List<Map<String, dynamic>>> mainGroups,
  ) {
    final targetId = _currentlyHighlightedId;
    if (targetId == null || targetId.isEmpty || _didAutoScrollToHighlight) return;

    Map<String, dynamic>? targetComment;
    for (final comment in allDocs) {
      if (comment['id']?.toString() == targetId) {
        targetComment = comment;
        break;
      }
    }
    if (targetComment == null) return;

    final parentId = targetComment['parentCommentId']?.toString() ?? '';
    final rootId = parentId.isNotEmpty ? parentId : targetId;
    if (parentId.isNotEmpty) _expandedCommentIds.add(parentId);

    final targetGroupIndex = mainGroups.indexWhere(
      (group) => group.any((comment) => comment['id']?.toString() == rootId),
    );
    if (targetGroupIndex < 0) return;

    _didAutoScrollToHighlight = true;
    double estimatedOffset = 10;
    for (var index = 0; index < targetGroupIndex; index++) {
      final group = mainGroups[index];
      final root = group.first;
      final imageUrl = root['imageUrl']?.toString() ?? '';
      estimatedOffset += group.length > 1 || imageUrl.isNotEmpty ? 180 : 82;
      final rootId = root['id']?.toString() ?? '';
      if (_expandedCommentIds.contains(rootId)) {
        estimatedOffset += allDocs
                .where((comment) => comment['parentCommentId']?.toString() == rootId)
                .length *
            64;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_commentsScrollController.hasClients) return;
      final position = _commentsScrollController.position;
      final targetOffset = estimatedOffset.clamp(0.0, position.maxScrollExtent).toDouble();
      await _commentsScrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
      if (!mounted) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final anchorContext = _highlightAnchorKey.currentContext;
      if (anchorContext != null) {
        await Scrollable.ensureVisible(
          anchorContext,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOut,
          alignment: 0.25,
        );
      }
      if (!mounted) return;
      _highlightTimer?.cancel();
      _highlightTimer = Timer(const Duration(seconds: 6), () {
        if (mounted) setState(() => _currentlyHighlightedId = null);
      });
    });
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _commentsScrollController.dispose();
    _commentController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  
      void _navigateToProfile(String commentUid) {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null || commentUid.isEmpty) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfilePage(
          isOwnProfile: commentUid == currentUser.id,
          otherUser: commentUid,
        ),
      ),
    );
  }

    
  static const List<String> _commentReportReasons = [
    "Spam or Misleading",
    "Hate Speech or Violence",
    "Harassment or Bullying",
    "Nudity or Sexual Content",
          "Child Safety / CSAE",
    "Intellectual Property Violation",
  ];

  void _showCommentOptions({
    required String commentId,
    required String commentUid,
    required String commentUsername,
    required String commentText,
    bool isImage = false,
  }) {
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    final bool isAuthor = myUid != null && myUid == commentUid;
    final bool isPostOwner = myUid != null && myUid == _postOwnerId;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text("Reply"),
              onTap: () {
                Navigator.pop(sheetContext);
                _startReply(commentUid, commentUsername, commentId);
              },
            ),
            if (isAuthor && !isImage) // nothing text-based to edit on a photo/gift comment
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text("Edit"),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _editComment(commentId, commentText);
                },
              ),
            if (!isAuthor)
              ListTile(
                leading: const Icon(Icons.flag_outlined, color: AppColors.error),
                title: const Text("Report", style: TextStyle(color: AppColors.error)),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _reportComment(commentId, commentUid);
                },
              ),
            if (isAuthor || isPostOwner)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: AppColors.error),
                title: const Text("Delete", style: TextStyle(color: AppColors.error)),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _deleteComment(commentId, isAuthor: isAuthor);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _editComment(String commentId, String currentText) {
    setState(() {
      _editingCommentId = commentId;
      _replyingToUserId = null;
      _replyingToUsername = null;
      _replyingToCommentId = null;
    });
    _commentController.text = currentText;
    _focusNode.requestFocus();
  }

  void _cancelEdit() {
    setState(() { _editingCommentId = null; });
    _commentController.clear();
    _focusNode.unfocus();
  }

  Future<void> _deleteComment(String commentId, {required bool isAuthor}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text("Delete this comment?"),
        content: const Text("This can't be undone. Any replies to it will be removed too."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text("Cancel")),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text("Delete", style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      if (isAuthor) {
        await Supabase.instance.client.rpc('delete_own_comment', params: {'p_comment_id': commentId});
      } else {
        await Supabase.instance.client.rpc('delete_comment_as_post_owner', params: {
          'p_comment_id': commentId,
          'p_post_id': widget.postId,
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't delete — please try again."), backgroundColor: AppColors.error),
        );
      }
    }
  }

  void _reportComment(String commentId, String commentOwnerId) {
    String? selectedReason;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final bottomInset = MediaQuery.of(context).viewInsets.bottom;
            return Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset > 0 ? bottomInset + 24 : 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Report this comment", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: selectedReason,
                    hint: const Text("Select a reason"),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                      border: OutlineInputBorder(borderRadius: AppRadius.smRadius, borderSide: BorderSide.none),
                    ),
                    items: _commentReportReasons.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                    onChanged: (v) => setSheetState(() { selectedReason = v; }),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: selectedReason == null ? null : () async {
                        Navigator.pop(sheetContext);
                        try {
                          await Supabase.instance.client.from(kReportsCollection).insert({
                            'reportedBy': FirebaseAuth.instance.currentUser!.uid,
                            'reportedUserId': commentOwnerId,
                            'targetCommentId': commentId,
                            'reason': selectedReason,
                            'source': 'comment',
                          });
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("Report submitted — thank you.")),
                            );
                          }
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("Couldn't submit report — please try again."), backgroundColor: AppColors.error),
                            );
                          }
                        }
                      },
                      child: const Text("SUBMIT REPORT"),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _viewCommentImageFullscreen(String imageUrl) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black, iconTheme: const IconThemeData(color: Colors.white)),
          body: Center(
            child: InteractiveViewer(
              child: GlobalCachedImage(imageUrl: imageUrl, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  void _startReply(String userId, String username, String commentId) {
    setState(() {
      _replyingToUserId = userId;
      _replyingToUsername = username;
      _replyingToCommentId = commentId;
    });
    _focusNode.requestFocus();
  }

  void _cancelReply() {
    setState(() {
      _replyingToUserId = null;
      _replyingToUsername = null;
      _replyingToCommentId = null;
    });
    _commentController.clear();
    _focusNode.unfocus();
  }

  String _imageContentType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(source: source, imageQuality: 90);
      if (picked == null || !mounted) return;

      if (kIsWeb) {
        final bytes = await picked.readAsBytes();
        final url = await CloudflareMediaService.uploadImageBytes(
          bytes,
          folder: 'comments',
          contentType: _imageContentType(picked.name),
        );
        if (mounted && url.isNotEmpty) await _postImageComment(url);
        return;
      }

      final url = await showChatImagePreview(context, File(picked.path));
      if (url != null) await _postImageComment(url);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorMessage(e, fallback: "We couldn’t send your photo. Check your connection and try again.")), backgroundColor: AppColors.error),
        );
      }
    }
  }

  Future<void> _pickAndSendMultipleImages() async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 90, limit: 20);
      if (picked.isEmpty || !mounted) return;

      if (kIsWeb) {
        for (final x in picked.take(20)) {
          final bytes = await x.readAsBytes();
          final url = await CloudflareMediaService.uploadImageBytes(
            bytes,
            folder: 'comments',
            contentType: _imageContentType(x.name),
          );
          if (mounted && url.isNotEmpty) await _postImageComment(url);
        }
        return;
      }

      var files = picked.map((x) => File(x.path)).toList();
      if (files.length > 20) {
        files = files.sublist(0, 20);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Only the first 20 photos were kept.")),
        );
      }

      final urls = await showChatMultiImagePreview(context, files);
      if (urls == null || urls.isEmpty || !mounted) return;

      for (final url in urls) {
        await _postImageComment(url);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorMessage(e, fallback: "We couldn’t send your photos. Check your connection and try again.")), backgroundColor: AppColors.error),
        );
      }
    }
  }

  Future<void> _postImageComment(String imageUrl) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    final repliedUserId = _replyingToUserId;
    final parentId = _replyingToCommentId;
    final replyUsername = _replyingToUsername;
    if (_replyingToUsername != null) _cancelReply();

    try {
      final insertedComment = await Supabase.instance.client
          .from(kCommentsCollection)
          .insert({
            'postId': widget.postId,
            'userId': currentUser.id,
            'commentText': '',
            'imageUrl': imageUrl,
            'replyToUserId': repliedUserId,
            'replyToUsername': replyUsername,
            'parentCommentId': parentId,
          })
          .select('id')
          .single();
      final createdCommentId = insertedComment['id']?.toString() ?? '';

      if (parentId != null) setState(() { _expandedCommentIds.add(parentId); });

      String targetOwnerId = repliedUserId ?? '';
      if (targetOwnerId.isEmpty) {
        final postDoc = await Supabase.instance.client
            .from(kPostsCollection)
            .select(kPostOwnerUidField)
            .eq('id', widget.postId)
            .maybeSingle();
        targetOwnerId = postDoc?[kPostOwnerUidField]?.toString() ?? '';
      }
      if (targetOwnerId.isNotEmpty && targetOwnerId != currentUser.id) {
        await sendNotification(
          targetOwnerId: targetOwnerId,
          type: 'comment',
          message: parentId != null ? 'replied to your comment' : 'commented on your post',
          targetPostId: widget.postId,
          commentId: createdCommentId,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't post photo — please try again."), backgroundColor: AppColors.error),
        );
      }
    }
  }

  void _postComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty) return;

    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    if (_editingCommentId != null) {
      final commentId = _editingCommentId!;
      _cancelEdit();
      try {
        await Supabase.instance.client.rpc('edit_comment', params: {
          'p_comment_id': commentId,
          'p_new_text': text,
        });
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Couldn't save edit — please try again."), backgroundColor: AppColors.error),
          );
        }
      }
      return;
    }

    String finalCommentText = text;
    String? repliedUserId = _replyingToUserId;
    String? parentId = _replyingToCommentId;
    String? replyUsername = _replyingToUsername;
    
    _cancelReply();

    try {
      final insertedComment = await Supabase.instance.client
          .from(kCommentsCollection)
          .insert({
            'postId': widget.postId,
            'userId': currentUser.id,
            'commentText': finalCommentText,
            'replyToUserId': repliedUserId,
            'replyToUsername': replyUsername,
            'parentCommentId': parentId,
          })
          .select('id')
          .single();
      final createdCommentId = insertedComment['id']?.toString() ?? '';

      if (parentId != null) {
        setState(() {
          _expandedCommentIds.add(parentId);
        });
      }

      try {
        if (repliedUserId != null && repliedUserId.isNotEmpty) {
          if (repliedUserId != currentUser.id) {
            await sendNotification(
              targetOwnerId: repliedUserId,
              type: 'comment',
              message: 'replied to your comment',
              targetPostId: widget.postId,
              commentId: createdCommentId,
            );
          }
        } else {
          final postDoc = await Supabase.instance.client
              .from(kPostsCollection)
              .select()
              .eq('id', widget.postId)
              .maybeSingle();

          if (postDoc != null) {
            final postOwnerId = postDoc[kPostOwnerUidField] ?? '';

            if (postOwnerId.isNotEmpty && postOwnerId != currentUser.id) {
              await sendNotification(
                targetOwnerId: postOwnerId,
                type: 'comment',
                message: 'commented on your post',
                targetPostId: widget.postId,
                commentId: createdCommentId,
              );
            }
          }
        }
      } catch (notificationError) {
        debugPrint("Comment posted but notification failed: $notificationError");
      }

    } catch (e) {
      final isModerationRejection = e is PostgrestException &&
          (e.message.contains('Content rejected') || e.code == 'P0001');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isModerationRejection
                  ? "Comment not allowed: contains blocked content."
                  : "Couldn't post comment — try again.",
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
      debugPrint("Comment operation error: $e");
    }
  }

            

    

  String _formatCommentTimestamp(dynamic timestamp) => formatRelativeTimestamp(timestamp);

  void _toggleExpandThread(String commentId) {
    setState(() {
      if (_expandedCommentIds.contains(commentId)) {
        _expandedCommentIds.remove(commentId);
      } else {
        _expandedCommentIds.add(commentId);
      }
    });
  }

  
  Widget _buildCommentTile({
    required Map<String, dynamic> cDoc,
    required Map<String, dynamic> cData,
    required bool isDarkMode,
    required ThemeData theme,
    bool isReply = false,
  }) {
    final String commentUid = cData['userId'] ?? '';
    final String commentText = cData['commentText'] ?? '';
    final String replyToUsername = cData['replyToUsername'] ?? '';
    final String replyToUserId = cData['replyToUserId'] ?? ''; 
    final dynamic timestamp = cData['timestamp'];
    final String? imageUrl = cData['imageUrl'] as String?;
    final bool isGift = commentText.startsWith('🎁');
    final bool isImage = imageUrl != null && imageUrl.isNotEmpty;
    final bool isEdited = cData['isEdited'] == true;
    bool isThisCommentHighlighted = _currentlyHighlightedId == cDoc['id'].toString();

    return FutureBuilder<Map<String, dynamic>?>(
      future: _getUserProfile(commentUid),
      builder: (context, userSnap) {
        String name = "User";
        String profileUrl = "";
        if (userSnap.hasData && userSnap.data != null) {
          final uMap = userSnap.data!;
          name = uMap['userName'] ?? 'User';
          profileUrl = uMap['profileUrl'] ?? '';
        }

        return GestureDetector(
          onLongPress: () => _showCommentOptions(
            commentId: cDoc['id'].toString(),
            commentUid: commentUid,
            commentUsername: name,
            commentText: commentText,
            isImage: isImage, // suppresses Edit — nothing text-based to edit on a photo/gift
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            padding: EdgeInsets.only(top: 8, bottom: 8, left: isReply ? 32.0 : 0.0),
            color: isThisCommentHighlighted 
                ? (isDarkMode ? AppColors.info.withOpacity(0.2) : AppColors.warning.withOpacity(0.3))
                : AppColors.transparent,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: () => _navigateToProfile(commentUid),
                  child: CircleAvatar(
                    radius: isReply ? 14 : 18,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                    backgroundImage: profileUrl.isNotEmpty ? CachedNetworkImageProvider(profileUrl, cacheManager: CustomImageCacheManager.instance) : null,
                    child: profileUrl.isEmpty ? Icon(Icons.person, size: isReply ? 14 : 18) : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RichText(
                        text: TextSpan(
                          style: TextStyle(
                            color: theme.colorScheme.onSurface, 
                            fontSize: 14,
                          ),
                          children: [
                            TextSpan(
                              text: "$name ", 
                              style: const TextStyle(fontWeight: FontWeight.bold),
                              recognizer: TapGestureRecognizer()..onTap = () => _navigateToProfile(commentUid),
                            ),

                            if (replyToUsername.isNotEmpty) ...[
                              const TextSpan(
                                text: "replying to ",
                                style: TextStyle(color: AppColors.textTertiary, fontSize: 13),
                              ),

                              if (replyToUserId.isNotEmpty)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: FutureBuilder<Map<String, dynamic>?>(
                                    future: _getUserProfile(replyToUserId),
                                    builder: (context, repliedUserSnap) {
                                      String repliedProfileUrl = "";
                                      if (repliedUserSnap.hasData && repliedUserSnap.data != null) {
                                        repliedProfileUrl = repliedUserSnap.data!['profileUrl'] ?? '';
                                      }

                                      return GestureDetector(
                                        onTap: () => _navigateToProfile(replyToUserId),
                                        child: Container(
                                          margin: const EdgeInsets.only(right: 4),
                                          child: CircleAvatar(
                                            radius: 9, // Small avatar
                                            backgroundColor: theme.colorScheme.surfaceContainerHighest,
                                            backgroundImage: repliedProfileUrl.isNotEmpty 
                                                ? CachedNetworkImageProvider(repliedProfileUrl, cacheManager: CustomImageCacheManager.instance) 
                                                : null,
                                            child: repliedProfileUrl.isEmpty 
                                                ? const Icon(Icons.person, size: 9, color: AppColors.textTertiary) 
                                                : null,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),

                              TextSpan(
                                text: "@$replyToUsername ", 
                                style: TextStyle(
                                  color: theme.colorScheme.primary, 
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                                recognizer: TapGestureRecognizer()
                                  ..onTap = () {
                                    if (replyToUserId.isNotEmpty) {
                                      _navigateToProfile(replyToUserId);
                                    }
                                  },
                              ),
                            ],

                            TextSpan(text: commentText),
                          ],
                        ),
                      ),
                      if (isImage) ...[
                        const SizedBox(height: 6),
                        GestureDetector(
                          onTap: () => _viewCommentImageFullscreen(imageUrl),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: GlobalCachedImage(
                              imageUrl: imageUrl,
                              width: isGift ? 72 : 160,
                              height: isGift ? 72 : 160,
                              fit: isGift ? BoxFit.contain : BoxFit.cover,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _formatCommentTimestamp(timestamp),
                            style: const TextStyle(color: AppColors.textTertiary, fontSize: 11),
                          ),
                          GestureDetector(
                            onTap: () => _startReply(commentUid, name, cDoc['id'].toString()),
                            child: const Text(
                              "Reply",
                              style: TextStyle(color: AppColors.textTertiary, fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ),
                          if (isEdited)
                            const Text(
                              "edited",
                              style: TextStyle(color: AppColors.textTertiary, fontSize: 11, fontStyle: FontStyle.italic),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

                
                              
                  

    
            
                              

                            
                      
               
       
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;

    final keyboardPadding = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Scaffold(
        backgroundColor: AppColors.transparent,
        resizeToAvoidBottomInset: false, 
        appBar: AppBar(
          backgroundColor: AppColors.transparent,
          elevation: 0,
          title: const Text("Comments", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          centerTitle: true,
          automaticallyImplyLeading: false,
          actions: [
            IconButton(icon: const Icon(Icons.close), tooltip: "Close", onPressed: () => Navigator.pop(context))
          ],
        ),
        body: Padding(
          padding: EdgeInsets.only(bottom: keyboardPadding),
          child: Column(
            children: [
              Expanded(
                child: StreamBuilder<List<Map<String, dynamic>>>(
                  stream: _commentsStream,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (!snapshot.hasData || snapshot.data!.isEmpty) {
                      return const Center(
                        child: Text("No comments yet. Be the first to comment!", style: TextStyle(color: AppColors.textTertiary))
                      );
                    }

                    final allDocs = snapshot.data!;

                    final mainComments = allDocs.where((data) {
                      final parentId = data['parentCommentId'];
                      return parentId == null || parentId.toString().isEmpty;
                    }).toList();

                    final mainGroups = _groupConsecutiveImageComments(mainComments);
                    _scrollToHighlightedComment(allDocs, mainGroups);

                    return ListView.builder(
                      controller: _commentsScrollController,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      itemCount: mainGroups.length,
                      itemBuilder: (context, index) {
                        final group = mainGroups[index];
                        final parentData = group.first;
                        final String parentId = parentData['id'].toString();

                        final highlightedId = _currentlyHighlightedId;
                        final childReplies = allDocs.where((data) {
                          return data['parentCommentId']?.toString() == parentId;
                        }).toList();
                        final containsHighlightedComment =
                            highlightedId != null &&
                            (group.any((comment) => comment['id']?.toString() == highlightedId) ||
                                childReplies.any((comment) => comment['id']?.toString() == highlightedId));

                        if (group.length > 1) {
                          final imageUrls = group.map((c) => c['imageUrl'] as String).toList();
                          return KeyedSubtree(
                            key: containsHighlightedComment ? _highlightAnchorKey : null,
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
                              decoration: BoxDecoration(
                                color: containsHighlightedComment
                                    ? (isDarkMode
                                        ? AppColors.info.withOpacity(0.2)
                                        : AppColors.warning.withOpacity(0.3))
                                    : AppColors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                border: containsHighlightedComment
                                    ? Border.all(color: AppColors.accent.withOpacity(0.85), width: 1.2)
                                    : null,
                              ),
                              child: GestureDetector(
                              onLongPress: () => _showCommentOptions(
                                commentId: parentId,
                                commentUid: parentData['userId'] ?? '',
                                commentUsername: '',
                                commentText: '',
                                isImage: true,
                              ),
                              child: SizedBox(
                                width: 160,
                                height: 160,
                                child: GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, crossAxisSpacing: 2, mainAxisSpacing: 2),
                                  itemCount: imageUrls.length > 4 ? 4 : imageUrls.length,
                                  itemBuilder: (context, i) {
                                    final isLastWithMore = imageUrls.length > 4 && i == 3;
                                    return GestureDetector(
                                      onTap: () => _viewCommentImageFullscreen(imageUrls[i]),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          GlobalCachedImage(imageUrl: imageUrls[i], fit: BoxFit.cover),
                                          if (isLastWithMore)
                                            Container(
                                              color: Colors.black54,
                                              child: Center(
                                                child: Text("+${imageUrls.length - 4}", style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                              ),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                          );
                        }

                        final sortedChildReplies = childReplies.reversed.toList();
                        bool isExpanded = _expandedCommentIds.contains(parentId);

                        return Column(
                          key: containsHighlightedComment ? _highlightAnchorKey : null,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildCommentTile(
                              cDoc: parentData,
                              cData: parentData,
                              isDarkMode: isDarkMode,
                              theme: theme,
                              isReply: false,
                            ),

                            if (sortedChildReplies.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(left: 48.0, top: 2.0, bottom: 6.0),
                                child: InkWell(
                                  onTap: () => _toggleExpandThread(parentId),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 24,
                                        height: 1,
                                        color: AppColors.textTertiary,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        isExpanded
                                            ? "Hide replies"
                                            : "View ${sortedChildReplies.length} reply${sortedChildReplies.length > 1 ? 's' : ''}",
                                        style: TextStyle(
                                          color: AppColors.textSecondary,
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      Icon(
                                        isExpanded
                                            ? Icons.keyboard_arrow_up
                                            : Icons.keyboard_arrow_down,
                                        size: 18,
                                        color: AppColors.textSecondary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                            if (isExpanded && sortedChildReplies.isNotEmpty)
                              Column(
                                children: sortedChildReplies.map((replyData) {
                                  return _buildCommentTile(
                                    cDoc: replyData,
                                    cData: replyData,
                                    isDarkMode: isDarkMode,
                                    theme: theme,
                                    isReply: true,
                                  );
                                }).toList(),
                              ),
                          ],
                        );
                      },
                    );
                  },
                ),
              ),
              
              SafeArea(
                top: false,
                child: Container(
                  color: theme.colorScheme.surface,
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_editingCommentId != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: isDarkMode ? AppColors.surfaceElevated : AppColors.border,
                            borderRadius: AppRadius.smRadius,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text("Editing comment", style: TextStyle(fontSize: 13, color: AppColors.textTertiary)),
                              GestureDetector(
                                onTap: _cancelEdit,
                                child: const Icon(Icons.close, size: 16, color: AppColors.textTertiary),
                              ),
                            ],
                          ),
                        )
                      else if (_replyingToUsername != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: isDarkMode ? AppColors.surfaceElevated : AppColors.border,
                            borderRadius: AppRadius.smRadius,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text("Replying to @$_replyingToUsername", style: const TextStyle(fontSize: 13, color: AppColors.textTertiary)),
                              GestureDetector(
                                onTap: _cancelReply,
                                child: const Icon(Icons.close, size: 16, color: AppColors.textTertiary),
                              ),
                            ],
                          ),
                        ),
                      Row(
                        children: [
                          IconButton(
                            icon: const Icon(Icons.camera_alt_outlined),
                            tooltip: "Camera",
                            onPressed: _editingCommentId != null ? null : () => _pickAndSendImage(ImageSource.camera),
                          ),
                          Expanded(
                            child: TextField(
                              controller: _commentController,
                              focusNode: _focusNode,
                              textCapitalization: TextCapitalization.sentences,
                              maxLines: 4,
                              minLines: 1,
                              style: TextStyle(color: theme.colorScheme.onSurface, fontSize: 14),
                              decoration: InputDecoration(
                                hintText: _editingCommentId != null ? "Edit your comment..." : "Add a comment...",
                                hintStyle: const TextStyle(color: AppColors.textTertiary),
                                filled: true,
                                fillColor: isDarkMode ? AppColors.surfaceHighlight : AppColors.divider,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.image_outlined),
                            tooltip: "Gallery",
                            onPressed: _editingCommentId != null ? null : _pickAndSendMultipleImages,
                          ),
                          IconButton(
                            icon: const Icon(Icons.card_giftcard_outlined),
                            tooltip: "Send a gift",
                            onPressed: _editingCommentId != null
                                ? null
                                : () => showCommentGiftSheet(context, postId: widget.postId),
                          ),
                          IconButton(
                            icon: const Icon(Icons.send),
                            tooltip: _editingCommentId != null ? "Save" : "Post",
                            onPressed: _postComment,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
