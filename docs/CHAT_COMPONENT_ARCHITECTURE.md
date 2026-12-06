# ProSN Chat Component Architecture

Direct Message Chat and Room Chat intentionally keep separate data and backend flows, but their common UI is implemented once.

## Shared components

All shared widgets live under `lib/messaging/`:

- `chat_shared_widgets.dart`
  - `SharedChatComposer`: camera, text input, voice recorder, gallery and send controls.
  - `SharedChatBubbleSurface`: message bubble sizing, padding, shape, background and highlight state.
  - `SharedChatActionSheet`: shared Reply, Copy, Forward, Delete/Remove and Report menu layout. Each screen supplies only the actions it supports.
  - `SharedChatReplyPreview`: quoted message preview within a bubble.
  - `SharedChatReplyBar`: active reply strip above the composer.
  - `SharedChatDateSeparator`: Today, Yesterday and date labels.
- `chat_app_link_text.dart`: parses and renders tappable `app://post/...` and `app://profile/...` links.
- `chat_link_navigation.dart`: shared navigation for post and profile links.
- `voice_message_widgets.dart`: shared voice recording and playback UI.
- `chat_image_preview_page.dart` and `chat_multi_image_preview_page.dart`: shared image preview flows.

## Rules for future chat changes

1. A visual or interaction change that should appear in both chats belongs in the shared component, not in a screen-specific copy.
2. When adding a common action, add its UI to `SharedChatActionSheet`; then connect a callback in each screen.
3. When changing composer controls, update `SharedChatComposer` once.
4. When changing bubble styling, reply previews, reply strip or date labels, update the corresponding shared widget once.
5. When changing app-link parsing or navigation, update `ChatAppLinkText` or `chat_link_navigation.dart` once.

## Intentionally separate

Do not combine backend calls or authorization rules just to share UI:

- Direct Message Chat uses `messages`, conversation RPCs, participant permissions, block rules and per-user deletion behavior.
- Room Chat uses `room_messages`, room RPCs, membership checks, room-specific moderation and room-scoped deletion behavior.

The shared layer owns presentation and common interactions. Each screen remains responsible for its own data mapping, backend operation, permissions and error handling.
