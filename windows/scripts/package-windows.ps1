<#
.SYNOPSIS
    Builds the packages of Light of Huedot for Windows into windows/dist: an MSIX for each architecture and,
    when asked, a ZIP of the app for each architecture and the package that is uploaded to the Microsoft Store.

.DESCRIPTION
    Runs on Windows only (the WinUI XAML compiler, MakePri, MakeAppx and signtool are Windows tools), on an
    x64 or an ARM64 computer, with Windows PowerShell 5.1 or PowerShell 7 and the .NET SDK of global.json on
    the PATH. It is the one way the packages are built: by hand, in a virtual machine, and by the workflow.
    <v4> below is the package version, four parts.

      1. MSIX     single-project MSIX of src/LightOfHuedot.App,
                  self-contained                               -> windows/dist/LightOfHuedot-<v4>-<arch>.msix
      2. ZIP      the app as a folder that runs where it is
                  unpacked, self-contained (-PortableZip)      -> windows/dist/LightOfHuedot-<v>-<build>-windows-<arch>.zip
      3. Store    the unsigned packages of every architecture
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
    The Store signs what is uploaded to it, so the Store package is left unsigned. The ZIP is not signed
    either: Windows asks before it starts an app from a ZIP that was downloaded (see windows/README.md).
    An unsigned MSIX cannot be
    installed by hand; -SelfSignForTesting signs the packages for each architecture with a certificate that is
    made here, lives for 30 days, and is good for nothing else. Only its public part is kept
    (windows/dist/LightOfHuedot-test-signing.cer): a test computer trusts it by importing it into
    Local Machine > Trusted People. No certificate, key or password is ever in the repository.

.PARAMETER Version
    Product version (major.minor.patch). Default: <Version> of windows/Directory.Build.props.

.PARAMETER PackageVersion
    The four-part version of the package; the Store wants the last part to be 0. Default: <Version>.0, or
    major.minor.<build number>.0 when a build number is given.

.PARAMETER BuildNumber
    1 to 65535, the build number the packages of every platform share. It is the third part of the package
    version (the Store wants every upload to be higher than the last), it is in the ZIP's name
    (LightOfHuedot-1.0.0-5-windows-x64.zip), and Settings shows it in brackets: 1.0.0 (5). The environment
    variable BUILD_NUMBER says the same.

.PARAMETER Platforms
    x64 and arm64 (both by default).

.PARAMETER SelfSignForTesting
    Signs the MSIX of each architecture with a throwaway certificate, so it can be installed on a test computer.

.PARAMETER StoreBundle
    Also writes the unsigned bundle for the Store, holding every architecture that was built.

.PARAMETER PortableZip
    Also writes a ZIP of the app for each architecture: one folder, LightOfHuedot, that runs where it is
    unpacked and needs nothing installed.

.EXAMPLE
    pwsh windows/scripts/package-windows.ps1 -SelfSignForTesting

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File windows\scripts\package-windows.ps1 -StoreBundle -PortableZip -BuildNumber 5
#>
#Requires -Version 5.1
[CmdletBinding()]
param(
    [string] $Version,
    [string] $PackageVersion,
    [ValidateRange(0, 65535)]
    [int] $BuildNumber = 0,
    [ValidateSet('x64', 'arm64')]
    [string[]] $Platforms = @('x64', 'arm64'),
    [string] $Configuration = 'Release',
    [switch] $SelfSignForTesting,
    [switch] $StoreBundle,
    [switch] $PortableZip
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# Windows PowerShell 5.1 is Windows by definition and does not know $IsWindows.
$onWindows = ($PSVersionTable.PSEdition -ne 'Core') -or $IsWindows
if (-not $onWindows) { throw 'package-windows.ps1 runs on Windows only (WinUI, MakePri, MakeAppx, signtool).' }

# ZIP files with / between folder and file, also when Windows PowerShell 5.1 writes them.
[AppContext]::SetSwitch('Switch.System.IO.Compression.ZipFile.UseBackslash', $false)
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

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

function Write-Lines([string] $Path, [string[]] $Lines) {
    # UTF-8 without a byte order mark, on every PowerShell.
    [IO.File]::WriteAllLines($Path, $Lines, (New-Object Text.UTF8Encoding $false))
}

function New-Zip([string] $Folder, [string] $Zip, [switch] $WithFolder) {
    if (Test-Path $Zip) { Remove-Item $Zip -Force }
    [IO.Compression.ZipFile]::CreateFromDirectory($Folder, $Zip, [IO.Compression.CompressionLevel]::Optimal, [bool] $WithFolder)
}

function Get-DistPath([IO.FileInfo] $File) {
    return $File.FullName.Substring($Dist.Length).TrimStart('\', '/').Replace('\', '/')
}

# The sounds the built-in shows come with (spec/show-sound.md, section 5), as sounds/builtin/sounds.json lists
# them. The app's project links them in as Sounds\<file>; every package made here is checked for all of them.
function Get-BuiltInSounds {
    $list = Get-Content -Raw (Join-Path $RepoRoot 'sounds/builtin/sounds.json') | ConvertFrom-Json
    $files = @($list.sounds | ForEach-Object { $_.file })
    if ($files.Count -eq 0) { throw 'sounds/builtin/sounds.json lists no sounds' }
    return $files
}

function Assert-FolderHasSounds([string] $Folder, [string] $What) {
    foreach ($file in Get-BuiltInSounds) {
        $inFolder = Join-Path $Folder "Sounds/$file"
        $inRepo = Join-Path $RepoRoot "sounds/builtin/$file"
        if (-not (Test-Path $inFolder)) { throw "$What has no Sounds/$file" }
        if ((Get-FileHash $inFolder -Algorithm SHA256).Hash -ne (Get-FileHash $inRepo -Algorithm SHA256).Hash) {
            throw "Sounds/$file in $What is not the file of sounds/builtin"
        }
    }
}

function Assert-PackageHasSounds([string] $Msix, [string] $What) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Msix)
    try {
        $sizes = @{}
        foreach ($entry in $zip.Entries) { $sizes[$entry.FullName.Replace('\', '/')] = $entry.Length }
        foreach ($file in Get-BuiltInSounds) {
            $size = (Get-Item (Join-Path $RepoRoot "sounds/builtin/$file")).Length
            if (-not $sizes.ContainsKey("Sounds/$file")) { throw "$What has no Sounds/$file" }
            if ($sizes["Sounds/$file"] -ne $size) { throw "Sounds/$file in $What is not as long as the file of sounds/builtin" }
        }
    }
    finally {
        $zip.Dispose()
    }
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
$build = if ($BuildNumber -gt 0) { "$BuildNumber" } else { $env:BUILD_NUMBER }
if ($build -and ($build -notmatch '^[1-9][0-9]*$' -or [long]$build -gt 65535)) {
    throw 'The build number must be a whole number from 1 to 65535'
}
# What the files of a build are called, as on the other platforms: 1.0.0-5, or 1.0.0 without a build number.
$Label = if ($build) { "$Version-$build" } else { $Version }
# What the app itself shows in Settings: "1.0.0 (5)". The build is the fourth part of the assembly's version.
$AssemblyVersion = if ($build) { "$Version.$build" } else { "$Version.0" }
if (-not $PackageVersion) {
    if ($build) {
        $parts = $Version.Split('.')
        $PackageVersion = "$($parts[0]).$($parts[1]).$build.0"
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
Write-Host "Light of Huedot $Label, package $PackageVersion ($($Platforms -join ', ')) - $identityNote - $signingNote"

$SignTool = if ($SelfSignForTesting) { Find-SdkTool 'signtool.exe' } else { $null }
$Thumbprint = if ($SelfSignForTesting) { New-TestSigningCertificate $Publisher } else { $null }

# --- Build ----------------------------------------------------------------------------------------------------

$unsigned = @{}
$backup = "$Manifest.orig"
# A run that was stopped half way left the manifest with the identity in it: the original comes back first.
if (Test-Path $backup) { Move-Item $backup $Manifest -Force }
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
            '-p:AppxPackageSigningEnabled=false', "-p:Version=$Version", "-p:AssemblyVersion=$AssemblyVersion",
            "-p:FileVersion=$PackageVersion", "-p:AppxPackageDir=$msixOut/", '-nologo', '-v:minimal')
        $package = Get-ChildItem $msixOut -Recurse -Filter *.msix | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($null -eq $package) { throw "No .msix under $msixOut" }
        Assert-PackageHasSounds $package.FullName "The package for $rid"
        $unsigned[$platform] = $package.FullName

        if ($PortableZip) {
            Write-Host "`n== ${rid}: ZIP (the app as a folder, self-contained)" -ForegroundColor Cyan
            $folder = Join-Path $Staging "$rid/portable/LightOfHuedot"
            # The same project was just built as a package: it is built again from nothing as a plain app,
            # so that nothing of the package is left in it, and then laid out without building once more.
            $plain = @('-c', $Configuration, '-r', $rid, "-p:Platform=$msbuildPlatform", '--self-contained',
                '-p:WindowsPackageType=None', "-p:Version=$Version", "-p:AssemblyVersion=$AssemblyVersion",
                "-p:FileVersion=$PackageVersion", '-nologo', '-v:minimal')
            Invoke-Tool dotnet (@('build', $AppProject, '--no-incremental') + $plain)
            Invoke-Tool dotnet (@('publish', $AppProject, '--no-build', '-o', $folder) + $plain)
            Get-ChildItem $folder -Recurse -Filter *.pdb | Remove-Item -Force
            foreach ($needed in 'LightOfHuedot.exe', 'LightOfHuedot.pri', 'Assets/AppIcon.ico') {
                if (-not (Test-Path (Join-Path $folder $needed))) { throw "The app's folder for $rid has no $needed" }
            }
            Assert-FolderHasSounds $folder "The app's folder for $rid"
            New-Zip -Folder $folder -Zip (Join-Path $Dist "LightOfHuedot-$Label-windows-$platform.zip") -WithFolder
        }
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
    # Windows PowerShell 5.1 takes a tool's messages for errors when they are sent to a file; they are not.
    $ErrorActionPreference = 'Continue'
    & $makeAppx bundle /o /d $bundleInput /p $bundle /bv $PackageVersion *> $log
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -ne 0) { throw "makeappx bundle failed with exit code $LASTEXITCODE (its output is in $log)" }
    # The upload package is a zip with the bundle in it.
    $uploadInput = Join-Path $Staging 'upload'
    Remove-Item -Recurse -Force $uploadInput -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $uploadInput | Out-Null
    Copy-Item $bundle $uploadInput
    New-Zip -Folder $uploadInput -Zip (Join-Path $store "LightOfHuedot-$PackageVersion.msixupload")
    if (-not $HasIdentity) {
        Write-Lines (Join-Path $store 'NOT-FOR-THE-STORE.txt') @(
            'These packages were built without the package identity of the Store listing.',
            'They carry the placeholders of Package.appxmanifest, and the Store refuses them.'
        )
    }
}

# --- The packages for each architecture ------------------------------------------------------------------------

foreach ($platform in $Platforms) {
    $msix = Join-Path $Dist "LightOfHuedot-$PackageVersion-$platform.msix"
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
    "$((Get-FileHash $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant())  $(Get-DistPath $file)"
}
Write-Lines (Join-Path $Dist 'SHA256SUMS.txt') @($sums)

Write-Host "`nPackages in ${Dist}:" -ForegroundColor Green
foreach ($file in $files) {
    Write-Host ('  {0,-52} {1,8:N1} MB' -f (Get-DistPath $file), ($file.Length / 1MB))
}
if ($env:GITHUB_OUTPUT) { [IO.File]::AppendAllText($env:GITHUB_OUTPUT, "package_version=$PackageVersion`n") }
