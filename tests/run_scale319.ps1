# Run in PowerShell 7 from bot_game. The reference directory must contain
# the original M3.18 binaries with the scale and placement changes.
param([Parameter(Mandatory)][string]$Godot)
$ErrorActionPreference = 'Stop'
if (!(Test-Path build/m319-reference/bin/bot_physics.dll)) { throw 'Missing baseline' }

function Invoke-FleetCase([string]$Version,[string]$Scenario,[switch]$Digest) {
    $n,$kind = $Scenario.Split('-')
    $project = if ($Version.EndsWith('old')) { 'build/m319-reference' } else { '.' }
    $flags = @("--count=$n",'--profile','--vm-workers=8')
    if ($kind -ne 'spread') { $flags += '--mine' }
    if ($kind -in 'mixed','walls','long') { $flags += '--mixed' }
    if ($kind -eq 'walls') { $flags += '--obstacles' }
    if ($Version -eq 'compat') { $flags += '--ccd318' }
    $base = "$PWD/build/m319-$Version-$Scenario"
    if ($Digest) {
        & $Godot --headless --path $project -s tests/island_digest.gd -- @flags > "$base.digest"
    } else {
        $flags += @('--no-checks','--window=240',"--slow-log=$base.jsonl")
        if ($kind -eq 'long') { $flags += '--ticks=10800' }
        & $Godot --headless --path $project integrated_test.tscn -- @flags > "$base.log"
    }
    if ($LASTEXITCODE) { throw "$Version $Scenario failed" }
}
$short = @('8192-mixed','6144-mixed','8192-spread','6144-spread','4096-spread','3072-spread',
           '8192-mine','6144-mine','8192-walls','6144-walls','4096-mixed')
foreach ($version in 'old','new') {
    foreach ($scenario in ($short + @('8192-long'))) {
        Invoke-FleetCase $version $scenario
    }
}
foreach ($scenario in '3072-spread','4096-spread','6144-spread','8192-spread','6144-mixed','8192-mixed') {
    foreach ($version in 'repeat-new','repeat-old') {
        Invoke-FleetCase $version $scenario
    }
}
foreach ($n in 3072,4096,6144,8192) { Invoke-FleetCase compat "$n-spread" }
foreach ($scenario in '6144-mine','8192-mine','6144-spread','8192-spread','6144-mixed','8192-mixed','6144-walls','8192-walls') {
    $versions = @('old','new')
    if ($scenario.EndsWith('mixed')) { $versions=@('old','compat','new','again') }
    if ($scenario.EndsWith('walls')) { $versions=@('new','again') }
    foreach ($version in $versions) { Invoke-FleetCase $version $scenario -Digest }
}
foreach ($v in 'compat','audit') {
    $cases=@('4096-mixed','6144-mixed','8192-mixed')
    if ($v -eq 'audit') { $cases+=@('8192-walls','6144-walls') }
    foreach ($case in $cases) {
        $n,$kind=$case.Split('-')
        $flags=@('--mine','--mixed',"--count=$n",'--profile','--no-checks','--vm-workers=8','--window=240',
                 "--contact-log=$PWD/build/contacts319-$v-$case.jsonl")
        if ($kind -eq 'walls') { $flags+='--obstacles' }
        if ($v -eq 'compat') { $flags+='--ccd318' }
        & $Godot --headless --path . integrated_test.tscn -- @flags > "build/audit319-$v-$case.log"
        if ($LASTEXITCODE) { throw 'Contact audit failed' }
    }
}
python tests/scale319.py --save
if ($LASTEXITCODE) { throw 'Validation failed' }
