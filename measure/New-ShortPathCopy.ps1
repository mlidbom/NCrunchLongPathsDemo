<#
.SYNOPSIS
Copies this repository's solutions with every long folder name shortened to F1, F2, ..., so that no path passes 259
characters: the control, which shows that what fails in the long layout fails because of the paths' length.

.DESCRIPTION
Copies what git tracks, with each folder named Folder_<n>_with_a_long_name_so_that_whole_paths_pass_259_characters
renamed F<n>, in the files' paths and in the solution files. Nothing else differs.

.EXAMPLE
.\measure\New-ShortPathCopy.ps1 -Destination C:\Temp\Short
.\measure\Invoke-NCrunchConsoleTool.ps1 -Solution C:\Temp\Short\NCrunchLongPathsDemo.sln
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string] $Destination)

$ErrorActionPreference = 'Stop'
$repository = Split-Path $PSScriptRoot -Parent
$longFolder = 'Folder_(\d+)_with_a_long_name_so_that_whole_paths_pass_259_characters'
if (Test-Path -LiteralPath $Destination) { throw "$Destination exists: give a new folder." }
foreach ($file in @(git -C $repository ls-files)) {
    $target = Join-Path $Destination ($file -replace $longFolder, 'F$1')
    New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
    $source = Join-Path $repository $file
    if ($file -like '*.sln') { [IO.File]::WriteAllText($target, ([IO.File]::ReadAllText($source) -replace $longFolder, 'F$1'), (New-Object Text.UTF8Encoding($true))) }
    else { Copy-Item -LiteralPath $source -Destination $target }
}
$longest = Get-ChildItem -LiteralPath $Destination -Recurse -File | Sort-Object { $_.FullName.Length } -Descending | Select-Object -First 1
Write-Output "Copied to $Destination; its longest path is $($longest.FullName.Length) characters."
