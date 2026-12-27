import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models.dart';
import '../theme/theme.dart';
import 'coin_icon.dart';

/// Single source and visual style for the user's wallet balance across the app.
class WalletCoinBalance extends StatefulWidget {
  const WalletCoinBalance({super.key, this.onTap, this.compact = false});
  final VoidCallback? onTap;
  final bool compact;

  @override
  State<WalletCoinBalance> createState() => _WalletCoinBalanceState();
}

class _WalletCoinBalanceState extends State<WalletCoinBalance> {
  Stream<List<Map<String, dynamic>>>? _coinStream;

  @override
  void initState() {
    super.initState();
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      _coinStream = Supabase.instance.client
          .from(kUsersCollection)
          .stream(primaryKey: ['uid'])
          .eq('uid', user.uid);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_coinStream == null) return const SizedBox.shrink();

    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _coinStream,
      builder: (context, snapshot) {
        final raw = snapshot.data != null && snapshot.data!.isNotEmpty
            ? snapshot.data!.first['mainCoins']
            : 0;
        final coins = raw is num ? raw.floor().clamp(0, 99999) : 0;
        final coinLabel = coins >= 99999
            ? '99,999+'
            : coins.toString().replaceAllMapped(
                RegExp(r'\\B(?=(\\d{3})+(?!\\d))'),
                (match) => ',',
              );
        final colors = Theme.of(context).colorScheme;

        return InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: widget.compact ? 5 : 7, vertical: 4),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: widget.compact ? MainAxisSize.max : MainAxisSize.min,
              children: [
                Container(
                  width: widget.compact ? 20 : 24,
                  height: widget.compact ? 20 : 24,
                  decoration: BoxDecoration(
                    color: AppColors.accent.withOpacity(.16),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: CoinIcon(size: widget.compact ? 14 : 16),
                ),
                SizedBox(width: widget.compact ? 3 : 4),
                if (widget.compact)
                  Flexible(
                    child: Text(
                      coinLabel,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: colors.onSurface,
                      ),
                    ),
                  )
                else
                  Text(
                    coinLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: colors.onSurface,
                    ),
                  ),
                if (!widget.compact) ...[
                  const SizedBox(width: 2),
                  Icon(Icons.add_circle_outline, size: 15, color: colors.onSurface),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
