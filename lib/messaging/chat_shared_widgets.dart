import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'voice_message_widgets.dart';
import 'voice_message_widgets.dart';

/// Shared message composer used by Direct Message Chat and Room Chat.
class SharedChatComposer extends StatelessWidget {
  final TextEditingController controller;
  final String hintText;
  final bool isSending;
  final VoidCallback onCamera;
  final VoidCallback onGallery;
  final VoidCallback onSend;
  final Future<void> Function(String path, int durationMs, int listenLimit) onVoiceSend;

  const SharedChatComposer({
    super.key,
    required this.controller,
    required this.hintText,
    required this.isSending,
    required this.onCamera,
    required this.onGallery,
    required this.onSend,
    required this.onVoiceSend,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Camera',
              onPressed: isSending ? null : onCamera,
              icon: const Icon(Icons.camera_alt_outlined),
            ),
            Expanded(
              child: TextField(
                controller: controller,
                textCapitalization: TextCapitalization.sentences,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                maxLines: 4,
                minLines: 1,
                decoration: InputDecoration(
                  hintText: hintText,
                  filled: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: VoiceRecorderButton(onSend: onVoiceSend),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Gallery',
              onPressed: isSending ? null : onGallery,
              icon: const Icon(Icons.image_outlined),
            ),
            IconButton(
              tooltip: 'Send message',
              onPressed: isSending ? null : onSend,
              icon: isSending
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared bubble surface so layout, spacing, corner radius, and highlight
/// styling stay consistent in both chat experiences.
class SharedChatBubbleSurface extends StatelessWidget {
  final bool isMe;
  final bool highlighted;
  final bool removed;
  final bool hasImage;
  final double maxWidthFactor;
  final Widget child;

  const SharedChatBubbleSurface({
    super.key,
    required this.isMe,
    required this.child,
    this.highlighted = false,
    this.removed = false,
    this.hasImage = false,
    this.maxWidthFactor = 0.78,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: EdgeInsets.symmetric(
        horizontal: hasImage && !removed ? 4 : 10,
        vertical: hasImage && !removed ? 4 : 10,
      ),
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * maxWidthFactor,
      ),
      decoration: BoxDecoration(
        color: removed
            ? AppColors.surface
            : highlighted
                ? AppColors.warning.withOpacity(0.30)
                : (isMe ? AppColors.accent : AppColors.surfaceElevated),
        borderRadius: BorderRadius.circular(16),
        border: highlighted
            ? Border.all(color: AppColors.warning.withOpacity(0.75))
            : null,
      ),
      child: child,
    );
  }
}



/// Shared quoted-message preview used inside both kinds of message bubble.
class SharedChatReplyPreview extends StatelessWidget {
  final String text;
  final String? imageUrl;
  final bool isMe;
  final bool highlighted;
  final VoidCallback? onTap;

  const SharedChatReplyPreview({
    super.key,
    required this.text,
    required this.isMe,
    this.imageUrl,
    this.highlighted = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasImage = imageUrl != null && imageUrl!.isNotEmpty;
    final foreground = isMe ? AppColors.textOnAccent : AppColors.textPrimary;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(7),
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          color: highlighted
              ? AppColors.accent.withOpacity(.22)
              : foreground.withOpacity(.12),
          borderRadius: BorderRadius.circular(9),
          border: Border(
            left: BorderSide(
              color: highlighted ? AppColors.accent : (isMe ? foreground : AppColors.accent),
              width: 3,
            ),
          ),
        ),
        child: Row(
          children: [
            if (hasImage) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: Image.network(
                  imageUrl!,
                  width: 34,
                  height: 34,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.image_not_supported_outlined, size: 24),
                ),
              ),
              const SizedBox(width: 7),
            ],
            Expanded(
              child: Text(
                text.isNotEmpty ? text : (hasImage ? 'Photo' : 'Message'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: isMe ? AppColors.textOnAccent : AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared reply strip shown immediately above the composer in both chat types.
class SharedChatReplyBar extends StatelessWidget {
  final String text;
  final bool hasImage;
  final bool hasVoice;
  final bool removed;
  final VoidCallback onCancel;

  const SharedChatReplyBar({
    super.key,
    required this.text,
    required this.onCancel,
    this.hasImage = false,
    this.hasVoice = false,
    this.removed = false,
  });

  @override
  Widget build(BuildContext context) {
    final preview = removed
        ? 'Message removed'
        : text.isNotEmpty
            ? text
            : (hasImage ? '📷 Photo' : (hasVoice ? '🎙️ Voice message' : 'Message'));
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
              preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            tooltip: 'Cancel reply',
            onPressed: onCancel,
          ),
        ],
      ),
    );
  }
}

/// The date separator format is shared so both chats stay visually aligned.
class SharedChatDateSeparator extends StatelessWidget {
  final DateTime date;

  const SharedChatDateSeparator({super.key, required this.date});

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String labelFor(DateTime value) {
    final date = value.toLocal();
    final now = DateTime.now();
    if (isSameDay(date, now)) return 'Today';
    final yesterday = now.subtract(const Duration(days: 1));
    if (isSameDay(date, yesterday)) return 'Yesterday';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${date.day} ${months[date.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadius.pillRadius,
          ),
          child: Text(
            labelFor(date),
            style: const TextStyle(
              color: AppColors.textTertiary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared action sheet. Screens supply their own backend callbacks and labels.
class SharedChatActionSheet {
  static Future<void> show(
    BuildContext context, {
    required VoidCallback onReply,
    bool canCopy = false,
    VoidCallback? onCopy,
    bool canForward = false,
    VoidCallback? onForward,
    String? deleteLabel,
    VoidCallback? onDelete,
    VoidCallback? onReport,
    String? header,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        void closeThen(VoidCallback? callback) {
          Navigator.pop(sheetContext);
          callback?.call();
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (header != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14, bottom: 6),
                  child: Text(
                    header,
                    style: const TextStyle(
                      color: AppColors.textTertiary,
                      fontSize: 12,
                    ),
                  ),
                ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.reply),
                title: const Text('Reply'),
                onTap: () => closeThen(onReply),
              ),
              if (canCopy && onCopy != null)
                ListTile(
                  leading: const Icon(Icons.copy),
                  title: const Text('Copy'),
                  onTap: () => closeThen(onCopy),
                ),
              if (canForward && onForward != null)
                ListTile(
                  leading: const Icon(Icons.forward),
                  title: const Text('Forward'),
                  onTap: () => closeThen(onForward),
                ),
              if (deleteLabel != null && onDelete != null)
                ListTile(
                  leading: Icon(
                    Icons.delete_outline,
                    color: deleteLabel.toLowerCase().contains('everyone')
                        ? AppColors.error
                        : AppColors.textPrimary,
                  ),
                  title: Text(
                    deleteLabel,
                    style: TextStyle(
                      color: deleteLabel.toLowerCase().contains('everyone')
                          ? AppColors.error
                          : null,
                    ),
                  ),
                  onTap: () => closeThen(onDelete),
                ),
              if (onReport != null)
                ListTile(
                  leading: const Icon(Icons.flag_outlined, color: AppColors.error),
                  title: const Text(
                    'Report',
                    style: TextStyle(color: AppColors.error),
                  ),
                  onTap: () => closeThen(onReport),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}
