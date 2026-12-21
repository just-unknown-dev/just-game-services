/// What runs before a Just Cloud Services player signs out through the
/// engine.
library;

import 'package:flutter/foundation.dart';
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';

/// By sign-in: what saves the player's progress before they sign out. Set
/// by a started `JustCloudSync`; run by `JustCloudAuthProvider.signOut`.
@internal
final savesBeforeSignOut = Expando<Future<void> Function()>(
  'saves before sign-out',
);

/// By sign-in: what sends the player's achievements before they sign out.
/// Set by an initialized `JustCloudAchievementProvider`; run by
/// `JustCloudAuthProvider.signOut`.
@internal
final sendsBeforeSignOut = Expando<Future<void> Function()>(
  'sends before sign-out',
);

/// Saves [auth]'s player's progress, if a `JustCloudSync` keeps it, and
/// sends their achievements, if a `JustCloudAchievementProvider` does, for
/// up to [wait]: what isn't saved by then stays on the device for them.
@internal
Future<void> saveBeforeSignOut(
  JustCloudAuth auth, {
  Duration wait = const Duration(seconds: 5),
}) async {
  await Future.wait([
    for (final save in [savesBeforeSignOut[auth], sendsBeforeSignOut[auth]])
      if (save != null) save().timeout(wait, onTimeout: () {}),
  ]);
}
