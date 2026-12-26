# Run in Windows PowerShell 5.1. Uses synthetic fixtures and mocks the device and service calls.
param([string]$Package = (Join-Path $PSScriptRoot '..'))
$ErrorActionPreference = 'Stop'
$files = (Resolve-Path -LiteralPath (Join-Path $Package 'files')).Path
. (Join-Path $files 'MicFix.ps1')
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ('MicMap-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $sandbox
$script:Target = Join-Path $sandbox 'fixture.dat'
$script:BackupDir = Join-Path $sandbox 'Backups'
$script:reloads = 0
$script:testRoute = '34'
function Test-MicrophonePath { [guid]'00000001-0000-0000-0000-000000000001' }
function Measure-VoiceRoute { $script:testRoute }
function Read-Host { 'YES' }
function Restart-MicrophoneServices { $script:reloads++ }
function Start-Process($FilePath,$ArgumentList,$Verb,$WindowStyle,[switch]$PassThru,[switch]$Wait) {
    $workerPlan = Get-CalibrationPlan $Action $script:testRoute
    $pair = "$($workerPlan.From)-$($workerPlan.To)"
    $expectedArgs = "*-Action $Action -Worker -ExpectedPair $pair"
    if ($Action -eq 'Repair') { $expectedArgs += " -MeasuredRoute $script:testRoute -MeasuredEndpoint $(Test-MicrophonePath)" }
    if ($ArgumentList -notlike $expectedArgs -or $Verb -ne 'RunAs') {
        throw 'Unexpected elevated command'
    }
    Save-Calibration $workerPlan
    Restart-MicrophoneServices
    [pscustomobject]@{ ExitCode=0 }
}
function Assert-Same([byte[]]$Actual, [byte[]]$Expected, [string]$Label) {
    if ([Convert]::ToBase64String($Actual) -cne [Convert]::ToBase64String($Expected)) {
        throw "Byte mismatch: $Label"
    }
}
function Assert-Blocked([scriptblock]$Test, [string]$Label) {
    $before = [IO.File]::ReadAllBytes($script:Target)
    $oldCount = $script:reloads
    $caught = $false
    try { $null = & $Test } catch { $caught = $true }
    if (-not $caught -or $oldCount -ne $script:reloads) { throw "Expected refusal: $Label" }
    Assert-Same ([IO.File]::ReadAllBytes($script:Target)) $before $Label
}

# Construct the expected result independently. Profiles 1 and 2 carry a complete
# non-contiguous table, one enabled and one disabled. The remaining profiles lack a
# table. Keep unrelated duplicate keys, a high flag bit and a count larger than 255.
function New-Fixture([int]$Revision, [switch]$Mapped, [string]$Fault = '') {
    $ms = [IO.MemoryStream]::new()
    $w = [IO.BinaryWriter]::new($ms)
    try {
        $w.Write([byte[]](108,218,130,145,0,0,0,0))
        for ($n = 0; $n -lt 28; $n++) {
            $entries = [Collections.Generic.List[uint16]]::new()
            $flag = if ($Mapped -or ($n -eq 0 -and $Fault -ne 'blank')) { 0x85ac } else { 0x84ac }
            $entries.AddRange([uint16[]](0x75,$Revision, 0x149,$flag, 0x75,($n+11)))
            if ($n -lt 2 -and $Fault -ne 'blank') {
                $first = if ($Fault -eq 'conflict' -and $n -eq 0) { 0 } else { 2 }
                $entries.AddRange([uint16[]](0x181,3, 0x125,0xface, 0x180,$first))
                if ($Fault -ne 'partial') { $entries.AddRange([uint16[]](0x182,0xffff)) }
                if ($Fault -eq 'duplicate') { $entries.AddRange([uint16[]](0x180,2)) }
            }
            $extra = if ($n -eq 2) { 260 } else { $n + $Revision }
            for ($i = 0; $i -lt $extra; $i++) { $entries.AddRange([uint16[]]((0x200+$i),($i+33))) }
            if ($n -eq 27) {
                if ($Fault -eq 'flags') { $entries.AddRange([uint16[]](0x149,0)) }
                if ($Fault -eq 'missing') { $entries[2] = 0x148 }
                if ($Fault -eq 'enabled') { $entries[3] = 0x85ac }
            }
            if ($Mapped -and ($n -ge 2 -or $Fault -eq 'blank')) { $entries.AddRange([uint16[]](0x180,2, 0x181,3, 0x182,0xffff)) }
            $w.Write([uint32]($entries.Count / 2))
            foreach ($word in $entries) { $w.Write($word) }
        }
        $w.Flush()
        return ,$ms.ToArray()
    } finally { $w.Dispose() }
}

$first = New-Fixture 1
$expected = New-Fixture 1 -Mapped
$second = New-Fixture 2
try {
    [IO.File]::WriteAllBytes($script:Target, $first)
    $plan = Get-CalibrationPlan Repair '34'
    if ($plan.Changed -ne 27 -or $plan.Added -ne 26) { throw 'Unexpected profile counts' }
    Assert-Same $plan.Bytes $expected 'non-mapping parameters and complete tables'
    $Action = 'Repair'
    Invoke-MicrophoneFix
    Invoke-MicrophoneFix
    if ($script:reloads -ne 1) { throw 'Second repair was not a no-op' }
    Assert-Same ([IO.File]::ReadAllBytes($script:Target)) $expected 'installed revision 1'
    $copy = Get-ChildItem -LiteralPath $script:BackupDir -File | Select-Object -First 1
    Assert-Same ([IO.File]::ReadAllBytes($copy.FullName)) $first 'backup'
    [IO.File]::WriteAllBytes($copy.FullName, $second)
    Assert-Blocked { Get-CalibrationPlan Undo } 'corrupt backup'
    [IO.File]::WriteAllBytes($copy.FullName, $first)
    [IO.File]::WriteAllBytes($script:Target, (New-Fixture 2 -Mapped))
    Assert-Blocked { Get-CalibrationPlan Undo } 'no matching backup'
    [IO.File]::WriteAllBytes($script:Target, $second)
    Invoke-MicrophoneFix
    $Action = 'Undo'
    Invoke-MicrophoneFix
    Assert-Same ([IO.File]::ReadAllBytes($script:Target)) $second 'undo for revision 2'
    [IO.File]::WriteAllBytes($script:Target, $expected)
    Invoke-MicrophoneFix
    Assert-Same ([IO.File]::ReadAllBytes($script:Target)) $first 'undo for revision 1 with two backups'
    $Action = 'Repair'
    foreach ($fault in 'conflict','duplicate','partial','flags','missing','enabled') {
        [IO.File]::WriteAllBytes($script:Target, (New-Fixture 1 -Fault $fault))
        Assert-Blocked { Invoke-MicrophoneFix } $fault
    }
    $broken = $first.Clone()
    $broken[0] = 0
    Assert-Blocked { New-ChannelMapUpdate $broken '34' } 'header'
    $broken = $first.Clone()
    $broken[11] = 255
    Assert-Blocked { New-ChannelMapUpdate $broken '34' } 'oversized count'
    Assert-Blocked { New-ChannelMapUpdate ($first + [byte]0) '34' } 'trailing data'
    Assert-Blocked { New-ChannelMapUpdate $first[0..($first.Length-2)] '34' } 'truncated data'
    [IO.File]::WriteAllBytes($script:Target, $second)
    $backups = @(Get-ChildItem -LiteralPath $script:BackupDir -File).Count
    Assert-Blocked { Save-Calibration $plan } 'source changed after inspection'
    if (@(Get-ChildItem -LiteralPath $script:BackupDir -File).Count -ne $backups) { throw 'Stale backup published' }
    $script:testRoute = '13'
    [IO.File]::WriteAllBytes($script:Target, $expected)
    $Action = 'Detect'
    Invoke-MicrophoneFix
    Assert-Same ([IO.File]::ReadAllBytes($script:Target)) $expected 'detect is read-only'
    $Action = 'Repair'
    Invoke-MicrophoneFix
    $rerouted = [IO.File]::ReadAllBytes($script:Target)
    $layout = Get-ForteLayout $rerouted
    if ($layout.Route -ne '13' -or $layout.Enabled -ne 28) { throw 'Dynamic route not installed' }
    $Action = 'Undo'
    Invoke-MicrophoneFix
    Assert-Same ([IO.File]::ReadAllBytes($script:Target)) $expected 'undo re-routing'
    $oem = New-Fixture 3 -Fault 'blank'
    $reference = New-Fixture 3 -Mapped -Fault 'blank'
    foreach ($candidate in '12','13','14','23','24','34') {
        $update = New-ChannelMapUpdate $oem $candidate
        $oracle = $reference.Clone()
        $pos=8
        for ($i=0; $i -lt 28; $i++) {
            $pos += 4 + 4 * [int][BitConverter]::ToUInt32($reference,$pos)
            $oracle[$pos-10] = [int]$candidate.Substring(0,1)-1
            $oracle[$pos-6] = [int]$candidate.Substring(1,1)-1
        }
        Assert-Same $update.Bytes $oracle 'new table'
        Assert-Same (New-ChannelMapUpdate $reference $candidate).Bytes $oracle 'existing table'
        if ((New-ChannelMapUpdate $oracle $candidate).Changed -ne 0) { throw 'Re-applied identical route' }
    }
    Write-Host 'PASS: independent byte comparison, repair, idempotence, version-specific undo, input and backup guards.'
} finally {
    # Never recurse. Only remove the files created in this unique test directory.
    if (Test-Path -LiteralPath $script:BackupDir -PathType Container) {
        foreach ($copy in Get-ChildItem -LiteralPath $script:BackupDir -File -Filter '*.dat') {
            Remove-Item -LiteralPath $copy.FullName
        }
        Remove-Item -LiteralPath $script:BackupDir
    }
    if (Test-Path -LiteralPath $script:Target -PathType Leaf) { Remove-Item -LiteralPath $script:Target }
    Remove-Item -LiteralPath $sandbox
}
