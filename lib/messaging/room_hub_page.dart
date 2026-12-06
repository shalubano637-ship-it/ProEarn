import 'dart:math';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/theme.dart';
import 'room_chat_page.dart';

class _CreateRoomDialog extends StatefulWidget {
  final String Function() generateRoomName;

  const _CreateRoomDialog({required this.generateRoomName});

  @override
  State<_CreateRoomDialog> createState() => _CreateRoomDialogState();
}

class _CreateRoomDialogState extends State<_CreateRoomDialog> {
  late final TextEditingController _passwordController;
  bool _privateRoom = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _passwordController = TextEditingController();
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy) return;
    if (_privateRoom && _passwordController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a room password.')),
      );
      return;
    }

    setState(() => _busy = true);
    try {
      final result = await Supabase.instance.client.rpc(
        'create_room',
        params: {
          'p_name': widget.generateRoomName(),
          'p_password': _privateRoom ? _passwordController.text : null,
        },
      );
      if (!mounted) return;
      final row = Map<String, dynamic>.from((result as List).first as Map);
      Navigator.of(context).pop(row);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      final message = error.toString().contains('ROOM_ALREADY_EXISTS')
          ? 'You can create only one Room.'
          : 'Couldn’t create the Room. Check your connection and try again.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppColors.error),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create Room'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'A 6-letter Room name will be generated automatically.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Password / Private'),
            value: _privateRoom,
            onChanged: _busy ? null : (value) => setState(() => _privateRoom = value),
          ),
          if (_privateRoom)
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Room password'),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _create,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Create'),
        ),
      ],
    );
  }
}

class _RoomPasswordDialog extends StatefulWidget {
  const _RoomPasswordDialog();

  @override
  State<_RoomPasswordDialog> createState() => _RoomPasswordDialogState();
}

class _RoomPasswordDialogState extends State<_RoomPasswordDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Private Room'),
      content: TextField(
        controller: _controller,
        obscureText: true,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Password'),
        onSubmitted: (_) => Navigator.of(context).pop(_controller.text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Enter'),
        ),
      ],
    );
  }
}

class _FindRoomDialog extends StatefulWidget {
  final Map<String, dynamic> Function(Map<String, dynamic>) normalizeRoom;

  const _FindRoomDialog({required this.normalizeRoom});

  @override
  State<_FindRoomDialog> createState() => _FindRoomDialogState();
}

class _FindRoomDialogState extends State<_FindRoomDialog> {
  late final TextEditingController _controller;
  bool _busy = false;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    // The controller belongs to this dialog and is released only when the
    // dialog route has finished disposing its TextField and focus dependents.
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final id = int.tryParse(_controller.text.trim());
    if (id == null || id <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid Room ID.')),
      );
      return;
    }

    setState(() => _busy = true);
    try {
      final result = await Supabase.instance.client.rpc(
        'search_room_by_number_v2',
        params: {'p_number': id},
      );

      if (!mounted || _cancelled) return;

      final rows = (result as List)
          .map((e) => widget.normalizeRoom(Map<String, dynamic>.from(e as Map)))
          .toList();

      if (rows.isEmpty) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Room not found.')),
        );
        return;
      }

      Navigator.of(context).pop(rows.first);
    } catch (error) {
      if (!mounted || _cancelled) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not search Room: $error')),
      );
    }
  }

  void _cancel() {
    _cancelled = true;
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Find Room'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        maxLength: 10,
        decoration: const InputDecoration(
          labelText: 'Room ID',
          hintText: 'Enter numeric Room ID',
          prefixIcon: Icon(Icons.tag),
        ),
        onSubmitted: (_) {
          if (!_busy) _search();
        },
      ),
      actions: [
        TextButton(
          // Cancellation must remain available while the network request runs.
          onPressed: _cancel,
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _search,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Search'),
        ),
      ],
    );
  }
}

class RoomHubPage extends StatefulWidget {
  final bool embedded;
  const RoomHubPage({super.key, this.embedded = false});
  @override
  State<RoomHubPage> createState() => _RoomHubPageState();
}

class _RoomHubPageState extends State<RoomHubPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final Map<String, Future<List<Map<String, dynamic>>>> _futures = {};
  Future<List<Map<String, dynamic>>>? _favoritesFuture;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this, initialIndex: 1);
    _tabs.addListener(() { if (mounted) setState(() {}); });
  }

  @override
  void dispose() { _tabs.dispose(); super.dispose(); }

  Map<String, dynamic> _normalizeRoom(Map<String, dynamic> row) => {
    // Support the current v2 RPC response as well as legacy RPC field names.
    'room_id': row['id'] ?? row['room_id'],
    'room_number': row['room_number'] ?? row['number'],
    'room_name': row['name'] ?? row['title'] ?? row['room_name'],
    'owner_uid': row['owner_uid'] ?? row['owner_id'],
    'owner_name': row['owner_name'] ?? 'User',
    'profile_url': row['avatar'] ?? row['profile_url'] ?? '',
    'has_password': row['private_room'] ?? row['has_password'] ?? false,
    'member_count': row['members'] ?? row['member_count'] ?? 0,
  };

  Future<List<Map<String, dynamic>>> _rooms(String kind) async {
    if (_futures.containsKey(kind)) return _futures[kind]!;
    final future = Supabase.instance.client.rpc('list_rooms_v2', params: {'p_kind': kind})
        .then((result) => (result as List).map((e) => _normalizeRoom(Map<String, dynamic>.from(e as Map))).toList());
    _futures[kind] = future;
    return future;
  }

  Future<void> _refresh() async { _futures.clear(); _favoritesFuture = null; if (mounted) setState(() {}); }

  Future<List<Map<String, dynamic>>> _favoriteRooms() {
    return _favoritesFuture ??= Supabase.instance.client.rpc('list_favorite_rooms').then(
      (result) => (result as List).map((e) => _normalizeRoom(Map<String, dynamic>.from(e as Map))).toList(),
    );
  }

  Future<void> _searchRoom() async {
    final room = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _FindRoomDialog(normalizeRoom: _normalizeRoom),
    );

    if (room != null && mounted) {
      await _enterRoom(room);
    }
  }

  String _generateRoomName() {
    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final random = Random();
    return List.generate(6, (_) => letters[random.nextInt(letters.length)]).join();
  }

  Future<void> _createRoom() async {
    final created = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CreateRoomDialog(generateRoomName: _generateRoomName),
    );

    if (created != null && mounted) {
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Room created • ID #${created['room_number']}')),
        );
      }
    }
  }

  Future<void> _enterRoom(Map<String, dynamic> room) async {
    final roomId = room['room_id']?.toString();
    if (roomId == null || roomId.isEmpty) return;

    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    final ownerUid = room['owner_uid']?.toString();
    final isOwner = currentUid != null && ownerUid != null && currentUid == ownerUid;

    String password = '';
    final hasPassword = room['has_password'] == true;

    // Room owner can always enter their own private room without a password.
    if (hasPassword && !isOwner) {
      final entered = await showDialog<String>(
        context: context,
        builder: (_) => const _RoomPasswordDialog(),
      );
      if (entered == null) return;
      password = entered;
    }

    try {
      final result = await Supabase.instance.client.rpc(
        'enter_room',
        params: {
          'p_room_id': roomId,
          'p_password': password.isEmpty ? null : password,
        },
      );
      final row = Map<String, dynamic>.from((result as List).first as Map);
      if (!mounted) return;

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RoomChatPage(
            roomId: row['room_id'] as String,
            roomNumber: (row['room_number'] as num).toInt(),
            roomName: row['room_name'] as String,
            ownerUid: row['owner_uid'] as String,
            profileUrl: row['profile_url']?.toString() ?? '',
            hasPassword: row['has_password'] == true,
            memberCount: (row['member_count'] as num?)?.toInt() ?? 0,
          ),
        ),
      );
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.toString().contains('WRONG_PASSWORD')
                  ? 'Wrong password.'
                  : 'Could not enter Room.',
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Widget _roomList(String kind) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _rooms(kind),
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return Center(child: const Text('Rooms couldn’t be loaded. Check your connection and try again.'));
      }

      final rooms = snapshot.data ?? [];
      if (kind != 'my') {
        if (rooms.isEmpty) return const Center(child: Text('No Rooms available.'));
        return ListView.separated(
          itemCount: rooms.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) => _roomTile(rooms[i]),
        );
      }

      return FutureBuilder<List<Map<String, dynamic>>>(
        future: _favoriteRooms(),
        builder: (context, favSnapshot) {
          final favorites = favSnapshot.data ?? [];
          if (rooms.isEmpty && favorites.isEmpty) {
            return Center(
              child: FilledButton.icon(
                onPressed: _createRoom,
                icon: const Icon(Icons.add),
                label: const Text('Create Room'),
              ),
            );
          }

          return ListView(
            padding: EdgeInsets.zero,
            children: [
              if (rooms.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Text('My Room', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                ),
                _roomTile(rooms.first),
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 12, 12, 4),
                  child: Text('Favourite', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                ),
              ] else
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Text('Favourite', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                ),
              if (favSnapshot.connectionState == ConnectionState.waiting)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (favorites.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: Text('No favourite Rooms yet.')),
                )
              else
                ...favorites.map(_roomTile),
            ],
          );
        },
      );
    },
  );

  Widget _roomTile(Map<String, dynamic> room) {
    final url = room['profile_url']?.toString() ?? '';
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      onTap: () => _enterRoom(room),
      leading: CircleAvatar(
        radius: 25,
        backgroundColor: AppColors.border,
        backgroundImage: url.isNotEmpty ? CachedNetworkImageProvider(url) : null,
        child: url.isEmpty ? const Icon(Icons.forum_outlined) : null,
      ),
      title: Text(room['room_name']?.toString() ?? 'Room', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text('#${room['room_number']}  •  ${room['owner_name']}'),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(room['has_password'] == true ? Icons.lock_outline : Icons.public, size: 18),
          const SizedBox(height: 3),
          Text('${room['member_count'] ?? 0}'),
        ],
      ),
    );
  }

  Widget _roomBody() {
    const labels = ['My Room', 'Public Room', 'Private Room'];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: AppRadius.pillRadius,
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: List.generate(3, (index) {
                final selected = _tabs.index == index;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => _tabs.animateTo(index, duration: const Duration(milliseconds: 120)),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: selected ? AppColors.accent : AppColors.transparent,
                        borderRadius: AppRadius.pillRadius,
                      ),
                      child: Text(
                        labels[index],
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: selected
                              ? AppColors.textOnAccent
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _roomList('my'),
              _roomList('public'),
              _roomList('private'),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 4), child: Row(children: [const Expanded(child: Text('Rooms', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800))), IconButton(onPressed: _searchRoom, icon: const Icon(Icons.search), tooltip: 'Search Room by ID'), IconButton(onPressed: _createRoom, icon: const Icon(Icons.add_circle_outline), tooltip: 'Create Room')])),
      Expanded(child: _roomBody()),
    ]);
    return Scaffold(appBar: AppBar(title: const Text('Rooms'), actions: [IconButton(onPressed: _searchRoom, icon: const Icon(Icons.search), tooltip: 'Search Room by ID'), IconButton(onPressed: _createRoom, icon: const Icon(Icons.add_circle_outline), tooltip: 'Create Room')]), body: _roomBody());
  }
}
