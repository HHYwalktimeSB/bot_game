# Run in PowerShell 7 from bot_game. The reference directory must contain
# the original M3.17 binaries and scripts.
param([Parameter(Mandatory)][string]$Godot)
$ErrorActionPreference = 'Stop'
if (!(Test-Path build/m318-reference/bin/bot_physics.dll)) { throw 'Missing baseline' }

function Invoke-FleetCase([string]$Version,[string]$Scenario,[switch]$Digest) {
    $n,$kind = $Scenario.Split('-')
    $project = if ($Version.EndsWith('old')) { 'build/m318-reference' } else { '.' }
    $flags = @("--count=$n",'--profile','--vm-workers=8')
    if ($kind -ne 'spread') { $flags += '--mine' }
    if ($kind -in 'mixed','obstacles') { $flags += "--$kind" }
    if ($Version -eq 'compat') { $flags += '--ccd317' }
    $base = "$PWD/build/m318-$Version-$Scenario"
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
Invoke-FleetCase compat 4096-mixed
foreach ($scenario in $short) {
    foreach ($version in 'old','new') {
        Invoke-FleetCase $version $scenario -Digest
    }
}
foreach ($n in 3072,4096) {
    Invoke-FleetCase compat "$n-mixed" -Digest
    Invoke-FleetCase again "$n-mixed" -Digest
    foreach ($v in 'audit','compat') {
        $flags=@('--mine','--mixed',"--count=$n",'--profile','--no-checks','--vm-workers=8','--window=240',
                 "--contact-log=$PWD/build/contacts318-$v-$n-mixed.jsonl")
        if ($v -eq 'compat') { $flags+='--ccd317' }
        & $Godot --headless --path . integrated_test.tscn -- @flags > "build/probe318-$v-$n-mixed.log"
        if ($LASTEXITCODE) { throw 'Contact audit failed' }
    }
}
python tests/scale318.py --save
if ($LASTEXITCODE) { throw 'Validation failed' }
