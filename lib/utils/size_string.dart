// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// "100 MB" for [bytes]: units step by 1024 (so a 100 MiB limit reads
/// "100 MB", as the bridge's own `MaxFileSize` is written), with one decimal
/// below 100 and none above, and a ".0" dropped. Every size the app shows,
/// limits included, goes through this.
String formatSize(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  if (value < 1024) return '${value.round()} B';
  var unit = 0;
  String text(double v) {
    final digits = v >= 99.95 ? 0 : 1;
    final fixed = v.toStringAsFixed(digits);
    return fixed.endsWith('.0') ? fixed.substring(0, fixed.length - 2) : fixed;
  }

  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  // A value that rounds to 1024 belongs to the next unit.
  if (value >= 1023.95 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${text(value)} ${units[unit]}';
}

extension SizeString on num {
  String get sizeString => formatSize(this);
}
