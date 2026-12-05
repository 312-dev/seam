// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Whether Seam runs from its MSIX package, the Microsoft Store build, and
/// what changes when it does (see docs/windows-store.md).
library;

export 'windows_package_stub.dart'
    if (dart.library.ffi) 'windows_package_ffi.dart';
