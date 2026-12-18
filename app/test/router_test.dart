import 'package:deadbug/router.dart';
import 'package:deadbug/sessions/session_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('where signing in or out sends you', () {
    test('signed out: to sign in', () {
      expect(signInRedirect('/plan', false), '/sign-in');
      expect(signInRedirect('/history', false), '/sign-in');
      expect(signInRedirect('/sign-in', false), isNull);
      // Signed out on purpose, or a browser that hasn't signed in: a
      // workout's address goes to sign-in too.
      expect(signInRedirect('/session/s1', false), '/sign-in');
    });

    test('a sign-in lost mid-workout leaves the workout on screen', () {
      expect(signInRedirect('/session/s1', false, lost: true), isNull);
      // Anywhere else, still to sign in.
      expect(signInRedirect('/plan', false, lost: true), '/sign-in');
    });

    test('signed in: away from sign-in, otherwise where you are', () {
      expect(signInRedirect('/sign-in', true), '/plan');
      expect(signInRedirect('/session/s1', true), isNull);
      expect(signInRedirect('/plan', true), isNull);
    });
  });

  testWidgets('signed out, the workout says it carries on', (tester) async {
    Future<void> show(bool signedIn) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SignedOutNotice(
            isSignedIn: () => signedIn,
            child: const Text('The workout'),
          ),
        ),
      ),
    );
    await show(false);
    expect(find.text('The workout'), findsOneWidget);
    expect(find.textContaining('signed out. Carry on'), findsOneWidget);
    await show(true);
    expect(find.text('The workout'), findsOneWidget);
    expect(find.textContaining('signed out'), findsNothing);
  });
}
