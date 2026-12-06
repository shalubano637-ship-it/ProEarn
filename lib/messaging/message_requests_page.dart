import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/theme.dart';
import '../service.dart';
import 'chat_page.dart';

class MessageRequestsPage extends StatefulWidget {
  const MessageRequestsPage({super.key});

  @override
  State<MessageRequestsPage> createState() => _MessageRequestsPageState();
}

class _MessageRequestsPageState extends State<MessageRequestsPage> {
  late Future<List<Map<String, dynamic>>> _future;
  final Set<String> _busyRequestIds = <String>{};

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await Supabase.instance.client.rpc('get_pending_message_requests');
    return List<Map<String, dynamic>>.from(rows as List);
  }

  void _refresh() {
    if (!mounted) return;
    final nextFuture = _load();
    setState(() {
      _future = nextFuture;
    });
  }

  Future<void> _accept(Map<String, dynamic> request) async {
    final requestId = request['id']?.toString() ?? '';
    if (requestId.isEmpty || _busyRequestIds.contains(requestId)) return;

    setState(() => _busyRequestIds.add(requestId));
    try {
      await Supabase.instance.client.rpc('accept_message_request', params: {
        'p_request_id': requestId,
      });
      if (!mounted) return;

      setState(() => _busyRequestIds.remove(requestId));
      _refresh();

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatPage(
            otherUid: request['senderId'] as String,
            otherUserName: request['senderUserName']?.toString() ?? 'User',
          ),
        ),
      );
      _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not accept request.'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busyRequestIds.remove(requestId));
    }
  }

  Future<void> _reject(Map<String, dynamic> request) async {
    final requestId = request['id']?.toString() ?? '';
    if (requestId.isEmpty || _busyRequestIds.contains(requestId)) return;

    setState(() => _busyRequestIds.add(requestId));
    try {
      await Supabase.instance.client.rpc('reject_message_request', params: {
        'p_request_id': requestId,
      });
      _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not reject request.'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busyRequestIds.remove(requestId));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Message Requests')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Could not load requests.'));
          }
          final requests = snapshot.data ?? [];
          if (requests.isEmpty) {
            return const Center(
              child: Text('No message requests.', style: TextStyle(color: AppColors.textTertiary)),
            );
          }

          return ListView.separated(
            itemCount: requests.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final r = requests[index];
              final name = r['senderUserName']?.toString() ?? 'User';
              final profile = r['senderProfileUrl']?.toString() ?? '';
              final requestId = r['id']?.toString() ?? '';
              final busy = _busyRequestIds.contains(requestId);
              return ListTile(
                leading: CircleAvatar(
                  backgroundImage: profile.isNotEmpty ? NetworkImage(profile) : null,
                  child: profile.isEmpty ? const Icon(Icons.person) : null,
                ),
                title: Text(name),
                subtitle: const Text('Wants to message you'),
                onTap: busy ? null : () => _accept(r),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: 'Reject',
                      icon: const Icon(Icons.close, color: AppColors.error),
                      onPressed: busy ? null : () => _reject(r),
                    ),
                    IconButton(
                      tooltip: 'Accept',
                      icon: const Icon(Icons.check, color: AppColors.success),
                      onPressed: busy ? null : () => _accept(r),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
