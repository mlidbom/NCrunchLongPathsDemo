<#
.SYNOPSIS
Runs NCrunch's console tool on this repository's solution and prints, per project, whether it loaded, built and passed
its tests, and where each test ran.

.DESCRIPTION
The run uses a configuration file of its own, written into the output folder, so that nothing of the machine's own
NCrunch configuration takes part beyond its defaults: NCrunch's default workspace folder, its cache in the output
folder, and "Run all tests automatically".

With -GridServerReference, the run uses that grid node and does no work on this machine itself
(MaxNumberOfProcessingThreads 0), so that every build and test runs on the node.

Prints which of NCrunch's programs took part, so that you can tell which ones a way of running depends on.

.PARAMETER NCrunchFolder
The console tool's folder. By default the installed one.

.PARAMETER GridNodeInvitationFile
A grid node's connection invitation, in a file: the run uses that node. On the node's machine, elevated:
& "${env:ProgramFiles(x86)}\Remco Software\NCrunch Grid Node Server\NCrunch.GridNode.Configuration.exe" -ExportInvitation C:\Temp\node.invitation
Since NCrunch 5.25, a client connects to a node only with its invitation. Keep the file private.

.PARAMETER GridNodeAddress
With -GridNodeInvitationFile: the node's address to use instead of the name in its invitation, such as its IPv4
address, where the client doesn't get through to the node by name.

.PARAMETER GridServerReference
A grid node, as NCrunch's configuration writes it, <host>:<port>><access key>>TLS><node identity>, instead of
-GridNodeInvitationFile: GridServerReferencesForComputer in %APPDATA%\NCrunch\globalconfig.crunch.v3.xml holds it once
the node's invitation has been imported in an IDE's Distributed Processing window.

.PARAMETER LogVerbosity
Passed on as NCrunch's LogVerbosity setting, such as Detailed, to see what the engine and a grid node do.

.PARAMETER VisualStudioVersion
Passed on as /VS: the build environment to emulate, such as 2026, or dotnet.

.EXAMPLE
.\measure\Invoke-NCrunchConsoleTool.ps1

.EXAMPLE
.\measure\Invoke-NCrunchConsoleTool.ps1 -GridNodeInvitationFile C:\Temp\node.invitation
#>
[CmdletBinding()]
param(
    [string] $NCrunchFolder = (Join-Path ${env:ProgramFiles(x86)} 'Remco Software\NCrunch Console Tool'),
    [string] $Solution = (Join-Path (Split-Path $PSScriptRoot -Parent) 'NCrunchLongPathsDemo.slnx'),
    [string] $OutputFolder = (Join-Path $env:TEMP ('NCrunchLongPathsDemo-console-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))),
    [string] $GridServerReference,
    [string] $GridNodeInvitationFile,
    [string] $GridNodeAddress,
    [string] $VisualStudioVersion,
    [ValidateSet('Summary', 'Medium', 'Detailed')][string] $LogVerbosity,
    [int] $TimeoutMinutes = 15
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MeasuringShared.ps1')

if ($GridNodeInvitationFile) { $GridServerReference = ConvertFrom-GridNodeInvitation $GridNodeInvitationFile $GridNodeAddress }
New-Item -ItemType Directory -Force -Path $OutputFolder | Out-Null
$configFile = Join-Path $OutputFolder 'ncrunch-config.xml'
New-RunConfiguration -Path $configFile -CacheFolder (Join-Path $OutputFolder 'cache') -GridServerReference $GridServerReference

$arguments = @("`"$Solution`"", '/C', "`"$configFile`"", '/O', "`"$(Join-Path $OutputFolder 'results')`"", '/R')
if ($VisualStudioVersion) { $arguments += '/VS', $VisualStudioVersion }
if ($LogVerbosity) { $arguments += '-LogVerbosity', $LogVerbosity }
$consoleLog = Join-Path $OutputFolder 'console.log'
$watcher = Start-ProgramWatcher -NCrunchFolder $NCrunchFolder -Log (Join-Path $OutputFolder 'programs.txt')
$started = Get-Date
try {
    $process = Start-Process -FilePath (Join-Path $NCrunchFolder 'NCrunch.exe') -ArgumentList $arguments -NoNewWindow -PassThru `
        -RedirectStandardOutput $consoleLog -RedirectStandardError (Join-Path $OutputFolder 'console-error.log')
    $null = $process.Handle
    if (-not $process.WaitForExit($TimeoutMinutes * 60 * 1000)) {
        Write-Output "Timed out after $TimeoutMinutes minutes: ending the console tool and what it started."
        & taskkill.exe /PID $process.Id /T /F | Out-Null
    }
}
finally { Stop-ProgramWatcher $watcher }

Write-Output "Console tool $((Get-Item (Join-Path $NCrunchFolder 'NCrunch.exe')).VersionInfo.FileVersion) from $NCrunchFolder"
Write-Output "Exit code $($process.ExitCode) after $([int]((Get-Date) - $started).TotalSeconds) seconds$(if ($GridServerReference) { ", on the grid node $(($GridServerReference -split '>')[0]) only" })"
Write-Output "$((Get-Content $consoleLog | Select-String -Pattern '^Result:' | Select-Object -Last 1).Line)"
Write-ResultsSummary (Join-Path $OutputFolder 'results\RawResults.xml')
Write-ProgramsThatTookPart (Join-Path $OutputFolder 'programs.txt')
Write-Output "Everything it wrote: $OutputFolder"
