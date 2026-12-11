<#
.SYNOPSIS
Runs NCrunch's MCP server on this repository's solution, the way an AI coding agent does, and prints what the engine
reports: projects loaded, build failures, tests passed and failed, the build errors, and each task's state.

.DESCRIPTION
Starts its own NCrunch.MCP.exe from the console tool's folder, on a port of its own with a token of its own, so that it
neither needs nor touches an MCP server you run already. Through it: StartSession on the solution, with a configuration
file of its own (as Invoke-NCrunchConsoleTool.ps1 writes one), WaitForEngineWorkCompleted, GetEngineStatusSummary,
GetBuildErrors, GetTaskDetails, StopSession. Then it ends the server.

Each engine session of the MCP server runs NCrunch.exe from the same folder, so NCrunch.exe's manifest decides here
as it does for the console tool.

.PARAMETER NCrunchFolder
The console tool's folder. By default the installed one.

.PARAMETER GridNodeInvitationFile
A grid node's connection invitation, in a file: the session sends all work to that node. See
Invoke-NCrunchConsoleTool.ps1.

.PARAMETER Port
The MCP server's port, on 127.0.0.1. By default a free one.

.PARAMETER GridNodeAddress
With -GridNodeInvitationFile: the node's address to use instead of the name in its invitation, such as its IPv4
address, where the client doesn't get through to the node by name.

.PARAMETER VisualStudioVersion
The session's build environment, such as dotnet or 2026. The MCP server's default is dotnet.

.EXAMPLE
.\measure\Invoke-NCrunchMcpServer.ps1 -VisualStudioVersion 2026
#>
[CmdletBinding()]
param(
    [string] $NCrunchFolder = (Join-Path ${env:ProgramFiles(x86)} 'Remco Software\NCrunch Console Tool'),
    [string] $Solution = (Join-Path (Split-Path $PSScriptRoot -Parent) 'NCrunchLongPathsDemo.slnx'),
    [string] $OutputFolder = (Join-Path $env:TEMP ('NCrunchLongPathsDemo-mcp-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))),
    [string] $GridNodeInvitationFile,
    [string] $GridNodeAddress,
    [string] $VisualStudioVersion = 'dotnet',
    [int] $Port,
    [int] $TimeoutMinutes = 10
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MeasuringShared.ps1')

$gridServerReference = if ($GridNodeInvitationFile) { ConvertFrom-GridNodeInvitation $GridNodeInvitationFile $GridNodeAddress } else { '' }
New-Item -ItemType Directory -Force -Path $OutputFolder | Out-Null
$configFile = Join-Path $OutputFolder 'ncrunch-config.xml'
New-RunConfiguration -Path $configFile -CacheFolder (Join-Path $OutputFolder 'cache') -GridServerReference $gridServerReference

if (-not $Port) {
    # A free port: an ended run's server can keep its port registered for a while, and a fixed port then fails.
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start(); $Port = $listener.LocalEndpoint.Port; $listener.Stop()
}
$token = [guid]::NewGuid().ToString('N')
$url = "http://127.0.0.1:$Port/mcp"
$script:mcpSession = $null
$script:requestId = 0

function Invoke-Mcp([string] $method, $parameters, [switch] $Notification) {
    $body = @{ jsonrpc = '2.0'; method = $method }
    if ($null -ne $parameters) { $body.params = $parameters }
    if (-not $Notification) { $script:requestId++; $body.id = $script:requestId }
    $headers = @{ Authorization = "Bearer $token"; Accept = 'application/json, text/event-stream' }
    if ($script:mcpSession) { $headers['Mcp-Session-Id'] = $script:mcpSession }
    $response = Invoke-WebRequest -Uri $url -Method Post -Headers $headers -ContentType 'application/json' -Body ($body | ConvertTo-Json -Depth 20 -Compress) -UseBasicParsing -TimeoutSec ($TimeoutMinutes * 60 + 60)
    $sessionHeader = $response.Headers['Mcp-Session-Id']
    if ($sessionHeader) { $script:mcpSession = @($sessionHeader)[0] }
    if ($Notification) { return }
    $text = if ($response.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($response.Content) } else { "$($response.Content)" }
    # A streamable HTTP server may answer as server-sent events: the JSON is on the data: lines.
    $json = if ($text.TrimStart().StartsWith('{')) { $text } else { (($text -split "`r?`n") | Where-Object { $_ -like 'data:*' } | ForEach-Object { $_.Substring(5).Trim() } | Select-Object -Last 1) }
    $reply = $json | ConvertFrom-Json
    if ($reply.PSObject.Properties['error'] -and $reply.error) { throw "MCP $method failed: $($reply.error.message)" }
    $reply.result
}

function Invoke-Tool([string] $name, [hashtable] $arguments) {
    $result = Invoke-Mcp 'tools/call' @{ name = $name; arguments = $arguments }
    $content = (@($result.content) | Where-Object { $_.type -eq 'text' } | ForEach-Object text) -join ''
    if ($result.PSObject.Properties['isError'] -and $result.isError) { throw "$name failed: $content" }
    $parsed = $content | ConvertFrom-Json
    if ($parsed.PSObject.Properties['result']) { $parsed.result } else { $parsed }
}

$server = Start-Process -FilePath (Join-Path $NCrunchFolder 'NCrunch.MCP.exe') -ArgumentList '/http', "127.0.0.1:$Port", $token -PassThru -NoNewWindow `
    -RedirectStandardOutput (Join-Path $OutputFolder 'mcp-server.log') -RedirectStandardError (Join-Path $OutputFolder 'mcp-server-error.log')
$watcher = Start-ProgramWatcher -NCrunchFolder $NCrunchFolder -Log (Join-Path $OutputFolder 'programs.txt')
try {
    $deadline = (Get-Date).AddSeconds(60)
    while ($true) {
        try { $null = Invoke-Mcp 'initialize' @{ protocolVersion = '2025-06-18'; capabilities = @{}; clientInfo = @{ name = 'Invoke-NCrunchMcpServer'; version = '1' } }; break }
        catch { if ((Get-Date) -gt $deadline) { throw "The MCP server didn't answer on $url within a minute: $_" }; Start-Sleep -Milliseconds 500 }
    }
    Invoke-Mcp 'notifications/initialized' $null -Notification

    $started = Get-Date
    $session = Invoke-Tool 'StartSession' @{ path = $Solution; configFile = $configFile; engineMode = 'Run all tests automatically'; visualStudioVersion = $VisualStudioVersion }
    try {
        try { $null = Invoke-Tool 'WaitForEngineWorkCompleted' @{ sessionId = $session.sessionId; timeoutMilliseconds = $TimeoutMinutes * 60 * 1000 } }
        catch { Write-Output "Waiting for the engine: $_" }
        $summary = Invoke-Tool 'GetEngineStatusSummary' @{ sessionId = $session.sessionId }
        $errors = @(Invoke-Tool 'GetBuildErrors' @{ sessionId = $session.sessionId })
        $tasks = @(Invoke-Tool 'GetTaskDetails' @{ sessionId = $session.sessionId })
    }
    finally { $null = Invoke-Tool 'StopSession' @{ sessionId = $session.sessionId } }

    Write-Output "MCP server of console tool $((Get-Item (Join-Path $NCrunchFolder 'NCrunch.exe')).VersionInfo.FileVersion) from $NCrunchFolder, build environment $VisualStudioVersion$(if ($gridServerReference) { ", on the grid node $(($gridServerReference -split '>')[0]) only" })"
    Write-Output "After $([int]((Get-Date) - $started).TotalSeconds) seconds: state $($summary.currentState), $($summary.loadedProjectCount) projects loaded, $($summary.buildFailureCount) build failures, $($summary.passingTestCount) of $($summary.totalTestCount) tests passing, $($summary.failingTestCount) failing, $($summary.unprocessedTaskCount) tasks unprocessed, $($summary.connectedGridNodes) grid nodes connected"
    Write-Output "Build errors reported by GetBuildErrors: $($errors.Count)"
    foreach ($buildError in $errors) { $text = ($buildError.messageText -replace '\s+', ' ').Trim(); Write-Output "  $(Split-Path $buildError.projectFilePath -Leaf): $($text.Substring(0, [Math]::Min(400, $text.Length)))" }
    Write-Output 'Tasks:'
    $tasks | Sort-Object projectName, type | Format-Table projectName, type, state, gridNode, testCount -AutoSize | Out-String -Width 200 | ForEach-Object { $_.TrimEnd() }
    $summary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OutputFolder 'summary.json')
}
finally {
    Stop-ProgramWatcher $watcher
    if (-not $server.HasExited) { & taskkill.exe /PID $server.Id /T /F | Out-Null }
}
Write-ProgramsThatTookPart (Join-Path $OutputFolder 'programs.txt')
Write-Output "Everything it wrote: $OutputFolder"
