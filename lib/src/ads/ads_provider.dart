/// How ads reach an ad network.
library;

import 'ad_types.dart';

/// An ad network, as `AdsManager` reaches it.
///
/// Implement this in a platform-specific package (e.g. `just_ads`) and
/// register an instance with `AdsManager.registerProvider`. The manager
/// reports, never throws, what its methods throw.
abstract class AdsProvider {
  /// Runs the consent flow, with [consent]'s settings, then starts the ad
  /// SDK: when the game calls `AdsManager.initialize`.
  Future<void> initialize({ConsentConfig? consent});

  /// Loads a banner; null when none could be.
  Future<BannerAdInstance?> createBannerAd(BannerAdConfig config);

  /// Loads an interstitial ad from [adUnitId], to show later.
  Future<void> preloadInterstitialAd(String adUnitId);

  /// Shows the loaded interstitial ad; returns whether it was shown.
  Future<bool> showInterstitialAd();

  /// Whether an interstitial ad is loaded.
  bool get isInterstitialAdReady;

  /// Loads a rewarded ad from [adUnitId], to show later.
  Future<void> preloadRewardedAd(String adUnitId);

  /// Shows the loaded rewarded ad: whether it was shown, and the reward it
  /// granted, if the player watched to the end.
  Future<RewardedAdResult> showRewardedAd();

  /// Whether a rewarded ad is loaded.
  bool get isRewardedAdReady;

  /// Loads an app-open ad from [adUnitId], to show later.
  Future<void> preloadAppOpenAd(String adUnitId);

  /// Shows the loaded app-open ad; returns whether it was shown.
  Future<bool> showAppOpenAd();

  /// Whether an app-open ad is loaded.
  bool get isAppOpenAdReady;

  /// Lets go of the ad SDK: when the manager stops, or when another
  /// provider replaces this one. The manager's stop waits for it.
  Future<void> dispose();
}

/// Default no-op provider — all methods silently succeed, no ads are shown.
///
/// Active by default on all platforms until `AdsManager.registerProvider`
/// is called.
class NoOpAdsProvider implements AdsProvider {
  @override
  Future<void> initialize({ConsentConfig? consent}) async {}

  @override
  Future<BannerAdInstance?> createBannerAd(BannerAdConfig config) async => null;

  @override
  Future<void> preloadInterstitialAd(String adUnitId) async {}

  @override
  Future<bool> showInterstitialAd() async => false;

  @override
  bool get isInterstitialAdReady => false;

  @override
  Future<void> preloadRewardedAd(String adUnitId) async {}

  @override
  Future<RewardedAdResult> showRewardedAd() async =>
      (shown: false, reward: null);

  @override
  bool get isRewardedAdReady => false;

  @override
  Future<void> preloadAppOpenAd(String adUnitId) async {}

  @override
  Future<bool> showAppOpenAd() async => false;

  @override
  bool get isAppOpenAdReady => false;

  @override
  Future<void> dispose() async {}
}
