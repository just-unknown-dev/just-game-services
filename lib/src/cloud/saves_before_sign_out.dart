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

/// Saves [auth]'s player's progress, if a `JustCloudSync` keeps it, for up
/// to [wait]: what isn't saved by then stays on the device for them.
@internal
Future<void> saveBeforeSignOut(
  JustCloudAuth auth, {
  Duration wait = const Duration(seconds: 5),
}) async {
  if (savesBeforeSignOut[auth] case final save?) {
    await save().timeout(wait, onTimeout: () {});
  }
}
