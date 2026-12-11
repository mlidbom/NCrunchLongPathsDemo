<#
.SYNOPSIS
Tells, for every NCrunch installation on this machine, which of its programs declare long-path support.

.DESCRIPTION
Windows lets a program use paths past 259 characters only when two things hold: the machine-wide setting
HKLM\SYSTEM\CurrentControlSet\Control\FileSystem\LongPathsEnabled is 1, and the program's application manifest
declares <longPathAware>true</longPathAware>. .NET (Core) programs don't need the declaration: the runtime prefixes
long paths itself. .NET Framework programs do.

For each installation it prints how many programs declare it, and lists those that do, with where the declaration
comes from: the manifest embedded in the program, or a manifest file beside it, which Windows reads instead only when
HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\SideBySide\PreferExternalManifest is 1.

Needs no elevation, and changes nothing.

.PARAMETER Installation
Only these installations, by the names this script prints, such as ConsoleTool, GridNodeServer, VisualStudio18Community
or Rider2026.3, or by folder.

.PARAMETER All
List every program, not only those that declare it or were changed.

.EXAMPLE
.\Get-NCrunchLongPathSupport.ps1

.EXAMPLE
.\Get-NCrunchLongPathSupport.ps1 -Installation ConsoleTool -All
#>
[CmdletBinding()]
param(
    [string[]] $Installation,
    [switch] $All
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'NCrunchLongPathSupport.psm1') -Force

$longPathsEnabled = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction SilentlyContinue)
$preferExternal = Get-PreferExternalManifest
Write-Output "Windows' LongPathsEnabled: $(if ($longPathsEnabled) { $longPathsEnabled.LongPathsEnabled } else { 'not set (0)' })"
Write-Output "Windows' PreferExternalManifest: $(if ($null -ne $preferExternal) { $preferExternal } else { 'not set (0)' })"
Write-Output ''

$installations = if ($Installation) { $Installation | ForEach-Object { Resolve-NCrunchInstallation $_ } } else { Get-NCrunchInstallation }
foreach ($one in $installations) {
    $programs = @(Get-ChildItem -LiteralPath $one.Folder -Filter '*.exe' -File -Recurse | ForEach-Object { Get-ProgramLongPathState $_ })
    $declaring = @($programs | Where-Object LongPathAware)
    Write-Output "$($one.Name) $($one.Version): $($declaring.Count) of $($programs.Count) programs declare long-path support"
    Write-Output "  $($one.Folder)"
    $changes = @(Get-ChangeRecord $one.Folder)
    if ($changes.Count -gt 0) { Write-Output "  $($changes.Count) changes recorded in $RecordFileName there, the last at $($changes[-1].Time)" }
    $shown = if ($All) { $programs } else { @($programs | Where-Object { $_.LongPathAware -or $_.EmbeddedDeclares -or $_.ExternalManifest -ne 'none' -or $_.OriginalKept }) }
    if ($shown.Count -gt 0) {
        $shown | Sort-Object Program | Format-Table Program, TargetFramework, LongPathAware, EmbeddedDeclares, ExternalManifest, OriginalKept -AutoSize | Out-String -Width 200 | ForEach-Object { $_.TrimEnd() } | Write-Output
    }
    Write-Output ''
}


