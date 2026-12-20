/// The ads service.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'ad_events.dart';
import 'ad_types.dart';
import 'ads_provider.dart';

/// Engine-level façade for the ads subsystem.
///
/// An [EngineService]: add it to the engine, then reach it as `engine.ads`.
/// Delegates all ad operations to the registered [AdsProvider] (default:
/// [NoOpAdsProvider]). Starting the service only connects it to the engine;
/// the ad SDK is initialized when you call [initialize].
///
/// **Typical setup** (in app bootstrap, mobile only):
/// ```dart
/// final engine = Engine(config: EngineConfig(services: [AdsManager()]));
/// await engine.initialize();
/// if (Platform.isAndroid || Platform.isIOS) {
///   engine.ads.registerProvider(MyAdsProvider());
///   await engine.ads.initialize();
/// }
/// ```
///
/// What the provider throws is reported, never thrown: a show that fails
/// shows nothing.
final class AdsManager implements EngineService {
  AdsProvider _provider = NoOpAdsProvider();
  ServiceContext? _context;

  // ── Signals ────────────────────────────────────────────────────────────────

  final _consentStatus = Signal<ConsentStatus>(ConsentStatus.unknown);
  final _sdkReady = Signal<bool>(false);
  final _interstitialReady = Signal<bool>(false);
  final _rewardedReady = Signal<bool>(false);
  final _appOpenReady = Signal<bool>(false);

  /// The player's consent, as the provider last reported it
  /// ([updateConsentStatus]). Read-only: a `Signal` the manager sets, which
  /// a `Computed` or a widget can follow.
  ValueListenable<ConsentStatus> get consentStatus => _consentStatus;

  /// Whether the ad SDK is ready: true once [initialize] has succeeded,
  /// false again when another provider is registered or the service stops.
  ValueListenable<bool> get sdkReady => _sdkReady;

  /// Whether an interstitial ad is loaded and ready to show.
  ValueListenable<bool> get interstitialReady => _interstitialReady;

  /// Whether a rewarded ad is loaded and ready to show.
  ValueListenable<bool> get rewardedReady => _rewardedReady;

  /// Whether an app-open ad is loaded and ready to show.
  ValueListenable<bool> get appOpenReady => _appOpenReady;

  /// Moves on when another provider is registered or the service stops:
  /// an [initialize] or a load begun before then readies nothing.
  int _epoch = 0;

  /// The [initialize] running: its [_epoch], and its Future.
  ({int epoch, Future<void> done})? _initializing;

  // ── Setup ──────────────────────────────────────────────────────────────────

  /// Replaces the current provider, after disposing the previous one.
  ///
  /// [sdkReady] and the ready signals go back to `false`: the new provider
  /// has neither started nor loaded anything.
  void registerProvider(AdsProvider provider) {
    unawaited(_dispose(_provider));
    _provider = provider;
    _epoch++;
    _unready();
  }

  /// Sets [sdkReady] and the ready signals to false.
  void _unready() {
    _sdkReady.value = false;
    _interstitialReady.value = false;
    _rewardedReady.value = false;
    _appOpenReady.value = false;
  }

  /// Updates [consentStatus] and fires [AdConsentStatusChangedEvent].
  ///
  /// Called by the concrete provider after the consent flow completes.
  void updateConsentStatus(ConsentStatus status) {
    _consentStatus.value = status;
    _context?.events.fire(AdConsentStatusChangedEvent(status: status));
  }

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  /// Runs the consent flow, then initialises the ad SDK, with [consent]'s
  /// settings.
  ///
  /// Idempotent: once the SDK is ready it returns at once, and a call made
  /// while one is still running waits for that one. A provider that fails
  /// is reported, and a later call tries again.
  Future<void> initialize({ConsentConfig? consent}) {
    if (_sdkReady.value) return Future.value();
    final running = _initializing;
    if (running != null && running.epoch == _epoch) return running.done;
    final done = _initialize(consent);
    _initializing = (epoch: _epoch, done: done);
    unawaited(
      done.whenComplete(() {
        if (identical(_initializing?.done, done)) _initializing = null;
      }),
    );
    return done;
  }

  Future<void> _initialize(ConsentConfig? consent) async {
    final epoch = _epoch;
    try {
      await _provider.initialize(consent: consent);
      if (epoch == _epoch) _sdkReady.value = true;
    } catch (e) {
      debugPrint('AdsManager: initialization failed ($e)');
    }
  }

  /// Connects to the engine, whose world hears the ad events. Called by
  /// the engine; the ad SDK waits for [initialize].
  @override
  Future<void> start(ServiceContext context) async {
    _context = context;
  }

  /// Disposes the provider, and sets [sdkReady] and the ready signals to
  /// false: an engine that initializes again starts the service again,
  /// and then [initialize] starts the provider again. Called by the engine.
  @override
  Future<void> stop() async {
    _context = null;
    final disposing = _dispose(_provider);
    _epoch++;
    _unready();
    await disposing;
  }

  static Future<void> _dispose(AdsProvider provider) async {
    try {
      await provider.dispose();
    } catch (e) {
      debugPrint('AdsManager: provider dispose failed ($e)');
    }
  }

  // ── Banner ─────────────────────────────────────────────────────────────────

  /// Loads a banner with [config]: null, after an [AdFailedToLoadEvent],
  /// when none could be. Fires [AdLoadedEvent] when one is.
  Future<BannerAdInstance?> createBannerAd(BannerAdConfig config) async {
    try {
      final instance = await _provider.createBannerAd(config);
      if (instance != null) {
        _context?.events.fire(AdLoadedEvent(adType: AdType.banner));
      }
      return instance;
    } catch (e) {
      _context?.events.fire(
        AdFailedToLoadEvent(adType: AdType.banner, error: '$e'),
      );
      return null;
    }
  }

  // ── Interstitial ───────────────────────────────────────────────────────────

  /// Loads an interstitial ad from [adUnitId], and sets
  /// [interstitialReady]. Fires [AdLoadedEvent] when it loads, and
  /// [AdFailedToLoadEvent] when it fails.
  Future<void> preloadInterstitialAd(String adUnitId) => _preload(
    AdType.interstitial,
    _interstitialReady,
    (p) => p.preloadInterstitialAd(adUnitId),
    (p) => p.isInterstitialAdReady,
  );

  /// Shows the cached interstitial. Returns `false` if it was not shown.
  ///
  /// When it is shown, fires [AdShownEvent], and loads the next one from
  /// [adUnitId], if given.
  Future<bool> showInterstitialAd({String? adUnitId}) async {
    if (!await _show('an interstitial', _provider.showInterstitialAd)) {
      return false;
    }
    _interstitialReady.value = false;
    _context?.events.fire(AdShownEvent(adType: AdType.interstitial));
    if (adUnitId != null) unawaited(preloadInterstitialAd(adUnitId));
    return true;
  }

  // ── Rewarded ───────────────────────────────────────────────────────────────

  /// Loads a rewarded ad from [adUnitId], and sets [rewardedReady]. Fires
  /// [AdLoadedEvent] when it loads, and [AdFailedToLoadEvent] when it fails.
  Future<void> preloadRewardedAd(String adUnitId) => _preload(
    AdType.rewarded,
    _rewardedReady,
    (p) => p.preloadRewardedAd(adUnitId),
    (p) => p.isRewardedAdReady,
  );

  /// Shows the cached rewarded ad.
  ///
  /// Returns the [JustRewardItem] on reward, or `null` if skipped or not
  /// shown. When it is shown, fires [AdShownEvent] (and [AdRewardedEvent]
  /// for a reward), and loads the next one from [adUnitId], if given.
  Future<JustRewardItem?> showRewardedAd({String? adUnitId}) async {
    final RewardedAdResult result;
    try {
      result = await _provider.showRewardedAd();
    } catch (e) {
      debugPrint('AdsManager: showing a rewarded ad failed ($e)');
      return null;
    }
    if (!result.shown) return null;
    _rewardedReady.value = false;
    _context?.events.fire(AdShownEvent(adType: AdType.rewarded));
    final reward = result.reward;
    if (reward != null) _context?.events.fire(AdRewardedEvent(reward: reward));
    if (adUnitId != null) unawaited(preloadRewardedAd(adUnitId));
    return reward;
  }

  // ── App Open ───────────────────────────────────────────────────────────────

  /// Loads an app-open ad from [adUnitId], and sets [appOpenReady]. Fires
  /// [AdLoadedEvent] when it loads, and [AdFailedToLoadEvent] when it fails.
  Future<void> preloadAppOpenAd(String adUnitId) => _preload(
    AdType.appOpen,
    _appOpenReady,
    (p) => p.preloadAppOpenAd(adUnitId),
    (p) => p.isAppOpenAdReady,
  );

  /// Shows the cached app-open ad. Returns `false` if it was not shown.
  ///
  /// When it is shown, fires [AdShownEvent], and loads the next one from
  /// [adUnitId], if given.
  Future<bool> showAppOpenAd({String? adUnitId}) async {
    if (!await _show('an app-open', _provider.showAppOpenAd)) return false;
    _appOpenReady.value = false;
    _context?.events.fire(AdShownEvent(adType: AdType.appOpen));
    if (adUnitId != null) unawaited(preloadAppOpenAd(adUnitId));
    return true;
  }

  /// Loads an ad of [type] with [load], then sets [ready] from [isReady].
  /// A provider replaced meanwhile has loaded nothing for the new one, and
  /// a stopped service shows nothing, so then [ready] stays false.
  Future<void> _preload(
    AdType type,
    Signal<bool> ready,
    Future<void> Function(AdsProvider provider) load,
    bool Function(AdsProvider provider) isReady,
  ) async {
    final (provider, epoch) = (_provider, _epoch);
    ready.value = false;
    try {
      await load(provider);
      if (epoch != _epoch) return;
      ready.value = isReady(provider);
      if (ready.value) _context?.events.fire(AdLoadedEvent(adType: type));
    } catch (e) {
      _context?.events.fire(AdFailedToLoadEvent(adType: type, error: '$e'));
    }
  }

  /// Whether [show] showed the ad; false, reported, when it threw.
  static Future<bool> _show(String what, Future<bool> Function() show) async {
    try {
      return await show();
    } catch (e) {
      debugPrint('AdsManager: showing $what ad failed ($e)');
      return false;
    }
  }
}
