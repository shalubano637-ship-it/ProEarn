import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AdminCrashlyticsPage extends StatefulWidget {
  const AdminCrashlyticsPage({super.key});

  @override
  State<AdminCrashlyticsPage> createState() => _AdminCrashlyticsPageState();
}

class _AdminCrashlyticsPageState extends State<AdminCrashlyticsPage> {
  List<Map<String, dynamic>> _events = [];
  final Set<String> _selected = {};
  final TextEditingController _searchController = TextEditingController();
  bool _loading = true;
  bool _syncing = false;
  String? _error;
  String? _syncWarning;
  String _filter = 'ALL';
  String _search = '';
  String? _lastSyncedAt;

  @override
  void initState() {
    super.initState();
    _load(sync: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _invoke(String action, {List<String>? ids}) async {
    final response = await Supabase.instance.client.functions.invoke(
      'admin-crashlytics',
      body: {'action': action, if (ids != null) 'eventIds': ids},
    );
    final data = response.data;
    if (response.status < 200 || response.status >= 300) {
      final message = data is Map ? data['error']?.toString() : null;
      throw StateError(message ?? 'Crashlytics request failed.');
    }
    if (data is! Map || data['success'] != true) {
      throw StateError(data is Map ? (data['error']?.toString() ?? 'Invalid response.') : 'Invalid response.');
    }
    return Map<String, dynamic>.from(data);
  }

  Future<void> _load({bool sync = false}) async {
    if (!mounted) return;
    setState(() {
      _loading = _events.isEmpty;
      _syncing = sync;
      _syncWarning = null;
      if (!sync) _error = null;
    });

    try {
      Map<String, dynamic> data;
      if (sync) {
        try {
          data = await _invoke('sync');
        } catch (error) {
          _syncWarning = error.toString().replaceFirst('Bad state: ', '');
          data = await _invoke('list');
        }
      } else {
        data = await _invoke('list');
      }
      final rows = (data['events'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      if (!mounted) return;
      setState(() {
        _events = rows;
        _lastSyncedAt = data['lastSyncedAt']?.toString();
        _error = null;
        _loading = false;
        _syncing = false;
        _selected.removeWhere((id) => !_events.any((event) => event['event_id'] == id));
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Bad state: ', '');
        _loading = false;
        _syncing = false;
      });
    }
  }

  String _type(Map<String, dynamic> event) {
    switch ((event['event_type'] ?? '').toString().toUpperCase()) {
      case 'FATAL': return 'CRASH';
      case 'ANR': return 'ANR';
      case 'NON_FATAL': return 'NON-FATAL';
      default: return (event['event_type'] ?? 'OTHER').toString().toUpperCase();
    }
  }

  int _count(String type) => _events.where(
    (event) => (event['event_type'] ?? '').toString().toUpperCase() == type,
  ).length;

  String _date(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    return date == null ? 'Unknown time' : date.toLocal().toString().substring(0, 16);
  }

  String _copyText(Map<String, dynamic> event) {
    return [
      'ProSN Crashlytics Event',
      'Type: ' + _type(event),
      'Title: ' + (event['title']?.toString() ?? ''),
      'Message: ' + (event['message']?.toString() ?? ''),
      'Issue ID: ' + (event['issue_id']?.toString() ?? ''),
      'Event ID: ' + (event['event_id']?.toString() ?? ''),
      'Time: ' + _date(event['event_timestamp']),
      'App version: ' + (event['app_version']?.toString() ?? '') + ' (' + (event['build_version']?.toString() ?? '') + ')',
      'Device: ' + (event['device_manufacturer']?.toString() ?? '') + ' ' + (event['device_model']?.toString() ?? ''),
      'Android: ' + (event['os_version']?.toString() ?? ''),
      'Process: ' + (event['process_state']?.toString() ?? ''),
      '',
      'Stack trace / Crashlytics details:',
      event['stack_trace']?.toString() ?? '',
    ].join('\n');
  }

  Future<void> _copySelected() async {
    final selected = _filtered.where((event) => _selected.contains(event['event_id']?.toString())).toList();
    if (selected.isEmpty) return;
    await Clipboard.setData(ClipboardData(
      text: selected.map(_copyText).join('\n\n' + '================================================' + '\n\n'),
    ));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(selected.length.toString() + ' event(s) copied.')),
      );
    }
  }

  Future<void> _deleteSelected() async {
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete ' + ids.length.toString() + ' selected event(s)?'),
        content: const Text(
          'This removes selected entries from the ProSN Admin crash list and keeps them hidden after future syncs. It does not delete original Firebase Crashlytics or BigQuery records.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Delete from Admin'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loading = true);
    try {
      Map<String, dynamic> result = {};
      // The Edge Function accepts batches of up to 200 IDs. Chunk Select All
      // so even a large selection can be removed without a request-size error.
      for (var offset = 0; offset < ids.length; offset += 200) {
        final batch = ids.skip(offset).take(200).toList();
        result = await _invoke('delete', ids: batch);
      }
      final rows = (result['events'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      if (!mounted) return;
      setState(() {
        _events = rows;
        _selected.clear();
        _loading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text((result['deleted'] ?? ids.length).toString() + ' event(s) removed from Admin list.')),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete selected events: ' + error.toString())),
      );
    }
  }

  Future<void> _showDetails(Map<String, dynamic> event) async {
    final text = _copyText(event);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(event['title']?.toString().isNotEmpty == true ? event['title'].toString() : _type(event)),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(child: SelectableText(text)),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (dialogContext.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Event details copied.')));
              }
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copy'),
          ),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> get _filtered {
    final query = _search.trim().toLowerCase();
    return _events.where((event) {
      final type = (event['event_type'] ?? '').toString().toUpperCase();
      final matchType = _filter == 'ALL' ||
          (_filter == 'CRASHES' && type == 'FATAL') ||
          (_filter == 'ANRS' && type == 'ANR') ||
          (_filter == 'NON_FATALS' && type == 'NON_FATAL') ||
          (_filter == 'OTHER' && !['FATAL', 'ANR', 'NON_FATAL'].contains(type));
      if (!matchType) return false;
      if (query.isEmpty) return true;
      final text = [
        event['title'], event['message'], event['issue_id'], event['app_version'],
        event['build_version'], event['device_model'], event['device_manufacturer'],
        event['os_version'], event['event_type'],
      ].map((value) => value?.toString() ?? '').join(' ').toLowerCase();
      return text.contains(query);
    }).toList();
  }

  Widget _summaryCard(String label, int value, IconData icon) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 19),
              const SizedBox(height: 7),
              Text(value.toString(), style: Theme.of(context).textTheme.titleLarge),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
      ),
    );
  }

  Widget _setupHelp() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(children: [
              Icon(Icons.info_outline),
              SizedBox(width: 8),
              Expanded(child: Text('One-time Crashlytics connection setup')),
            ]),
            const SizedBox(height: 10),
            const Text(
              'Link Crashlytics to BigQuery once:\n\n'
              '1. Firebase Console → Project settings → Integrations → BigQuery → Link.\n'
              '2. Enable Crashlytics export for com.prosn.app (Android).\n'
              '3. Give the Firebase service account used by ProSN Edge Functions the BigQuery Job User and BigQuery Data Viewer roles.\n'
              '4. Use dataset firebase_crashlytics and table com_prosn_app_ANDROID.\n\n'
              'After setup, press Sync to import crashes, ANRs and non-fatal events here.',
            ),
            const SizedBox(height: 8),
            Text(
              'The initial export can take up to 48 hours. Near-real-time streaming is optional and requires the Firebase project on the Blaze plan.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    final selectedVisible = filtered.where((event) => _selected.contains(event['event_id']?.toString())).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Crash & Stability'),
        actions: [
          if (_selected.isNotEmpty)
            IconButton(tooltip: 'Copy selected', onPressed: _copySelected, icon: const Icon(Icons.copy_all_outlined)),
          if (_selected.isNotEmpty)
            IconButton(tooltip: 'Delete selected from Admin', onPressed: _loading ? null : _deleteSelected, icon: const Icon(Icons.delete_outline)),
          IconButton(
            tooltip: 'Sync Crashlytics',
            onPressed: _syncing || _loading ? null : () => _load(sync: true),
            icon: _syncing
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync),
          ),
        ],
      ),
      body: _loading && _events.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => _load(sync: true),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  Row(children: [
                    _summaryCard('Crashes', _count('FATAL'), Icons.error_outline),
                    _summaryCard('ANRs', _count('ANR'), Icons.hourglass_bottom),
                    _summaryCard('Non-fatals', _count('NON_FATAL'), Icons.warning_amber_outlined),
                  ]),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Text(
                      _lastSyncedAt == null ? 'Not synced yet' : 'Last synced: ' + _date(_lastSyncedAt),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (_syncWarning != null)
                    Card(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: Padding(padding: const EdgeInsets.all(12), child: Text('Sync warning: ' + _syncWarning!)),
                    ),
                  if (_error != null)
                    Card(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
                    ),
                  if (_events.isEmpty) _setupHelp(),
                  TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() => _search = value),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Search error, message, version, device or issue ID',
                      suffixIcon: _search.isEmpty ? null : IconButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _search = '');
                        },
                        icon: const Icon(Icons.clear),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (final option in const [
                        ['ALL', 'All'], ['CRASHES', 'Crashes'], ['ANRS', 'ANRs'],
                        ['NON_FATALS', 'Non-fatals'], ['OTHER', 'Other'],
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: ChoiceChip(
                            label: Text(option[1]),
                            selected: _filter == option[0],
                            onSelected: (_) => setState(() => _filter = option[0]),
                          ),
                        ),
                    ]),
                  ),
                  if (filtered.isNotEmpty)
                    Row(children: [
                      Checkbox(
                        value: selectedVisible == filtered.length,
                        tristate: selectedVisible > 0 && selectedVisible < filtered.length,
                        onChanged: (value) => setState(() {
                          if (value == true) {
                            _selected.addAll(filtered.map((event) => event['event_id'].toString()));
                          } else {
                            _selected.removeAll(filtered.map((event) => event['event_id'].toString()));
                          }
                        }),
                      ),
                      Text('Select all shown (' + filtered.length.toString() + ')'),
                      const Spacer(),
                      if (_selected.isNotEmpty) Text(_selected.length.toString() + ' selected'),
                    ]),
                  if (!_loading && filtered.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: Center(child: Text('No matching crash events.')),
                    ),
                  for (final event in filtered)
                    Card(
                      child: ListTile(
                        leading: Checkbox(
                          value: _selected.contains(event['event_id']?.toString()),
                          onChanged: (value) => setState(() {
                            final id = event['event_id'].toString();
                            if (value == true) {
                              _selected.add(id);
                            } else {
                              _selected.remove(id);
                            }
                          }),
                        ),
                        title: Text(
                          event['title']?.toString().isNotEmpty == true ? event['title'].toString() : _type(event),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            _type(event) + ' • ' + (event['app_version']?.toString() ?? '-') +
                            ' (' + (event['build_version']?.toString() ?? '-') + ')\n' +
                            (event['device_model']?.toString() ?? event['device_manufacturer']?.toString() ?? '-') +
                            ' • ' + _date(event['event_timestamp']) + '\n' +
                            (event['message']?.toString() ?? ''),
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        trailing: IconButton(
                          tooltip: 'Copy event',
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: _copyText(event)));
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Event copied.')));
                            }
                          },
                          icon: const Icon(Icons.copy_outlined),
                        ),
                        onTap: () => _showDetails(event),
                      ),
                    ),
                  if (_events.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'Showing ' + filtered.length.toString() + ' of ' + _events.length.toString() +
                        ' cached events. Sync imports up to 2,000 events from the last 365 days.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
