import 'package:deadbug/router.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('where signing in or out sends you', () {
    test('signed out: to sign in, but not out of a workout', () {
      expect(signInRedirect('/plan', false), '/sign-in');
      expect(signInRedirect('/history', false), '/sign-in');
      expect(signInRedirect('/sign-in', false), isNull);
      // Firebase dropped the sign-in mid-workout: the workout stays.
      expect(signInRedirect('/session/s1', false), isNull);
    });

    test('signed in: away from sign-in, otherwise where you are', () {
      expect(signInRedirect('/sign-in', true), '/plan');
      expect(signInRedirect('/session/s1', true), isNull);
      expect(signInRedirect('/plan', true), isNull);
    });
  });
}
