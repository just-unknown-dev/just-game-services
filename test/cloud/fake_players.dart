import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A players API in memory, for one game, as the players function answers.
/// Google ID tokens are unsigned JWTs with `sub` and `nonce`.
///
/// A copy of the SDK's own fake (its `test/fake_players.dart`): when the
/// players API changes what it answers, change both.
class FakePlayers {
  FakePlayers({this.game = 'dustline'});

  final String game;
  final players = <String, Map<String, Object?>>{};

  /// Session token -> player ID.
  final sessions = <String, String>{};

  /// Access token -> player ID.
  final access = <String, String>{};
  final usernames = <String, String>{};
  final googles = <String, String>{};
  final passwords = <String, String>{};

  /// Access token -> the sign-in methods its `amr` claim holds, as the
  /// players function signs them in from 1.2.0. A token not here is one
  /// from before ([issuesAmr] false when it was made).
  final amr = <String, List<String>>{};

  /// Whether tokens made now have the claim.
  var issuesAmr = true;

  /// Whether a link answers with a new access token, as from 1.2.0.
  var linkAnswersToken = true;
  final calls = <String>[];
  var _next = 0;

  /// Refuse every call with this status, while set.
  int? down;

  /// Player accounts off for the game: every call but signing out and
  /// deleting is a 403.
  var accountsOff = false;

  /// Each call's headers, in the order of [calls].
  final headers = <Map<String, String>>[];

  /// The game's API keys, each with the headers its app must come with (an
  /// Android app's package and certificate, an iOS or macOS app's bundle;
  /// none for the others). The data API ([FakeData]) checks them too.
  final keys = <String, Map<String, String>>{};

  /// Require API keys on: calls without one of [keys] and its app's
  /// headers are refused, as [keyRefusal] says.
  var requireKeys = false;

  late final client = MockClient(_answer);

  String _id() => 'p${(_next++).toString().padLeft(25, '0')}';

  /// An access token shaped as the players function's: a JWT whose `sub`
  /// is the player ID (unsigned here; the fake knows its own).
  String _accessToken(String id) {
    String part(Object json) =>
        base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    return '${part({'alg': 'none'})}.${part({'sub': id, 'n': _next++})}.x';
  }

  Map<String, Object?> _view(String id) => {
    'id': id,
    'created': '2026-12-11T10:00:00.000Z',
    'methods': players[id]!['methods'],
    if (players[id]!['username'] != null) 'username': players[id]!['username'],
  };

  Map<String, Object?> _signedIn(String id) {
    final session = '$id.s${_next++}';
    final token = _accessToken(id);
    sessions[session] = id;
    access[token] = id;
    if (issuesAmr) amr[token] = _methods(id);
    return {
      'player': _view(id),
      'accessToken': token,
      'expiresIn': 3600,
      'sessionToken': session,
    };
  }

  List<String> _methods(String id) =>
      List.of((players[id]!['methods'] as List).cast<String>());

  /// A link's answer: the player, and from 1.2.0 a new access token.
  Map<String, Object?> _linked(String id) {
    if (!linkAnswersToken) return {'player': _view(id)};
    final token = _accessToken(id);
    access[token] = id;
    if (issuesAmr) amr[token] = _methods(id);
    return {'player': _view(id), 'accessToken': token, 'expiresIn': 3600};
  }

  String _new(List<String> methods, {String? username}) {
    final id = _id();
    players[id] = {'methods': methods, 'username': username};
    return id;
  }

  Future<http.Response> _answer(http.Request req) async {
    final path = req.url.path;
    final prefix = '/v1/$game/';
    final rest = path.startsWith(prefix) ? path.substring(prefix.length) : path;
    calls.add('${req.method} $rest');
    headers.add(Map.of(req.headers));
    if (down != null) return _error(down!, 'Down for the test.');
    final body = req.body.isEmpty
        ? <String, Object?>{}
        : jsonDecode(req.body) as Map<String, Object?>;
    final bearer = req.headers['authorization']?.replaceFirst('Bearer ', '');
    final caller = bearer == null ? null : access[bearer];
    final route = '${req.method} $rest';
    if (accountsOff && route != 'POST sign-out' && route != 'DELETE me') {
      return _error(
        403,
        'Player accounts are off for $game.',
        code: 'accounts-off',
      );
    }
    if (route != 'POST sign-out' && route != 'DELETE me') {
      if (keyRefusal(req, this) case final refused?) return refused;
    }
    if (route == 'DELETE me' && bearer == null) {
      // With a session token instead, as the players function takes it.
      final id = sessions[body['sessionToken']];
      if (id == null || !players.containsKey(id)) {
        return _error(401, 'Your session has ended: sign in again.');
      }
      players.remove(id);
      sessions.removeWhere((_, p) => p == id);
      return _ok({'deleted': true});
    }

    switch ('${req.method} $rest') {
      case 'POST anonymous':
        return _ok(_signedIn(_new(['anonymous'])));
      case 'POST username/sign-up':
        final name = (body['username'] as String).toLowerCase();
        if (usernames.containsKey(name)) {
          return _error(409, 'The username $name is taken.', code: 'taken');
        }
        final id = _new(['username'], username: body['username'] as String);
        usernames[name] = id;
        passwords[id] = body['password'] as String;
        return _ok(_signedIn(id));
      case 'POST username/sign-in':
        final id = usernames[(body['username'] as String).toLowerCase()];
        if (id == null || passwords[id] != body['password']) {
          return _error(401, 'Wrong username or password.');
        }
        return _ok(_signedIn(id));
      case 'POST google':
        final claims = _claims(body);
        if (claims == null) return _error(401, 'Bad Google sign-in.');
        final id = googles[claims] ??= _new(['google']);
        return _ok(_signedIn(id));
      case 'POST session':
        final id = sessions.remove(body['sessionToken']);
        if (id == null || !players.containsKey(id)) {
          return _error(401, 'Your session has ended: sign in again.');
        }
        return _ok(_signedIn(id));
      case 'POST sign-out':
        final id = sessions.remove(body['sessionToken']);
        if (id != null && body['everywhere'] == true) {
          sessions.removeWhere((_, p) => p == id);
          return _ok({'signedOut': true, 'everywhere': true});
        }
        return _ok({'signedOut': true});
    }
    if (caller == null || !players.containsKey(caller)) {
      return _error(401, 'Your sign-in has expired: sign in again.');
    }
    final player = players[caller]!;
    final methods = (player['methods'] as List).cast<String>();
    switch ('${req.method} $rest') {
      case 'GET me':
        return _ok({'player': _view(caller)});
      case 'POST link/google':
        final claims = _claims(body);
        if (claims == null) return _error(401, 'Bad Google sign-in.');
        if (googles.containsKey(claims)) {
          return _error(
            409,
            'That Google account already has a player in this game.',
          );
        }
        googles[claims] = caller;
        player['methods'] = [
          ...methods.where((m) => m != 'anonymous'),
          'google',
        ];
        return _ok(_linked(caller));
      case 'POST link/username':
        final name = (body['username'] as String).toLowerCase();
        if (usernames.containsKey(name)) {
          return _error(409, 'The username $name is taken.');
        }
        usernames[name] = caller;
        passwords[caller] = body['password'] as String;
        player['username'] = body['username'];
        player['methods'] = [
          ...methods.where((m) => m != 'anonymous'),
          'username',
        ];
        return _ok(_linked(caller));
      case 'POST me/password':
        if (passwords[caller] != body['password']) {
          return _error(403, 'The current password is wrong.');
        }
        passwords[caller] = body['newPassword'] as String;
        final keep = body['sessionToken'];
        sessions.removeWhere((s, p) => p == caller && s != keep);
        return _ok({'changed': true});
      case 'DELETE me':
        players.remove(caller);
        sessions.removeWhere((_, id) => id == caller);
        return _ok({'deleted': true});
    }
    return _error(404, 'There is no ${req.method} $path.');
  }

  /// The Google account in the body's token, if its nonce matches and is
  /// this game's.
  String? _claims(Map<String, Object?> body) {
    final token = body['idToken'] as String?;
    final nonce = body['nonce'] as String?;
    if (token == null || nonce == null || !nonce.startsWith('$game.')) {
      return null;
    }
    final claims =
        jsonDecode(
              utf8.decode(
                base64Url.decode(base64Url.normalize(token.split('.')[1])),
              ),
            )
            as Map<String, Object?>;
    return claims['nonce'] == nonce ? claims['sub'] as String : null;
  }

  http.Response _ok(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );

  http.Response _error(int status, String message, {String? code}) =>
      http.Response(
        jsonEncode({
          'errors': [message],
          'code': ?code,
        }),
        status,
        headers: {'content-type': 'application/json'},
      );
}

/// The players and data functions' key check, for [players]' game and keys
/// (docs/design/apps-app-check.md, "Checking keys"): a 403
/// `api-key-invalid` with the contract's words, or null to go on.
http.Response? keyRefusal(http.Request req, FakePlayers players) {
  if (!players.requireKeys) return null;
  final game = players.game;
  final key = req.headers['x-just-key'];
  final app = key == null ? null : players.keys[key];
  final String message;
  if (key == null) {
    message =
        '$game needs an API key: build the game with its config from the '
        'dashboard.';
  } else if (app == null) {
    message =
        "That API key isn't one of $game's: download the project's config "
        'again.';
  } else if (app.entries.any((e) => req.headers[e.key] != e.value)) {
    message =
        "That API key belongs to another app of $game: check the app's "
        'package, certificate, bundle or web address in the dashboard.';
  } else {
    return null;
  }
  return http.Response(
    jsonEncode({
      'errors': [message],
      'code': 'api-key-invalid',
    }),
    403,
    headers: {'content-type': 'application/json'},
  );
}

/// An unsigned Google ID token with [sub] and [nonce].
String googleToken(String sub, String nonce) {
  String part(Object json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'RS256'})}.${part({'sub': sub, 'nonce': nonce})}.sig';
}
