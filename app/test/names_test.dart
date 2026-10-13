import 'dart:convert';
import 'dart:io';

import 'package:deadbug/names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cases =
      (jsonDecode(
                File('../shared/exercise-name-key-cases.json')
                    .readAsStringSync(),
              )['cases']
              as List)
          .cast<Map<String, dynamic>>();

  for (final c in cases) {
    test('name key of "${c['name']}"', () {
      expect(exerciseNameKey(c['name'] as String), c['key']);
    });
  }
}
