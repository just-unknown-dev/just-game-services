/// Where the game services keep what they save.
library;

enum _Kind { persistent, memory, none }

/// Where a service keeps what it saves — achievements unlocked, balances,
/// items.
///
/// Services that name the same storage share one database, opened when the
/// first of them starts and closed when the last one stops
/// (`ServiceDatabases`). A [ServiceStorage.memory] database belongs to one
/// engine. A [ServiceStorage.persistent] one is a file on the device, so
/// every engine in the app that names it shares it.
final class ServiceStorage {
  /// On disk, in the database called [name]. The default, `jge_engine`, is
  /// the file just_game_engine 1.x saved to, so saved progress carries over.
  const ServiceStorage.persistent([this.name = 'jge_engine'])
    : _kind = _Kind.persistent;

  /// In memory only: gone when the engine is. For tests, and games that
  /// save elsewhere.
  const ServiceStorage.memory([this.name = 'jge_engine'])
    : _kind = _Kind.memory;

  /// Nothing kept: the service works from memory, as it does when a
  /// database cannot be opened.
  const ServiceStorage.none() : name = '', _kind = _Kind.none;

  /// The database's name.
  final String name;
  final _Kind _kind;

  /// Whether it is saved to disk.
  bool get isPersistent => _kind == _Kind.persistent;

  /// Whether nothing is kept.
  bool get isNone => _kind == _Kind.none;

  @override
  bool operator ==(Object other) =>
      other is ServiceStorage && other.name == name && other._kind == _kind;

  @override
  int get hashCode => Object.hash(name, _kind);

  @override
  String toString() => switch (_kind) {
    _Kind.persistent => 'ServiceStorage.persistent($name)',
    _Kind.memory => 'ServiceStorage.memory($name)',
    _Kind.none => 'ServiceStorage.none()',
  };
}
