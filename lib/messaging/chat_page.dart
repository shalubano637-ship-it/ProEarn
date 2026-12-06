import 'package:proearn/firebase_user_compat.dart';

import 'dart:async';
import 'dart:convert';
import 'package:universal_io/universal_io.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';
import '../models.dart';
import '../theme/theme.dart';
import '../service.dart';
import '../utils/friendly_error.dart';
import '../cloudflare_media_service.dart';
import 'chat_settings_page.dart';
import 'chat_image_preview_page.dart';
import 'chat_multi_image_preview_page.dart';
import 'messages_list_page.dart';
import 'voice_message_widgets.dart';
import 'chat_app_link_text.dart';
import '../profile/profile_page.dart';
import '../feed/single_reel_screen.dart';

class ChatPage extends StatefulWidget {
  final String otherUid;
  final String otherUserName;

  const ChatPage({super.key, required this.otherUid, required this.otherUserName});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();

  final Map<String, GlobalKey> _messageKeys = {};
  final Map<String, int> _messageFlatIndex = {}; // messageId -> its index in `groups`.
  final Map<Key, int> _messageKeyToIndex = {}; // Lets slivers preserve keyed rows when new messages reorder the list.
  int _lastGroupsCount = 0;
  String? _highlightedMessageId;

  Future<void> _scrollToMessage(String messageId) async {
    BuildContext? ctx = _messageKeys[messageId]?.currentContext;

    if (ctx == null && _scrollController.hasClients) {
      final index = _messageFlatIndex[messageId];
      final total = _lastGroupsCount;
      if (index != null && total > 1) {
        final maxExtent = _scrollController.position.maxScrollExtent;
        final estimated = maxExtent * (index / (total - 1));
        _scrollController.jumpTo(estimated.clamp(0, maxExtent));
        await Future.delayed(const Duration(milliseconds: 80));
        ctx = _messageKeys[messageId]?.currentContext;
      }
    }

    if (ctx == null) return; // still nothing — off-screen and estimate missed; give up quietly
    await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 350), alignment: 0.5);
    if (!mounted) return;
    setState(() { _highlightedMessageId = messageId; });
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && _highlightedMessageId == messageId) {
        setState(() { _highlightedMessageId = null; });
      }
    });
  }

  String? _conversationId;
  bool _isSending = false;
  String? _loadError;
  Map<String, dynamic>? _replyingTo;
  Stream<List<Map<String, dynamic>>>? _messagesStream;
  final List<Map<String, dynamic>> _optimisticMessages = <Map<String, dynamic>>[];

  bool _iBlockedThem = false;
  bool _theyBlockedMe = false;
  bool _isUnblocking = false;
  Timer? _presenceHeartbeat;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initConversation();
    _loadBlockStatus();
    Supabase.instance.client.rpc('set_presence', params: {
      'p_screen': 'chat',
      'p_chatting_with_uid': widget.otherUid,
    }).catchError((e) => debugPrint('set_presence failed: $e'));
    // Refresh presence while this chat remains open so push suppression stays accurate.
    _presenceHeartbeat = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      Supabase.instance.client.rpc('set_presence', params: {
        'p_screen': 'chat',
        'p_chatting_with_uid': widget.otherUid,
      }).catchError((e) => debugPrint('set_presence heartbeat failed: $e'));
    });
  }

  Future<void> _loadBlockStatus() async {
    final myUid = FirebaseAuth.instance.currentUser?.id;
    if (myUid == null) return;

    try {
      // Both block checks are independent. Run them concurrently.
      final results = await Future.wait<dynamic>([
        Supabase.instance.client
            .from(kUsersCollection)
            .select('blockedUsers')
            .eq('uid', myUid)
            .maybeSingle(),
        Supabase.instance.client.rpc(
          'is_blocked_by_user',
          params: {'p_target_uid': widget.otherUid},
        ),
      ]);
      final myRow = results[0] as Map<String, dynamic>?;
      final myBlockedList = (myRow?['blockedUsers'] as List?)?.cast<String>() ?? [];
      final blockedByThem = results[1];

      if (!mounted) return;
      setState(() {
        _iBlockedThem = myBlockedList.contains(widget.otherUid);
        _theyBlockedMe = blockedByThem == true;
      });
    } catch (e) {
      debugPrint("Block status check failed: $e");
    }
  }

  Future<void> _unblock() async {
    setState(() { _isUnblocking = true; });
    try {
      await Supabase.instance.client.rpc('unblock_user', params: {
        'p_user_id': FirebaseAuth.instance.currentUser!.uid,
        'p_blocked_id': widget.otherUid,
      });
      if (mounted) setState(() { _iBlockedThem = false; });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't unblock — please try again."), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() { _isUnblocking = false; });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      Supabase.instance.client.rpc('set_presence', params: {'p_screen': 'other'})
          .catchError((e) => debugPrint('set_presence failed: $e'));
    } else if (state == AppLifecycleState.resumed) {
      Supabase.instance.client.rpc('set_presence', params: {
        'p_screen': 'chat',
        'p_chatting_with_uid': widget.otherUid,
      }).catchError((e) => debugPrint('set_presence failed: $e'));
    }
  }

  // Supabase Realtime delivers new messages to the open chat immediately.
  // The messages table is already in the supabase_realtime publication and
  // its participant-only SELECT policy protects this subscription.
  Stream<List<Map<String, dynamic>>> _watchMessages(String conversationId) {
    return Supabase.instance.client
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('conversationId', conversationId)
        .order('createdAt', ascending: true);
  }

  bool _sameAsPendingMessage(
    Map<String, dynamic> serverMessage,
    Map<String, dynamic> pendingMessage,
  ) {
    if (serverMessage['senderId'] != pendingMessage['senderId'] ||
        serverMessage['text'] != pendingMessage['text'] ||
        serverMessage['imageUrl'] != pendingMessage['imageUrl'] ||
        serverMessage['replyToMessageId'] != pendingMessage['replyToMessageId']) {
      return false;
    }

    try {
      final serverTime = DateTime.parse(serverMessage['createdAt'].toString());
      final pendingTime = DateTime.parse(pendingMessage['createdAt'].toString());
      return serverTime.difference(pendingTime).inSeconds.abs() <= 5;
    } catch (_) {
      return false;
    }
  }

  List<Map<String, dynamic>> _mergePendingMessages(
    List<Map<String, dynamic>> serverMessages,
  ) {
    final merged = List<Map<String, dynamic>>.from(serverMessages);
    final serverIds = serverMessages.map((message) => message['id'].toString()).toSet();
    final confirmedPendingIds = <String>{};

    for (final pending in _optimisticMessages) {
      final pendingId = pending['id'].toString();
      final existsOnServer = serverIds.contains(pendingId) ||
          serverMessages.any((message) => _sameAsPendingMessage(message, pending));

      if (existsOnServer) {
        confirmedPendingIds.add(pendingId);
      } else {
        merged.add(pending);
      }
    }

    if (confirmedPendingIds.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final before = _optimisticMessages.length;
        _optimisticMessages.removeWhere(
          (message) => confirmedPendingIds.contains(message['id'].toString()),
        );
        if (_optimisticMessages.length != before) setState(() {});
      });
    }

    merged.sort((a, b) {
      final aTime = DateTime.tryParse(a['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = DateTime.tryParse(b['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return aTime.compareTo(bTime);
    });
    return merged;
  }

  void _scrollToLatestMessage() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _initConversation() async {
    try {
      final id = await Supabase.instance.client
          .rpc('get_or_create_conversation', params: {'p_other_uid': widget.otherUid});

      // get_or_create_conversation already returns the conversation ID.
      // The extra conversations SELECT was unused and delayed chat startup.
      if (mounted) {
        setState(() {
          _conversationId = id as String;
          _messagesStream = _watchMessages(id as String);
        });
      }
      Supabase.instance.client
          .rpc('mark_conversation_read', params: {'p_conversation_id': id})
          .catchError((e) => debugPrint('mark_conversation_read failed: $e'));
    } catch (e) {
      debugPrint("Couldn't open chat: $e");
      if (mounted) setState(() { _loadError = "Couldn't open this chat — please try again."; });
    }
  }

  Future<void> _sendMessage({String? imageUrl}) async {
    if (_iBlockedThem || _theyBlockedMe) return; // belt-and-suspenders — UI already hides the input bar
    final text = _messageController.text.trim();
    if (text.isEmpty && imageUrl == null) return;
    if (_conversationId == null || _isSending) return;

    final conversationId = _conversationId!;
    final senderId = FirebaseAuth.instance.currentUser?.uid;
    if (senderId == null) return;

    final replyId = _replyingTo?['id']?.toString();
    final pendingId = 'pending-${DateTime.now().microsecondsSinceEpoch}';
    final pendingMessage = <String, dynamic>{
      'id': pendingId,
      'conversationId': conversationId,
      'senderId': senderId,
      'text': text.isEmpty ? null : text,
      'imageUrl': imageUrl,
      'replyToMessageId': replyId,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'deletedForEveryone': false,
      'deletedFor': <String>[],
      'voicePath': null,
      'voiceDurationMs': null,
      'voiceListenLimit': null,
      'voiceListenCount': 0,
      'voiceSenderListenCount': 0,
      'isSending': true,
    };

    // Render the outgoing bubble immediately, without waiting for the network.
    setState(() {
      _isSending = true;
      _messageController.clear();
      _replyingTo = null;
      _optimisticMessages.add(pendingMessage);
    });
    _scrollToLatestMessage();

    try {
      final sentMessageId = await Supabase.instance.client.rpc('send_message', params: {
        'p_conversation_id': conversationId,
        'p_text': text.isEmpty ? null : text,
        'p_image_url': imageUrl,
        'p_reply_to_message_id': replyId,
      });

      if (mounted) {
        setState(() {
          final pendingIndex = _optimisticMessages.indexWhere(
            (message) => message['id'] == pendingId,
          );
          if (pendingIndex != -1) {
            _optimisticMessages[pendingIndex]['id'] = sentMessageId.toString();
            _optimisticMessages[pendingIndex]['isSending'] = false;
          }
        });
      }

      sendNotification(
        targetOwnerId: widget.otherUid,
        type: 'message',
        message: 'Someone sent you a message',
      );

      Supabase.instance.client
          .rpc('mark_conversation_read', params: {'p_conversation_id': conversationId})
          .catchError((e) => debugPrint('mark_conversation_read failed: $e'));
    } catch (e) {
      debugPrint("send_message failed: $e");
      if (mounted) {
        setState(() {
          _optimisticMessages.removeWhere((message) => message['id'] == pendingId);
          if (text.isNotEmpty) _messageController.text = text;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyErrorMessage(
              e,
              fallback: "Your message could not be sent. Please try again.",
            )),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() { _isSending = false; });
    }
  }

  Future<void> _sendVoiceMessage(String path, int durationMs, int listenLimit) async {
    if (_conversationId == null) return;
    final file = File(path);
    final bytes = await file.readAsBytes();
    final replyId = _replyingTo?['id']?.toString();
    if (mounted) setState(() => _replyingTo = null);
    try {
      await Supabase.instance.client.functions.invoke(
        'voice-message',
        body: {
          'mode': 'upload',
          'conversationId': _conversationId,
          'audioBase64': base64Encode(bytes),
          'durationMs': durationMs,
          'listenLimit': listenLimit,
          if (replyId != null) 'replyToMessageId': replyId,
        },
      );
      sendNotification(
        targetOwnerId: widget.otherUid,
        type: 'message',
        message: 'Someone sent you a voice message',
      );
      Supabase.instance.client
          .rpc('mark_conversation_read', params: {'p_conversation_id': _conversationId})
          .catchError((e) => debugPrint('mark_conversation_read failed: $e'));
    } catch (e) {
      debugPrint('Voice message send failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorMessage(e, fallback: "Your voice message could not be sent. Please try again.")), backgroundColor: AppColors.error),
        );
      }
    }
  }

  String _imageContentType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    XFile? picked;
    try {
      picked = await _picker.pickImage(source: source, imageQuality: 90);
    } catch (e) {
      debugPrint("Image picker failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(source == ImageSource.camera ? "Could not open the camera. Check app permissions and try again." : "Could not open your gallery. Check app permissions and try again."), backgroundColor: AppColors.error),
        );
      }
      return;
    }
    if (picked == null || !mounted) return;

    try {
      if (kIsWeb) {
        final bytes = await picked.readAsBytes();
        final url = await CloudflareMediaService.uploadImageBytes(
          bytes,
          folder: 'chat',
          contentType: _imageContentType(picked.name),
        );
        if (mounted) await _sendMessage(imageUrl: url);
      } else {
        final url = await showChatImagePreview(context, File(picked.path));
        if (url != null) await _sendMessage(imageUrl: url);
      }
    } catch (e) {
      debugPrint("Image send/upload failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorMessage(e, fallback: "Your image could not be sent. Check your connection and try again.")), backgroundColor: AppColors.error),
        );
      }
    }
  }

  Future<void> _pickAndSendMultipleImages() async {
    List<XFile> picked;
    try {
      picked = await _picker.pickMultiImage(imageQuality: 90, limit: 20);
    } catch (e) {
      debugPrint("Gallery picker failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Could not open your gallery. Check app permissions and try again."), backgroundColor: AppColors.error),
        );
      }
      return;
    }
    if (picked.isEmpty || !mounted) return;

    try {
      if (kIsWeb) {
        for (final x in picked) {
          final bytes = await x.readAsBytes();
          final url = await CloudflareMediaService.uploadImageBytes(
            bytes,
            folder: 'chat',
            contentType: _imageContentType(x.name),
          );
          if (mounted) await _sendMessage(imageUrl: url);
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
        await _sendMessage(imageUrl: url);
      }
    } catch (e) {
      debugPrint("Gallery image upload failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorMessage(e, fallback: "Your image could not be sent. Check your connection and try again.")), backgroundColor: AppColors.error),
        );
      }
    }
  }
  void _startReply(Map<String, dynamic> msg) {
    setState(() { _replyingTo = msg; });
  }

  void _cancelReply() {
    setState(() { _replyingTo = null; });
  }

  void _copyText(Map<String, dynamic> msg) {
    final text = (msg['text'] ?? '') as String;
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("No text to copy.")));
      return;
    }
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Copied.")));
  }

  void _forwardMessage(Map<String, dynamic> msg) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MessagesListPage(
          forwardText: msg['text'] as String?,
          forwardImageUrl: msg['imageUrl'] as String?,
        ),
      ),
    );
  }

  Future<bool> _removeForEveryone(Map<String, dynamic> msg, {bool skipConfirm = false}) async {
    if (!skipConfirm) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text("Remove message?"),
          content: const Text("This removes it for both you and the other person. This can't be undone."),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text("Cancel")),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text("Remove", style: TextStyle(color: AppColors.error)),
            ),
          ],
        ),
      );
      if (confirmed != true) return false;
    }

    try {
      await Supabase.instance.client.rpc('delete_message_for_everyone', params: {'p_message_id': msg['id']});
      return true;
    } catch (e) {
      debugPrint('delete_message_for_everyone failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyErrorMessage(
              e,
              fallback: "Couldn't remove this message. Please try again.",
            )),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return false;
    }
  }

  Future<bool> _removeForMe(Map<String, dynamic> msg, {bool skipConfirm = false}) async {
    try {
      await Supabase.instance.client.rpc('hide_message_for_me', params: {'p_message_id': msg['id']});
      return true;
    } catch (e) {
      debugPrint('hide_message_for_me failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyErrorMessage(
              e,
              fallback: "Couldn't remove this message. Please try again.",
            )),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return false;
    }
  }

  void _openReportMessageSheet(Map<String, dynamic> msg) {
    const reportReasons = [
      "Spam or Misleading",
      "Hate Speech or Violence",
      "Harassment or Bullying",
      "Nudity or Sexual Content",
          "Child Safety / CSAE",
      "Intellectual Property Violation",
    ];
    String? selectedReason;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final bottomInset = MediaQuery.of(context).viewInsets.bottom;
            final systemBottom = MediaQuery.of(context).padding.bottom;
            return Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset > 0 ? bottomInset + 24 : systemBottom + 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Report this message", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: selectedReason,
                    hint: const Text("Select a reason"),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                      border: OutlineInputBorder(borderRadius: AppRadius.smRadius, borderSide: BorderSide.none),
                    ),
                    items: reportReasons.map((r) => DropdownMenuItem(value: r, child: Text(r, style: const TextStyle(fontSize: 14)))).toList(),
                    onChanged: (v) => setSheetState(() { selectedReason = v; }),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: selectedReason == null ? AppColors.textTertiary : AppColors.error,
                        foregroundColor: AppColors.textPrimary,
                        shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
                      ),
                      onPressed: selectedReason == null ? null : () async {
                        Navigator.pop(sheetContext);
                        try {
                          await Supabase.instance.client.from(kReportsCollection).insert({
                            'reportedBy': FirebaseAuth.instance.currentUser!.uid,
                            'reportedUserId': msg['senderId'],
                            'targetMessageId': msg['id'],
                            'messageSnapshot': jsonEncode({
                              'text': msg['text'],
                              'imageUrl': msg['imageUrl'],
                              'voicePath': msg['voicePath'],
                            }),
                            'reason': selectedReason,
                            'source': 'chat_message',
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
                      child: const Text("SUBMIT REPORT", style: TextStyle(fontWeight: FontWeight.bold)),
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

  void _showAlbumOptions(List<Map<String, dynamic>> group, bool isMe) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 14, bottom: 6),
              child: Text("This album", style: TextStyle(color: AppColors.textTertiary, fontSize: 12)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text("Reply"),
              onTap: () { Navigator.pop(sheetContext); _startReply(group.last); },
            ),
            ListTile(
              leading: const Icon(Icons.forward),
              title: Text("Forward all (${group.length})"),
              onTap: () { Navigator.pop(sheetContext); _forwardAlbum(group); },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: isMe ? AppColors.error : AppColors.textPrimary),
              title: Text(
                isMe ? "Remove all for everyone" : "Remove all for me",
                style: TextStyle(color: isMe ? AppColors.error : null),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _removeAlbum(group, isMe);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _forwardAlbum(List<Map<String, dynamic>> group) {
    final urls = group.map((m) => m['imageUrl'] as String).toList();
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MessagesListPage(forwardImageUrls: urls)),
    );
  }

  Future<void> _removeAlbum(List<Map<String, dynamic>> group, bool isMe) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text("Remove all ${group.length} photos?"),
        content: Text(isMe
            ? "This removes them for both you and the other person. This can't be undone."
            : "This removes them from your view only."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text("Cancel")),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text("Remove", style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    for (final msg in group) {
      if (isMe) {
        await _removeForEveryone(msg, skipConfirm: true);
      } else {
        await _removeForMe(msg, skipConfirm: true);
      }
    }
  }

  void _showMessageOptions(Map<String, dynamic> msg, bool isMe, {bool isGift = false}) {
    final createdAt = DateTime.tryParse(msg['createdAt']?.toString() ?? '');
    final hasText = ((msg['text'] ?? '') as String).isNotEmpty;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (createdAt != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14, bottom: 6),
                  child: Text(
                    "Sent ${_formatDayMonth(createdAt)} at ${_formatTime(createdAt)}",
                    style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
                  ),
                ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.reply),
                title: const Text("Reply"),
                onTap: () { Navigator.pop(sheetContext); _startReply(msg); },
              ),
              if (!isGift) ...[
                if (hasText)
                  ListTile(
                    leading: const Icon(Icons.copy),
                    title: const Text("Copy"),
                    onTap: () { Navigator.pop(sheetContext); _copyText(msg); },
                  ),
                ListTile(
                  leading: const Icon(Icons.forward),
                  title: const Text("Forward"),
                  onTap: () { Navigator.pop(sheetContext); _forwardMessage(msg); },
                ),
                ListTile(
                  leading: Icon(Icons.delete_outline, color: isMe ? AppColors.error : AppColors.textPrimary),
                  title: Text(
                    isMe ? "Remove for everyone" : "Remove for me",
                    style: TextStyle(color: isMe ? AppColors.error : null),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    isMe ? _removeForEveryone(msg) : _removeForMe(msg);
                  },
                ),
                if (!isMe)
                  ListTile(
                    leading: const Icon(Icons.flag_outlined, color: AppColors.error),
                    title: const Text("Report", style: TextStyle(color: AppColors.error)),
                    onTap: () { Navigator.pop(sheetContext); _openReportMessageSheet(msg); },
                  ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void _viewImageFullscreen(String imageUrl) {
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

  Future<void> _openSharedAppLink(String rawLink) async {
    final uri = Uri.tryParse(rawLink.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'app') return;

    final linkType = uri.host.toLowerCase();
    final identifier = uri.pathSegments.isEmpty
        ? ''
        : Uri.decodeComponent(uri.pathSegments.first);
    if (identifier.isEmpty) return;

    if (linkType == 'profile') {
      final currentUid = FirebaseAuth.instance.currentUser?.uid;
      if (!mounted) return;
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

      // Older links may point directly to a post ID rather than its saved link.
      if (post == null) {
        post = await client
            .from(kPostsCollection)
            .select()
            .eq('id', identifier)
            .maybeSingle();
      }

      if (!mounted) return;
      if (post == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This post is unavailable or has been removed.')),
        );
        return;
      }

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SingleReelScreen(
            initialIndex: 0,
            allDocs: [post!],
          ),
        ),
      );
    } catch (error) {
      debugPrint('Failed to open ProSN post link: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open this post. Please try again.')),
      );
    }
  }

  void _viewImageGroupFullscreen(List<Map<String, dynamic>> group, int startIndex) {
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _ImageGroupViewerPage(
          group: group,
          initialIndex: startIndex,
          myUid: myUid,
          onReply: _startReply,
          onForward: _forwardMessage,
          onRemoveForEveryone: _removeForEveryone,
          onRemoveForMe: _removeForMe,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _presenceHeartbeat?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _messageController.dispose();
    _scrollController.dispose();
    Supabase.instance.client.rpc('set_presence', params: {'p_screen': 'other'})
        .catchError((e) => debugPrint('set_presence failed: $e'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.otherUserName),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: "Chat settings",
            onPressed: () async {
              final result = await Navigator.push<String>(
                context,
                MaterialPageRoute(
                  builder: (_) => ChatSettingsPage(otherUid: widget.otherUid, otherUserName: widget.otherUserName),
                ),
              );
              if (result == 'blocked') {
                await _loadBlockStatus();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text("${widget.otherUserName} blocked.")),
                  );
                }
              } else if (result == 'reported') {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("Report submitted — thank you.")),
                  );
                }
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _loadError != null
                ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_loadError!)))
                : _conversationId == null
                    ? const Center(child: CircularProgressIndicator())
                    : StreamBuilder<List<Map<String, dynamic>>>(
                        stream: _messagesStream,
                        builder: (context, snapshot) {
                          if (!snapshot.hasData) {
                            return const Center(child: CircularProgressIndicator());
                          }
                          final allMessages = _mergePendingMessages(snapshot.data!);
                          final messages = allMessages.where((m) {
                            final deletedFor = (m['deletedFor'] as List?)?.cast<String>() ?? const [];
                            if (deletedFor.contains(myUid)) return false;
                            return true;
                          }).toList();

                          final byId = {for (final m in allMessages) m['id'] as String: m};
                          _messageKeys.removeWhere((id, _) => !byId.containsKey(id)); // drop keys for messages no longer around (e.g. removed)
                          _messageFlatIndex.removeWhere((id, _) => !byId.containsKey(id));

                          if (messages.isEmpty) {
                            return const Center(child: Text("Say hi 👋"));
                          }

                          // Keep messages in chronological order in memory, but render newest
                          // first with a reversed list. In a reversed chat, offset zero is
                          // the latest-message position, so opening a conversation cannot
                          // land on an estimated/incorrect maxScrollExtent.
                          final chronologicalGroups = _groupConsecutiveImages(messages);
                          final groups = chronologicalGroups.reversed.toList(growable: false);
                          _lastGroupsCount = groups.length;

                          // The newest-first list changes indices whenever a new
                          // message arrives. Tell SliverChildBuilderDelegate where
                          // each GlobalKey moved so it never detaches/reuses a row
                          // with stale inherited-widget dependents.
                          _messageKeyToIndex.clear();
                          for (var groupIndex = 0; groupIndex < groups.length; groupIndex++) {
                            final groupKeyId = groups[groupIndex].last['id']?.toString();
                            if (groupKeyId == null) continue;
                            final rowKey = _messageKeys.putIfAbsent(
                              groupKeyId,
                              () => GlobalKey(),
                            );
                            _messageFlatIndex[groupKeyId] = groupIndex;
                            _messageKeyToIndex[rowKey] = groupIndex;
                          }

                          return ListView.builder(
                            controller: _scrollController,
                            reverse: true,
                            padding: const EdgeInsets.all(12),
                            itemCount: groups.length,
                            findChildIndexCallback: (Key key) => _messageKeyToIndex[key],
                            itemBuilder: (context, index) {
                              final group = groups[index];
                              final bool isAlbum = group.length > 1;
                              final createdAt = DateTime.parse(group.last['createdAt'].toString());
                              // With newest-first rendering, the next item is the older
                              // neighbor. Put a date separator at the boundary between days.
                              final olderCreatedAt = index + 1 >= groups.length
                                  ? null
                                  : DateTime.parse(groups[index + 1].last['createdAt'].toString());
                              final showDateSeparator = olderCreatedAt == null ||
                                  !_isSameDay(createdAt, olderCreatedAt);

                              if (isAlbum) {
                                final bool isMe = group.first['senderId'] == myUid;
                                final imageUrls = group.map((m) => m['imageUrl'] as String).toList();
                                final lastMsgInGroup = group.last;
                                final String groupKeyId = lastMsgInGroup['id'] as String;
                                _messageKeys.putIfAbsent(groupKeyId, () => GlobalKey());
                                _messageFlatIndex[groupKeyId] = index;

                                return Column(
                                  key: _messageKeys[groupKeyId],
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    if (showDateSeparator) _DateSeparator(date: createdAt),
                                    Align(
                                      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                                      child: GestureDetector(
                                        onLongPress: () => _showAlbumOptions(group, isMe),
                                        child: _ImageGroupTile(
                                          imageUrls: imageUrls,
                                          onOpen: (startIndex) => _viewImageGroupFullscreen(group, startIndex),
                                          onMenu: () => _showAlbumOptions(group, isMe),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              }

                              final msg = group.first;

                              final bool isMe = msg['senderId'] == myUid;
                              final bool removedForEveryone = msg['deletedForEveryone'] == true;
                              final replyToId = msg['replyToMessageId'] as String?;
                              final repliedMsg = replyToId != null ? byId[replyToId] : null;
                              final bool isGift = ((msg['text'] ?? '') as String).startsWith('🎁');
                              final String msgId = msg['id'] as String;
                              final bool isHighlighted = msgId == _highlightedMessageId;
                              _messageKeys.putIfAbsent(msgId, () => GlobalKey());
                              _messageFlatIndex[msgId] = index;

                              return Column(
                                key: _messageKeys[msgId],
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (showDateSeparator) _DateSeparator(date: createdAt),
                                  GestureDetector(
                                    onLongPress: removedForEveryone ? null : () => _showMessageOptions(msg, isMe, isGift: isGift),
                                    child: Align(
                                      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 300),
                                        margin: const EdgeInsets.symmetric(vertical: 4),
                                        padding: EdgeInsets.symmetric(
                                          horizontal: (msg['imageUrl'] != null && !removedForEveryone) ? 4 : 14,
                                          vertical: (msg['imageUrl'] != null && !removedForEveryone) ? 4 : 10,
                                        ),
                                        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                                        decoration: BoxDecoration(
                                          color: removedForEveryone
                                              ? AppColors.surface
                                              : isHighlighted
                                                  ? AppColors.warning.withOpacity(0.35)
                                                  : (isMe ? AppColors.accent : AppColors.surfaceElevated),
                                          borderRadius: BorderRadius.circular(16),
                                        ),
                                        child: removedForEveryone
                                            ? const Padding(
                                                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                child: Text(
                                                  "Message removed",
                                                  style: TextStyle(color: AppColors.textTertiary, fontStyle: FontStyle.italic),
                                                ),
                                              )
                                            : Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  if (repliedMsg != null)
                                                    GestureDetector(
                                                      onTap: () => _scrollToMessage(repliedMsg['id'] as String),
                                                      child: _ReplyPreviewChip(message: repliedMsg, isMe: isMe),
                                                    ),
                                                  if (msg['voicePath'] != null)
                                                    Padding(
                                                      padding: const EdgeInsets.only(bottom: 2),
                                                      child: VoiceMessageBubble(
                                                        messageId: msgId,
                                                        room: false,
                                                        isMe: isMe,
                                                        durationMs: (msg['voiceDurationMs'] as num?)?.toInt() ?? 0,
                                                        listenCount: (isMe ? (msg['voiceSenderListenCount'] as num?)?.toInt() : (msg['voiceListenCount'] as num?)?.toInt()) ?? 0,
                                                        listenLimit: isMe ? 1 : ((msg['voiceListenLimit'] as num?)?.toInt() ?? 1),
                                                        createdAt: msg['createdAt'] == null ? null : DateTime.tryParse(msg['createdAt'].toString()),
                                                      ),
                                                    ),
                                                  if (msg['imageUrl'] != null)
                                                    Stack(
                                                      children: [
                                                        GestureDetector(
                                                          onTap: isGift ? null : () => _viewImageFullscreen(msg['imageUrl'] as String),
                                                          child: ClipRRect(
                                                            borderRadius: BorderRadius.circular(12),
                                                            child: GlobalCachedImage(
                                                              imageUrl: msg['imageUrl'] as String,
                                                              width: isGift ? 72 : 160,
                                                              height: isGift ? 72 : 160,
                                                              fit: isGift ? BoxFit.contain : BoxFit.cover,
                                                            ),
                                                          ),
                                                        ),
                                                        if (!isGift)
                                                          Positioned(
                                                            top: 4,
                                                            right: 4,
                                                            child: Material(
                                                              color: Colors.black54,
                                                              shape: const CircleBorder(),
                                                              child: InkWell(
                                                                customBorder: const CircleBorder(),
                                                                onTap: () => _showMessageOptions(msg, isMe, isGift: isGift),
                                                                child: const Padding(
                                                                  padding: EdgeInsets.all(5),
                                                                  child: Icon(Icons.more_vert, color: Colors.white, size: 18),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  if (((msg['text'] ?? '') as String).isNotEmpty)
                                                    Padding(
                                                      padding: EdgeInsets.only(top: msg['imageUrl'] != null ? 6 : 0, left: msg['imageUrl'] != null ? 6 : 0, right: msg['imageUrl'] != null ? 6 : 0),
                                                      child: ChatAppLinkText(
                                                        text: msg['text'] ?? '',
                                                        style: TextStyle(color: isMe ? AppColors.textOnAccent : AppColors.textPrimary),
                                                        onOpenLink: _openSharedAppLink,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          );
                        },
                      ),
          ),
          if (_replyingTo != null) _ReplyComposerBar(message: _replyingTo!, onCancel: _cancelReply),
          if (!(_iBlockedThem || _theyBlockedMe))
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.camera_alt_outlined),
                      tooltip: "Camera",
                      onPressed: () => _pickAndSendImage(ImageSource.camera),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _messageController,
                        textCapitalization: TextCapitalization.sentences,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        maxLines: 4,
                        minLines: 1,
                        decoration: InputDecoration(
                          hintText: "Message...",
                          filled: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                          suffixIcon: Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: VoiceRecorderButton(onSend: _sendVoiceMessage),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.image_outlined),
                      tooltip: "Gallery",
                      onPressed: _pickAndSendMultipleImages,
                    ),
                    IconButton(
                      icon: _isSending
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.send),
                      tooltip: "Send message",
                      onPressed: _isSending ? null : () => _sendMessage(),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: (_iBlockedThem || _theyBlockedMe)
          ? _BlockedBanner(
              theyBlockedMe: _theyBlockedMe,
              otherUserName: widget.otherUserName,
              isUnblocking: _isUnblocking,
              onUnblock: _iBlockedThem ? _unblock : null,
            )
          : null,
    );
  }
}

bool _isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

List<List<Map<String, dynamic>>> _groupConsecutiveImages(List<Map<String, dynamic>> messages) {
  bool isPlainImage(Map<String, dynamic> m) =>
      m['imageUrl'] != null &&
      ((m['text'] ?? '') as String).isEmpty &&
      m['replyToMessageId'] == null &&
      m['deletedForEveryone'] != true;

  final groups = <List<Map<String, dynamic>>>[];
  for (final msg in messages) {
    if (groups.isNotEmpty && isPlainImage(msg)) {
      final lastGroup = groups.last;
      final lastMsg = lastGroup.last;
      final sameSender = lastMsg['senderId'] == msg['senderId'];
      final closeInTime = DateTime.parse(msg['createdAt'].toString())
          .difference(DateTime.parse(lastMsg['createdAt'].toString()))
          .abs() <= const Duration(seconds: 10);
      if (isPlainImage(lastMsg) && sameSender && closeInTime) {
        lastGroup.add(msg);
        continue;
      }
    }
    groups.add([msg]);
  }
  return groups;
}

const List<String> _kShortMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _formatDayMonth(DateTime dt) {
  final now = DateTime.now();
  if (_isSameDay(dt, now)) return "Today";
  final yesterday = now.subtract(const Duration(days: 1));
  if (_isSameDay(dt, yesterday)) return "Yesterday";
  return "${dt.day} ${_kShortMonths[dt.month - 1]}";
}

String _formatTime(DateTime dt) {
  final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final minute = dt.minute.toString().padLeft(2, '0');
  final period = dt.hour >= 12 ? "PM" : "AM";
  return "$hour12:$minute $period";
}

class _DateSeparator extends StatelessWidget {
  final DateTime date;
  const _DateSeparator({required this.date});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(color: AppColors.surface, borderRadius: AppRadius.pillRadius),
          child: Text(_formatDayMonth(date), style: const TextStyle(color: AppColors.textTertiary, fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

class _ReplyPreviewChip extends StatelessWidget {
  final Map<String, dynamic> message;
  final bool isMe;
  const _ReplyPreviewChip({required this.message, required this.isMe});

  @override
  Widget build(BuildContext context) {
    final removed = message['deletedForEveryone'] == true;
    final hasImage = message['imageUrl'] != null && !removed;
    final hasVoice = message['voicePath'] != null && !removed;
    final text = removed
        ? "Message removed"
        : ((message['text'] ?? (hasImage ? "📷 Photo" : (hasVoice ? "🎙️ Voice message" : ''))) as String);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: (isMe ? AppColors.textOnAccent : AppColors.textPrimary).withOpacity(0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: isMe ? AppColors.textOnAccent : AppColors.accent, width: 3)),
      ),
      child: Text(
        text.isEmpty ? "📷 Photo" : text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: (isMe ? AppColors.textOnAccent : AppColors.textPrimary).withOpacity(0.85)),
      ),
    );
  }
}

class _ReplyComposerBar extends StatelessWidget {
  final Map<String, dynamic> message;
  final VoidCallback onCancel;
  const _ReplyComposerBar({required this.message, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final removed = message['deletedForEveryone'] == true;
    final hasImage = message['imageUrl'] != null && !removed;
    final hasVoice = message['voicePath'] != null && !removed;
    final text = removed ? "Message removed" : ((message['text'] ?? '') as String);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          const Icon(Icons.reply, size: 18, color: AppColors.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text.isEmpty ? (hasImage ? "📷 Photo" : (hasVoice ? "🎙️ Voice message" : "Message")) : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            tooltip: "Cancel reply",
            onPressed: onCancel,
          ),
        ],
      ),
    );
  }
}

class _BlockedBanner extends StatelessWidget {
  final bool theyBlockedMe;
  final String otherUserName;
  final bool isUnblocking;
  final VoidCallback? onUnblock;

  const _BlockedBanner({
    required this.theyBlockedMe,
    required this.otherUserName,
    required this.isUnblocking,
    required this.onUnblock,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.block, size: 18, color: AppColors.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    theyBlockedMe
                        ? "$otherUserName has blocked you."
                        : "You blocked this user, please unblock first.",
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                  ),
                ),
              ],
            ),
            if (onUnblock != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton(
                  onPressed: isUnblocking ? null : onUnblock,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.warning),
                    shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
                  ),
                  child: isUnblocking
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text("Unblock", style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ImageGroupTile extends StatelessWidget {
  final List<String> imageUrls;
  final void Function(int startIndex) onOpen;
  final VoidCallback onMenu;
  const _ImageGroupTile({required this.imageUrls, required this.onOpen, required this.onMenu});

  @override
  Widget build(BuildContext context) {
    final visible = imageUrls.take(4).toList();
    final remaining = imageUrls.length - visible.length;

    return Container(
      width: 160,
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, crossAxisSpacing: 2, mainAxisSpacing: 2),
              itemCount: visible.length,
              itemBuilder: (context, i) {
                final isLastWithMore = remaining > 0 && i == visible.length - 1;
                return GestureDetector(
                  onTap: () => onOpen(i),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      GlobalCachedImage(imageUrl: visible[i], fit: BoxFit.cover),
                      if (isLastWithMore)
                        Container(
                          color: Colors.black54,
                          child: Center(
                            child: Text("+$remaining", style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onMenu,
                child: const Padding(
                  padding: EdgeInsets.all(5),
                  child: Icon(Icons.more_vert, color: Colors.white, size: 18),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ImageGroupViewerPage extends StatefulWidget {
  final List<Map<String, dynamic>> group;
  final int initialIndex;
  final String myUid;
  final void Function(Map<String, dynamic> msg) onReply;
  final void Function(Map<String, dynamic> msg) onForward;
  final Future<bool> Function(Map<String, dynamic> msg) onRemoveForEveryone;
  final Future<bool> Function(Map<String, dynamic> msg) onRemoveForMe;

  const _ImageGroupViewerPage({
    required this.group,
    required this.initialIndex,
    required this.myUid,
    required this.onReply,
    required this.onForward,
    required this.onRemoveForEveryone,
    required this.onRemoveForMe,
  });

  @override
  State<_ImageGroupViewerPage> createState() => _ImageGroupViewerPageState();
}

class _ImageGroupViewerPageState extends State<_ImageGroupViewerPage> {
  late final PageController _pageController;
  late int _currentIndex;
  late List<Map<String, dynamic>> _group;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _group = List.of(widget.group);
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _showPhotoMenu(Map<String, dynamic> msg) {
    final bool isMe = msg['senderId'] == widget.myUid;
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
                Navigator.pop(context);
                widget.onReply(msg);
              },
            ),
            ListTile(
              leading: const Icon(Icons.forward),
              title: const Text("Forward"),
              onTap: () {
                Navigator.pop(sheetContext);
                Navigator.pop(context);
                widget.onForward(msg);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: isMe ? AppColors.error : AppColors.textPrimary),
              title: Text(
                isMe ? "Remove for everyone" : "Remove for me",
                style: TextStyle(color: isMe ? AppColors.error : null),
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                final removed = isMe
                    ? await widget.onRemoveForEveryone(msg)
                    : await widget.onRemoveForMe(msg);
                if (!removed || !mounted) return;
                setState(() {
                  _group.removeWhere((m) => m['id'] == msg['id']);
                  if (_group.isEmpty) {
                    Navigator.pop(context);
                  } else if (_currentIndex >= _group.length) {
                    _currentIndex = _group.length - 1;
                  }
                });
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_group.isEmpty) return const SizedBox.shrink();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          "${_currentIndex + 1} / ${_group.length}",
          style: const TextStyle(color: Colors.white),
        ),
      ),
      body: PageView.builder(
        controller: _pageController,
        itemCount: _group.length,
        onPageChanged: (i) => setState(() => _currentIndex = i),
        itemBuilder: (context, i) {
          final msg = _group[i];
          return Stack(
            children: [
              Center(
                child: InteractiveViewer(
                  child: GlobalCachedImage(
                    imageUrl: msg['imageUrl'] as String,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: 8,
                child: IconButton(
                  icon: const Icon(Icons.more_vert, color: Colors.white),
                  tooltip: "Reply / Forward / Remove",
                  onPressed: () => _showPhotoMenu(msg),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
