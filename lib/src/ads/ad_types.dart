/// What ads are made from: sizes, configurations, rewards and consent.
library;

import 'package:flutter/widgets.dart';

/// Named ad size constants that mirror google_mobile_ads without importing it.
///
/// Two sizes are equal when their width and height are.
final class JustAdSize {
  /// A size of [width] by [height] logical pixels.
  const JustAdSize({required this.width, required this.height});

  /// The width, in logical pixels; -1 for [adaptive].
  final int width;

  /// The height, in logical pixels; -1 for [adaptive].
  final int height;

  /// The standard banner, 320 by 50.
  static const JustAdSize banner = JustAdSize(width: 320, height: 50);

  /// The large banner, 320 by 100.
  static const JustAdSize largeBanner = JustAdSize(width: 320, height: 100);

  /// The medium rectangle, 300 by 250.
  static const JustAdSize mediumRectangle = JustAdSize(width: 300, height: 250);

  /// The leaderboard banner, 728 by 90 (tablets).
  static const JustAdSize leaderboard = JustAdSize(width: 728, height: 90);

  /// The full banner, 468 by 60 (tablets).
  static const JustAdSize fullBanner = JustAdSize(width: 468, height: 60);

  /// Use this to request an anchored adaptive banner (fills screen width).
  static const JustAdSize adaptive = JustAdSize(width: -1, height: -1);

  /// Whether this is [adaptive].
  bool get isAdaptive => width == -1 && height == -1;

  @override
  bool operator ==(Object other) =>
      other is JustAdSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => isAdaptive ? 'adaptive' : '${width}x$height';
}

/// Configuration for creating a banner ad.
final class BannerAdConfig {
  /// A banner from the ad unit [adUnitId], of [size].
  const BannerAdConfig({
    required this.adUnitId,
    this.size = JustAdSize.adaptive,
  });

  /// The ad network's id for the ad unit to show.
  final String adUnitId;

  /// The banner's size.
  final JustAdSize size;
}

/// A loaded, renderable banner ad handle.
///
/// Embed [widget] in your widget tree. Call [dispose] when removing the banner.
final class BannerAdInstance {
  /// A banner shown by [widget], let go of by [dispose].
  const BannerAdInstance({
    required this.widget,
    required this.dispose,
    this.actualSize,
  });

  /// The banner, to put in the widget tree.
  final Widget widget;

  /// Lets go of the banner; call it when the banner leaves the tree.
  final VoidCallback dispose;

  /// The size the banner loaded at, when the provider knows it.
  final JustAdSize? actualSize;
}

/// A reward item granted after a completed rewarded ad view.
final class JustRewardItem {
  /// [amount] of [type].
  const JustRewardItem({required this.type, required this.amount});

  /// What is granted, as the ad unit names it (`'coins'`).
  final String type;

  /// How much of it.
  final int amount;
}

/// What showing a rewarded ad did (`AdsProvider.showRewardedAd`): whether
/// it was [shown], and the reward it granted — null when it was not shown,
/// or the player closed it before the reward.
typedef RewardedAdResult = ({bool shown, JustRewardItem? reward});

/// GDPR/UMP consent status.
enum ConsentStatus {
  /// The player has consented.
  obtained,

  /// No consent is needed where the player is.
  notRequired,

  /// The player has refused.
  denied,

  /// Not known yet.
  unknown,
}

/// Configuration for the UMP consent flow passed to `AdsProvider.initialize`.
final class ConsentConfig {
  /// The consent flow's settings; all off by default.
  const ConsentConfig({
    this.testMode = false,
    this.debugGeography = false,
    this.testDeviceHashedIds = const [],
  });

  /// Whether to show test ads and the test consent form.
  final bool testMode;

  /// Force UMP to behave as if the device is in a GDPR geography (test only).
  final bool debugGeography;

  /// The hashed ids of the devices that get test ads and forms.
  final List<String> testDeviceHashedIds;
}
