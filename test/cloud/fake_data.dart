import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_players.dart';

typedef Stored = ({Object? value, int version});

/// The parts of Just Cloud Services' data API the engine's cloud classes
/// call, in memory, for one game, as the data function answers: the
/// player's data, leaderboards and events. It knows players by [players]'
/// access tokens.
///
/// A smaller copy of the SDK's own fake (its `test/fake_data.dart`): when
/// the data API changes what it answers, change both.
class FakeData {
  FakeData(this.players, {this.game = 'dustline'});

  final FakePlayers players;
  final String game;

  /// Player ID -> key -> its value and version.
  final data = <String, Map<String, Stored>>{};

  /// Board ID -> the board, as the API sends it.
  final boards = <String, Map<String, Object?>>{};

  /// Board ID -> player ID -> their best score.
  final scores = <String, Map<String, int>>{};

  /// Achievement ID -> its settings, as the developer made it.
  final achievements = <String, Map<String, Object?>>{};

  /// Player ID -> achievement ID -> their progress, and when they unlocked
  /// it.
  final progress = <String, Map<String, ({int progress, String? at})>>{};

  /// The least time between one player's changes to one achievement, as
  /// the data function's once a second; none by default.
  Duration achievementPace = Duration.zero;
  final _lastChange = <String, DateTime>{};

  /// Each call, as `METHOD path` after `/v1/{game}/`.
  final calls = <String>[];

  /// The next calls' statuses, before anything else is checked.
  final failNext = <int>[];

  /// Called with each call, before it's answered.
  void Function(String call)? onCall;

  /// Whether the next change is made and its answer lost: a 500 comes back
  /// instead, as when the connection drops after the change was saved.
  bool loseNextChange = false;

  /// Each `POST events` request's events.
  final eventRequests = <List<Map<String, Object?>>>[];

  late final client = MockClient(_answer);

  /// Makes a daily board, higher is better, keeping each player's best.
  Map<String, Object?> board(String id, {String name = 'High scores'}) =>
      boards[id] = {
        'id': id,
        'name': name,
        'order': 'high',
        'keep': 'best',
        'reset': 'daily',
        'open': true,
        'min': 0,
        'max': 1000000,
        'every': 1,
        'period': '2026-12-11',
        'ends': '2026-12-12T00:00:00.000Z',
      };

  /// Makes an achievement, as the developer does in the dashboard.
  Map<String, Object?> achievement(
    String id, {
    int goal = 1,
    bool hidden = false,
  }) => achievements[id] = {
    'id': id,
    'name': id,
    'description': '',
    'goal': goal,
    'points': 0,
    if (hidden) 'hidden': true,
  };

  /// [a] as a player sees it, with their [state].
  Map<String, Object?> _achievement(
    Map<String, Object?> a,
    ({int progress, String? at})? state,
  ) => {
    ...a,
    'progress': state?.progress ?? 0,
    'unlocked': state?.at != null,
    'unlockedAt': state?.at,
  };

  Future<http.Response> _answer(http.Request req) async {
    final prefix = '/v1/$game/';
    final path = req.url.path;
    final rest = path.startsWith(prefix) ? path.substring(prefix.length) : path;
    final call =
        '${req.method} $rest${req.url.hasQuery ? '?${req.url.query}' : ''}';
    calls.add(call);
    onCall?.call(call);
    if (failNext.isNotEmpty) {
      final status = failNext.removeAt(0);
      return _error(status, 'Failed for the test.', {
        if (status == 503) 'retry-after': '1',
      });
    }
    final bearer = req.headers['authorization']?.replaceFirst('Bearer ', '');
    final me = bearer == null ? null : players.access[bearer];
    if (me == null) return _error(401, 'Your sign-in has expired.');
    final body = req.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(req.body) as Map<String, Object?>;
    final keys = req.url.queryParameters['keys']?.split(',');

    switch ((req.method, rest.split('/'))) {
      case ('GET', ['data']):
        return _ok({
          'items': [
            for (final MapEntry(:key, :value) in (data[me] ?? {}).entries)
              if (keys == null || keys.contains(key))
                {
                  'key': key,
                  'value': value.value,
                  'version': value.version,
                  'updated': '2026-12-11T10:00:00.000Z',
                },
          ],
        });
      case ('POST', ['data']):
        final answer = _change(data.putIfAbsent(me, () => {}), body);
        if (loseNextChange && answer.statusCode == 200) {
          loseNextChange = false;
          return _error(500, 'The answer was lost.');
        }
        return answer;
      case ('GET', ['boards', final id]):
        final board = boards[id];
        if (board == null) return _error(404, 'No leaderboard "$id".');
        final limit = int.parse(req.url.queryParameters['limit'] ?? '10');
        final rows = _ranked(id);
        return _ok({
          'board': board,
          'period': '2026-12-11',
          'players': rows.length,
          'scores': rows.take(limit).toList(),
        });
      case ('GET', ['achievements']):
        final mine = progress[me] ?? const {};
        final listed = <Map<String, Object?>>[];
        var hidden = 0;
        for (final a in achievements.values) {
          final state = mine[a['id']];
          if (a['hidden'] == true && state?.at == null) {
            hidden++;
            continue;
          }
          listed.add(_achievement(a, state));
        }
        return _ok({'achievements': listed, 'hidden': hidden});
      case ('POST', ['achievements', final id]):
        final a = achievements[id];
        if (a == null) return _error(404, '$game has no achievement "$id".');
        final goal = a['goal']! as int;
        final asked = body['progress'];
        final int target;
        if (body['unlock'] == true && asked == null) {
          target = goal;
        } else if (body['unlock'] == null && asked is int && asked >= 0) {
          target = asked < goal ? asked : goal;
        } else {
          return _error(400, 'Send {"progress": n} or {"unlock": true}.');
        }
        final mine = progress.putIfAbsent(me, () => {});
        final was = mine[id];
        if (was?.at != null || target <= (was?.progress ?? 0)) {
          return _ok({
            'achievement': _achievement(a, was),
            'unlockedNow': false,
          });
        }
        final now = DateTime.now();
        final last = _lastChange['$me/$id'];
        if (last != null && now.difference(last) < achievementPace) {
          return _error(429, 'Progress on $id changes at most once a second.');
        }
        _lastChange['$me/$id'] = now;
        final state = mine[id] = (
          progress: target,
          at: target >= goal ? '2026-12-11T10:00:00Z' : null,
        );
        return _ok({
          'achievement': _achievement(a, state),
          'unlockedNow': state.at != null,
        });
      case ('POST', ['boards', final id]):
        if (boards[id] == null) return _error(404, 'No leaderboard "$id".');
        final score = body['score'];
        if (score is! int || score < 0) {
          return _error(400, 'A score is a whole number from 0.');
        }
        final board = scores.putIfAbsent(id, () => {});
        final improved = score > (board[me] ?? -1);
        if (improved) board[me] = score;
        return _ok({
          'improved': improved,
          'best': board[me],
          'period': '2026-12-11',
        });
      case ('POST', ['events']):
        final events = (body['events'] as List).cast<Map<String, Object?>>();
        eventRequests.add(events);
        return _ok({'accepted': events.length});
    }
    return _error(404, 'There is no ${req.method} $path.');
  }

  List<Map<String, Object?>> _ranked(String board) {
    final entries = (scores[board] ?? const <String, int>{}).entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      for (final (i, e) in entries.indexed)
        {
          'rank': i + 1,
          'player': e.key,
          'name': 'Player ${e.key.substring(0, 6).toUpperCase()}',
          'score': e.value,
          'at': '2026-12-11T10:00:00.000Z',
        },
    ];
  }

  http.Response _change(Map<String, Stored> into, Map<String, Object?> body) {
    final set = (body['set'] as List? ?? const []).cast<Map<String, Object?>>();
    final delete = (body['delete'] as List? ?? const [])
        .cast<Map<String, Object?>>();
    final conflicts = <String, int>{};
    for (final c in [...set, ...delete]) {
      final key = c['key'] as String;
      final current = into[key]?.version ?? 0;
      if (c['ifVersion'] case final int v when v != current) {
        conflicts[key] = current;
      }
    }
    if (conflicts.isNotEmpty) {
      return http.Response(
        jsonEncode({
          'errors': ['Another device changed this first.'],
          'versions': conflicts,
        }),
        409,
        headers: {'content-type': 'application/json'},
      );
    }
    final versions = <String, int>{};
    for (final c in set) {
      final key = c['key'] as String;
      final version = (into[key]?.version ?? 0) + 1;
      into[key] = (value: c['value'], version: version);
      versions[key] = version;
    }
    for (final c in delete) {
      into.remove(c['key']);
      versions[c['key'] as String] = 0;
    }
    return _ok({'versions': versions});
  }

  http.Response _ok(Object json) => http.Response(
    jsonEncode(json),
    200,
    headers: {'content-type': 'application/json'},
  );

  http.Response _error(
    int status,
    String message, [
    Map<String, String> headers = const {},
  ]) => http.Response(
    jsonEncode({
      'errors': [message],
    }),
    status,
    headers: {'content-type': 'application/json', ...headers},
  );
}
