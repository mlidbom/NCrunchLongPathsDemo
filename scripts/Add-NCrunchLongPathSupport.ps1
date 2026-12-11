<#
.SYNOPSIS
Gives programs of one NCrunch installation the long-path declaration, <longPathAware>true</longPathAware>, keeping
each original and recording every change.

.DESCRIPTION
Two methods:

Embedded (the default): replaces the application manifest embedded in each program with the same manifest plus the
declaration, through Windows' UpdateResource. The program's Authenticode signature no longer matches it, and Windows
reports it as not signed. The original is kept beside it as <program>.exe.original.

External: leaves the program as it is and writes <program>.exe.manifest beside it, holding the program's own manifest
plus the declaration. Windows reads that file instead of the embedded manifest only when the machine-wide value
HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\SideBySide\PreferExternalManifest is 1, which -SetPreferExternalManifest
sets. That value applies to every program on the machine that has a manifest file beside it.

Every change is appended to NCrunchLongPathSupport.changes.csv in the installation's folder, with the file's SHA-256
and signature status before and after; a change of PreferExternalManifest to the same file under
%ProgramData%\NCrunchLongPathSupport. Restore-NCrunchOriginals.ps1 undoes all of it.

An NCrunch update replaces the programs, and so takes the declaration away: run this again after each. It notices that
a kept original is from before the update, and keeps the updated program as the original instead.

A program that is running can't be changed: stop what runs from the installation first, such as the grid node's
service, an IDE's NCrunch, or the MCP server's engine sessions.

When the installation's folder can't be written by the current user, as under Program Files, the script runs itself
again elevated, which shows a UAC prompt.

.PARAMETER Installation
The installation, by the name Get-NCrunchLongPathSupport.ps1 prints (ConsoleTool, GridNodeServer,
VisualStudio18Community, Rider2026.3, ...), or by folder.

.PARAMETER Program
The programs' file names, wildcards allowed, such as NCrunch.exe or nCrunch.TaskRunner48.*.exe.

.PARAMETER Method
Embedded or External.

.PARAMETER SetPreferExternalManifest
With -Method External: also sets the machine-wide PreferExternalManifest to 1, recording what it was.

.EXAMPLE
.\Add-NCrunchLongPathSupport.ps1 -Installation ConsoleTool -Program NCrunch.exe

.EXAMPLE
.\Add-NCrunchLongPathSupport.ps1 -Installation GridNodeServer -Program NCrunch.GridNode.Service.exe, NCrunch.GridNode.Console.exe -Method External -SetPreferExternalManifest
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Installation,
    [Parameter(Mandatory)][string[]] $Program,
    [ValidateSet('Embedded', 'External')][string] $Method = 'Embedded',
    [switch] $SetPreferExternalManifest
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'NCrunchLongPathSupport.psm1') -Force

if ($SetPreferExternalManifest -and $Method -ne 'External') { throw '-SetPreferExternalManifest goes with -Method External only.' }

$target = Resolve-NCrunchInstallation $Installation
if ((-not (Test-IsElevated)) -and ($SetPreferExternalManifest -or -not (Test-CanWriteTo $target.Folder))) {
    Invoke-ThisScriptElevated $PSCommandPath $PSBoundParameters
    return
}

$files = @(Get-ChildItem -LiteralPath $target.Folder -Filter '*.exe' -File -Recurse | Where-Object { $name = $_.Name; @($Program | Where-Object { $name -like $_ }).Count -gt 0 })
if ($files.Count -eq 0) { throw "No program in $($target.Folder) matches $($Program -join ', ')." }
$unmatched = @($Program | Where-Object { $pattern = $_; @($files | Where-Object { $_.Name -like $pattern }).Count -eq 0 })
if ($unmatched.Count -gt 0) { throw "No program in $($target.Folder) matches $($unmatched -join ', ')." }

$running = @(Get-Process | Where-Object { $_.Path -and ($files.FullName -contains $_.Path) })
if ($running.Count -gt 0) { throw "These programs are running, so can't be changed: $(($running | ForEach-Object { "$($_.Name) ($($_.Id))" }) -join ', '). Stop them first." }

Write-Output "$($target.Name) $($target.Version), $($target.Folder): $Method method, $($files.Count) programs"
foreach ($file in $files) {
    $state = Get-ProgramLongPathState $file
    $embedded = [NCrunchLongPathSupport.EmbeddedManifest]::Read($file.FullName)
    if (-not $embedded) { throw "$($file.Name) has no embedded manifest: not a case this script handles." }
    $declared = ConvertTo-ManifestBytes (Add-LongPathAwareTo (ConvertFrom-ManifestBytes $embedded.Bytes))

    if ($Method -eq 'Embedded') {
        if ($state.EmbeddedDeclares) { Write-Output "  $($file.Name): already declares it in its embedded manifest"; continue }
        $hashBefore = Get-Sha256 $file.FullName
        $signatureBefore = Get-SignatureStatus $file.FullName
        $original = "$($file.FullName)$OriginalSuffix"
        # A kept original whose program has since been replaced, as by an NCrunch update, is from an older version.
        $replacedSince = (Test-Path -LiteralPath $original) -and ((Get-LastRecordedHashOf $target.Folder $file.FullName) -ne $hashBefore)
        if ($replacedSince) { Write-Output "  $($file.Name): replaced since it was last changed, as by an update; the replacement is kept as the original" }
        if ($replacedSince -or -not (Test-Path -LiteralPath $original)) { Copy-Item -LiteralPath $file.FullName -Destination $original -Force }
        [NCrunchLongPathSupport.EmbeddedManifest]::Replace($file.FullName, $embedded.Id, $embedded.Language, $declared)
        if (-not (Get-ProgramLongPathState (Get-Item -LiteralPath $file.FullName)).EmbeddedDeclares) { throw "$($file.Name) doesn't declare it after the change." }
        $hashAfter = Get-Sha256 $file.FullName
        $signatureAfter = Get-SignatureStatus $file.FullName
        Add-ChangeRecord $target.Folder $target.Name $file.FullName 'embedded manifest given longPathAware; original kept beside it' $hashBefore $hashAfter $signatureBefore $signatureAfter
        Write-Output "  $($file.Name): embedded manifest given the declaration; signature $signatureBefore -> $signatureAfter; original kept as $(Split-Path $original -Leaf)"
    }
    else {
        $manifestPath = "$($file.FullName).manifest"
        if ((Test-Path -LiteralPath $manifestPath) -and -not ((Get-Content -LiteralPath $manifestPath -Raw) -match [regex]::Escape($ExternalManifestMarker))) {
            throw "$manifestPath exists and wasn't written by this script: left alone."
        }
        $document = ConvertFrom-ManifestBytes $declared
        $document.InsertBefore($document.CreateComment(" $ExternalManifestMarker, from the program's embedded manifest plus longPathAware. "), $document.DocumentElement) | Out-Null
        $before = Get-Sha256 $manifestPath
        [IO.File]::WriteAllBytes($manifestPath, (ConvertTo-ManifestBytes $document))
        Add-ChangeRecord $target.Folder $target.Name $manifestPath 'external manifest written beside the program, declaring longPathAware' $before (Get-Sha256 $manifestPath) '' ''
        Write-Output "  $($file.Name): $(Split-Path $manifestPath -Leaf) written beside it; the program itself is unchanged, signature $(Get-SignatureStatus $file.FullName)"
    }
}

if ($SetPreferExternalManifest) {
    $previous = Get-PreferExternalManifest
    if ($previous -ne 1) {
        if (-not (Test-Path -LiteralPath $SideBySideKey)) { New-Item -Path $SideBySideKey -Force | Out-Null }
        New-ItemProperty -LiteralPath $SideBySideKey -Name PreferExternalManifest -PropertyType DWord -Value 1 -Force | Out-Null
        Add-ChangeRecord $WindowsRecordFolder 'Windows' "$SideBySideKey\PreferExternalManifest" "set to 1; was $(if ($null -eq $previous) { 'absent' } else { $previous })" '' '' '' ''
        Write-Output "Windows' PreferExternalManifest set to 1 (was $(if ($null -eq $previous) { 'absent' } else { $previous }))"
    }
    else { Write-Output "Windows' PreferExternalManifest was already 1" }
}
elseif ($Method -eq 'External' -and (Get-PreferExternalManifest) -ne 1) {
    Write-Warning "Windows' PreferExternalManifest isn't 1, so Windows ignores the manifest files written: run again with -SetPreferExternalManifest."
}
Write-Output "Recorded in $(Join-Path $target.Folder $RecordFileName)$(if ($SetPreferExternalManifest) { " and $(Join-Path $WindowsRecordFolder $RecordFileName)" })"
