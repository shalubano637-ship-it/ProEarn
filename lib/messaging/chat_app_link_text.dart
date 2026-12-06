import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Renders ProSN app links in chat messages as tappable text.
class ChatAppLinkText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final Future<void> Function(String link) onOpenLink;

  const ChatAppLinkText({
    super.key,
    required this.text,
    required this.style,
    required this.onOpenLink,
  });

  @override
  State<ChatAppLinkText> createState() => _ChatAppLinkTextState();
}

class _ChatAppLinkTextState extends State<ChatAppLinkText> {
  static final RegExp _appLinkPattern =
      RegExp(r'app://(?:post|profile)/[A-Za-z0-9_-]+');

  final List<TapGestureRecognizer> _recognizers = [];

  List<InlineSpan> _createSpans() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();

    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final match in _appLinkPattern.allMatches(widget.text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: widget.text.substring(cursor, match.start)));
      }

      final link = match.group(0)!;
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          widget.onOpenLink(link);
        };
      _recognizers.add(recognizer);

      spans.add(
        TextSpan(
          text: link,
          style: widget.style.copyWith(
            decoration: TextDecoration.underline,
            fontWeight: FontWeight.w600,
          ),
          recognizer: recognizer,
        ),
      );
      cursor = match.end;
    }

    if (cursor < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(cursor)));
    }

    return spans;
  }

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        style: widget.style,
        children: _createSpans(),
      ),
    );
  }
}
