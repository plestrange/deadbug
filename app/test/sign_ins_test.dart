import 'package:deadbug/auth/auth.dart';
import 'package:flutter_test/flutter_test.dart';

/// When a sign-in that's gone counts as lost, which keeps a workout on screen.
void main() {
  late SignIns s;
  setUp(() => s = SignIns());

  test('signed in, then dropped by Firebase: lost', () {
    s.changed('someone');
    expect(s.lost(signedIn: true), isFalse);
    s.changed(null);
    expect(s.lost(signedIn: false), isTrue);
  });

  test('signed out from the menu: not lost', () {
    s.changed('someone');
    s.signingOut();
    s.changed(null);
    expect(s.lost(signedIn: false), isFalse);
  });

  test('signing in again after that starts over', () {
    s.changed('someone');
    s.signingOut();
    s.changed(null);
    s.changed('someone'); // signed in again
    s.changed(null); // then dropped
    expect(s.lost(signedIn: false), isTrue);
  });

  test('never signed in this run (a fresh browser): not lost', () {
    s.changed(null);
    expect(s.lost(signedIn: false), isFalse);
  });
}
