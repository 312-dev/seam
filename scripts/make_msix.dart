// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Makes Seam's MSIX package as `dart run msix:create` does, with what
/// msix cannot declare added to its AppxManifest.xml: Seam as a target of
/// the Windows share sheet (see docs/windows-store.md).
///
/// Run it as `dart run scripts/make_msix.dart` with the options
/// `msix:create` takes. It runs `msix:build`, adds to the manifest that
/// leaves in the build folder, then runs `msix:pack`, both with the options
/// given.
library;

import 'dart:io';

/// The share sheet's entry for Seam, as the packaged runner reads it
/// (windows/runner/share_target.cpp): text, links, pictures, and files of
/// any type, which Seam sends as attachments, as on Android.
const shareTargetExtension = '''
        <uap:Extension Category="windows.shareTarget">
          <uap:ShareTarget>
            <uap:SupportedFileTypes>
              <uap:SupportsAnyFileType/>
            </uap:SupportedFileTypes>
            <uap:DataFormat>Text</uap:DataFormat>
            <uap:DataFormat>WebLink</uap:DataFormat>
            <uap:DataFormat>Bitmap</uap:DataFormat>
            <uap:DataFormat>StorageItems</uap:DataFormat>
          </uap:ShareTarget>
        </uap:Extension>
''';

/// [manifest] with [shareTargetExtension] among its application's
/// extensions, or as they are when it has it already.
String withShareTarget(String manifest) {
  if (manifest.contains('Category="windows.shareTarget"')) return manifest;
  final applicationEnd = manifest.indexOf('</Application>');
  if (applicationEnd == -1) {
    throw const FormatException('The manifest declares no application');
  }
  final application = manifest.lastIndexOf('<Application ', applicationEnd);
  final extensionsEnd = manifest.lastIndexOf('</Extensions>', applicationEnd);
  if (extensionsEnd > application) {
    // On a line of its own, before the one that closes the extensions.
    final line = manifest.lastIndexOf('\n', extensionsEnd) + 1;
    final at = line > application ? line : extensionsEnd;
    return manifest.replaceRange(at, at, shareTargetExtension);
  }
  return manifest.replaceRange(
    applicationEnd,
    applicationEnd,
    '<Extensions>\n$shareTargetExtension      </Extensions>\n      ',
  );
}

/// Where `msix:build` leaves the manifest for [arguments].
String manifestPath(List<String> arguments) {
  final mode = arguments.contains('--debug') ? 'Debug' : 'Release';
  return 'build/windows/x64/runner/$mode/AppxManifest.xml';
}

Future<void> main(List<String> arguments) async {
  await _dart(['run', 'msix:build', ...arguments]);
  final manifest = File(manifestPath(arguments));
  manifest.writeAsStringSync(withShareTarget(manifest.readAsStringSync()));
  stdout.writeln('Added the share target to ${manifest.path}');
  await _dart(['run', 'msix:pack', ...arguments]);
}

Future<void> _dart(List<String> arguments) async {
  final process = await Process.start(
    Platform.resolvedExecutable,
    arguments,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) {
    stderr.writeln('dart ${arguments.join(' ')} failed with exit code $code');
    exit(code);
  }
}
