/// Signing in with Google through Firebase. The API is sent Firebase's ID token, which
/// says who you are; see api/src/deadbug_api/auth.py for how it's checked.
///
/// On the web, Firebase's own Google popup signs you in. On Android, the system's Google
/// account picker gives a Google ID token, which is exchanged for Firebase's.
library;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../config.dart';
import '../errors/error_log.dart';

/// Set up sign-in before the app starts, and wait until Firebase knows whether someone is
/// already signed in, so the first screen is the right one. In [background] (the import
/// with the app closed) there's no signing in, only the token of whoever already is.
Future<void> initAuth({bool background = false}) async {
  if (!Config.usesFirebase) return;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    // The app and the background import each run an engine in one process:
    // left to Firebase.initializeApp, two starting together both make the
    // default app and one fails. FirebaseSetup.kt makes it once, under a lock.
    // Every option Firebase.initializeApp compares against an existing app.
    final options = Config.firebaseOptions;
    try {
      await const MethodChannel('deadbug/firebase')
          .invokeMethod('ensureDefaultApp', {
            'apiKey': options.apiKey,
            'appId': options.appId,
            'projectId': options.projectId,
            'senderId': options.messagingSenderId,
            'storageBucket': options.storageBucket,
            'databaseUrl': options.databaseURL,
          });
    } catch (e, s) {
      // Not a reason to stop here, before the first screen: Firebase's own
      // setup below still works unless the background import starts too.
      await errorLog.record('async', 'Firebase setup: $e', s);
    }
  }
  await Firebase.initializeApp(options: Config.firebaseOptions);
  if (!kIsWeb && !background) {
    await GoogleSignIn.instance.initialize(
      serverClientId: Config.googleServerClientId,
    );
  }
  await FirebaseAuth.instance.authStateChanges().first;
}

/// Whether anyone needs to sign in: false with the dev key, which needs no sign-in.
bool get signedIn =>
    !Config.usesFirebase || FirebaseAuth.instance.currentUser != null;

/// Whose data this device holds while signed in: Firebase's id for the account, or "dev"
/// with the dev key; null when no one is signed in.
String? get signedInAccount =>
    Config.usesFirebase ? FirebaseAuth.instance.currentUser?.uid : 'dev';

/// The signed-in Google account's email, if signed in with Firebase.
String? get signedInEmail =>
    Config.usesFirebase ? FirebaseAuth.instance.currentUser?.email : null;

/// Thrown when signing in didn't work, with a message to show.
class SignInFailed implements Exception {
  SignInFailed(this.message);

  final String message;

  @override
  String toString() => message;
}

Future<void> signInWithGoogle() async {
  try {
    if (kIsWeb) {
      await FirebaseAuth.instance.signInWithPopup(GoogleAuthProvider());
      return;
    }
    final account = await GoogleSignIn.instance.authenticate();
    final idToken = account.authentication.idToken;
    if (idToken == null) throw SignInFailed('Google didn\'t say who you are.');
    await FirebaseAuth.instance.signInWithCredential(
      GoogleAuthProvider.credential(idToken: idToken),
    );
  } on GoogleSignInException catch (e) {
    if (e.code == GoogleSignInExceptionCode.canceled) return;
    throw SignInFailed(
      e.description ?? 'Google sign-in failed (${e.code.name}).',
    );
  } on FirebaseAuthException catch (e) {
    if (e.code == 'popup-closed-by-user' ||
        e.code == 'cancelled-popup-request') {
      return;
    }
    throw SignInFailed(e.message ?? 'Sign-in failed (${e.code}).');
  }
}

Future<void> signOut() async {
  signIns.signingOut();
  await FirebaseAuth.instance.signOut();
  if (!kIsWeb) await GoogleSignIn.instance.signOut();
}

/// [account]'s ID token, or null if someone else (or no one) is signed in now,
/// so an app still finishing for one account never sends with the next one's.
Future<String?> idTokenFor(String? account) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.uid != account) return null;
  return user.getIdToken();
}

/// A fresh ID token for the API (Firebase renews it when it's near expiry), or null.
Future<String?> idToken() async =>
    FirebaseAuth.instance.currentUser?.getIdToken();

/// Whether a sign-in that's gone was lost rather than ended, from what's happened this run.
class SignIns {
  var _wasSignedIn = false;
  var _onPurpose = false;

  /// Firebase says who's signed in now: someone, or no one (null).
  void changed(Object? user) {
    if (user != null) {
      _wasSignedIn = true;
      _onPurpose = false;
    }
  }

  /// Signing out from the menu.
  void signingOut() => _onPurpose = true;

  /// With no one signed in now ([signedIn] false): someone was signed in this run and
  /// didn't sign out from the menu, so Firebase dropped it (a security event on the
  /// account, or the browser's storage cleared). Not after signing out on purpose, nor on
  /// a browser that hasn't signed in since it opened the app.
  bool lost({required bool signedIn}) =>
      !signedIn && _wasSignedIn && !_onPurpose;
}

final signIns = SignIns();

/// See [SignIns.lost].
bool get signInLost => signIns.lost(signedIn: signedIn);

/// Changes to who's signed in, for redrawing and re-routing.
class AuthChanges extends ChangeNotifier {
  AuthChanges() {
    if (Config.usesFirebase) {
      FirebaseAuth.instance.authStateChanges().listen((user) {
        signIns.changed(user);
        notifyListeners();
      });
    }
  }
}

final authChanges = AuthChanges();

final signedInEmailProvider = Provider<String?>((ref) {
  void changed() => ref.invalidateSelf();
  authChanges.addListener(changed);
  ref.onDispose(() => authChanges.removeListener(changed));
  return signedInEmail;
});
