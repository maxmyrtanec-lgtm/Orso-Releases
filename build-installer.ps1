param(
    [Parameter(Mandatory)][string]$Binary,
    [Parameter(Mandatory)][string]$Version,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'release'),
    [string]$SignTool,
    [switch]$AllowUnsignedCandidate
)

$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') {
    throw 'Version must be MAJOR.MINOR.PATCH.'
}
$binaryPath = (Resolve-Path -LiteralPath $Binary).Path
$signerPin = ($env:ORSO_UPDATE_SIGNER_THUMBPRINT -replace '\s', '').ToUpperInvariant()
if (!$AllowUnsignedCandidate) {
    if ($signerPin -notmatch '^[0-9A-F]{40}$') { throw 'Set ORSO_UPDATE_SIGNER_THUMBPRINT to the pinned ORSO Authenticode certificate, or use -AllowUnsignedCandidate only for local testing.' }
    $signature = Get-AuthenticodeSignature -LiteralPath $binaryPath
    if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate -or $signature.SignerCertificate.Thumbprint -ne $signerPin) {
        throw 'Application Authenticode signature does not match the pinned ORSO signer.'
    }
    if ([string]::IsNullOrWhiteSpace($SignTool)) { throw 'Pass -SignTool to sign the public setup executable.' }
    $signToolPath = (Resolve-Path -LiteralPath $SignTool).Path
}
$compilerPath = Join-Path $env:SystemRoot 'System32\iexpress.exe'
$iconPath = Join-Path $PSScriptRoot 'installer\orso.ico'
if (!(Test-Path -LiteralPath $compilerPath -PathType Leaf)) { throw 'Windows IExpress is unavailable.' }
if (!(Test-Path -LiteralPath $iconPath -PathType Leaf)) { throw 'The ORSO installer icon is missing.' }

function Assert-X64Executable([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $reader = [IO.BinaryReader]::new($stream)
    try {
        if ($stream.Length -lt 512 -or $reader.ReadUInt16() -ne 0x5A4D) { throw 'Payload has no DOS executable header.' }
        $stream.Position = 0x3c
        $offset = $reader.ReadUInt32()
        if ($offset -lt 0x40 -or $offset -gt $stream.Length - 26) { throw 'Payload PE header offset is invalid.' }
        $stream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) { throw 'Payload is not an x64 executable.' }
        $stream.Position = $offset + 24
        if ($reader.ReadUInt16() -ne 0x20b) { throw 'Payload does not use a PE32+ header.' }
    } finally { $reader.Dispose(); $stream.Dispose() }
}

Assert-X64Executable $binaryPath
$smoke = Start-Process -FilePath $binaryPath -ArgumentList '--smoke' -WindowStyle Hidden -Wait -PassThru
if ($smoke.ExitCode -ne 0) { throw "Application smoke failed with exit code $($smoke.ExitCode)." }

$out = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Path $out -Force | Out-Null
$workRoot = Join-Path $PSScriptRoot ('work\build-' + [guid]::NewGuid())
$stage = Join-Path $workRoot 'payload'
New-Item -ItemType Directory -Path $stage -Force | Out-Null
Copy-Item -LiteralPath $binaryPath -Destination (Join-Path $stage 'orso-desktop-ui.exe')
Copy-Item -LiteralPath $iconPath -Destination (Join-Path $stage 'orso.ico')
$installScript = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'installer\install.ps1') -Raw
$installScript = $installScript.Replace('@@VERSION@@', $Version)
Set-Content -LiteralPath (Join-Path $stage 'install.ps1') -Value $installScript -Encoding UTF8BOM
$uninstallScript = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'installer\uninstall.ps1') -Raw
Set-Content -LiteralPath (Join-Path $stage 'uninstall.ps1') -Value $uninstallScript -Encoding UTF8BOM
$launcher = @'
@echo off
setlocal
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
exit /b %errorlevel%
'@
Set-Content -LiteralPath (Join-Path $stage 'install.cmd') -Value $launcher -Encoding ASCII

$suffix = if ($AllowUnsignedCandidate) { '-UNSIGNED' } else { '' }
$setup = Join-Path $out "Orso-Setup-$Version-x64$suffix.exe"
if (Test-Path -LiteralPath $setup) { throw "Output already exists: $setup" }
$sed = Join-Path $workRoot 'Orso-Setup.sed'
$sedText = @"
[Version]
Class=IEXPRESS
SEDVersion=3
[Options]
PackagePurpose=InstallApp
ShowInstallProgramWindow=0
HideExtractAnimation=1
UseLongFileName=1
InsideCompressed=1
CAB_FixedSize=0
CAB_ResvCodeSigning=0
RebootMode=N
InstallPrompt=
DisplayLicense=
FinishMessage=
TargetName=$setup
FriendlyName=ORSO Rust Setup $Version
AppLaunched=cmd.exe /d /c install.cmd
PostInstallCmd=<None>
AdminQuietInstCmd=
UserQuietInstCmd=cmd.exe /d /c install.cmd -Silent
SourceFiles=SourceFiles
[Strings]
FILE0=orso-desktop-ui.exe
FILE1=orso.ico
FILE2=install.ps1
FILE3=uninstall.ps1
FILE4=install.cmd
[SourceFiles]
SourceFiles0=$stage
[SourceFiles0]
%FILE0%=
%FILE1%=
%FILE2%=
%FILE3%=
%FILE4%=
"@
Set-Content -LiteralPath $sed -Value $sedText -Encoding ASCII
$compile = Start-Process -FilePath $compilerPath -ArgumentList @('/N', '/Q', '/M', $sed) -WindowStyle Hidden -Wait -PassThru
if ($compile.ExitCode -ne 0 -or !(Test-Path -LiteralPath $setup -PathType Leaf)) { throw "IExpress failed to create the installer (exit $($compile.ExitCode))." }

if (!$AllowUnsignedCandidate) {
    & $signToolPath sign /sha1 $signerPin /fd SHA256 /tr https://timestamp.digicert.com /td SHA256 $setup
    if ($LASTEXITCODE -ne 0) { throw "Authenticode signing failed with code $LASTEXITCODE" }
    $setupSignature = Get-AuthenticodeSignature -LiteralPath $setup
    if ($setupSignature.Status -ne 'Valid' -or $null -eq $setupSignature.SignerCertificate -or $setupSignature.SignerCertificate.Thumbprint -ne $signerPin) {
        throw 'Installer Authenticode signature does not match the pinned ORSO signer.'
    }
}

$payloadHash = (Get-FileHash -LiteralPath $binaryPath -Algorithm SHA256).Hash
$setupHash = (Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash
@"
Version: $Version
Payload SHA-256: $payloadHash
Installer SHA-256: $setupHash
Signature: unsigned candidate; do not publish
"@ | Set-Content -LiteralPath (Join-Path $out 'SHA256SUMS.txt') -Encoding UTF8
Write-Output "Unsigned installer candidate: $setup"
