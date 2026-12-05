// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/size_string.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatSize', () {
    test('100 MiB, the Google Messages limit, reads 100 MB', () {
      expect(formatSize(100 * 1024 * 1024), '100 MB');
      expect(formatSize(104857600), '100 MB');
    });

    test('units step by 1024 and keep one decimal below 100', () {
      expect(formatSize(0), '0 B');
      expect(formatSize(1023), '1023 B');
      expect(formatSize(1024), '1 KB');
      expect(formatSize(1536), '1.5 KB');
      expect(formatSize(5 * 1024 * 1024 + 512 * 1024), '5.5 MB');
      expect(formatSize(1 << 30), '1 GB');
      expect(formatSize(2000 * 1024 * 1024), '2 GB');
    });

    test('a value that rounds up to the next unit moves to it', () {
      expect(formatSize(1024 * 1024 - 1), '1 MB');
    });

    test('the extension and the function agree', () {
      expect(104857600.sizeString, formatSize(104857600));
      expect((3 * 1024 * 1024).sizeString, '3 MB');
    });
  });
}
