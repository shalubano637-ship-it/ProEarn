import 'package:proearn/firebase_user_compat.dart';
import 'dart:async';
import 'dart:convert';
import 'package:universal_io/universal_io.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models.dart';
import '../service.dart';
import '../theme/theme.dart';
import '../cloudflare_media_service.dart';
import '../user_profile_features.dart';
import 'chat_image_preview_page.dart';
import 'chat_multi_image_preview_page.dart';
import 'voice_message_widgets.dart';

class RoomChatPage extends StatefulWidget {
  final String roomId;
  final int roomNumber;
  final String roomName;
  final String ownerUid;
  final String profileUrl;
  final bool hasPassword;
  final int memberCount;

  const RoomChatPage({
    super.key,
    required this.roomId,
    required this.roomNumber,
    required this.roomName,
    required this.ownerUid,
    this.profileUrl = '',
    required this.hasPassword,
    required this.memberCount,
  });

  @override
  State<RoomChatPage> createState() => _RoomChatPageState();
}

class _RoomChatPageState extends State<RoomChatPage> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final Map<String, GlobalKey> _messageKeys = {};
  String? _highlightedMessageId;
  Timer? _timer;
  List<Map<String, dynamic>> _messages = [];
  bool _loading = true;
  bool _loadingMessages = false;
  bool _sending = false;
  bool _isFavorite = false;
  bool _favoriteBusy = false;
  late String _roomName;
  late bool _hasPassword;
  late int _memberCount;
  Map<String, dynamic>? _replyingTo;

  String get _myUid => FirebaseAuth.instance.currentUser?.id ?? '';
  String _imageContentType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  bool get _isOwner => _myUid == widget.ownerUid;

  Future<void> _loadFavorite() async {
    try {
      final value = await Supabase.instance.client.rpc(
        'get_room_favorite_status',
        params: {'p_room_id': widget.roomId},
      );
      if (mounted) setState(() => _isFavorite = value == true);
    } catch (e) {
      debugPrint('Room favourite load failed: $e');
    }
  }

  Future<void> _toggleFavorite() async {
    if (_favoriteBusy) return;
    setState(() => _favoriteBusy = true);
    try {
      final value = await Supabase.instance.client.rpc(
        'toggle_room_favorite',
        params: {'p_room_id': widget.roomId},
      );
      if (mounted) setState(() => _isFavorite = value == true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update favourite Room.'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _favoriteBusy = false);
    }
  }


  @override
  void initState() {
    super.initState();
    _roomName = widget.roomName;
    _hasPassword = widget.hasPassword;
    _memberCount = widget.memberCount;
    _loadMessages();
    _loadFavorite();
    // Room messages come from a joined RPC; keep a safety refresh without
    // downloading the same history every five seconds. Sends refresh immediately.
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _loadMessages(silent: true));
  }

  Future<void> _scrollToMessage(String messageId) async {
    BuildContext? target = _messageKeys[messageId]?.currentContext;
    if (target == null && _scrollController.hasClients) {
      final index = _messages.indexWhere((m) => m['id']?.toString() == messageId);
      if (index >= 0 && _messages.length > 1) {
        final max = _scrollController.position.maxScrollExtent;
        final estimate = max * (index / (_messages.length - 1));
        _scrollController.jumpTo(estimate.clamp(0, max));
        await Future.delayed(const Duration(milliseconds: 100));
        target = _messageKeys[messageId]?.currentContext;
      }
    }
    if (target == null || !mounted) return;
    await Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 350),
      alignment: 0.5,
    );
    if (!mounted) return;
    setState(() => _highlightedMessageId = messageId);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && _highlightedMessageId == messageId) {
        setState(() => _highlightedMessageId = null);
      }
    });
  }

  bool _isGroupableImage(Map<String, dynamic> m) {
    return (m['image_url']?.toString().isNotEmpty ?? false) &&
        (m['text']?.toString().isEmpty ?? true) &&
        (m['reply_to_message_id'] == null) &&
        (m['has_voice_attachment'] != true);
  }

  bool _imagesCloseTogether(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (!_isGroupableImage(a) || !_isGroupableImage(b) ||
        a['sender_id']?.toString() != b['sender_id']?.toString()) {
      return false;
    }
    final first = DateTime.tryParse(a['created_at']?.toString() ?? '');
    final next = DateTime.tryParse(b['created_at']?.toString() ?? '');
    if (first == null || next == null) return false;
    final gap = next.difference(first).inSeconds;
    return gap >= 0 && gap <= 10;
  }

  int _imageGroupStart(int index) {
    var start = index;
    while (start > 0 && _imagesCloseTogether(_messages[start - 1], _messages[start])) {
      start--;
    }
    return start;
  }

  int _imageGroupEnd(int start) {
    if (start < 0 || start >= _messages.length || !_isGroupableImage(_messages[start])) {
      return start;
    }
    var end = start;
    while (end + 1 < _messages.length && _imagesCloseTogether(_messages[end], _messages[end + 1])) {
      end++;
    }
    return end;
  }

  Future<void> _loadMessages({bool silent = false}) async {
    // The periodic refresh must never overlap a request already in flight.
    if (_loadingMessages) return;
    _loadingMessages = true;
    try {
      final result = await Supabase.instance.client.rpc('get_room_messages', params: {
        'p_room_id': widget.roomId,
        'p_limit': 200,
      });
      final rows = (result as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (!mounted) return;
      // Avoid rebuilding the full room chat when the poll returns unchanged data.
      final changed = jsonEncode(rows) != jsonEncode(_messages);
      if (changed || _loading) {
        setState(() {
          if (changed) _messages = rows;
          _loading = false;
        });
      }
    } catch (e) {
      if (!silent && mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load Room messages.'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      _loadingMessages = false;
    }
  }

  Future<void> _send({String? imageUrl}) async {
    final text = _controller.text.trim();
    if ((text.isEmpty && imageUrl == null) || _sending) return;
    setState(() => _sending = true);
    final replyId = _replyingTo?['id']?.toString();
    try {
      await Supabase.instance.client.rpc('send_room_message', params: {
        'p_room_id': widget.roomId,
        'p_text': text.isEmpty ? null : text,
        'p_image_url': imageUrl,
        'p_reply_to_message_id': replyId,
      });
      _controller.clear();
      if (mounted) setState(() => _replyingTo = null);
      await _loadMessages(silent: true);
    } catch (e, st) {
      debugPrint('send_room_message failed: $e');
      debugPrintStack(stackTrace: st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Your message couldn’t be sent. Check your connection and try again.'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendVoiceMessage(String path, int durationMs, int listenLimit) async {
    final bytes = await File(path).readAsBytes();
    final replyId = _replyingTo?['id']?.toString();
    if (mounted) setState(() => _replyingTo = null);
    try {
      await Supabase.instance.client.functions.invoke(
        'voice-message',
        body: {
          'mode': 'upload',
          'roomId': widget.roomId,
          'audioBase64': base64Encode(bytes),
          'durationMs': durationMs,
          'listenLimit': listenLimit,
          if (replyId != null) 'replyToMessageId': replyId,
        },
      );
      await _loadMessages(silent: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Your voice message couldn’t be sent. Please try again.'), backgroundColor: AppColors.error),
        );
      }
    }
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(source: source, imageQuality: 90);
      if (picked == null || !mounted) return;
      if (kIsWeb) {
        final bytes = await picked.readAsBytes();
        final url = await CloudflareMediaService.uploadImageBytes(
          bytes,
          folder: 'chat',
          contentType: _imageContentType(picked.name),
        );
        if (url != null && mounted) await _send(imageUrl: url);
      } else {
        final url = await showChatImagePreview(context, File(picked.path));
        if (url != null) await _send(imageUrl: url);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't open camera/gallery."), backgroundColor: AppColors.error),
        );
      }
    }
  }

  Future<void> _pickAndSendMultipleImages() async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 90, limit: 20);
      if (picked.isEmpty || !mounted) return;
      if (kIsWeb) {
        for (final x in picked) {
          final bytes = await x.readAsBytes();
          final url = await CloudflareMediaService.uploadImageBytes(
            bytes,
            folder: 'chat',
            contentType: _imageContentType(x.name),
          );
          if (url != null && mounted) await _send(imageUrl: url);
        }
      } else {
        final files = picked.map((x) => File(x.path)).toList();
        final urls = await showChatMultiImagePreview(context, files);
        if (urls == null || urls.isEmpty || !mounted) return;
        for (final url in urls) {
          await _send(imageUrl: url);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't open gallery."), backgroundColor: AppColors.error),
        );
      }
    }
  }

  void _copyMessage(Map<String, dynamic> msg) {
    final text = msg['text']?.toString() ?? '';
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No text to copy.')));
      return;
    }
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied.')));
  }

  Future<void> _deleteMessage(Map<String, dynamic> msg) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete message?'),
        content: const Text('This removes your message from this Room session.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete', style: TextStyle(color: AppColors.error))),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await Supabase.instance.client.rpc('delete_room_message', params: {'p_message_id': msg['id']});
      await _loadMessages(silent: true);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't delete message."), backgroundColor: AppColors.error));
    }
  }

  void _reportMessage(Map<String, dynamic> msg) async {
    const reasons = ['Spam or Misleading','Hate Speech or Violence','Harassment or Bullying','Nudity or Sexual Content','Child Safety / CSAE','Intellectual Property Violation'];
    String? selected;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(builder: (context, setState) => AlertDialog(
        title: const Text('Report message'),
        content: DropdownButtonFormField<String>(
          value: selected,
          hint: const Text('Select a reason'),
          items: reasons.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
          onChanged: (v) => setState(() => selected = v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: selected == null ? null : () => Navigator.pop(d, true), child: const Text('Report')),
        ],
      )),
    );
    if (ok != true || selected == null) return;
    try {
      await Supabase.instance.client.from(kReportsCollection).insert({
        'reportedBy': _myUid,
        'reportedUserId': msg['sender_id'],
        'reason': selected,
        'messageSnapshot': jsonEncode({
          'text': msg['text']?.toString() ?? '',
          'image_url': msg['image_url']?.toString(),
          'hasVoiceAttachment': msg['has_voice_attachment'] == true,
        }),
        'source': 'room_message',
        'targetMessageId': msg['id'],
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Report submitted — thank you.')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't submit report."), backgroundColor: AppColors.error));
    }
  }

  void _showMessageOptions(Map<String, dynamic> msg, bool mine) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.reply),
            title: const Text('Reply'),
            onTap: () { Navigator.pop(sheetContext); setState(() => _replyingTo = msg); },
          ),
          if ((msg['text']?.toString() ?? '').isNotEmpty)
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy'),
              onTap: () { Navigator.pop(sheetContext); _copyMessage(msg); },
            ),
          if (mine)
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.error),
              title: const Text('Delete', style: TextStyle(color: AppColors.error)),
              onTap: () { Navigator.pop(sheetContext); _deleteMessage(msg); },
            )
          else
            ListTile(
              leading: const Icon(Icons.flag_outlined, color: AppColors.error),
              title: const Text('Report', style: TextStyle(color: AppColors.error)),
              onTap: () { Navigator.pop(sheetContext); _reportMessage(msg); },
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  void _openImage(String url) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: Center(child: InteractiveViewer(child: Image.network(url))),
    )));
  }

  Future<void> _exit() async {
    _timer?.cancel();
    try { await Supabase.instance.client.rpc('exit_room', params: {'p_room_id': widget.roomId}); } catch (_) {}
  }

  Future<void> _openRoomInfo() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => RoomInfoPage(
        roomId: widget.roomId, roomNumber: widget.roomNumber, roomName: _roomName,
        profileUrl: widget.profileUrl, ownerUid: widget.ownerUid, hasPassword: _hasPassword,
        memberCount: _memberCount, isOwner: _isOwner,
      )),
    );
    if (changed == true && mounted) {
      final result = await Supabase.instance.client.rpc('list_rooms', params: {'p_kind': 'my'});
      final rows = (result as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final mine = rows.where((r) => r['room_id'] == widget.roomId).toList();
      if (mine.isNotEmpty) setState(() {
        _roomName = mine.first['room_name'].toString();
        _hasPassword = mine.first['has_password'] == true;
        _memberCount = (mine.first['member_count'] as num?)?.toInt() ?? _memberCount;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async { await _exit(); return true; },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: InkWell(
            onTap: _openRoomInfo,
            child: Row(children: [
              CircleAvatar(radius: 17, backgroundColor: AppColors.border, backgroundImage: widget.profileUrl.isNotEmpty ? NetworkImage(widget.profileUrl) : null, child: widget.profileUrl.isEmpty ? const Icon(Icons.forum_outlined, size: 18) : null),
              const SizedBox(width: 8),
              Flexible(child: Text(_roomName, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 7),
              Text('#${widget.roomNumber}', style: const TextStyle(fontSize: 12, color: AppColors.textTertiary)),
              const SizedBox(width: 7),
              const Icon(Icons.people_outline, size: 17),
              const SizedBox(width: 3),
              Text(_memberCount.toString(), style: const TextStyle(fontSize: 12)),
            ]),
          ),
          actions: [
            IconButton(
              tooltip: _isFavorite ? 'Remove from favourites' : 'Add to favourites',
              onPressed: _favoriteBusy ? null : _toggleFavorite,
              icon: Icon(
                _isFavorite ? Icons.star : Icons.star_border,
                color: _isFavorite ? AppColors.accent : null,
              ),
            ),
          ],
        ),
        body: Column(children: [
          Expanded(
            child: _loading ? const Center(child: CircularProgressIndicator()) : _messages.isEmpty
              ? const Center(child: Text('No messages in this Room session yet.'))
              : ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(12),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final groupStart = _imageGroupStart(index);
                    final groupEnd = _imageGroupEnd(groupStart);
                    if (groupStart < index && groupEnd >= index) {
                      return const SizedBox.shrink();
                    }
                    final m = _messages[index];
                    final mine = m['sender_id']?.toString() == _myUid;
                    final name = m['sender_name']?.toString() ?? 'User';
                    final imageUrl = m['image_url']?.toString() ?? '';
                    final text = m['text']?.toString() ?? '';
                    final replyText = m['reply_text']?.toString() ?? '';
                    final messageId = m['id']?.toString() ?? '$index';
                    final replyId = m['reply_to_message_id']?.toString();
                    final isHighlighted = _highlightedMessageId == messageId;
                    return Align(
                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: GestureDetector(
                        onLongPress: () => _showMessageOptions(m, mine),
                        child: Container(
                          key: groupEnd > index ? null : _messageKeys.putIfAbsent(messageId, () => GlobalKey()),
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .78),
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: EdgeInsets.all(imageUrl.isNotEmpty && text.isEmpty ? 5 : 10),
                          decoration: BoxDecoration(
                            color: mine ? AppColors.accent : AppColors.surface,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isHighlighted
                                  ? AppColors.accent
                                  : (mine ? AppColors.accent : AppColors.border),
                              width: isHighlighted ? 2 : 1,
                            ),
                          ),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            if (!mine) Text(name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.accent)),
                            if (replyText.isNotEmpty) GestureDetector(
                              onTap: replyId == null ? null : () => _scrollToMessage(replyId),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(7),
                                margin: const EdgeInsets.only(bottom: 6),
                                decoration: BoxDecoration(
                                  color: isHighlighted
                                      ? AppColors.accent.withOpacity(.22)
                                      : Colors.black.withOpacity(.12),
                                  borderRadius: BorderRadius.circular(9),
                                  border: isHighlighted ? Border.all(color: AppColors.accent) : null,
                                ),
                                child: Row(
                                  children: [
                                    if ((m['reply_image_url']?.toString().isNotEmpty ?? false)) ...[
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(5),
                                        child: Image.network(
                                          m['reply_image_url'].toString(),
                                          width: 34,
                                          height: 34,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => const Icon(Icons.image_not_supported_outlined, size: 24),
                                        ),
                                      ),
                                      const SizedBox(width: 7),
                                    ],
                                    Expanded(
                                      child: Text(
                                        replyText.isNotEmpty ? replyText : ((m['reply_image_url']?.toString().isNotEmpty ?? false) ? 'Photo' : 'Message'),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: mine ? AppColors.textOnAccent : AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (m['has_voice_attachment'] == true)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: VoiceMessageBubble(
                                  messageId: messageId,
                                  room: true,
                                  isMe: mine,
                                  durationMs: (m['voice_duration_ms'] as num?)?.toInt() ?? 0,
                                  listenCount: (m['voice_listen_count'] as num?)?.toInt() ?? 0,
                                  listenLimit: (m['voice_listen_limit'] as num?)?.toInt() ?? 1,
                                ),
                              ),
                            if (imageUrl.isNotEmpty && groupEnd > index)
                              SizedBox(
                                width: 220,
                                child: Wrap(
                                  spacing: 4,
                                  runSpacing: 4,
                                  children: [
                                    for (var photoIndex = index; photoIndex <= groupEnd; photoIndex++)
                                      Builder(builder: (context) {
                                        final photo = _messages[photoIndex];
                                        final photoId = photo['id']?.toString() ?? '$photoIndex';
                                        final photoUrl = photo['image_url']?.toString() ?? '';
                                        final highlighted = _highlightedMessageId == photoId;
                                        return GestureDetector(
                                          key: _messageKeys.putIfAbsent(photoId, () => GlobalKey()),
                                          onTap: () => _openImage(photoUrl),
                                          onLongPress: () => _showMessageOptions(
                                            photo,
                                            photo['sender_id']?.toString() == _myUid,
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(9),
                                            child: Container(
                                              decoration: BoxDecoration(
                                                border: highlighted ? Border.all(color: AppColors.accent, width: 2) : null,
                                                borderRadius: BorderRadius.circular(9),
                                              ),
                                              child: Image.network(
                                                photoUrl,
                                                width: 106,
                                                height: 106,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) => const SizedBox(
                                                  width: 106, height: 106,
                                                  child: Center(child: Icon(Icons.broken_image_outlined)),
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      }),
                                  ],
                                ),
                              )
                            else if (imageUrl.isNotEmpty)
                              GestureDetector(
                                onTap: () => _openImage(imageUrl),
                                child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(imageUrl, width: 220, height: 220, fit: BoxFit.cover)),
                              ),
                            if (imageUrl.isNotEmpty && text.isNotEmpty) const SizedBox(height: 6),
                            if (text.isNotEmpty) Text(text, style: TextStyle(color: mine ? AppColors.textOnAccent : AppColors.textPrimary)),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
          ),
          if (_replyingTo != null)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
              color: AppColors.surface,
              child: Row(children: [
                const Icon(Icons.reply, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(_replyingTo!['text']?.toString().isNotEmpty == true ? _replyingTo!['text'].toString() : ((_replyingTo!['has_voice_attachment'] == true) ? 'Voice message' : 'Photo'), maxLines: 1, overflow: TextOverflow.ellipsis)),
                IconButton(onPressed: () => setState(() => _replyingTo = null), icon: const Icon(Icons.close)),
              ]),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 5, 6, 7),
              child: Row(children: [
                IconButton(
                  tooltip: 'Camera',
                  onPressed: _sending ? null : () => _pickAndSendImage(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                ),
                Expanded(child: TextField(
                  controller: _controller,
                  maxLines: 4,
                  minLines: 1,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(
                    hintText: 'Message Room...',
                    filled: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    suffixIcon: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: VoiceRecorderButton(onSend: _sendVoiceMessage),
                    ),
                  ),
                )),
                IconButton(
                  tooltip: 'Gallery',
                  onPressed: _sending ? null : _pickAndSendMultipleImages,
                  icon: const Icon(Icons.image_outlined),
                ),
                IconButton(
                  onPressed: _sending ? null : () => _send(),
                  icon: _sending ? const SizedBox(width: 20,height:20,child:CircularProgressIndicator(strokeWidth:2)) : const Icon(Icons.send),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _EditRoomDialog extends StatefulWidget {
  final String roomId;
  final String initialName;
  final bool hasPassword;
  final String profileUrl;
  final Future<XFile?> Function() pickImage;
  final String Function(String) imageContentType;

  const _EditRoomDialog({
    required this.roomId,
    required this.initialName,
    required this.hasPassword,
    required this.profileUrl,
    required this.pickImage,
    required this.imageContentType,
  });

  @override
  State<_EditRoomDialog> createState() => _EditRoomDialogState();
}

class _EditRoomDialogState extends State<_EditRoomDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _passwordController;
  String? _newProfileUrl;
  bool _changePassword = false;
  bool _busy = false;
  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    _passwordController = TextEditingController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _uploadRoomImage() async {
    if (_uploading || _busy) return;
    setState(() => _uploading = true);
    try {
      final picked = await widget.pickImage();
      if (picked != null) {
        final bytes = await picked.readAsBytes();
        final url = await CloudflareMediaService.uploadImageBytes(
          bytes,
          folder: 'rooms',
          contentType: widget.imageContentType(picked.name),
        );
        if (mounted) setState(() => _newProfileUrl = url);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t update the Room picture. Please try again.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    if (_busy || _uploading) return;
    setState(() => _busy = true);
    try {
      await Supabase.instance.client.rpc(
        'update_room',
        params: {
          'p_room_id': widget.roomId,
          'p_name': _nameController.text.trim(),
          'p_password': _passwordController.text,
          'p_change_password': _changePassword,
          'p_profile_url': _newProfileUrl,
        },
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not update Room.'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayedProfileUrl = _newProfileUrl ?? widget.profileUrl;
    return AlertDialog(
      title: const Text('Edit Room'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameController,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'Room name'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Password'),
            subtitle: Text(
              _changePassword
                  ? 'Set or change password'
                  : (widget.hasPassword ? 'Password is enabled' : 'No password'),
            ),
            value: _changePassword,
            onChanged: _busy || _uploading
                ? null
                : (value) => setState(() => _changePassword = value),
          ),
          if (_changePassword)
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'New password (empty = public)',
              ),
            ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              radius: 24,
              backgroundColor: AppColors.border,
              backgroundImage: displayedProfileUrl.isNotEmpty
                  ? NetworkImage(displayedProfileUrl)
                  : null,
              child: displayedProfileUrl.isEmpty
                  ? const Icon(Icons.forum_outlined)
                  : null,
            ),
            title: const Text('Room profile picture'),
            subtitle: const Text('Owner can set a separate Room photo'),
            trailing: IconButton(
              tooltip: 'Change Room picture',
              icon: _uploading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.photo_camera_outlined),
              onPressed: _uploading || _busy ? null : _uploadRoomImage,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy || _uploading
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || _uploading ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}

class RoomInfoPage extends StatefulWidget {
  final String roomId;
  final int roomNumber;
  final String roomName;
  final String ownerUid;
  final String profileUrl;
  final bool hasPassword;
  final int memberCount;
  final bool isOwner;

  const RoomInfoPage({
    super.key,
    required this.roomId,
    required this.roomNumber,
    required this.roomName,
    required this.ownerUid,
    this.profileUrl = '',
    required this.hasPassword,
    required this.memberCount,
    required this.isOwner,
  });

  @override
  State<RoomInfoPage> createState() => _RoomInfoPageState();
}

class _RoomInfoPageState extends State<RoomInfoPage> {
  String _imageContentType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<XFile?> _pickRoomImage() async {
    return ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
      maxWidth: 1200,
      maxHeight: 1200,
    );
  }

  late String _name;
  late bool _hasPassword;
  List<Map<String, dynamic>> _members = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _name = widget.roomName;
    _hasPassword = widget.hasPassword;
    _loadMembers();
  }

  Future<void> _loadMembers() async {
    try {
      final result = await Supabase.instance.client.rpc('get_room_members', params: {'p_room_id': widget.roomId});
      if (mounted) {
        setState(() {
          _members = (result as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _kickMember(Map<String, dynamic> member) async {
    final uid = member['uid']?.toString();
    final name = member['user_name']?.toString() ?? 'User';
    if (uid == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Kick member?'),
        content: Text('Remove $name from this Room?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Kick')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Supabase.instance.client.rpc('kick_room_member', params: {'p_room_id': widget.roomId, 'p_uid': uid});
      await _loadMembers();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Couldn’t remove this member. Please try again.'), backgroundColor: AppColors.error));
    }
  }

  Future<void> _editRoom() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _EditRoomDialog(
        roomId: widget.roomId,
        initialName: _name,
        hasPassword: _hasPassword,
        profileUrl: widget.profileUrl,
        pickImage: _pickRoomImage,
        imageContentType: _imageContentType,
      ),
    );

    if (changed == true && mounted) {
      final result = await Supabase.instance.client.rpc(
        'list_rooms',
        params: {'p_kind': 'my'},
      );
      final rows = (result as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final mine = rows.where((r) => r['room_id'] == widget.roomId).toList();
      if (mine.isNotEmpty && mounted) {
        setState(() {
          _name = mine.first['room_name'].toString();
          _hasPassword = mine.first['has_password'] == true;
        });
      }
      if (mounted) Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Room #'+widget.roomNumber.toString())),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(_name, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              ),
              if (widget.isOwner)
                IconButton(icon: const Icon(Icons.edit_outlined), tooltip: 'Edit Room', onPressed: _editRoom),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('#'+widget.roomNumber.toString(), style: const TextStyle(color: AppColors.textTertiary)),
              const SizedBox(width: 14),
              Icon(_hasPassword ? Icons.lock_outline : Icons.public, size: 18),
              const SizedBox(width: 5),
              Text(_hasPassword ? 'Private' : 'Public'),
              const SizedBox(width: 14),
              const Icon(Icons.people_outline, size: 18),
              const SizedBox(width: 5),
              Text(_members.length.toString() + ' in room'),
            ],
          ),
          const SizedBox(height: 20),
          const Text('People in this Room', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_members.isEmpty)
            const Padding(padding: EdgeInsets.all(20), child: Text('No active members.'))
          else
            ..._members.map(
              (m) {
                final isMe = m['uid'] == FirebaseAuth.instance.currentUser?.uid;
                return ListTile(
                leading: GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProfilePage(isOwnProfile: m['uid'] == FirebaseAuth.instance.currentUser?.uid, otherUser: m['uid']),
                    ),
                  ),
                  child: CircleAvatar(
                    backgroundImage: (m['profile_url']?.toString().isNotEmpty ?? false)
                        ? NetworkImage(m['profile_url'].toString())
                        : null,
                    child: (m['profile_url']?.toString().isNotEmpty ?? false) ? null : const Icon(Icons.person),
                  ),
                ),
                title: Text(m['user_name']?.toString() ?? 'User'),
                onLongPress: widget.isOwner && !isMe ? () => _kickMember(m) : null,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ProfilePage(isOwnProfile: m['uid'] == FirebaseAuth.instance.currentUser?.uid, otherUser: m['uid']),
                  ),
                ),
              );
              },
            ),
        ],
      ),
    );
  }
}
