import 'dart:js_interop';

@JS('window.location.reload')
external void _reload();

/// Load the page again, picking up the newest build.
void reloadPage() => _reload();
