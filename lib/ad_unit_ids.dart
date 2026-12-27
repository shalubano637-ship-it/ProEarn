import 'package:flutter/foundation.dart';

/// AdMob unit IDs for ProSN.
///
/// Non-release builds use Google's sample test IDs so development/testing
/// never generates traffic against production ad units. Release builds use
/// the live ProSN AdMob units.
class AdUnitIds {
  AdUnitIds._();

  static const String banner = kReleaseMode
      ? 'ca-app-pub-2674268972918169/1069175985'
      : 'ca-app-pub-3940256099942544/6300978111';

  static const String native = kReleaseMode
      ? 'ca-app-pub-2674268972918169/7443012643'
      : 'ca-app-pub-3940256099942544/2247696110';

  static const String rewarded = kReleaseMode
      ? 'ca-app-pub-2674268972918169/2685152160'
      : 'ca-app-pub-3940256099942544/5224354917';
}
