// Sign-in: the signed-in player, its events, and a platform provider.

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
}
