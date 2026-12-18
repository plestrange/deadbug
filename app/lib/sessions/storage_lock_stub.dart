/// Off the web, one app has the storage: nothing to share it with.
Future<void> withStorageLock(
  Future<void> Function() body, {
  required bool exclusive,
}) => body();
