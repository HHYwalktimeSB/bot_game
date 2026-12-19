# Run in PowerShell 7 from bot_game. The reference directory must contain
# M3.16 binaries with the M3.17 scenario and digest scripts.
param([Parameter(Mandatory)][string]$Godot)
$ErrorActionPreference = 'Stop'
if (!(Test-Path build/m317-reference/bin/bot_physics.dll)) { throw 'Missing baseline' }

function Invoke-FleetCase([string]$Version,[string]$Scenario,[switch]$Digest) {
    $n,$kind = $Scenario.Split('-')
    $project = if ($Version.EndsWith('old')) { 'build/m317-reference' } else { '.' }
    $flags = @("--count=$n",'--profile','--vm-workers=8')
    if ($kind -ne 'spread') { $flags += '--mine' }
    if ($kind -in 'mixed','obstacles') { $flags += "--$kind" }
    if ($Version -eq 'compat') { $flags += '--grid316' }
    $base = "$PWD/build/m317-$Version-$Scenario"
    if ($Digest) {
        & $Godot --headless --path $project -s tests/island_digest.gd -- @flags > "$base.digest"
    } else {
        $flags += @('--no-checks','--window=240',"--slow-log=$base.jsonl")
        if ($kind -eq 'long') { $flags += '--ticks=10800' }
        & $Godot --headless --path $project integrated_test.tscn -- @flags > "$base.log"
    }
    if ($LASTEXITCODE) { throw "$Version $Scenario failed" }
}
$short = @('4096-mine','3072-mine','4096-spread','3072-spread',
           '3072-obstacles','4096-obstacles','3072-mixed','4096-mixed')
foreach ($version in 'old','new') {
    foreach ($scenario in ($short + @('4096-long','3072-long'))) {
        Invoke-FleetCase $version $scenario
    }
}
foreach ($kind in 'mixed','obstacles','spread','mine') {
    foreach ($n in 3072,4096) {
        foreach ($version in 'repeat-new','repeat-old') {
            Invoke-FleetCase $version "$n-$kind"
        }
    }
}
Invoke-FleetCase compat 4096-mine
foreach ($scenario in $short) {
    foreach ($version in 'old','new') {
        Invoke-FleetCase $version $scenario -Digest
    }
}
Invoke-FleetCase compat 4096-mine -Digest
python tests/scale317.py --save
if ($LASTEXITCODE) { throw 'Validation failed' }
