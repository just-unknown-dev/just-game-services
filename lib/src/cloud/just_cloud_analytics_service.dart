/// Just Cloud Services' analytics, started and stopped with the engine.
library;

import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';

/// Starts [analytics] when the engine initializes and stops it when the
/// engine is disposed:
///
/// ```dart
/// final analytics = JustCloudAnalytics(auth);
/// final engine = Engine(
///   config: EngineConfig(
///     services: [
///       AuthManager()..registerProvider(JustCloudAuthProvider(auth)),
///       JustCloudAnalyticsService(analytics),
///     ],
///   ),
/// );
/// await engine.initialize();
/// analytics.logEvent('level_complete', {'level': 3, 'stars': 2});
/// ```
///
/// Starting sends `session_start`, and stopping `session_end` and what's
/// waiting; `JustCloudAnalytics` says the rest.
final class JustCloudAnalyticsService implements EngineService {
  /// Starts and stops [analytics] with the engine.
  JustCloudAnalyticsService(this.analytics);

  /// The SDK's analytics this service starts and stops.
  final JustCloudAnalytics analytics;

  @override
  Future<void> start(ServiceContext context) => analytics.start();

  @override
  Future<void> stop() => analytics.stop();
}
