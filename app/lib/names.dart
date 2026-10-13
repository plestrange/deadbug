/// Exercise name matching: the Dart twin of the API's deadbug_api.names.
///
/// Two custom exercises clash when their names have the same key: case, spaces,
/// punctuation and simple plurals are ignored, so "Bird dogs", "bird-dog" and
/// "Birddog" all match. Both versions are tested against
/// shared/exercise-name-key-cases.json, so they can't drift apart.
library;

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

String _singular(String word) {
  if (word.length <= 2 || word.endsWith('ss')) return word;
  if (word.endsWith('ies')) return '${word.substring(0, word.length - 3)}y';
  for (final ending in ['ches', 'shes', 'xes', 'sses']) {
    if (word.endsWith(ending)) return word.substring(0, word.length - 2);
  }
  if (word.endsWith('s')) return word.substring(0, word.length - 1);
  return word;
}

String exerciseNameKey(String name) =>
    _word.allMatches(name.toLowerCase()).map((m) => _singular(m[0]!)).join();
