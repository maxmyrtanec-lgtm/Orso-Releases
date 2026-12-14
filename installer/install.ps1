param([switch]$Silent)

$ErrorActionPreference = 'Stop'
$appName = 'ORSO Rust'
$appVersion = '@@VERSION@@'
$isTest = $env:ORSO_INSTALL_TEST -eq '1'

if ($isTest) {
    foreach ($required in 'ORSO_INSTALL_TEST_ROOT', 'ORSO_INSTALL_TEST_SHORTCUTS', 'ORSO_INSTALL_TEST_UNINSTALL_KEY') {
        if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($required))) {
            throw "Missing isolated installer test setting: $required"
        }
    }
    $installRoot = [IO.Path]::GetFullPath($env:ORSO_INSTALL_TEST_ROOT)
    $shortcutRoot = [IO.Path]::GetFullPath($env:ORSO_INSTALL_TEST_SHORTCUTS)
    $uninstallKey = $env:ORSO_INSTALL_TEST_UNINSTALL_KEY
} else {
    $installRoot = Join-Path $env:LOCALAPPDATA 'Programs\ORSO Rust'
    $shortcutRoot = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\ORSO Rust'
    $uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ORSORust'
}

function Show-InstallMessage([string]$Message, [string]$Title, [bool]$Confirm = $false) {
    Add-Type -AssemblyName System.Windows.Forms
    $buttons = if ($Confirm) { [Windows.Forms.MessageBoxButtons]::YesNo } else { [Windows.Forms.MessageBoxButtons]::OK }
    $icon = if ($Confirm) { [Windows.Forms.MessageBoxIcon]::Question } else { [Windows.Forms.MessageBoxIcon]::Information }
    [Windows.Forms.MessageBox]::Show($Message, $Title, $buttons, $icon)
}

if (!$Silent -and !$isTest) {
    $answer = Show-InstallMessage 'Установить ORSO для текущего пользователя? Профиль и библиотека игр сохраняются отдельно от приложения.' $appName $true
    if ($answer -ne [Windows.Forms.DialogResult]::Yes) { exit 0 }
}

$payload = Join-Path $PSScriptRoot 'orso-desktop-ui.exe'
$icon = Join-Path $PSScriptRoot 'orso.ico'
$uninstaller = Join-Path $PSScriptRoot 'uninstall.ps1'
foreach ($requiredFile in @($payload, $icon, $uninstaller)) {
    if (!(Test-Path -LiteralPath $requiredFile -PathType Leaf)) { throw "Installer payload is incomplete: $([IO.Path]::GetFileName($requiredFile))" }
}

$targetExe = Join-Path $installRoot 'orso-desktop-ui.exe'
$running = Get-CimInstance Win32_Process -Filter "Name='orso-desktop-ui.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -and [IO.Path]::GetFullPath($_.ExecutablePath).Equals($targetExe, [StringComparison]::OrdinalIgnoreCase) }
if ($running) {
    if (!$Silent -and !$isTest) { Show-InstallMessage 'Закройте ORSO и повторите установку.' $appName | Out-Null }
    exit 1618
}

New-Item -ItemType Directory -Path $installRoot, $shortcutRoot -Force | Out-Null
Copy-Item -LiteralPath $payload -Destination $targetExe -Force
Copy-Item -LiteralPath $icon -Destination (Join-Path $installRoot 'orso.ico') -Force
Copy-Item -LiteralPath $uninstaller -Destination (Join-Path $installRoot 'uninstall.ps1') -Force

$shell = New-Object -ComObject WScript.Shell
$launchShortcut = $shell.CreateShortcut((Join-Path $shortcutRoot 'ORSO Rust.lnk'))
$launchShortcut.TargetPath = $targetExe
$launchShortcut.WorkingDirectory = $installRoot
$launchShortcut.IconLocation = (Join-Path $installRoot 'orso.ico')
$launchShortcut.Save()
$removeShortcut = $shell.CreateShortcut((Join-Path $shortcutRoot 'Удалить ORSO.lnk'))
$removeShortcut.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$removeShortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $installRoot 'uninstall.ps1') + '"'
$removeShortcut.WorkingDirectory = $installRoot
$removeShortcut.IconLocation = (Join-Path $installRoot 'orso.ico')
$removeShortcut.Save()

New-Item -Path $uninstallKey -Force | Out-Null
$uninstallValues = @{
    DisplayName = $appName
    DisplayVersion = $appVersion
    Publisher = 'ORSO'
    InstallLocation = $installRoot
    DisplayIcon = (Join-Path $installRoot 'orso.ico')
    UninstallString = ('"' + (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') + '" -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $installRoot 'uninstall.ps1') + '"')
    QuietUninstallString = ('"' + (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') + '" -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $installRoot 'uninstall.ps1') + '" -Silent')
    NoModify = 1
    NoRepair = 1
}
foreach ($entry in $uninstallValues.GetEnumerator()) {
    New-ItemProperty -Path $uninstallKey -Name $entry.Key -Value $entry.Value -PropertyType String -Force | Out-Null
}

# Retire only the previous Rust Inno Setup registration after the replacement is installed.
if (!$isTest) {
    $legacyKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{57C0F163-B45A-43D2-BE60-C2676F4B22C0}_is1'
    if (Test-Path -LiteralPath $legacyKey) { Remove-Item -LiteralPath $legacyKey -Recurse -Force }
    foreach ($legacyFile in 'unins000.exe', 'unins000.dat') {
        $path = Join-Path $installRoot $legacyFile
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
    }
}

if (!$Silent -and !$isTest) { Show-InstallMessage 'ORSO установлен. Запустите его через меню «Пуск».' $appName | Out-Null }
