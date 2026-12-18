import 'dart:js_interop';

/// The browser's Web Locks, shared by every tab of this site.
@JS('navigator.locks')
external _LockManager? get _locks;

extension type _LockManager._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> request(
    String name,
    _LockOptions options,
    JSFunction callback,
  );
}

extension type _LockOptions._(JSObject _) implements JSObject {
  external factory _LockOptions({String mode});
}

/// Run [body] holding the tabs' storage lock: [exclusive] for an account
/// switch, shared for an account write, so no tab writes while another
/// switches, and two tabs never switch at once.
Future<void> withStorageLock(
  Future<void> Function() body, {
  required bool exclusive,
}) async {
  final locks = _locks;
  if (locks == null) return body(); // an old browser: one tab at a time, then
  Object? error;
  StackTrace? stack;
  await locks
      .request(
        'deadbug_account_data',
        _LockOptions(mode: exclusive ? 'exclusive' : 'shared'),
        ((JSAny? _) => () async {
          try {
            await body();
          } catch (e, s) {
            error = e;
            stack = s;
          }
        }().toJS).toJS,
      )
      .toDart;
  if (error case final e?) Error.throwWithStackTrace(e, stack!);
}
