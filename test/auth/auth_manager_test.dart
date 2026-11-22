// Sign-in: the signed-in player, its events, and a platform provider.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';

class _Provider implements AuthProvider {
  _Provider({this.fails = false});

  /// Whether every call throws.
  final bool fails;
  final List<String> calls = [];
  AuthUser? _user;

  void _call(String call) {
    calls.add(call);
    if (fails) throw StateError('$call: offline');
  }

  @override
  Future<void> initialize() async => _call('initialize');

  @override
  Future<AuthUser?> signIn() async {
    _call('signIn');
    return _user = const AuthUser(
      uid: 'u1',
      displayName: 'Alice Example',
      platform: AuthPlatform.playGames,
    );
  }

  @override
  Future<void> signOut() async {
    _call('signOut');
    _user = null;
  }

  @override
  bool get isSignedIn => _user != null;

  @override
  AuthUser? get currentUser => _user;

  @override
  Future<void> dispose() async => _call('dispose');
}

/// A provider whose initialize waits for [gate].
class _SlowProvider extends _Provider {
  _SlowProvider(this.gate);

  final Completer<void> gate;

  @override
  Future<void> initialize() async {
    calls.add('initialize');
    await gate.future;
  }
}

/// A provider whose getters throw.
class _BrokenGetters extends _Provider {
  @override
  bool get isSignedIn => throw StateError('isSignedIn: offline');

  @override
  AuthUser? get currentUser => throw StateError('currentUser: offline');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('signing in and out, with their events', () async {
    final provider = _Provider();
    final engine = await engineWith([
      AuthManager()..registerProvider(provider),
    ]);
    final events = <String>[];
    engine.world.events
      ..on<AuthSignedInEvent>((e) => events.add('in ${e.user.uid}'))
      ..on<AuthSignedOutEvent>((_) => events.add('out'));

    expect(engine.auth.isSignedIn, isFalse);
    final user = await engine.auth.signIn();
    expect(user?.uid, 'u1');
    expect(engine.auth.isSignedIn, isTrue);
    expect(engine.auth.currentUser, same(user));
    await engine.auth.signOut();
    await engine.auth.signOut();
    expect(engine.auth.currentUser, isNull);
    expect(events, ['in u1', 'out']);
    expect(provider.calls, ['initialize', 'signIn', 'signOut']);
  });

  test('the player\'s name is never logged', () async {
    final log = captureLog();
    final engine = await engineWith([
      AuthManager()..registerProvider(_Provider()),
    ]);
    await engine.auth.signIn();
    await engine.auth.signOut();
    expect(log, contains('AuthManager: signed in (playGames)'));
    expect(log.where((l) => l.contains('Alice')), isEmpty);
  });

  test('without a provider nobody signs in', () async {
    final engine = await engineWith([AuthManager()]);
    expect(await engine.auth.signIn(), isNull);
    expect(engine.auth.isSignedIn, isFalse);
  });

  test('a provider that throws is reported, never thrown', () async {
    final log = captureLog('AuthManager: ');
    final engine = await engineWith([
      AuthManager()..registerProvider(_Provider(fails: true)),
    ]);
    expect(await engine.auth.signIn(), isNull);
    engine.auth.registerProvider(_Provider(fails: true));
    await pumpEventQueue();
    expect(log, [
      contains('provider init failed'),
      contains('signIn failed'),
      contains('provider dispose failed'),
      contains('provider init failed'),
    ]);
  });

  test('a provider registered after start replaces the old one', () async {
    final first = _Provider();
    final second = _Provider();
    final engine = await engineWith([AuthManager()..registerProvider(first)]);
    expect(engine.auth.isStarted, isTrue);
    engine.auth.registerProvider(second);
    await pumpEventQueue();
    expect(first.calls, ['initialize', 'dispose']);
    expect(second.calls, ['initialize']);
  });

  test('a provider whose getters throw is reported, never thrown', () async {
    final log = captureLog('AuthManager: ');
    final engine = await engineWith([
      AuthManager()..registerProvider(_BrokenGetters()),
    ]);
    expect(engine.auth.isSignedIn, isFalse);
    expect(engine.auth.currentUser, isNull);
    await engine.auth.signOut();
    expect(log, [
      contains('provider isSignedIn failed'),
      contains('provider currentUser failed'),
      contains('signOut failed'),
    ]);
  });

  test('signing in waits for a provider still starting', () async {
    final gate = Completer<void>();
    final slow = _SlowProvider(gate);
    final engine = await engineWith([AuthManager()]);
    engine.auth.registerProvider(slow);
    final signingIn = engine.auth.signIn();
    await pumpEventQueue();
    expect(slow.calls, ['initialize']);

    gate.complete();
    expect((await signingIn)?.uid, 'u1');
    expect(slow.calls, ['initialize', 'signIn']);
  });
}
