<#
.SYNOPSIS
Undoes what Add-NCrunchLongPathSupport.ps1 did: puts every original program back, removes the manifest files it wrote,
and puts Windows' PreferExternalManifest back as it was.

.DESCRIPTION
For each NCrunch installation, or the ones named:
- every <program>.exe.original is moved back over <program>.exe;
- every <program>.exe.manifest that Add-NCrunchLongPathSupport.ps1 wrote is deleted; others are left alone.
Then, once no manifest file of its writing is left on the machine, PreferExternalManifest is put back to the value
recorded before Add-NCrunchLongPathSupport.ps1 first set it: deleted when it was absent.

Every change is appended to NCrunchLongPathSupport.changes.csv in the installation's folder, and to the same file
under %ProgramData%\NCrunchLongPathSupport for PreferExternalManifest.

A kept original whose program was replaced since it was changed, as by an NCrunch update, is from an older version: it
is deleted, not put back, and the program is left as the update made it.

A program that is running can't be put back: stop what runs from the installation first. An older original is deleted
whether its program runs or not.

When an installation's folder can't be written by the current user, as under Program Files, the script runs itself
again elevated, which shows a UAC prompt.

.PARAMETER Installation
Only these installations, by name or folder. Without it, every installation on the machine.

.EXAMPLE
.\Restore-NCrunchOriginals.ps1

.EXAMPLE
.\Restore-NCrunchOriginals.ps1 -Installation ConsoleTool
#>
[CmdletBinding()]
param(
    [string[]] $Installation
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'NCrunchLongPathSupport.psm1') -Force

$targets = @(if ($Installation) { $Installation | ForEach-Object { Resolve-NCrunchInstallation $_ } } else { Get-NCrunchInstallation })

function Get-WhatToRestore($target) {
    [pscustomobject]@{
        Originals = @(Get-ChildItem -LiteralPath $target.Folder -Filter "*.exe$OriginalSuffix" -File -Recurse)
        Manifests = @(Get-ChildItem -LiteralPath $target.Folder -Filter '*.exe.manifest' -File -Recurse | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match [regex]::Escape($ExternalManifestMarker) })
    }
}

function Get-ProgramOf($original) { $original.FullName.Substring(0, $original.FullName.Length - $OriginalSuffix.Length) }

function Test-WasReplacedSinceItWasChanged($target, [string] $program) { (Get-Sha256 $program) -ne (Get-LastRecordedHashOf $target.Folder $program) }

function Get-PreferExternalManifestToRestore {
    $set = @(Get-ChangeRecord $WindowsRecordFolder | Where-Object { $_.File -like '*PreferExternalManifest' })
    if ($set.Count -eq 0) { return $null }
    $last = $set[-1]
    if ($last.Change -notmatch '^set to 1; was (.+)$') { return $null }   # already put back
    if ((Get-PreferExternalManifest) -ne 1) { return $null }
    $Matches[1]
}

$needsElevation = $false
foreach ($target in $targets) {
    $what = Get-WhatToRestore $target
    if (($what.Originals.Count + $what.Manifests.Count) -gt 0 -and -not (Test-CanWriteTo $target.Folder)) { $needsElevation = $true }
}
if ($null -ne (Get-PreferExternalManifestToRestore)) { $needsElevation = $true }
if ($needsElevation -and -not (Test-IsElevated)) {
    Invoke-ThisScriptElevated $PSCommandPath $PSBoundParameters
    return
}

foreach ($target in $targets) {
    $what = Get-WhatToRestore $target
    if (($what.Originals.Count + $what.Manifests.Count) -eq 0) { Write-Output "$($target.Name): nothing to put back"; continue }
    $toPutBack = @($what.Originals | ForEach-Object { Get-ProgramOf $_ } | Where-Object { -not (Test-WasReplacedSinceItWasChanged $target $_) })
    $running = @(Get-Process | Where-Object { $_.Path -and ($toPutBack -contains $_.Path) })
    if ($running.Count -gt 0) { throw "These programs are running, so can't be put back: $(($running | ForEach-Object { "$($_.Name) ($($_.Id))" }) -join ', '). Stop them first." }
    Write-Output "$($target.Name), $($target.Folder):"
    foreach ($original in $what.Originals) {
        $program = Get-ProgramOf $original
        $hashBefore = Get-Sha256 $program
        $signatureBefore = Get-SignatureStatus $program
        if (Test-WasReplacedSinceItWasChanged $target $program) {
            Remove-Item -LiteralPath $original.FullName -Force
            Add-ChangeRecord $target.Folder $target.Name $original.FullName 'stale original deleted: the program was replaced since it was changed' (Get-Sha256 $program) '' '' ''
            Write-Output "  $(Split-Path $program -Leaf): replaced since it was changed, as by an update: left as it is, and the older original deleted"
            continue
        }
        Move-Item -LiteralPath $original.FullName -Destination $program -Force
        Add-ChangeRecord $target.Folder $target.Name $program 'original put back' $hashBefore (Get-Sha256 $program) $signatureBefore (Get-SignatureStatus $program)
        Write-Output "  $(Split-Path $program -Leaf): original put back, signature $(Get-SignatureStatus $program)"
    }
    foreach ($manifest in $what.Manifests) {
        $hashBefore = Get-Sha256 $manifest.FullName
        Remove-Item -LiteralPath $manifest.FullName -Force
        Add-ChangeRecord $target.Folder $target.Name $manifest.FullName 'external manifest deleted' $hashBefore '' '' ''
        Write-Output "  $($manifest.Name): deleted"
    }
}

$previous = Get-PreferExternalManifestToRestore
if ($null -ne $previous) {
    $left = @(Get-NCrunchInstallation | ForEach-Object { (Get-WhatToRestore $_).Manifests })
    if ($left.Count -gt 0) {
        Write-Output "Windows' PreferExternalManifest left at 1: manifest files written by Add-NCrunchLongPathSupport.ps1 remain, such as $($left[0].FullName)"
    }
    else {
        if ($previous -eq 'absent') { Remove-ItemProperty -LiteralPath $SideBySideKey -Name PreferExternalManifest }
        else { Set-ItemProperty -LiteralPath $SideBySideKey -Name PreferExternalManifest -Value ([int] $previous) }
        Add-ChangeRecord $WindowsRecordFolder 'Windows' "$SideBySideKey\PreferExternalManifest" "put back to $previous" '' '' '' ''
        Write-Output "Windows' PreferExternalManifest put back to $previous"
    }
}
Write-Output "Recorded in $RecordFileName in each installation's folder"
