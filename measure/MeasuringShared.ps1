# What the measuring scripts share: the configuration of a run, watching which of NCrunch's programs take part, and
# summing up NCrunch's results file.

function New-RunConfiguration([string] $Path, [string] $CacheFolder, [string] $GridServerReference) {
    $grid = if ($GridServerReference) { "<GridServerReferencesForComputer><Value>$([Security.SecurityElement]::Escape($GridServerReference))</Value></GridServerReferencesForComputer>" } else { '<GridServerReferencesForComputer />' }
    # With a grid node, no work on this machine itself, so that every build and test runs on the node.
    $localThreads = if ($GridServerReference) { 0 } else { 2 }
    $xml = @"
<GlobalConfiguration>
  <Settings>
    <FastLaneThreads>1</FastLaneThreads>
    $grid
    <MaxNumberOfProcessingThreads>$localThreads</MaxNumberOfProcessingThreads>
    <NCrunchCacheStoragePath>$([Security.SecurityElement]::Escape($CacheFolder))</NCrunchCacheStoragePath>
    <SystemConfigured>True</SystemConfigured>
    <TerminateTestRunnerTasksOnExecutionComplete>True</TerminateTestRunnerTasksOnExecutionComplete>
  </Settings>
  <EngineModes>
    <EngineMode>
      <Name>Run all tests automatically</Name>
      <Settings>
        <EngineModeColor>a255, r0, g128, b25</EngineModeColor>
      </Settings>
    </EngineMode>
  </EngineModes>
</GlobalConfiguration>
"@
    [IO.File]::WriteAllText($Path, $xml)
}

function ConvertFrom-GridNodeInvitation([string] $InvitationFile, [string] $Address) {
    <# The grid server reference NCrunch's configuration takes, <host>:<port>><access key>>TLS><node identity>, from a
       connection invitation that NCrunch 5.25's grid node exports:
       NCrunch.GridNode.Configuration.exe -ExportInvitation <file>, run on the node, elevated. The invitation is
       ncrunch-grid://v3/ and then base64 of five lines: host, port, the hash of the node's public key, the access key,
       and TLS or Unencrypted. Keep both private: anyone holding them can use the node. #>
    $text = (Get-Content -LiteralPath $InvitationFile -Raw).Trim()
    $prefix = 'ncrunch-grid://v3/'
    if (-not $text.StartsWith($prefix)) { throw "$InvitationFile doesn't hold an NCrunch grid node invitation." }
    $fields = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($text.Substring($prefix.Length))) -split "`n"
    if ($fields.Count -ne 5) { throw "$InvitationFile isn't an invitation of the shape this script knows." }
    $node = if ($Address) { $Address } else { $fields[0] }
    "$($node):$($fields[1])>$($fields[3])>$($fields[4])>$($fields[2])"
}

function Start-ProgramWatcher([string] $NCrunchFolder, [string] $Log) {
    # Only what starts from now on: not an NCrunch program that was already running, such as an MCP server.
    $alreadyRunning = @(Get-CimInstance Win32_Process -Property ProcessId | ForEach-Object { [int] $_.ProcessId })
    Start-Job -ArgumentList $NCrunchFolder, $Log, $alreadyRunning -ScriptBlock {
        param($ncrunchFolder, $log, $runningBefore)
        $seen = @{}
        $ncrunchProcessIds = @{}
        $alreadyRunning = @{}
        foreach ($id in $runningBefore) { $alreadyRunning[$id] = $true }
        while ($true) {
            foreach ($process in @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, ExecutablePath)) {
                if ($alreadyRunning.ContainsKey([int] $process.ProcessId) -or -not $process.ExecutablePath) { continue }
                $isNCrunchs = $process.Name -like 'ncrunch*' -or $process.Name -like 'gallio*' -or ($process.ExecutablePath -and $process.ExecutablePath.StartsWith($ncrunchFolder, [StringComparison]::OrdinalIgnoreCase))
                $startedByNCrunch = $ncrunchProcessIds.ContainsKey([int] $process.ParentProcessId)
                if (-not ($isNCrunchs -or $startedByNCrunch)) { continue }
                $ncrunchProcessIds[[int] $process.ProcessId] = $true
                $key = "$($process.ExecutablePath)"
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                Add-Content -LiteralPath $log -Value $key
            }
            Start-Sleep -Milliseconds 300
        }
    }
}

function Stop-ProgramWatcher($watcher) {
    Start-Sleep -Milliseconds 700
    Stop-Job $watcher
    Remove-Job $watcher -Force
}

function Write-ProgramsThatTookPart([string] $Log) {
    Write-Output 'Programs that took part:'
    if (Test-Path -LiteralPath $Log) { Get-Content -LiteralPath $Log | Sort-Object -Unique | ForEach-Object { "  $_" } } else { '  none seen' }
}

function Write-ResultsSummary([string] $RawResults) {
    if (-not (Test-Path -LiteralPath $RawResults)) { Write-Output "No results file: $RawResults"; return }
    $solution = ([xml] (Get-Content -LiteralPath $RawResults -Raw)).solution
    $rows = foreach ($project in @($solution.project)) {
        $tests = @($project.SelectNodes('tests/fixture/test'))
        $fixturesNotRun = @($project.SelectNodes('tests/fixture[wasRun="False"]'))
        $loadErrors = @($project.SelectNodes('loadErrors/*'))
        $buildErrors = @($project.SelectNodes('build/errors/error'))
        $built = if ($loadErrors.Count) { 'load failed' } elseif ($null -eq $project.SelectSingleNode('build')) { 'not built' } elseif ($buildErrors.Count) { 'FAILED' } else { 'yes' }
        $firstError = @($loadErrors + $buildErrors) | Select-Object -First 1
        [pscustomobject]@{
            Project = $project.name
            Built   = $built
            Passed  = @($tests | Where-Object { $_.passed -eq 'True' }).Count
            Failed  = @($tests | Where-Object { $_.passed -eq 'False' }).Count
            NotRun  = @($fixturesNotRun).Count
            RanOn   = (@($project.SelectNodes('tests/fixture/test/server')) | ForEach-Object { $_.InnerText } | Sort-Object -Unique) -join ', '
            Error   = if ($firstError) { $text = ($firstError.InnerText -replace '\s+', ' ').Trim(); $text.Substring(0, [Math]::Min(400, $text.Length)) } else { '' }
        }
    }
    $rows | Sort-Object Project | Format-Table Project, Built, Passed, Failed, NotRun, RanOn -AutoSize | Out-String -Width 250 | ForEach-Object { $_.TrimEnd() }
    foreach ($row in @($rows | Where-Object Error)) { Write-Output "$($row.Project): $($row.Error)" }
    $failedTests = foreach ($project in @($solution.project)) { foreach ($test in @($project.SelectNodes('tests/fixture/test[passed="False"]'))) { $test } }
    foreach ($test in @($failedTests) | Select-Object -First 5) {
        $exception = ($test.SelectSingleNode('exceptions').InnerText -replace '\s+', ' ').Trim()
        Write-Output "Failed: $($test.name): $($exception.Substring(0, [Math]::Min(400, $exception.Length)))"
    }
}
