// Ads: the SDK, loading and showing each format, signals and events.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';

class _Provider implements AdsProvider {
  final List<String> calls = [];

  /// Whether loads leave an ad ready.
  bool loads = true;

  /// Whether a show shows the ad.
  bool shows = true;

  /// What a rewarded ad grants when shown.
  JustRewardItem? reward = const JustRewardItem(type: 'coins', amount: 5);

  /// The calls that throw.
  final Set<String> failing = {};

  /// What initialize and the loads wait for, when set.
  Completer<void>? gate;

  /// What dispose waits for, when set.
  Completer<void>? letGo;

  bool _interstitial = false, _rewarded = false, _appOpen = false;

  void _call(String call) {
    calls.add(call);
    if (failing.contains(call)) throw StateError('$call: no network');
  }

  @override
  Future<void> initialize({ConsentConfig? consent}) async {
    _call('initialize');
    await gate?.future;
  }

  @override
  Future<BannerAdInstance?> createBannerAd(BannerAdConfig config) async {
    _call('banner');
    return BannerAdInstance(widget: const SizedBox(), dispose: () {});
  }

  @override
  Future<void> preloadInterstitialAd(String adUnitId) async {
    _call('load interstitial $adUnitId');
    await gate?.future;
    _interstitial = loads;
  }

  @override
  Future<bool> showInterstitialAd() async {
    _call('show interstitial');
    final shown = shows && _interstitial;
    _interstitial = false;
    return shown;
  }

  @override
  bool get isInterstitialAdReady => _interstitial;

  @override
  Future<void> preloadRewardedAd(String adUnitId) async {
    _call('load rewarded $adUnitId');
    _rewarded = loads;
  }

  @override
  Future<RewardedAdResult> showRewardedAd() async {
    _call('show rewarded');
    final shown = shows && _rewarded;
    _rewarded = false;
    return (shown: shown, reward: shown ? reward : null);
  }

  @override
  bool get isRewardedAdReady => _rewarded;

  @override
  Future<void> preloadAppOpenAd(String adUnitId) async {
    _call('load appOpen $adUnitId');
    _appOpen = loads;
  }

  @override
  Future<bool> showAppOpenAd() async {
    _call('show appOpen');
    final shown = shows && _appOpen;
    _appOpen = false;
    return shown;
  }

  @override
  bool get isAppOpenAdReady => _appOpen;

  @override
  Future<void> dispose() async {
    _call('dispose');
    await letGo?.future;
  }
}

/// A service that runs [onStart] as it starts.
class _Hook implements EngineService {
  _Hook(this.onStart);

  final Future<void> Function() onStart;

  @override
  Future<void> start(ServiceContext context) => onStart();

  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Provider provider;
  late Engine engine;
  late List<String> events;

  setUp(() async {
    provider = _Provider();
    engine = await engineWith([AdsManager()..registerProvider(provider)]);
    events = [];
    engine.world.events
      ..on<AdLoadedEvent>((e) => events.add('loaded ${e.adType.name}'))
      ..on<AdFailedToLoadEvent>((e) => events.add('failed ${e.adType.name}'))
      ..on<AdShownEvent>((e) => events.add('shown ${e.adType.name}'))
      ..on<AdRewardedEvent>((e) => events.add('reward ${e.reward.amount}'))
      ..on<AdConsentStatusChangedEvent>(
        (e) => events.add('consent ${e.status.name}'),
      );
  });

  test('starting connects it; the SDK waits for initialize', () async {
    expect(provider.calls, isEmpty);
    expect(engine.ads.sdkReady.value, isFalse);
    await engine.ads.initialize();
    await engine.ads.initialize();
    expect(engine.ads.sdkReady.value, isTrue);
    expect(provider.calls, ['initialize'], reason: 'once');
  });

  test('an SDK that fails to start is reported', () async {
    final log = captureLog('AdsManager: ');
    provider.failing.add('initialize');
    await engine.ads.initialize();
    expect(engine.ads.sdkReady.value, isFalse);
    expect(log, [contains('initialization failed')]);
  });

  test('loading sets the ready signal and fires the event', () async {
    await engine.ads.preloadInterstitialAd('i1');
    await engine.ads.preloadRewardedAd('r1');
    await engine.ads.preloadAppOpenAd('a1');
    expect(engine.ads.interstitialReady.value, isTrue);
    expect(engine.ads.rewardedReady.value, isTrue);
    expect(engine.ads.appOpenReady.value, isTrue);
    expect(events, [
      'loaded interstitial',
      'loaded rewarded',
      'loaded appOpen',
    ]);

    provider
      ..loads = false
      ..failing.add('load rewarded r2');
    await engine.ads.preloadInterstitialAd('i2');
    await engine.ads.preloadRewardedAd('r2');
    expect(engine.ads.interstitialReady.value, isFalse);
    expect(engine.ads.rewardedReady.value, isFalse);
    expect(events.skip(3), ['failed rewarded']);
  });

  test('an interstitial shown fires the event and loads the next', () async {
    await engine.ads.preloadInterstitialAd('i1');
    expect(await engine.ads.showInterstitialAd(adUnitId: 'i1'), isTrue);
    await pumpEventQueue();
    expect(events, [
      'loaded interstitial',
      'shown interstitial',
      'loaded '
          'interstitial',
    ]);
    expect(engine.ads.interstitialReady.value, isTrue, reason: 'the next');

    provider.shows = false;
    expect(await engine.ads.showInterstitialAd(adUnitId: 'i1'), isFalse);
    await pumpEventQueue();
    expect(events, hasLength(3), reason: 'nothing shown, nothing loaded');
  });

  test('a rewarded ad not shown fires nothing and grants nothing', () async {
    expect(await engine.ads.showRewardedAd(adUnitId: 'r1'), isNull);
    await pumpEventQueue();
    expect(events, isEmpty);
    expect(provider.calls, ['show rewarded']);
  });

  test('a rewarded ad shown fires the events and grants the reward', () async {
    await engine.ads.preloadRewardedAd('r1');
    final reward = await engine.ads.showRewardedAd();
    expect(reward?.amount, 5);
    expect(engine.ads.rewardedReady.value, isFalse);
    expect(events, ['loaded rewarded', 'shown rewarded', 'reward 5']);

    // Closed before the reward: shown, but nothing granted.
    provider.reward = null;
    await engine.ads.preloadRewardedAd('r1');
    expect(await engine.ads.showRewardedAd(), isNull);
    expect(events.skip(3), ['loaded rewarded', 'shown rewarded']);
  });

  test('an app-open ad shown fires the event', () async {
    await engine.ads.preloadAppOpenAd('a1');
    expect(await engine.ads.showAppOpenAd(), isTrue);
    expect(engine.ads.appOpenReady.value, isFalse);
    expect(events, ['loaded appOpen', 'shown appOpen']);
  });

  test('a show that throws is reported, and shows nothing', () async {
    final log = captureLog('AdsManager: ');
    provider.failing.addAll([
      'show interstitial',
      'show rewarded',
      'show appOpen',
    ]);
    expect(await engine.ads.showInterstitialAd(), isFalse);
    expect(await engine.ads.showRewardedAd(), isNull);
    expect(await engine.ads.showAppOpenAd(), isFalse);
    expect(events, isEmpty);
    expect(log, [
      contains('showing an interstitial ad failed'),
      contains('showing a rewarded ad failed'),
      contains('showing an app-open ad failed'),
    ]);
  });

  test('a banner loads, or fails to', () async {
    final banner = await engine.ads.createBannerAd(
      const BannerAdConfig(adUnitId: 'b1', size: JustAdSize.banner),
    );
    expect(banner, isNotNull);
    provider.failing.add('banner');
    expect(
      await engine.ads.createBannerAd(const BannerAdConfig(adUnitId: 'b1')),
      isNull,
    );
    expect(events, ['loaded banner', 'failed banner']);
  });

  test('consent updates the signal and fires the event', () async {
    engine.ads.updateConsentStatus(ConsentStatus.obtained);
    expect(engine.ads.consentStatus.value, ConsentStatus.obtained);
    expect(events, ['consent obtained']);
  });

  test('another provider disposes the old one and starts unready', () async {
    final log = captureLog('AdsManager: ');
    await engine.ads.initialize();
    await engine.ads.preloadInterstitialAd('i1');
    provider.failing.add('dispose');

    final next = _Provider();
    engine.ads.registerProvider(next);
    expect(provider.calls.last, 'dispose');
    await pumpEventQueue();
    expect(log, [contains('provider dispose failed')]);
    expect(engine.ads.sdkReady.value, isFalse);
    expect(engine.ads.interstitialReady.value, isFalse);
    await engine.ads.initialize();
    expect(next.calls, ['initialize']);
  });

  test('stopping disposes the provider', () async {
    await engine.dispose();
    expect(provider.calls, ['dispose']);
  });

  test('stopping waits for the provider to let go', () async {
    final letGo = provider.letGo = Completer<void>();
    var stopped = false;
    final stopping = engine.dispose().then((_) => stopped = true);
    await pumpEventQueue();
    expect(provider.calls, ['dispose']);
    expect(stopped, isFalse);
    letGo.complete();
    await stopping;
    expect(stopped, isTrue);
  });

  test('JustAdSize names its sizes', () {
    expect('${JustAdSize.banner}', '320x50');
    expect(JustAdSize.adaptive.isAdaptive, isTrue);
    expect('${JustAdSize.adaptive}', 'adaptive');
    expect(JustAdSize.mediumRectangle.isAdaptive, isFalse);
  });

  test('initialize called again while it runs waits for that one', () async {
    provider.gate = Completer<void>();
    final first = engine.ads.initialize();
    final second = engine.ads.initialize();
    provider.gate!.complete();
    await Future.wait([first, second]);
    expect(provider.calls, ['initialize']);
    expect(engine.ads.sdkReady.value, isTrue);
  });

  test('an initialize that failed is tried again', () async {
    provider.failing.add('initialize');
    await engine.ads.initialize();
    provider.failing.clear();
    await engine.ads.initialize();
    expect(provider.calls, ['initialize', 'initialize']);
    expect(engine.ads.sdkReady.value, isTrue);
  });

  test(
    'a load that finishes after another provider came readies nothing',
    () async {
      provider.gate = Completer<void>();
      final loading = engine.ads.preloadInterstitialAd('i1');
      final next = _Provider();
      engine.ads.registerProvider(next);
      provider.gate!.complete();
      await loading;
      expect(engine.ads.interstitialReady.value, isFalse);
      expect(events, isEmpty);
    },
  );

  test('an engine that initializes again starts the SDK again', () async {
    final again = _Provider();
    final ads = AdsManager()..registerProvider(again);
    var fail = true;
    final second = Engine(
      config: EngineConfig(
        services: [
          ads,
          _Hook(() async {
            await ads.initialize();
            if (fail) throw StateError('not this time');
          }),
        ],
      ),
    );
    addTearDown(second.dispose);
    await expectLater(second.initialize(), throwsA(isA<EngineInitException>()));
    expect(ads.sdkReady.value, isFalse, reason: 'stopped');

    fail = false;
    await second.initialize();
    expect(ads.sdkReady.value, isTrue);
    expect(again.calls, ['initialize', 'dispose', 'initialize']);
  });

  test('JustAdSize equals another of its width and height', () {
    expect(const JustAdSize(width: 320, height: 50), JustAdSize.banner);
    expect(
      const JustAdSize(width: 320, height: 50).hashCode,
      JustAdSize.banner.hashCode,
    );
    expect(JustAdSize.banner, isNot(JustAdSize.largeBanner));
  });

  test(
    'an SDK or a load still starting when it stops readies nothing',
    () async {
      provider.gate = Completer<void>();
      final initializing = engine.ads.initialize();
      final loading = engine.ads.preloadInterstitialAd('i1');
      final disposing = engine.dispose();
      provider.gate!.complete();
      await Future.wait([initializing, loading, disposing]);
      expect(engine.ads.sdkReady.value, isFalse);
      expect(engine.ads.interstitialReady.value, isFalse);
    },
  );
}
