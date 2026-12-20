/// What the ads tell the game.
library;

import 'package:just_game_engine/just_game_engine.dart';
import 'ad_types.dart';

/// Distinguishes ad formats in events.
enum AdType {
  /// A banner, shown in the widget tree.
  banner,

  /// A full-screen ad between levels or screens.
  interstitial,

  /// A full-screen ad that grants a reward.
  rewarded,

  /// A full-screen ad shown as the app opens or returns.
  appOpen,
}

/// Fired when an ad has finished loading.
final class AdLoadedEvent extends GameEvent {
  /// The event for an ad of [adType].
  AdLoadedEvent({required this.adType});

  /// The ad's format.
  final AdType adType;
}

/// Fired when an ad fails to load.
final class AdFailedToLoadEvent extends GameEvent {
  /// The event for an ad of [adType], which failed with [error].
  AdFailedToLoadEvent({required this.adType, required this.error});

  /// The ad's format.
  final AdType adType;

  /// What the provider said went wrong.
  final String error;
}

/// Fired when an ad is displayed to the user.
final class AdShownEvent extends GameEvent {
  /// The event for an ad of [adType].
  AdShownEvent({required this.adType});

  /// The ad's format.
  final AdType adType;
}

/// Fired when an ad overlay is dismissed by the user.
final class AdDismissedEvent extends GameEvent {
  /// The event for an ad of [adType].
  AdDismissedEvent({required this.adType});

  /// The ad's format.
  final AdType adType;
}

/// Fired when a rewarded ad grants its reward.
final class AdRewardedEvent extends GameEvent {
  /// The event for [reward].
  AdRewardedEvent({required this.reward});

  /// What the ad granted.
  final JustRewardItem reward;
}

/// Fired when the UMP consent status changes.
final class AdConsentStatusChangedEvent extends GameEvent {
  /// The event for the new [status].
  AdConsentStatusChangedEvent({required this.status});

  /// The consent status now.
  final ConsentStatus status;
}
