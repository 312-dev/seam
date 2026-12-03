# Seam on the Microsoft Store

The Store build is an MSIX package that `msix` (a dev dependency) makes from
the `msix_config` block in `pubspec.yaml`, through `scripts/make_msix.dart`,
which adds what msix cannot declare (the share target) to the manifest
between msix's build and pack steps: product "Seam - Matrix Messenger",
identity `312.devLLC.Seam-MatrixMessenger`, publisher
`CN=21612B8F-9232-419D-9360-A6D3A32E6474`, as Partner Center's Product
identity page gives them. The Store signs the package; the version is
pubspec's `x.y.z` with `.0` added.

## Building

From the repository on Windows, after `flutter gen-l10n`:

```powershell
flutter build windows --release
# the unsigned package to upload
dart run scripts/make_msix.dart --store --build-windows false --output-path build\msix\store --output-name seam-store
# a copy for installing on a test PC
dart run scripts/make_msix.dart --build-windows false --output-path build\msix\test --output-name seam-test `
  --certificate-path <test.pfx> --certificate-password <password>
```

An unsigned package cannot be installed, hence the second copy. Its
certificate's subject must be the publisher above, so both packages have one
identity and one package family name. A throwaway one:

```sh
openssl req -x509 -newkey rsa:2048 -sha256 -days 365 -nodes \
  -subj "/CN=21612B8F-9232-419D-9360-A6D3A32E6474" \
  -addext "basicConstraints=critical,CA:FALSE" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=codeSigning" -keyout test.key -out test.crt
openssl pkcs12 -export -inkey test.key -in test.crt -out test.pfx \
  -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1
openssl x509 -in test.crt -outform der -out test.cer
```

`install_certificate: false` keeps msix from adding the certificate to
Windows. To install the test copy, a tester imports `test.cer` into Local
Machine > Trusted People first. Uninstall it before installing from the Store:
the two share an identity.

`scripts/check-windows-package.ps1 -Msix <file>` checks a package's manifest
without installing it; `-Installed` walks through the checks on a PC with the
test copy installed.

## What changes when packaged

`WindowsPackage.isPackaged` (`lib/utils/windows_package.dart`) is true in the
Store build and a side-loaded copy of it, by the same test the toast plugin
makes. Windows keeps a packaged app's registry writes and new AppData files in
a private copy, which decides most of these.

| | Direct download build | Packaged build |
|---|---|---|
| Data | `%APPDATA%\threeonetwo\Seam`, copied once from FluffyChat's folder | `%LOCALAPPDATA%\Packages\<family name>\LocalState`, starting signed out; removed on uninstall |
| Toast name and icon | registered under `dev.threeonetwo.seam` | from the manifest |
| Toast click with Seam closed | the plugin's own registration | manifest toast activator, CLSID `AppConfig.windowsNotificationGuid`; Seam starts with `-ToastActivated` |
| Start with Windows | HKCU Run entry `Seam` | startup task `SeamStartup`, off until turned on, starts with `--hidden`; the user may also turn it off in Windows |
| `matrix:` links | not registered | the manifest's protocol; a link opened while Seam runs is forwarded to it |
| Share sheet | not listed: a share target needs package identity | listed for text, links, pictures and files; what is shared opens the share sheet as a dialog in the main window (`windows/runner/share_target.cpp`, `WindowsActivation`), forwarded like a link when Seam runs |
| Updates | daily GitHub check, banner with the installer (`WindowsInstallerUpdater`); Settings > Updates turns the check off or runs it now | the Store only; no Updates section |

The two builds take the same single-instance lock (`windows/runner/main.cpp`),
so only one of them runs at a time; starting the other brings the running one
forward.
