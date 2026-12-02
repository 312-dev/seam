# Checks a Seam MSIX (docs/windows-store.md).
#
#   check-windows-package.ps1 -Msix <file.msix>
#     Reads the package's AppxManifest.xml and signature and checks the
#     identity, capabilities and extensions the app relies on. Installs and
#     changes nothing.
#
#   check-windows-package.ps1 -Installed
#     After the test-signed copy is installed: walks through what only a
#     running packaged Seam can show (data folder, matrix: links reaching the
#     running app, the share sheet, the startup task) and reports what it can
#     read itself.
param(
  [string] $Msix,
  [switch] $Installed
)

$ErrorActionPreference = 'Stop'
$identityName = '312.devLLC.Seam-MatrixMessenger'
$publisher = 'CN=21612B8F-9232-419D-9360-A6D3A32E6474'
$toastClsid = '6f3c1a5e-8d24-4b7a-9c0e-5a2d7e41b9f3'
$taskId = 'SeamStartup'
$failures = 0

function Check([string] $what, [bool] $ok, [string] $actual) {
  if ($ok) {
    Write-Host "ok   $what" -ForegroundColor Green
  } else {
    Write-Host "FAIL $what (found: $actual)" -ForegroundColor Red
    $script:failures++
  }
}

if ($Msix) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $Msix))
  try {
    $entry = $zip.Entries | Where-Object FullName -eq 'AppxManifest.xml'
    $reader = New-Object System.IO.StreamReader($entry.Open())
    [xml] $manifest = $reader.ReadToEnd()
    $reader.Close()
  } finally {
    $zip.Dispose()
  }
  $ns = New-Object System.Xml.XmlNamespaceManager($manifest.NameTable)
  $ns.AddNamespace('m', 'http://schemas.microsoft.com/appx/manifest/foundation/windows10')
  $ns.AddNamespace('uap', 'http://schemas.microsoft.com/appx/manifest/uap/windows10')
  $ns.AddNamespace('uap10', 'http://schemas.microsoft.com/appx/manifest/uap/windows10/10')
  $ns.AddNamespace('desktop', 'http://schemas.microsoft.com/appx/manifest/desktop/windows10')
  $ns.AddNamespace('com', 'http://schemas.microsoft.com/appx/manifest/com/windows10')
  function Node([string] $xpath) { $manifest.SelectSingleNode($xpath, $ns) }

  $id = Node '/m:Package/m:Identity'
  Check 'identity name' ($id.Name -ceq $identityName) $id.Name
  Check 'publisher' ($id.Publisher -ceq $publisher) $id.Publisher
  Check 'version x.y.z.0' ($id.Version -match '^[1-9]\d*\.\d+\.\d+\.0$') $id.Version
  Check 'x64' ($id.ProcessorArchitecture -eq 'x64') $id.ProcessorArchitecture
  $family = Node '/m:Package/m:Dependencies/m:TargetDeviceFamily'
  Check 'Windows 10 2004 or later' ($family.MinVersion -eq '10.0.19041.0') $family.MinVersion

  $caps = @($manifest.SelectNodes('/m:Package/m:Capabilities/*', $ns) | ForEach-Object Name) | Sort-Object
  Check 'capabilities internetClient, runFullTrust' (($caps -join ',') -eq 'internetClient,runFullTrust') ($caps -join ',')

  $protocol = Node "//uap:Extension[@Category='windows.protocol']/uap:Protocol"
  Check 'matrix: protocol' ($protocol.Name -eq 'matrix') $protocol.Name

  $toast = Node "//desktop:Extension[@Category='windows.toastNotificationActivation']/desktop:ToastNotificationActivation"
  Check 'toast activator CLSID' ($toast.ToastActivatorCLSID -eq $toastClsid) $toast.ToastActivatorCLSID
  $server = Node '//com:ExeServer'
  $class = Node '//com:ExeServer/com:Class'
  Check 'COM server for the toast activator' ($class.Id -eq $toastClsid -and $server.Arguments -eq '-ToastActivated') "$($class.Id) $($server.Arguments)"

  # Added by scripts/make_msix.dart, read by windows/runner/share_target.cpp.
  $target = "//uap:Extension[@Category='windows.shareTarget']/uap:ShareTarget"
  $formats = @($manifest.SelectNodes("$target/uap:DataFormat", $ns) | ForEach-Object InnerText) -join ','
  Check 'share target for text, links, pictures, files' ($formats -eq 'Text,WebLink,Bitmap,StorageItems') $formats
  $anyFile = Node "$target/uap:SupportedFileTypes/uap:SupportsAnyFileType"
  Check 'share target takes any file type' ($null -ne $anyFile) 'none'

  $startup = Node "//desktop:Extension[@Category='windows.startupTask']"
  $task = Node "//desktop:Extension[@Category='windows.startupTask']/desktop:StartupTask"
  Check 'startup task, off until turned on' ($task.TaskId -eq $taskId -and $task.Enabled -eq 'false') "$($task.TaskId) $($task.Enabled)"
  $parameters = $startup.GetAttribute('Parameters', 'http://schemas.microsoft.com/appx/manifest/uap/windows10/10')
  Check 'startup task starts in the tray' ($parameters -eq '--hidden') $parameters

  $signature = Get-AuthenticodeSignature (Resolve-Path $Msix)
  Write-Host "signature: $($signature.Status) $($signature.SignerCertificate.Subject)"
}

if ($Installed) {
  $package = Get-AppxPackage -Name $identityName
  Check 'package installed' ($null -ne $package) 'none'
  if ($package) {
    $data = Join-Path $env:LOCALAPPDATA "Packages\$($package.PackageFamilyName)\LocalState"
    # Both builds take one single-instance lock (windows/runner/main.cpp), so
    # with the direct download Seam running this one would only bring it
    # forward.
    Write-Host "Quit any other Seam (tray > Quit). Start Seam - Matrix Messenger from Start, sign in, then press Enter."
    Read-Host | Out-Null
    Check 'settings in the package''s LocalState' (Test-Path (Join-Path $data 'shared_preferences.json')) $data
    $shared = Join-Path $env:APPDATA 'threeonetwo\Seam\shared_preferences.json'
    if (Test-Path $shared) {
      Write-Host "The direct download build's settings were last written $((Get-Item $shared).LastWriteTime); that must be before this test."
    }

    $before = @(Get-Process fluffychat -ErrorAction SilentlyContinue).Count
    Start-Process 'matrix:u/seam-check:example.org'
    Start-Sleep -Seconds 3
    $after = @(Get-Process fluffychat -ErrorAction SilentlyContinue).Count
    Check 'a matrix: link leaves one Seam running' ($after -eq $before) "$before then $after"
    Write-Host 'Seam should now show @seam-check:example.org. Press Enter.'
    Read-Host | Out-Null

    Write-Host 'In Edge, open a page and press Share; pick Seam - Matrix Messenger. Then in Explorer, right-click a photo > Share > Seam.'
    Write-Host 'Each time the share sheet should open as a dialog in Seam with the link or the photo in it; send one to a chat. Press Enter.'
    Read-Host | Out-Null
    $after = @(Get-Process fluffychat -ErrorAction SilentlyContinue).Count
    Check 'a share leaves one Seam running' ($after -eq $before) "$before then $after"

    $key = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$($package.PackageFamilyName)\$taskId"
    Write-Host "Turn Settings > Chat > Start with Windows on, then press Enter."
    Read-Host | Out-Null
    # Where Windows appears to record a package's startup tasks; read for
    # information only, Task Manager is the reference.
    $state = (Get-ItemProperty $key -ErrorAction SilentlyContinue).State
    Write-Host "Recorded task state, if any: '$state'"
    Write-Host 'Task Manager > Startup apps should list Seam as Enabled. Turn it off there, reopen Settings > Chat: the switch shows off, greyed, with the note.'
  }
}

if ($failures -gt 0) {
  Write-Host "$failures check(s) failed" -ForegroundColor Red
  exit 1
}
