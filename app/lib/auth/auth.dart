/// Signing in with Google through Firebase. The API is sent Firebase's ID token, which
/// says who you are; see api/src/deadbug_api/auth.py for how it's checked.
///
/// On the web, Firebase's own Google popup signs you in. On Android, the system's Google
/// account picker gives a Google ID token, which is exchanged for Firebase's.
library;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../config.dart';

/// Set up sign-in before the app starts, and wait until Firebase knows whether someone is
/// already signed in, so the first screen is the right one. In [background] (the import
/// with the app closed) there's no signing in, only the token of whoever already is.
Future<void> initAuth({bool background = false}) async {
  if (!Config.usesFirebase) return;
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
  _signedOutOnPurpose = true;
  await FirebaseAuth.instance.signOut();
  if (!kIsWeb) await GoogleSignIn.instance.signOut();
}

/// A fresh ID token for the API (Firebase renews it when it's near expiry), or null.
Future<String?> idToken() async =>
    FirebaseAuth.instance.currentUser?.getIdToken();

/// Someone was signed in during this run, and hasn't signed out from the menu since.
bool _wasSignedIn = false;
bool _signedOutOnPurpose = false;

/// Signed out, but not by choice: Firebase dropped a sign-in this run (a security event on
/// the account, or the browser's storage cleared). Not after signing out from the menu, nor
/// on a browser that hasn't signed in since it opened the app.
bool get signInLost => !signedIn && _wasSignedIn && !_signedOutOnPurpose;

/// Changes to who's signed in, for redrawing and re-routing.
class AuthChanges extends ChangeNotifier {
  AuthChanges() {
    if (Config.usesFirebase) {
      FirebaseAuth.instance.authStateChanges().listen((user) {
        if (user != null) {
          _wasSignedIn = true;
          _signedOutOnPurpose = false;
        }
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
