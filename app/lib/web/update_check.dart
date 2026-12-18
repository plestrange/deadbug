/// A web tab left open keeps running the build it loaded. Each deploy writes
/// build.json with its build number (tool/deploy_web.sh); when the tab comes
/// back into view, compare, and offer to reload if a newer one is out.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

export 'reload_stub.dart'
    if (dart.library.js_interop) 'reload_web.dart'
    show reloadPage;

/// The build the server has now, if it's not [running]; null when it's the
/// same, unknown, or [running] is empty (a local build, which can't tell).
Future<String?> newerBuild(
  http.Client client,
  String running, {
  Uri? site,
}) async {
  if (running.isEmpty) return null;
  // The root, not next to the current route, which is rewritten to the app.
  final url = (site ?? Uri.base).resolve(
    '/build.json?at=${DateTime.now().millisecondsSinceEpoch}',
  );
  try {
    final response = await client.get(url);
    if (response.statusCode != 200) return null;
    final build = (jsonDecode(response.body) as Map<String, dynamic>)['build'];
    return build is String && build.isNotEmpty && build != running
        ? build
        : null;
  } catch (_) {
    return null; // offline, or an old deploy without the file
  }
}
