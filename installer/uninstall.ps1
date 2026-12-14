param([switch]$Silent)

$ErrorActionPreference = 'Stop'
$appRoot = [IO.Path]::GetFullPath($PSScriptRoot)
$isTest = $env:ORSO_INSTALL_TEST -eq '1'
if ($isTest) {
    $shortcutRoot = [IO.Path]::GetFullPath($env:ORSO_INSTALL_TEST_SHORTCUTS)
    $uninstallKey = $env:ORSO_INSTALL_TEST_UNINSTALL_KEY
} else {
    $shortcutRoot = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\ORSO Rust'
    $uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ORSORust'
}

if (!$Silent -and !$isTest) {
    Add-Type -AssemblyName System.Windows.Forms
    $choice = [Windows.Forms.MessageBox]::Show('Удалить приложение ORSO? Профиль и библиотека игр останутся на этом компьютере.', 'ORSO Rust', [Windows.Forms.MessageBoxButtons]::YesNo, [Windows.Forms.MessageBoxIcon]::Question)
    if ($choice -ne [Windows.Forms.DialogResult]::Yes) { exit 0 }
}

$targetExe = Join-Path $appRoot 'orso-desktop-ui.exe'
$running = Get-CimInstance Win32_Process -Filter "Name='orso-desktop-ui.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -and [IO.Path]::GetFullPath($_.ExecutablePath).Equals($targetExe, [StringComparison]::OrdinalIgnoreCase) }
if ($running) { throw 'Close ORSO before uninstalling it.' }

foreach ($shortcut in @('ORSO Rust.lnk', 'Удалить ORSO.lnk')) {
    $path = Join-Path $shortcutRoot $shortcut
    if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
}
if (Test-Path -LiteralPath $uninstallKey) { Remove-Item -LiteralPath $uninstallKey -Recurse -Force }

# Remove only files owned by this installer; leave unknown files and user data intact.
foreach ($file in @('orso-desktop-ui.exe', 'orso.ico', 'uninstall.ps1', 'unins000.exe', 'unins000.dat')) {
    $path = Join-Path $appRoot $file
    if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
}
if ((Test-Path -LiteralPath $appRoot -PathType Container) -and !(Get-ChildItem -LiteralPath $appRoot -Force | Select-Object -First 1)) {
    Remove-Item -LiteralPath $appRoot -Force
}
