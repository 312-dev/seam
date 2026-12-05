// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import '../../scripts/make_msix.dart';

const _uap = 'http://schemas.microsoft.com/appx/manifest/uap/windows10';

/// The shape of the manifest msix 3.18 writes for Seam's msix_config: the
/// application's extensions, then the COM server, in one Extensions element.
const _built = '''<?xml version="1.0" encoding="utf-8"?>
  <Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
          xmlns:uap="$_uap"
          xmlns:desktop="http://schemas.microsoft.com/appx/manifest/desktop/windows10"
          xmlns:com="http://schemas.microsoft.com/appx/manifest/com/windows10"
          IgnorableNamespaces="uap3 desktop">
    <Applications>
      <Application Id="fluffychat" Executable="fluffychat.exe" EntryPoint="Windows.FullTrustApplication">
        <uap:VisualElements DisplayName="Seam - Matrix Messenger"/>
        <Extensions>
  <uap:Extension Category="windows.protocol">
            <uap:Protocol Name="matrix">
                <uap:DisplayName>matrix URI Scheme</uap:DisplayName>
            </uap:Protocol>
        </uap:Extension>
  <com:Extension Category="windows.comServer">
          <com:ComServer/>
        </com:Extension>
        </Extensions>
      </Application>
    </Applications>
  </Package>''';

void main() {
  Iterable<XmlElement> shareTargets(String manifest) => XmlDocument.parse(
    manifest,
  ).findAllElements('Extension', namespace: _uap).where(
    (extension) => extension.getAttribute('Category') == 'windows.shareTarget',
  );

  group('the share target added to the manifest msix writes', () {
    test('is one of the application\'s extensions', () {
      final targets = shareTargets(withShareTarget(_built));
      expect(targets, hasLength(1));
      final extensions = targets.single.parentElement!;
      expect(extensions.localName, 'Extensions');
      expect(extensions.parentElement!.localName, 'Application');
      // The others are still there.
      expect(extensions.childElements, hasLength(3));
    });

    test('takes text, links, pictures and files of any type', () {
      final target = shareTargets(
        withShareTarget(_built),
      ).single.getElement('uap:ShareTarget')!;
      expect(
        target.findElements('uap:DataFormat').map((format) => format.innerText),
        ['Text', 'WebLink', 'Bitmap', 'StorageItems'],
      );
      expect(
        target
            .getElement('uap:SupportedFileTypes')!
            .getElement('uap:SupportsAnyFileType'),
        isNotNull,
      );
    });

    test('is added once, however often the manifest goes through', () {
      final once = withShareTarget(_built);
      expect(withShareTarget(once), once);
    });

    test('comes with an Extensions element of its own when the application '
        'has none', () {
      final bare = _built.replaceFirst(
        RegExp(r'<Extensions>.*</Extensions>\s*', dotAll: true),
        '',
      );
      expect(bare, isNot(contains('Extensions')));
      final extensions = shareTargets(
        withShareTarget(bare),
      ).single.parentElement!;
      expect(extensions.localName, 'Extensions');
      expect(extensions.parentElement!.localName, 'Application');
    });

    test('refuses a manifest without an application', () {
      expect(
        () => withShareTarget('<Package></Package>'),
        throwsFormatException,
      );
    });
  });

  test('the manifest is the one msix:build leaves for the build asked for', () {
    expect(
      manifestPath(['--store']),
      'build/windows/x64/runner/Release/AppxManifest.xml',
    );
    expect(
      manifestPath(['--debug', '--build-windows', 'false']),
      'build/windows/x64/runner/Debug/AppxManifest.xml',
    );
  });

  test('the runner reads each data format the share target declares', () {
    final runner = File(
      'windows/runner/share_target.cpp',
    ).readAsStringSync();
    for (final format in ['Text', 'WebLink', 'Bitmap', 'StorageItems']) {
      expect(runner, contains('StandardDataFormats::$format()'));
    }
  });
}
