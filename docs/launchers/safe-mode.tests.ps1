#requires -Version 5.1
<#
.SYNOPSIS
    Exercises 6-Play-Safe-Mode.bat against a mock bin\larp.exe.

.DESCRIPTION
    Copies the launcher into a temporary Larp runtime and replaces
    bin\larp.exe with a small compiled helper that records its arguments and
    safe-mode environment and exits with a controlled code. The game is
    never started.

    Checks:
      * a clean first attempt exits with 0 and is not retried;
      * a controlled non-zero first attempt is retried exactly once with
        LARP_SAFE_MODE=1, and both attempt logs are kept;
      * cache\pipelines is unchanged in both cases.

    Run from the repository:
        pwsh -NoProfile -ExecutionPolicy Bypass -File docs/launchers/safe-mode.tests.ps1

    Use -Keep to keep the temporary runtime (its path is printed).
#>
[CmdletBinding()]
param(
    [string]$Launcher,
    [switch]$Keep
)

$ErrorActionPreference = 'Stop'
if (-not $PSBoundParameters.ContainsKey('Launcher')) {
    $Launcher = Join-Path $PSScriptRoot '6-Play-Safe-Mode.bat'
}

$mockSource = @'
using System;
using System.IO;
using System.Text;

internal static class MockLarp
{
    private static int Main(string[] args)
    {
        var record = Environment.GetEnvironmentVariable("LARP_MOCK_RECORD");
        if (String.IsNullOrEmpty(record))
        {
            Console.Error.WriteLine("LARP_MOCK_RECORD is not set");
            return 99;
        }

        bool safe = Environment.GetEnvironmentVariable("LARP_SAFE_MODE") == "1";
        bool strict = Environment.GetEnvironmentVariable("LARP_SAFE_STRICT") == "1";
        int failure = 0;
        if (!safe)
        {
            Int32.TryParse(Environment.GetEnvironmentVariable("LARP_MOCK_NONSAFE_EXIT"), out failure);
        }

        var text = new StringBuilder();
        text.AppendLine("BEGIN attempt");
        text.AppendLine("safe=" + (safe ? "1" : "0"));
        text.AppendLine("strict=" + (strict ? "1" : "0"));
        text.AppendLine("exit=" + failure);
        text.AppendLine("args=" + String.Join(" ", args));
        text.AppendLine("LARP_DISPLAY_MODE=" + Value("LARP_DISPLAY_MODE"));
        text.AppendLine("LARP_PIPELINE_CACHE_DIR=" + Value("LARP_PIPELINE_CACHE_DIR"));
        text.AppendLine("END attempt");
        File.AppendAllText(record, text.ToString());

        Console.WriteLine("mock larp: safe=" + (safe ? "1" : "0") + ", exit=" + failure);
        Console.WriteLine("mock larp: args=" + String.Join(" ", args));
        return failure;
    }

    private static string Value(string name)
    {
        return Environment.GetEnvironmentVariable(name) ?? "<unset>";
    }
}
'@

function Assert-Equal {
    param($Expected, $Actual, [string]$What)
    if ($Expected -ne $Actual) {
        throw "FAIL: $What; expected [$Expected], got [$Actual]"
    }
}

function Assert-True {
    param([bool]$Condition, [string]$What)
    if (-not $Condition) {
        throw "FAIL: $What"
    }
}

function New-TestRuntime {
    param([string]$Name)
    $root = Join-Path ([IO.Path]::GetTempPath()) (
        'larp-safe-mode-test-{0}-{1}' -f $Name, [guid]::NewGuid().ToString('N').Substring(0, 8)
    )
    foreach ($dir in @('bin', 'logs', 'cache\pipelines', 'data', 'game')) {
        New-Item -ItemType Directory -Force -Path (Join-Path $root $dir) | Out-Null
    }
    Set-Content -LiteralPath (Join-Path $root 'game\game_scarlett_master.exe') -Value 'mock title' -Encoding Ascii
    Set-Content -LiteralPath (Join-Path $root 'game-dir.txt') -Value (Join-Path $root 'game') -Encoding Ascii
    Set-Content -LiteralPath (Join-Path $root 'cache\pipelines\marker.txt') -Value 'normal cache marker' -Encoding Ascii
    Copy-Item -LiteralPath $Launcher -Destination (Join-Path $root '6-Play-Safe-Mode.bat')
    Install-MockLarp $root
    return $root
}

function Install-MockLarp {
    param([string]$Root)
    $source = Join-Path $Root 'MockLarp.cs'
    Set-Content -LiteralPath $source -Value $mockSource -Encoding Ascii
    $csc = @(
        (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
        (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $csc) {
        throw 'csc.exe (.NET Framework 4) was not found; cannot build the mock larp.exe'
    }
    $exe = Join-Path $Root 'bin\larp.exe'
    & $csc /nologo /target:exe "/out:$exe" $source | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe)) {
        throw "csc.exe failed to build $exe"
    }
}

function Invoke-TestLauncher {
    param([string]$Root, [int]$NonSafeExit)

    # Do not inherit safe mode or cache overrides from the caller.
    foreach ($name in @(
        'LARP_SAFE_MODE', 'LARP_SAFE_STRICT', 'LARP_NO_MODS', 'LARP_MFG_UNLOCKER',
        'LARP_FRAME_GENERATION', 'LARP_DISPLAY_MODE', 'LARP_PIPELINE_CACHE_DIR',
        'LARP_UPSCALER', 'LARP_SHADER_REPLACE'))
    {
        Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
    }
    $env:LARP_MOCK_RECORD = Join-Path $Root 'attempts.txt'
    $env:LARP_MOCK_NONSAFE_EXIT = "$NonSafeExit"

    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $env:ComSpec
    $info.Arguments = '/d /c ""{0}""' -f (Join-Path $Root '6-Play-Safe-Mode.bat')
    $info.WorkingDirectory = $Root
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true

    $process = [System.Diagnostics.Process]::Start($info)
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    # A final `pause` waits for a key; EOF lets it return.
    $process.StandardInput.WriteLine('')
    $process.StandardInput.Close()
    if (-not $process.WaitForExit(60000)) {
        $process.Kill()
        throw 'the launcher did not finish within 60 seconds'
    }
    return [pscustomobject]@{
        ExitCode = $process.ExitCode
        StdOut   = $stdout.Result
        StdErr   = $stderr.Result
    }
}

function Read-Attempts {
    param([string]$Root)
    $path = Join-Path $Root 'attempts.txt'
    if (-not (Test-Path -LiteralPath $path)) {
        return @()
    }
    $text = Get-Content -LiteralPath $path -Raw
    $attempts = @()
    foreach ($match in [regex]::Matches($text, '(?s)BEGIN attempt\r?\n(.*?)END attempt')) {
        $fields = @{}
        foreach ($line in ($match.Groups[1].Value -split '\r?\n')) {
            if ($line -match '^([^=]+)=(.*)$') {
                $fields[$Matches[1]] = $Matches[2]
            }
        }
        $attempts += [pscustomobject]$fields
    }
    return $attempts
}

function Assert-CacheUnchanged {
    param([string]$Root)
    $marker = Join-Path $Root 'cache\pipelines\marker.txt'
    Assert-Equal 'normal cache marker' (Get-Content -LiteralPath $marker -Raw).Trim() 'cache\pipelines\marker.txt changed'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Root 'cache\safe-pipelines'))) 'cache\safe-pipelines was created by the mock'
    return (Get-FileHash -LiteralPath $marker -Algorithm SHA256).Hash
}

function Get-AttemptLogs {
    param([string]$Root, [string]$Filter)
    return @(Get-ChildItem -LiteralPath (Join-Path $Root 'logs') -Filter $Filter -File)
}

function Test-CleanExit {
    param([string]$Root)
    $result = Invoke-TestLauncher $Root 0
    $attempts = @(Read-Attempts $Root)
    Assert-Equal 0 $result.ExitCode 'clean run exit code'
    Assert-Equal 1 $attempts.Count 'clean run attempts'
    Assert-Equal '0' $attempts[0].safe 'clean run LARP_SAFE_MODE'
    Assert-Equal '0' $attempts[0].exit 'clean run mock exit'
    Assert-Equal '<unset>' $attempts[0].LARP_PIPELINE_CACHE_DIR 'clean run LARP_PIPELINE_CACHE_DIR'
    $first = Get-AttemptLogs $Root 'larp-recovery-first-*.log'
    $safe = Get-AttemptLogs $Root 'larp-recovery-safe-*.log'
    Assert-Equal 1 $first.Count 'clean run first-attempt logs'
    Assert-Equal 0 $safe.Count 'clean run Safe Mode logs'
    $cacheHash = Assert-CacheUnchanged $Root
    Write-Host ('PASS clean exit: exit=0, attempts=1, log={0}, cache marker sha256={1}' -f $first[0].FullName, $cacheHash.Substring(0, 12))
}

function Test-RetryOnce {
    param([string]$Root)
    # The launcher only passes LARP_SAFE_MODE=1. The rest of the override map
    # (LARP_NO_MODS, the safe pipeline cache, budgets, ...) is applied inside
    # larp itself (apps/larp/src/safe_mode.rs), so it is not expected in the
    # mock's environment and is covered by the Rust tests instead.
    $result = Invoke-TestLauncher $Root 7
    $attempts = @(Read-Attempts $Root)
    Assert-Equal 0 $result.ExitCode 'retry run final exit code'
    Assert-Equal 2 $attempts.Count 'retry run attempts'
    Assert-Equal '0' $attempts[0].safe 'first attempt LARP_SAFE_MODE'
    Assert-Equal '7' $attempts[0].exit 'controlled first-attempt exit'
    Assert-Equal '1' $attempts[1].safe 'retry LARP_SAFE_MODE'
    Assert-Equal '0' $attempts[1].exit 'retry exit'
    Assert-True ($attempts[0].args -match '^run .*game_scarlett_master\.exe --execute$') 'first attempt arguments'
    Assert-True ($attempts[1].args -match '^run .*game_scarlett_master\.exe --execute$') 'retry arguments'
    Assert-Equal 'borderless' $attempts[0].LARP_DISPLAY_MODE 'first attempt display mode'
    Assert-Equal 'borderless' $attempts[1].LARP_DISPLAY_MODE 'the launcher still passes its display mode; larp itself overrides it in Safe Mode'
    Assert-Equal '<unset>' $attempts[0].LARP_PIPELINE_CACHE_DIR 'first attempt pipeline cache'
    Assert-Equal '<unset>' $attempts[1].LARP_PIPELINE_CACHE_DIR 'the launcher does not set the pipeline cache; larp sets it in Safe Mode'
    $first = Get-AttemptLogs $Root 'larp-recovery-first-*.log'
    $safe = Get-AttemptLogs $Root 'larp-recovery-safe-*.log'
    Assert-Equal 1 $first.Count 'retry run first-attempt logs'
    Assert-Equal 1 $safe.Count 'retry run Safe Mode logs'
    Assert-True ((Get-Content -LiteralPath $first[0].FullName -Raw) -match 'mock larp: safe=0, exit=7') 'first-attempt log content'
    Assert-True ((Get-Content -LiteralPath $safe[0].FullName -Raw) -match 'mock larp: safe=1, exit=0') 'Safe Mode log content'
    $cacheHash = Assert-CacheUnchanged $Root
    Write-Host ('PASS controlled exit: exit=0, attempts=2 (first safe=0, retry safe=1), logs={0} ; {1}, cache marker sha256={2}' -f $first[0].FullName, $safe[0].FullName, $cacheHash.Substring(0, 12))
}

if (-not (Test-Path -LiteralPath $Launcher)) {
    throw "launcher not found: $Launcher"
}

$roots = @()
try {
    Write-Host 'Safe Mode launcher tests (mock bin\larp.exe; the game is not started)'
    foreach ($case in @(
        @{ Name = 'clean'; Run = { param($r) Test-CleanExit $r } },
        @{ Name = 'retry'; Run = { param($r) Test-RetryOnce $r } }
    )) {
        $root = New-TestRuntime $case.Name
        $roots += $root
        Write-Host ("Runtime: {0}" -f $root)
        & $case.Run $root
    }
    Write-Host 'All Safe Mode launcher tests passed.'
}
finally {
    if ($Keep) {
        foreach ($root in $roots) { Write-Host "Kept: $root" }
    }
    else {
        foreach ($root in $roots) {
            if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        }
    }
}
