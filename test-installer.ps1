param(
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$Payload
)

$ErrorActionPreference = 'Stop'
$installerPath = (Resolve-Path -LiteralPath $Installer).Path
$payloadPath = (Resolve-Path -LiteralPath $Payload).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ('orso-installer-test-' + [guid]::NewGuid())
$installRoot = Join-Path $root 'app'
$profileRoot = Join-Path $root 'profile'
$shortcutsRoot = Join-Path $root 'start-menu'
$registryKey = "HKCU:\Software\ORSO\InstallTests\$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $root, $profileRoot, $shortcutsRoot | Out-Null

$profileFiles = @{
    'user-marker.txt' = 'must remain'
    'library.json' = '{"schema_version":1,"games":[{"id":"fixture","name":"Сохранённая игра","playtime_minutes":42}]}'
    'modules\unknown.sqlite3' = "unknown sqlite bytes"
    'modules\unknown.sqlite3-wal' = "wal bytes"
    'modules\unknown.sqlite3-shm' = "shm bytes"
    'recovery\unfinished.tmp' = "unfinished user data"
}
$profileHashes = @{}
foreach ($entry in $profileFiles.GetEnumerator()) {
    $path = Join-Path $profileRoot $entry.Key
    New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
    [IO.File]::WriteAllText($path, $entry.Value)
    $profileHashes[$entry.Key] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}

$previousEnvironment = @{}
$passed = $false
foreach ($name in 'ORSO_INSTALL_TEST', 'ORSO_INSTALL_TEST_ROOT', 'ORSO_INSTALL_TEST_SHORTCUTS', 'ORSO_INSTALL_TEST_UNINSTALL_KEY', 'ORSO_DATA_DIR', 'APPDATA') {
    $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    $env:ORSO_INSTALL_TEST = '1'
    $env:ORSO_INSTALL_TEST_ROOT = $installRoot
    $env:ORSO_INSTALL_TEST_SHORTCUTS = $shortcutsRoot
    $env:ORSO_INSTALL_TEST_UNINSTALL_KEY = $registryKey
    $env:ORSO_DATA_DIR = $profileRoot
    $env:APPDATA = $root

    $install = Start-Process -FilePath $installerPath -ArgumentList '/Q' -WindowStyle Hidden -Wait -PassThru
    if ($install.ExitCode -ne 0) { throw "Installer exit code: $($install.ExitCode)" }
    $installedExe = Join-Path $installRoot 'orso-desktop-ui.exe'
    if (!(Test-Path -LiteralPath $installedExe -PathType Leaf)) { throw 'Installer did not create the application executable.' }
    if ((Get-FileHash -LiteralPath $installedExe -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $payloadPath -Algorithm SHA256).Hash) { throw 'Installed executable hash differs from the release payload.' }
    if (!(Test-Path -LiteralPath (Join-Path $installRoot 'orso.ico'))) { throw 'Installed icon is missing.' }
    if (!(Test-Path -LiteralPath (Join-Path $shortcutsRoot 'ORSO Rust.lnk'))) { throw 'Start menu shortcut is missing.' }
    if (!(Test-Path -LiteralPath $registryKey)) { throw 'Per-user uninstall registration is missing.' }
    $smoke = Start-Process -FilePath $installedExe -ArgumentList '--smoke' -WindowStyle Hidden -Wait -PassThru
    if ($smoke.ExitCode -ne 0) { throw "Installed application smoke failed: $($smoke.ExitCode)" }

    $unknownFile = Join-Path $installRoot 'user-added-note.txt'
    Set-Content -LiteralPath $unknownFile -Value 'preserve unknown install-folder file'
    $repair = Start-Process -FilePath $installerPath -ArgumentList '/Q' -WindowStyle Hidden -Wait -PassThru
    if ($repair.ExitCode -ne 0) { throw "Repair/reinstall exit code: $($repair.ExitCode)" }
    if (!(Test-Path -LiteralPath $unknownFile)) { throw 'Reinstall removed an unknown file from the application directory.' }

    $uninstallScript = Join-Path $installRoot 'uninstall.ps1'
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $uninstall = Start-Process -FilePath $powershell -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File', $uninstallScript, '-Silent') -WindowStyle Hidden -Wait -PassThru
    if ($uninstall.ExitCode -ne 0) { throw "Uninstaller exit code: $($uninstall.ExitCode)" }
    if (Test-Path -LiteralPath $installedExe) { throw 'Uninstaller left the application executable behind.' }
    if (!(Test-Path -LiteralPath $unknownFile)) { throw 'Uninstaller removed a file it did not install.' }
    if (Test-Path -LiteralPath $registryKey) { throw 'Uninstaller left its registry entry behind.' }
    if (Test-Path -LiteralPath (Join-Path $shortcutsRoot 'ORSO Rust.lnk')) { throw 'Uninstaller left the Start menu shortcut behind.' }
    foreach ($relative in $profileHashes.Keys) {
        $path = Join-Path $profileRoot $relative
        if (!(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $profileHashes[$relative]) {
            throw "Installer changed user data: $relative"
        }
    }
    Write-Output "PASS install, repair/reinstall, startup, uninstall, profile preservation. Fixture: $root"
    $passed = $true
} finally {
    foreach ($name in $previousEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name]) }
    if ($passed) {
        $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
        $resolvedRoot = [IO.Path]::GetFullPath($root)
        if ($resolvedRoot.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Leaf $resolvedRoot).StartsWith('orso-installer-test-', [StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $resolvedRoot -Recurse -Force
        }
    }
}
