<#
.SYNOPSIS
    Builds the packages of Light of Huedot for Windows into windows/dist: an MSIX for each architecture and,
    when asked, the package that is uploaded to the Microsoft Store.

.DESCRIPTION
    Runs on Windows only (the WinUI XAML compiler, MakePri, MakeAppx and signtool are Windows tools).

      1. MSIX     single-project MSIX of src/LightOfHuedot.App,
                  self-contained                               -> windows/dist/LightOfHuedot-<v>-<arch>.msix
      2. Store    the unsigned packages of every architecture
                  in one bundle (-StoreBundle)                 -> windows/dist/store/LightOfHuedot-<v4>.msixbundle
                                                                  windows/dist/store/LightOfHuedot-<v4>.msixupload

IDENTITY
    The package's identity is not in the repository: Package.appxmanifest holds placeholders. The real values
    are read from the environment while a package is built, and the manifest is put back afterwards.

      LIGHTOFHUEDOT_MSIX_IDENTITY                 Package/Identity/Name, as Partner Center shows it
      LIGHTOFHUEDOT_MSIX_PUBLISHER                Package/Identity/Publisher (CN=...), as Partner Center shows it
      LIGHTOFHUEDOT_MSIX_PUBLISHER_DISPLAY_NAME   Package/Properties/PublisherDisplayName

    Without them the placeholders stay: such a package installs and runs for testing, and the Store refuses it.
    The values are never written to the log.

SIGNING
    The Store signs what is uploaded to it, so the Store package is left unsigned. An unsigned MSIX cannot be
    installed by hand; -SelfSignForTesting signs the packages for each architecture with a certificate that is
    made here, lives for 30 days, and is good for nothing else. Only its public part is kept
    (windows/dist/LightOfHuedot-test-signing.cer): a test computer trusts it by importing it into
    Local Machine > Trusted People. No certificate, key or password is ever in the repository.

.PARAMETER Version
    Product version (major.minor.patch). Default: <Version> of windows/Directory.Build.props.

.PARAMETER PackageVersion
    The four-part version of the package; the Store wants the last part to be 0. Default: <Version>.0, or
    major.minor.<BUILD_NUMBER>.0 when the environment variable BUILD_NUMBER is set.

.PARAMETER Platforms
    x64 and arm64 (both by default).

.PARAMETER SelfSignForTesting
    Signs the MSIX of each architecture with a throwaway certificate, so it can be installed on a test computer.

.PARAMETER StoreBundle
    Also writes the unsigned bundle for the Store, holding every architecture that was built.

.EXAMPLE
    pwsh windows/scripts/package-windows.ps1 -SelfSignForTesting

.EXAMPLE
    pwsh windows/scripts/package-windows.ps1 -StoreBundle
#>
#Requires -Version 7.2
[CmdletBinding()]
param(
    [string] $Version,
    [string] $PackageVersion,
    [ValidateSet('x64', 'arm64')]
    [string[]] $Platforms = @('x64', 'arm64'),
    [string] $Configuration = 'Release',
    [switch] $SelfSignForTesting,
    [switch] $StoreBundle
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (-not $IsWindows) { throw 'package-windows.ps1 runs on Windows only (WinUI, MakePri, MakeAppx, signtool).' }

$WindowsDir = Split-Path -Parent $PSScriptRoot
$RepoRoot = Split-Path -Parent $WindowsDir
$Dist = Join-Path $WindowsDir 'dist'
$Staging = Join-Path $WindowsDir 'artifacts/package'
$AppProject = Join-Path $WindowsDir 'src/LightOfHuedot.App/LightOfHuedot.App.csproj'
$BuildProps = Join-Path $WindowsDir 'Directory.Build.props'
$Manifest = Join-Path $WindowsDir 'src/LightOfHuedot.App/Package.appxmanifest'
$ManifestNamespace = 'http://schemas.microsoft.com/appx/manifest/foundation/windows10'

function Invoke-Tool {
    param([Parameter(Mandatory)] [string] $FilePath, [string[]] $Arguments = @(), [switch] $Quiet)
    # The command line is shown only when it holds nothing of the package's identity.
    if (-not $Quiet) { Write-Host "> $FilePath $($Arguments -join ' ')" -ForegroundColor DarkGray }
    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$(Split-Path -Leaf $FilePath) failed with exit code $LASTEXITCODE" }
}

function Get-ProjectVersion {
    $xml = [xml](Get-Content -Raw $BuildProps)
    $node = $xml.SelectSingleNode('/Project/PropertyGroup/Version')
    if ($null -eq $node) { throw "No <Version> in $BuildProps" }
    return $node.InnerText.Trim()
}

function Find-SdkTool([string] $Name) {
    $packages = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $HOME '.nuget/packages' }
    $roots = @(
        (Join-Path $packages 'microsoft.windows.sdk.buildtools'),   # restored by the app build
        (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin')    # Windows SDK
    )
    # The tools are run on the computer that builds: its own architecture first, x64 (emulated on ARM) otherwise.
    $own = if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'Arm64') { 'arm64' } else { 'x64' }
    $found = foreach ($root in $roots) {
        if (Test-Path $root) { Get-ChildItem $root -Recurse -Filter $Name -ErrorAction SilentlyContinue }
    }
    $tool = $found | Where-Object { $_.Directory.Name -eq $own } | Sort-Object FullName -Descending | Select-Object -First 1
    if ($null -eq $tool) {
        $tool = $found | Where-Object { $_.Directory.Name -eq 'x64' } | Sort-Object FullName -Descending | Select-Object -First 1
    }
    if ($null -eq $tool) { throw "$Name not found (Windows SDK or the Microsoft.Windows.SDK.BuildTools package)" }
    return $tool.FullName
}

function Read-Manifest {
    $xml = [xml]::new()
    $xml.PreserveWhitespace = $true
    $xml.Load($Manifest)
    return $xml
}

function Get-ManifestPublisher {
    $xml = Read-Manifest
    $ns = [Xml.XmlNamespaceManager]::new($xml.NameTable)
    $ns.AddNamespace('m', $ManifestNamespace)
    return $xml.SelectSingleNode('/m:Package/m:Identity', $ns).GetAttribute('Publisher')
}

function Set-MsixIdentity([string] $Name, [string] $Publisher, [string] $Version, [string] $PublisherDisplayName) {
    $xml = Read-Manifest
    $ns = [Xml.XmlNamespaceManager]::new($xml.NameTable)
    $ns.AddNamespace('m', $ManifestNamespace)
    $identity = $xml.SelectSingleNode('/m:Package/m:Identity', $ns)
    if ($Name) { $identity.SetAttribute('Name', $Name) }
    if ($Publisher) { $identity.SetAttribute('Publisher', $Publisher) }
    $identity.SetAttribute('Version', $Version)
    if ($PublisherDisplayName) {
        $xml.SelectSingleNode('/m:Package/m:Properties/m:PublisherDisplayName', $ns).InnerText = $PublisherDisplayName
    }
    $xml.Save($Manifest)
}

function New-TestSigningCertificate([string] $Subject) {
    $cert = New-SelfSignedCertificate -Type Custom -Subject $Subject -KeyUsage DigitalSignature `
        -FriendlyName 'Light of Huedot test signing (local only)' -CertStoreLocation 'Cert:\CurrentUser\My' `
        -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}') -NotAfter (Get-Date).AddDays(30)
    # Public part only: import it into Local Machine > Trusted People on the test computer to install the MSIX.
    Export-Certificate -Cert $cert -FilePath (Join-Path $Dist 'LightOfHuedot-test-signing.cer') | Out-Null
    return $cert.Thumbprint
}

# --- Setup ----------------------------------------------------------------------------------------------------

if (-not $Version) { $Version = Get-ProjectVersion }
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version must be major.minor.patch, got '$Version'" }
if (-not $PackageVersion) {
    if ($env:BUILD_NUMBER) {
        if ($env:BUILD_NUMBER -notmatch '^[1-9][0-9]*$' -or [long]$env:BUILD_NUMBER -gt 65535) {
            throw 'BUILD_NUMBER must be a whole number from 1 to 65535'
        }
        $parts = $Version.Split('.')
        $PackageVersion = "$($parts[0]).$($parts[1]).$($env:BUILD_NUMBER).0"
    }
    else {
        $PackageVersion = "$Version.0"
    }
}
if ($PackageVersion -notmatch '^\d+\.\d+\.\d+\.0$') { throw 'The package version must have four numeric parts and end in 0' }
foreach ($part in $PackageVersion.Split('.')) {
    if ([int]$part -gt 65535) { throw 'No part of the package version may exceed 65535' }
}
if ($PackageVersion.Split('.')[0] -eq '0') { throw 'The Store refuses a package version that starts with 0' }

New-Item -ItemType Directory -Force -Path $Dist | Out-Null
Get-ChildItem $Dist -Force | Remove-Item -Recurse -Force
New-Item -ItemType Directory -Force -Path $Staging | Out-Null

$IdentityName = $env:LIGHTOFHUEDOT_MSIX_IDENTITY
$IdentityPublisher = $env:LIGHTOFHUEDOT_MSIX_PUBLISHER
$IdentityDisplayName = $env:LIGHTOFHUEDOT_MSIX_PUBLISHER_DISPLAY_NAME
$given = @($IdentityName, $IdentityPublisher, $IdentityDisplayName | Where-Object { $_ }).Count
if ($given -ne 0 -and $given -ne 3) {
    throw 'Set all three of LIGHTOFHUEDOT_MSIX_IDENTITY, LIGHTOFHUEDOT_MSIX_PUBLISHER and LIGHTOFHUEDOT_MSIX_PUBLISHER_DISPLAY_NAME, or none of them'
}
$HasIdentity = $given -eq 3
if ($HasIdentity -and $IdentityPublisher -notmatch '^CN=') { throw 'LIGHTOFHUEDOT_MSIX_PUBLISHER must start with CN=' }
# A package is signed by its publisher: the test certificate carries the same subject as the manifest.
$Publisher = if ($HasIdentity) { $IdentityPublisher } else { Get-ManifestPublisher }

$identityNote = if ($HasIdentity) { 'identity from the environment' } else { 'placeholder identity (not for the Store)' }
$signingNote = if ($SelfSignForTesting) { 'signed for testing' } else { 'unsigned' }
Write-Host "Light of Huedot $Version, package $PackageVersion ($($Platforms -join ', ')) - $identityNote - $signingNote"

$SignTool = if ($SelfSignForTesting) { Find-SdkTool 'signtool.exe' } else { $null }
$Thumbprint = if ($SelfSignForTesting) { New-TestSigningCertificate $Publisher } else { $null }

# --- Build ----------------------------------------------------------------------------------------------------

$unsigned = @{}
$backup = "$Manifest.orig"
Copy-Item $Manifest $backup -Force
try {
    Set-MsixIdentity -Name $IdentityName -Publisher $IdentityPublisher -Version $PackageVersion `
        -PublisherDisplayName $IdentityDisplayName
    foreach ($platform in $Platforms) {
        $rid = "win-$platform"
        $msbuildPlatform = if ($platform -eq 'arm64') { 'ARM64' } else { 'x64' }
        $msixOut = Join-Path $Staging "$rid/msix"
        Remove-Item -Recurse -Force (Join-Path $Staging $rid) -ErrorAction SilentlyContinue

        Write-Host "`n== ${rid}: MSIX (single-project, self-contained)" -ForegroundColor Cyan
        Invoke-Tool dotnet @('build', $AppProject, '-c', $Configuration, '-r', $rid, "-p:Platform=$msbuildPlatform",
            '--self-contained', '--no-incremental', '-p:WindowsPackageType=MSIX', '-p:GenerateAppxPackageOnBuild=true',
            '-p:AppxPackageSigningEnabled=false', "-p:Version=$Version", "-p:AppxPackageDir=$msixOut/", '-nologo',
            '-v:minimal')
        $package = Get-ChildItem $msixOut -Recurse -Filter *.msix | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($null -eq $package) { throw "No .msix under $msixOut" }
        $unsigned[$platform] = $package.FullName
    }
}
finally {
    Move-Item $backup $Manifest -Force
}

# --- Store ----------------------------------------------------------------------------------------------------

if ($StoreBundle) {
    Write-Host "`n== Store: one unsigned bundle with $($Platforms -join ' and ')" -ForegroundColor Cyan
    $makeAppx = Find-SdkTool 'makeappx.exe'
    $bundleInput = Join-Path $Staging 'bundle'
    Remove-Item -Recurse -Force $bundleInput -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $bundleInput | Out-Null
    foreach ($platform in $Platforms) {
        Copy-Item $unsigned[$platform] (Join-Path $bundleInput "LightOfHuedot-$PackageVersion-$platform.msix")
    }
    $store = Join-Path $Dist 'store'
    New-Item -ItemType Directory -Force -Path $store | Out-Null
    $bundle = Join-Path $store "LightOfHuedot-$PackageVersion.msixbundle"
    # MakeAppx names the package's identity as it works, so its output is kept out of the log.
    $log = Join-Path $Staging 'makeappx-bundle.log'
    & $makeAppx bundle /o /d $bundleInput /p $bundle /bv $PackageVersion *> $log
    if ($LASTEXITCODE -ne 0) { throw "makeappx bundle failed with exit code $LASTEXITCODE (its output is in $log)" }
    # The upload package is a zip with the bundle in it.
    $zip = Join-Path $store "LightOfHuedot-$PackageVersion.zip"
    Compress-Archive -Path $bundle -DestinationPath $zip -Force
    Move-Item $zip (Join-Path $store "LightOfHuedot-$PackageVersion.msixupload") -Force
    if (-not $HasIdentity) {
        Set-Content -Path (Join-Path $store 'NOT-FOR-THE-STORE.txt') -Encoding utf8NoBOM -Value @(
            'These packages were built without the package identity of the Store listing.',
            'They carry the placeholders of Package.appxmanifest, and the Store refuses them.'
        )
    }
}

# --- The packages for each architecture ------------------------------------------------------------------------

foreach ($platform in $Platforms) {
    $msix = Join-Path $Dist "LightOfHuedot-$Version-$platform.msix"
    Copy-Item $unsigned[$platform] $msix
    if ($SelfSignForTesting) {
        Invoke-Tool $SignTool @('sign', '/sha1', $Thumbprint, '/fd', 'SHA256', $msix) -Quiet
    }
}
if ($SelfSignForTesting) {
    # The private key has done its work: only the public part, exported above, is kept.
    Remove-Item "Cert:\CurrentUser\My\$Thumbprint" -Force -ErrorAction SilentlyContinue
}

# --- Summary --------------------------------------------------------------------------------------------------

$files = Get-ChildItem $Dist -Recurse -File | Sort-Object FullName
$sums = foreach ($file in $files) {
    $relative = [IO.Path]::GetRelativePath($Dist, $file.FullName).Replace('\', '/')
    "$((Get-FileHash $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant())  $relative"
}
Set-Content -Path (Join-Path $Dist 'SHA256SUMS.txt') -Value $sums -Encoding utf8NoBOM

Write-Host "`nPackages in ${Dist}:" -ForegroundColor Green
foreach ($file in $files) {
    $relative = [IO.Path]::GetRelativePath($Dist, $file.FullName).Replace('\', '/')
    Write-Host ('  {0,-52} {1,8:N1} MB' -f $relative, ($file.Length / 1MB))
}
if ($env:GITHUB_OUTPUT) { "package_version=$PackageVersion" >> $env:GITHUB_OUTPUT }
