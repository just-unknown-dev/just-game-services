import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_services/just_game_services.dart';

void main() {
  test('a storage is its kind and its name', () {
    // Built at run time, so equality is not identity.
    ServiceStorage persistent(String name) => ServiceStorage.persistent(name);
    ServiceStorage memory(String name) => ServiceStorage.memory(name);

    expect(persistent('a'), persistent('a'));
    expect(persistent('a').hashCode, persistent('a').hashCode);
    expect(persistent('a'), isNot(memory('a')));
    expect(memory('a'), isNot(memory('b')));
    expect(const ServiceStorage.none(), const ServiceStorage.none());
    expect({persistent('a'), persistent('a'), memory('a')}, hasLength(2));
    expect(
      const ServiceStorage.persistent(),
      const ServiceStorage.persistent('jge_engine'),
      reason: 'the file just_game_engine 1.x saved to',
    );
    expect(const ServiceStorage.memory().name, 'jge_engine');
  });

  test('it says what it is', () {
    const persistent = ServiceStorage.persistent('save');
    const memory = ServiceStorage.memory('save');
    const none = ServiceStorage.none();
    expect(
      [persistent.isPersistent, memory.isPersistent, none.isPersistent],
      [true, false, false],
    );
    expect(
      [persistent.isNone, memory.isNone, none.isNone],
      [false, false, true],
    );
    expect('$persistent', 'ServiceStorage.persistent(save)');
    expect('$memory', 'ServiceStorage.memory(save)');
    expect('$none', 'ServiceStorage.none()');
  });
}
