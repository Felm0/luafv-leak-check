# Plain PowerShell tests: no modules, no administrator rights.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1 -SkipLeakTests
# Without -SkipLeakTests it also starts the test programs and runs -SelfTest, which leaves
# about 100 handles until the next reboot on an affected PC.
param([switch]$SkipLeakTests)
$ErrorActionPreference = 'Stop'
$tool = Join-Path (Split-Path $PSScriptRoot) 'LuafvLeak.ps1'
. $tool -LoadOnly
$script:failed = 0
function Assert-That { param([string]$Name, [bool]$Ok, $Got) if ($Ok) { "ok    $Name" } else { $script:failed++; "FAIL  $Name (got: $Got)" } }
$ps = (Get-Process -Id $PID).Path
$dir = Join-Path ([IO.Path]::GetTempPath()) ('luafv test ' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
try {
    $p = New-TestProgram -Folder $dir
    foreach ($c in @(@('Without', '32-bit without manifest'), @('With', '32-bit with manifest'), @('X64', '64-bit'), @('AnyCpu', '64-bit'))) {
        $got = [LuafvLeak.Native]::Inspect($p[$c[0]]); Assert-That "Inspect $($c[0])" ($got -eq $c[1]) $got
    }
    $bad = Join-Path $dir 'bad.exe'; 'MZ' | Set-Content -LiteralPath $bad
    $threw = $false; try { [void][LuafvLeak.Native]::Inspect($bad) } catch { $threw = $true }
    Assert-That 'Inspect rejects a broken file' $threw 'no error'

    # A session that may not ask WMI: the check says so and exits 3. It only reads.
    $denied = Join-Path $dir 'denied.ps1'
    "function Get-CimInstance { throw 'Access denied' }; & '$tool'; exit `$LASTEXITCODE" | Set-Content -LiteralPath $denied
    $out = (& $ps -NoProfile -ExecutionPolicy Bypass -File $denied) -join "`n"
    $code = $LASTEXITCODE
    Assert-That 'A denied reading exits 3' ($code -eq 3) $code
    Assert-That 'A denied reading is named' ($out -match 'HoursSinceBoot\s+:\s+unknown' -and $out -match 'HoursSinceBoot : Access denied') $out
    Assert-That 'A denied reading is never a clean result' ($out -notmatch 'No clear sign|not affected') $out
    $out = (& $ps -NoProfile -ExecutionPolicy Bypass -File $tool) -join "`n"
    Assert-That 'A complete check exits 0' ($LASTEXITCODE -eq 0) "$out / $LASTEXITCODE"

    if ($SkipLeakTests) {
        'skip  tests that start programs (-SkipLeakTests)'
    } else {
        # Through a file, because Windows PowerShell 5.1 drops embedded quotes in native calls.
        $call = Join-Path $dir 'call.ps1'
        "& '$tool' -Run '$($p.Without)' -Arguments '`"a b`" c'; exit `$LASTEXITCODE" | Set-Content -LiteralPath $call
        $out = & $ps -NoProfile -ExecutionPolicy Bypass -File $call
        Assert-That 'Run passes arguments, output and exit code' ("$out" -eq 'a b|c' -and $LASTEXITCODE -eq 2) "$out / $LASTEXITCODE"
        $out = & $ps -NoProfile -ExecutionPolicy Bypass -File $tool -Run $p.Without -Arguments 'x' -WhatIf
        Assert-That 'Run -WhatIf starts nothing' ("$out" -notmatch '^x$' -and $LASTEXITCODE -eq 0) "$out / $LASTEXITCODE"

        $r = & $tool -SelfTest
        "      per $($r.StartsPerRound) starts: with manifest $($r.WithManifest), without $($r.WithoutManifest), without + Run $($r.WithoutManifestUsingRun)"
        if ($r.Affected) {
            Assert-That 'Run avoids the leak' ($r.WithoutManifestUsingRun -lt $r.StartsPerRound / 2) $r.WithoutManifestUsingRun
            Assert-That 'A manifest avoids the leak' ($r.WithManifest -lt $r.StartsPerRound / 2) $r.WithManifest
        } else { 'skip  leak tests: this PC does not show the leak' }
    }
} finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
if ($script:failed) { "$($script:failed) failed"; exit 1 }
'All passed'
