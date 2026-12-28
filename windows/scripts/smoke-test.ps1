<#
.SYNOPSIS
    Starts Light of Huedot once and closes it again, to see that a build comes up at all.

.DESCRIPTION
    Two ways, both without a Hue Bridge:

      -Executable <LightOfHuedot.exe>      the unpackaged build, started in demo mode (--demo)
      -Package <msix> -Certificate <cer>   the package: its certificate is trusted, the package is installed,
                                           the app is started through a link to a show
                                           (lightofhuedot://import/...), and all of it is removed again

    In both the script waits for the window, asks it to close the way the X in its corner does, and fails
    when the window does not appear, does not close in time, or the app wrote an error report.
    -Pictures <folder> keeps a picture of the screen from each run, where the computer has a screen to copy.

    This is a check that the app starts and ends cleanly. It presses nothing and looks at nothing.
#>
#Requires -Version 7.2
[CmdletBinding(DefaultParameterSetName = 'Executable')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Executable')] [string] $Executable,
    [Parameter(Mandatory, ParameterSetName = 'Package')] [string] $Package,
    [Parameter(Mandatory, ParameterSetName = 'Package')] [string] $Certificate,
    [string] $Pictures,
    [int] $WindowTimeoutSeconds = 60,
    [int] $CloseTimeoutSeconds = 30
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not $IsWindows) { throw 'smoke-test.ps1 runs on Windows only.' }

$RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ProcessName = 'LightOfHuedot'
$WindowTitle = 'Light of Huedot'

function Wait-ForWindow([string] $Under) {
    $deadline = (Get-Date).AddSeconds($WindowTimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        foreach ($process in Get-Process -Name $ProcessName -ErrorAction SilentlyContinue) {
            $path = try { $process.MainModule.FileName } catch { $null }
            if ($Under -and $path -and -not $path.StartsWith($Under, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $process.Refresh()
            if ($process.MainWindowHandle -ne [IntPtr]::Zero -and $process.MainWindowTitle -eq $WindowTitle) { return $process }
        }
        Start-Sleep -Milliseconds 500
    }
    throw "No window titled '$WindowTitle' appeared within $WindowTimeoutSeconds seconds"
}

function Save-Screen([string] $Name) {
    if (-not $Pictures) { return }
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen
        $bitmap = [System.Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        New-Item -ItemType Directory -Force -Path $Pictures | Out-Null
        $bitmap.Save((Join-Path $Pictures "$Name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $graphics.Dispose()
        $bitmap.Dispose()
        Write-Host "  picture of the screen: $Name.png ($($bounds.Width)x$($bounds.Height))"
    }
    catch {
        Write-Host "  no picture of the screen: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

function Close-AndWait([System.Diagnostics.Process] $Process) {
    if (-not $Process.CloseMainWindow()) { throw 'The window did not take the request to close' }
    if (-not $Process.WaitForExit($CloseTimeoutSeconds * 1000)) {
        $Process.Kill()
        throw "The app did not end within $CloseTimeoutSeconds seconds of being asked to close"
    }
    # Windows tells the exit code only to the one who started the process; a package is started by Windows itself.
    $code = $Process.ExitCode
    if ($null -eq $code) {
        Write-Host '  closed'
        return
    }
    Write-Host "  closed, exit code $code"
    if ($code -ne 0) { throw "The app ended with exit code $code" }
}

function Assert-NoErrorReport([string] $Folder) {
    $report = Join-Path $Folder 'last-error.txt'
    if (Test-Path $report) {
        # The report holds the kind of error and where in the code it happened, nothing else.
        Get-Content $report | Write-Host
        throw 'The app wrote an error report'
    }
}

if ($PSCmdlet.ParameterSetName -eq 'Executable') {
    $exe = (Resolve-Path $Executable).Path
    $data = Join-Path $env:LOCALAPPDATA 'LightOfHuedot'
    Remove-Item (Join-Path $data 'last-error.txt') -ErrorAction SilentlyContinue
    Write-Host "Unpackaged, demo mode: $(Split-Path -Leaf $exe)"
    $started = Start-Process -FilePath $exe -ArgumentList '--demo' -PassThru
    $null = $started.Handle   # keeps the exit code readable after the process has ended
    try {
        $process = Wait-ForWindow (Split-Path -Parent $exe)
        if ($process.Id -ne $started.Id) { throw 'The window belongs to another process than the one that was started' }
        Write-Host "  window up (process $($process.Id))"
        Start-Sleep -Seconds 4
        Save-Screen 'unpackaged-demo'
        $started.Refresh()
        if ($started.HasExited) { throw "The app ended by itself with exit code $($started.ExitCode)" }
        Close-AndWait $started
    }
    finally {
        if (-not $started.HasExited) { $started.Kill() }
        # The unpackaged app tells Windows that show links are for it; take that back.
        & $exe --unregister | Out-Null
    }
    Assert-NoErrorReport $data
    Write-Host 'ok' -ForegroundColor Green
    return
}

$msix = (Resolve-Path $Package).Path
$cer = (Resolve-Path $Certificate).Path
$vectors = Get-Content -Raw (Join-Path $RepoRoot 'spec/show-link-vectors.json') | ConvertFrom-Json
$link = $vectors.decode[0].app
if (-not $link.StartsWith('lightofhuedot://import/')) { throw 'The first link of spec/show-link-vectors.json is not an app link' }

Write-Host "Package: $(Split-Path -Leaf $msix)"
$trusted = Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\LocalMachine\TrustedPeople'
$installed = $null
try {
    Add-AppxPackage -Path $msix
    $installed = Get-AppxPackage | Where-Object {
        $_.InstallLocation -and (Test-Path (Join-Path $_.InstallLocation "$ProcessName.exe"))
    } | Select-Object -First 1
    if ($null -eq $installed) { throw 'The package installed, but no package holds LightOfHuedot.exe' }
    Write-Host "  installed, version $($installed.Version), $($installed.Architecture)"
    $data = Join-Path $env:LOCALAPPDATA "Packages/$($installed.PackageFamilyName)/LocalState"

    # A link to a show, as the web page's button opens it. Windows starts the app the package registered for it.
    Start-Process $link
    $process = Wait-ForWindow $installed.InstallLocation
    Write-Host "  window up after the link (process $($process.Id))"
    Start-Sleep -Seconds 4
    Save-Screen 'packaged-link'
    if ($process.HasExited) { throw 'The app ended by itself' }
    Close-AndWait $process
    Assert-NoErrorReport $data
}
finally {
    Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Where-Object {
        $path = try { $_.MainModule.FileName } catch { $null }
        $installed -and $path -and $path.StartsWith($installed.InstallLocation, [StringComparison]::OrdinalIgnoreCase)
    } | ForEach-Object { $_.Kill() }
    if ($installed) { Remove-AppxPackage -Package $installed.PackageFullName }
    Remove-Item "Cert:\LocalMachine\TrustedPeople\$($trusted.Thumbprint)" -Force -ErrorAction SilentlyContinue
}
Write-Host 'ok' -ForegroundColor Green
