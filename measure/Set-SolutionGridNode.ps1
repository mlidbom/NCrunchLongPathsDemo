<#
.SYNOPSIS
Makes NCrunch, in Visual Studio or Rider, send all of a solution's work to one grid node, through the solution's own
user settings file, leaving NCrunch's global configuration as it is. -Remove undoes it.

.DESCRIPTION
Writes <solution>.v3.ncrunchsolution.user beside the solution, with:
- GridServerReferencesForSolution: the node, from its connection invitation;
- MaxNumberOfProcessingThreads 0: no work on this machine, so that every build and test runs on the node;
- CurrentEngineMode "Run all tests automatically", so that the tests run as soon as the solution is open.
NCrunch reads the file when the solution is opened: close the solution first. The file holds the node's access key: it
is ignored by git here (*.ncrunchsolution.user), and -Remove deletes it.

Without -GridNodeInvitationFile it writes only the engine mode, for a run on this machine alone.

.PARAMETER GridNodeInvitationFile
The node's connection invitation. On the node's machine, elevated:
& "${env:ProgramFiles(x86)}\Remco Software\NCrunch Grid Node Server\NCrunch.GridNode.Configuration.exe" -ExportInvitation C:\Temp\node.invitation

.PARAMETER GridNodeAddress
With -GridNodeInvitationFile: the node's address to use instead of the name in its invitation, such as its IPv4
address, where the client doesn't get through to the node by name.

.EXAMPLE
.\measure\Set-SolutionGridNode.ps1 -GridNodeInvitationFile C:\Temp\node.invitation

.EXAMPLE
.\measure\Set-SolutionGridNode.ps1 -Remove
#>
[CmdletBinding()]
param(
    [string] $Solution = (Join-Path (Split-Path $PSScriptRoot -Parent) 'NCrunchLongPathsDemo.slnx'),
    [string] $GridNodeInvitationFile,
    [string] $GridNodeAddress,
    [switch] $Remove
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MeasuringShared.ps1')

$settingsFile = [IO.Path]::ChangeExtension($Solution, '.v3.ncrunchsolution.user')
if ($Remove) {
    if (Test-Path -LiteralPath $settingsFile) { Remove-Item -LiteralPath $settingsFile; Write-Output "Deleted $settingsFile" }
    return
}
$grid = ''
if ($GridNodeInvitationFile) {
    $reference = [Security.SecurityElement]::Escape((ConvertFrom-GridNodeInvitation $GridNodeInvitationFile $GridNodeAddress))
    $grid = @"

    <GridServerReferencesForSolution>
      <Value>$reference</Value>
    </GridServerReferencesForSolution>
    <MaxNumberOfProcessingThreads>0</MaxNumberOfProcessingThreads>
"@
}
$xml = @"
<SolutionConfiguration>
  <Settings>
    <CurrentEngineMode>Run all tests automatically [Global]</CurrentEngineMode>$grid
  </Settings>
</SolutionConfiguration>
"@
[IO.File]::WriteAllText($settingsFile, $xml)
Write-Output "Wrote $settingsFile$(if ($GridNodeInvitationFile) { ": all work to the grid node $(((ConvertFrom-GridNodeInvitation $GridNodeInvitationFile $GridNodeAddress) -split '>')[0])" } else { ': engine mode only, work on this machine' })"
