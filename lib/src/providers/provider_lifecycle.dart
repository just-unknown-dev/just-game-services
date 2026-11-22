/// How a service starts and stops its platform provider; not part of the
/// public API.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

/// A service's platform provider — Play Games, Game Center — through
/// replacements and the service's start and stop.
///
/// The provider [current] is the one the service uses. Once [start] is
/// called it is initialized, and each provider that [replace] puts in its
/// place is too, after the one before it is disposed; [stop] disposes the
/// last. These calls run one after another, never overlapping, so a
/// provider is never disposed before its initialize has finished, nor
/// initialized once it has been replaced or the service has stopped.
///
/// What a provider throws is reported, never thrown ([guarded]).
@internal
final class ProviderLifecycle<P extends Object> {
  /// [provider] to start with, for the service [owner] (named in what it
  /// reports); [initialize] and [dispose] make the provider's own calls.
  ProviderLifecycle(
    P provider, {
    required this.owner,
    required Future<void> Function(P provider) initialize,
    required Future<void> Function(P provider) dispose,
    void Function()? onReady,
  }) : _current = provider,
       _initialize = initialize,
       _dispose = dispose,
       _onReady = onReady;

  /// The service's name, which starts each line it reports.
  final String owner;

  final Future<void> Function(P provider) _initialize;
  final Future<void> Function(P provider) _dispose;
  final void Function()? _onReady;

  P _current;

  /// The provider initialized and not yet disposed.
  P? _live;

  bool _started = false;
  Future<void> _calls = Future.value();

  /// The provider the service uses: the last one passed to [replace].
  P get current => _current;

  /// Whether the service has started and [current] is initialized: from
  /// then on the service may tell it what changes.
  bool get isReady => _started && identical(_live, _current);

  /// Makes [provider] the [current] one. Once the service has started, the
  /// one before is disposed and [provider] initialized, without waiting.
  void replace(P provider) {
    _current = provider;
    if (_started) unawaited(_settle());
  }

  /// Initializes [current] — and any provider that replaces it meanwhile —
  /// and completes once it is.
  Future<void> start() async {
    _started = true;
    await _settle();
    await settled;
  }

  /// Disposes the provider, once whatever it was doing has finished.
  Future<void> stop() async {
    _started = false;
    await _settle();
  }

  /// Completes once no provider is being initialized or disposed.
  Future<void> get settled async {
    Future<void> calls;
    do {
      calls = _calls;
      await calls;
    } while (!identical(calls, _calls));
  }

  /// Queues bringing the live provider in line with [current] and whether
  /// the service has started.
  Future<void> _settle() => _calls = _calls.then((_) => _step());

  /// One [_settle]; it never throws, so the queue goes on.
  Future<void> _step() async {
    final wanted = _started ? _current : null;
    final live = _live;
    if (identical(live, wanted)) return;
    if (live != null) {
      _live = null;
      await guarded('dispose', () => _dispose(live));
    }
    if (wanted == null) return;
    await guarded('init', () => _initialize(wanted));
    _live = wanted;
    if (!isReady) return;
    try {
      _onReady?.call();
    } catch (e) {
      debugPrint('$owner: telling the provider what changed failed ($e)');
    }
  }

  /// Runs [call] on the provider: what it throws is reported, and null
  /// returned instead.
  Future<T?> guarded<T>(String what, Future<T> Function() call) async {
    try {
      return await call();
    } catch (e) {
      debugPrint('$owner: provider $what failed ($e)');
      return null;
    }
  }
}
