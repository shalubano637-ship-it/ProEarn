import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/theme.dart';

class DailyTasksSection extends StatefulWidget {
  const DailyTasksSection({super.key});

  @override
  State<DailyTasksSection> createState() => _DailyTasksSectionState();
}

class _DailyTasksSectionState extends State<DailyTasksSection> {
  List<Map<String, dynamic>> _tasks = const [];
  bool _isLoading = true;
  String? _loadError;
  String? _claimingTaskKey;

  static const Map<String, String> _titles = {
    'upload_post': 'Upload a post',
    'open_chest_3': 'Open chest x3',
    'send_gift': 'Send a random gift',
    'like_post': 'Like a post',
    'comment_post': 'Comment on a post',
  };

  static const Map<String, IconData> _icons = {
    'upload_post': Icons.add_photo_alternate_outlined,
    'open_chest_3': Icons.card_giftcard_outlined,
    'send_gift': Icons.redeem_outlined,
    'like_post': Icons.favorite_border,
    'comment_post': Icons.mode_comment_outlined,
  };

  @override
  void initState() {
    super.initState();
    _loadTasks();
  }

  Future<void> _loadTasks({bool showLoader = true}) async {
    if (showLoader && mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }

    try {
      final result = await Supabase.instance.client.rpc('get_daily_tasks_status');
      final data = Map<String, dynamic>.from(result as Map);
      final rawTasks = data['tasks'];
      final loaded = rawTasks is List
          ? rawTasks
              .whereType<Map>()
              .map((task) => Map<String, dynamic>.from(task))
              .toList()
          : <Map<String, dynamic>>[];

      if (!mounted) return;
      setState(() {
        _tasks = loaded;
        _isLoading = false;
        _loadError = null;
      });
    } catch (error) {
      debugPrint('Daily tasks load failed: $error');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = 'Could not load tasks. Check your connection and retry.';
      });
    }
  }

  Future<void> _claimTask(Map<String, dynamic> task) async {
    final taskKey = task['key']?.toString();
    if (taskKey == null || taskKey.isEmpty || _claimingTaskKey != null) return;

    setState(() => _claimingTaskKey = taskKey);
    try {
      final result = await Supabase.instance.client.rpc(
        'claim_daily_task_reward',
        params: {'p_task_key': taskKey},
      );
      final data = result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{};
      final giftName = data['giftName']?.toString();
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            giftName != null && giftName.isNotEmpty
                ? 'Reward claimed! You got $giftName. Check your Bag. 🎁'
                : 'Reward claimed! Check your Bag. 🎁',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
      await _loadTasks(showLoader: false);
    } catch (error) {
      debugPrint('Daily task claim failed: $error');
      if (!mounted) return;
      final message = error.toString().toLowerCase().contains('already claimed')
          ? 'You have already claimed this task reward.'
          : 'Could not claim the reward. Please try again.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppColors.error),
      );
      await _loadTasks(showLoader: false);
    } finally {
      if (mounted) setState(() => _claimingTaskKey = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Daily Tasks',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              tooltip: 'Refresh tasks',
              onPressed: _isLoading || _claimingTaskKey != null ? null : _loadTasks,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Complete tasks and claim a random small gift. Tasks reset every day.',
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        if (_isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_loadError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                Expanded(child: Text(_loadError!, style: const TextStyle(color: AppColors.error))),
                TextButton(onPressed: _loadTasks, child: const Text('Retry')),
              ],
            ),
          )
        else
          ..._tasks.map(_buildTaskCard),
      ],
    );
  }

  Widget _buildTaskCard(Map<String, dynamic> task) {
    final key = task['key']?.toString() ?? '';
    final title = _titles[key] ?? task['title']?.toString() ?? 'Daily task';
    final goal = (task['goal'] as num?)?.toInt() ?? 1;
    final progress = ((task['progress'] as num?)?.toInt() ?? 0).clamp(0, goal);
    final isClaimed = task['claimed'] == true;
    final isComplete = progress >= goal;
    final isClaiming = _claimingTaskKey == key;
    final progressValue = goal <= 0 ? 0.0 : progress / goal;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isClaimed
              ? AppColors.accent.withOpacity(0.35)
              : Theme.of(context).colorScheme.outlineVariant.withOpacity(0.55),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.accent.withOpacity(0.13),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(_icons[key] ?? Icons.task_alt, color: AppColors.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: LinearProgressIndicator(
                    value: progressValue,
                    minHeight: 5,
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    valueColor: const AlwaysStoppedAnimation<Color>(AppColors.accent),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  isClaimed ? 'Reward claimed' : '$progress / $goal completed',
                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (isClaimed)
            const Icon(Icons.check_circle, color: AppColors.accent, size: 24)
          else if (isComplete)
            SizedBox(
              height: 34,
              child: ElevatedButton(
                onPressed: isClaiming || _claimingTaskKey != null ? null : () => _claimTask(task),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.textOnAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 34),
                ),
                child: isClaiming
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.textOnAccent,
                        ),
                      )
                    : const Text('Claim', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              ),
            )
          else
            Text(
              'In progress',
              style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}
