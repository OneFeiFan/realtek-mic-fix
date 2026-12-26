#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('auto','en','zh')]
    [string]$Language = 'auto',
    [ValidateSet('Check','Detect','Repair','Undo')]
    [string]$Action = 'Check',
    [switch]$Worker,
    [ValidatePattern('^[A-Fa-f0-9]{64}-[A-Fa-f0-9]{64}$')]
    [string]$ExpectedPair,
    [ValidateSet('12','13','14','23','24','34')]
    [string]$MeasuredRoute,
    [guid]$MeasuredEndpoint
)

$ErrorActionPreference = 'Stop'
# 从其他版本的 PowerShell 经 cmd 启动时也只加载本进程自带的系统模块。
if ($MyInvocation.InvocationName -ne '.') { $env:PSModulePath = "$PSHOME\Modules" }
if ($Language -eq 'auto') {
    $Language = if ([Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'zh') { 'zh' } else { 'en' }
}
$script:Msg = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot ($Language + '.psd1'))
. (Join-Path $PSScriptRoot 'ChannelMap.ps1')
$script:Stage = 1
$script:DeviceID = 'HDAUDIO\FUNC_01&VEN_10EC&DEV_0285&SUBSYS_10431C52'
$script:Target = Join-Path ([Environment]::SystemDirectory) 'drivers\SAMSfpa_10431C5210EC0285.dat'
$script:BackupDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'Backups'

function Get-DataHash([byte[]]$Data) {
    $digest = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($digest.ComputeHash($Data)).Replace('-', '') }
    finally { $digest.Dispose() }
}

function Read-CalibrationFile([string]$Path) {
    $file = Get-Item -LiteralPath $Path -Force
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $file.Length -gt (8 + 28 * 0x10000)) {
        throw ($script:Msg.InvalidPath -f $Path)
    }
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    return [pscustomobject]@{ Bytes=$bytes; Hash=(Get-DataHash $bytes) }
}

function Get-MatchingOriginal([string]$CurrentHash, [string]$Route) {
    # 用短前缀检索。只有备份原文和重新生成的结果各自的完整 SHA256 都吻合才允许还原。
    $prefix = $CurrentHash.Substring(0,16)
    $copy = $null
    if (Test-Path -LiteralPath $script:BackupDir -PathType Container) {
        $copy = Get-ChildItem -LiteralPath $script:BackupDir -File -Filter "*-Repair-$prefix-*.dat" |
            Sort-Object -Property Name -Descending | Select-Object -First 1
    }
    if ($copy) {
        $source = Read-CalibrationFile $copy.FullName
        if (-not $copy.BaseName.EndsWith('-' + $source.Hash)) { throw $script:Msg.BadBackup }
    } else {
        throw $script:Msg.NoBackup
    }
    $replay = New-ChannelMapUpdate $source.Bytes $Route
    if ($replay.Changed -eq 0 -or (Get-DataHash $replay.Bytes) -ne $CurrentHash) {
        throw $script:Msg.WrongBackup
    }
    return $source
}

function Get-CalibrationPlan([string]$Mode, [string]$Route) {
    if (-not (Test-Path -LiteralPath $script:Target -PathType Leaf)) {
        throw ($script:Msg.MissingFile -f $script:Target)
    }
    $source = Read-CalibrationFile $script:Target
    if ($Mode -eq 'Undo') {
        $layout = Get-ForteLayout $source.Bytes
        $next = $source.Bytes
        if ($layout.Enabled -eq 28) { $next = (Get-MatchingOriginal $source.Hash $layout.Route).Bytes }
        $update = [pscustomobject]@{ Changed=0; Added=0 }
    } else {
        $update = New-ChannelMapUpdate $source.Bytes $Route
        $next = $update.Bytes
    }
    $nextHash = Get-DataHash $next
    return [pscustomobject]@{
        Mode=$Mode; From=$source.Hash; To=$nextHash; Bytes=$next
        Changed=$update.Changed; Added=$update.Added; Route=$Route
    }
}

function Test-MicrophonePath {
    $cards = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter "PNPDeviceID LIKE 'HDAUDIO%VEN_10EC%DEV_0285%'" |
        Where-Object { $_.HardwareID -contains $script:DeviceID -and $_.Present -and
            $_.ConfigManagerErrorCode -eq 0 -and $_.Service -eq 'IntcAzAudAddService' })
    if ($cards.Count -ne 1) { throw $script:Msg.NoCard }

    $root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture'
    $arrays = @(foreach ($ep in Get-ChildItem -LiteralPath $root) {
        if ($ep.GetValue('DeviceState') -ne 1) { continue }
        $props = Get-Item -LiteralPath (Join-Path $ep.PSPath 'Properties')
        if ($props.GetValue('{a8b865dd-2e3d-4094-ad97-e593a70c75d6},8') -eq $script:DeviceID -and
            $props.GetValue('{233164c8-1b2c-4c7d-bc68-b671687a2567},1') -like '*\rtmicarwave') {
            $ep
        }
    })
    if ($arrays.Count -ne 1) { throw $script:Msg.NoArray }
    $props = Get-Item -LiteralPath (Join-Path $arrays[0].PSPath 'Properties')
    $fmt = $props.GetValue('{f19f064d-082c-4e27-bc73-6882a1bb8e4c},0')
    # Windows 属性头占 8 字节，后面是 WAVEFORMATEXTENSIBLE。
    if ($fmt -isnot [byte[]] -or $fmt.Length -lt 48 -or
        [BitConverter]::ToUInt16($fmt,8) -ne 65534 -or
        [BitConverter]::ToUInt16($fmt,10) -ne 4 -or
        [BitConverter]::ToUInt32($fmt,12) -ne 48000 -or
        [BitConverter]::ToUInt32($fmt,28) -ne 0) {
        throw $script:Msg.BadFormat
    }
    $fx = Get-Item -LiteralPath (Join-Path $arrays[0].PSPath 'FxProperties')
    $modes = $fx.GetValue('{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},14')
    if ($modes -notcontains '{70306EF0-7851-11DC-8314-0800200C9A66}') {
        throw $script:Msg.NoEffects
    }
    $null = Get-Service -Name FMAPOService,AudioEndpointBuilder,Audiosrv
    Write-Host $script:Msg.Matched
    if ($fx.GetValue('{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5') -eq 1) {
        Write-Warning $script:Msg.Disabled
    }
    return [guid]$arrays[0].PSChildName
}

function Resolve-VoiceRoute($First, $Second) {
    foreach ($round in @($First,$Second)) {
        if ($round.Reason -eq 'Clipping') { throw $script:Msg.Clipping }
        if ($round.Reason -eq 'Mismatch') { throw $script:Msg.Mismatch }
        if ($round.Route -notin '12','13','14','23','24','34') {
            throw $script:Msg.Ambiguous
        }
    }
    if ($First.Route -ne $Second.Route) { throw $script:Msg.Different }
    return $First.Route
}

function Measure-VoiceRoute([guid]$Endpoint) {
    if (-not ('ForteMic.RawInput' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'VoiceProbe.cs') -ErrorAction Stop
    }
    Write-Host $script:Msg.Prepare
    Write-Host $script:Msg.Timing
    $answer = Read-Host $script:Msg.Start
    if ($null -eq $answer -or $answer.Length -gt 0) { throw $script:Msg.Aborted }
    $rounds = @()
    $mic = $null
    try {
        $mic = [ForteMic.RawInput]::new(('{0.0.1.00000000}.' + $Endpoint.ToString('B')))
        foreach ($n in 1,2) {
            Write-Host ($script:Msg.Quiet -f $n) -ForegroundColor Yellow
            $quiet = $mic.Measure($false)
            Write-Host ($script:Msg.Talk -f $n) -ForegroundColor Green
            $speech = $mic.Measure($true)
            $rounds += $speech.Compare($quiet)
        }
    } catch {
        throw ($script:Msg.CaptureError -f $($_.Exception.GetBaseException().Message))
    } finally {
        if ($null -ne $mic) { $mic.Dispose() }
    }
    Write-Host $script:Msg.Released
    for ($n=0; $n -lt 2; $n++) {
        $r = $rounds[$n]
        Write-Host ($script:Msg.Heading -f $($n+1))
        for ($i=0; $i -lt 4; $i++) {
            Write-Host ($script:Msg.Levels -f ($i+1),$r.Noise[$i],$r.Speech[$i],$r.Voiced[$i])
        }
    }
    return Resolve-VoiceRoute $rounds[0] $rounds[1]
}

function Save-Calibration($Plan) {
    # 备份与暂存文件均用不可覆盖的方式新建。替换时保留目标文件权限，
    # 即使驱动更新把原厂文件重新硬链接到 DriverStore，也不原地改写其字节。
    $script:Stage = 2
    if ($Plan.Mode -notin 'Repair','Undo' -or $Plan.From -eq $Plan.To) { throw $script:Msg.InvalidPlan }
    if ((Read-CalibrationFile $script:Target).Hash -ne $Plan.From) { throw $script:Msg.BeforeBackup }
    $null = [IO.Directory]::CreateDirectory($script:BackupDir)
    $id = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fffffff')
    $filename = "$id-$($Plan.Mode)-$($Plan.To.Substring(0,16))-$($Plan.From).dat"
    $backup = Join-Path $script:BackupDir $filename
    # 校验完毕才将备份加入还原候选，防止驱动更新中途打断复制。
    $pending = $backup + '.pending'
    [IO.File]::Copy($script:Target, $pending, $false)
    if ((Read-CalibrationFile $pending).Hash -ne $Plan.From) {
        throw $script:Msg.CopyFailed
    }
    [IO.File]::Move($pending, $backup)
    $script:Stage = 3
    $tmp = Join-Path (Split-Path -Parent $script:Target) "MicFix-$([Guid]::NewGuid().ToString('N')).tmp"
    $stream = [IO.File]::Open($tmp, 'CreateNew', 'Write', 'None')
    try {
        try {
            $stream.Write($Plan.Bytes, 0, $Plan.Bytes.Length)
            $stream.Flush($true)
        } finally { $stream.Dispose() }
        if ((Read-CalibrationFile $tmp).Hash -ne $Plan.To) { throw $script:Msg.StageFailed }
        if ((Read-CalibrationFile $script:Target).Hash -ne $Plan.From) { throw $script:Msg.FileChanged }
        [IO.File]::Replace($tmp, $script:Target, [System.Management.Automation.Language.NullString]::Value)
        if ((Read-CalibrationFile $script:Target).Hash -ne $Plan.To) { throw $script:Msg.WriteFailed }
    } finally {
        if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }
    }
}

function Restart-MicrophoneServices {
    $script:Stage = 4
    $running = @()
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue('AudioEndpointBuilder')
    $queue.Enqueue('FMAPOService')
    while ($queue.Count) {
        $name = $queue.Dequeue()
        if ($running -contains $name) { continue }
        $svc = Get-Service -Name $name
        if ($svc.Status -ne 'Running') { continue }
        $running += $name
        foreach ($child in $svc.DependentServices) { $queue.Enqueue($child.Name) }
    }
    $failed = @()
    try {
        foreach ($name in 'FMAPOService','AudioEndpointBuilder') {
            if ($running -contains $name) { Stop-Service -Name $name -Force }
        }
    } finally {
        foreach ($name in $running) {
            try {
                Start-Service -Name $name
                (Get-Service -Name $name).WaitForStatus('Running', [TimeSpan]::FromSeconds(15))
            } catch { $failed += $name }
        }
    }
    if ($failed.Count -or $running -notcontains 'Audiosrv' -or $running -notcontains 'FMAPOService') {
        throw $script:Msg.ServicesDown
    }
}

function Invoke-MicrophoneFix {
    if (-not [Environment]::Is64BitProcess) { throw $script:Msg.Needs64 }
    $route = ''
    if ($Action -ne 'Undo') {
        $endpoint = Test-MicrophonePath
        $before = Read-CalibrationFile $script:Target
        $layout = Get-ForteLayout $before.Bytes
        if ($layout.Route) {
            Write-Host ($script:Msg.Current -f $($layout.Route[0]), $($layout.Route[1]), $($layout.Enabled))
        } else { Write-Host $script:Msg.NoMap }
        if ($Action -eq 'Check') {
            Write-Host $script:Msg.Checked
            return
        }
        if ($Worker) {
            if (-not $MeasuredRoute -or $MeasuredEndpoint -ne $endpoint) { throw $script:Msg.UacDevice }
            $route = $MeasuredRoute
        } else {
            $route = Measure-VoiceRoute $endpoint
            if ($route -notin '12','13','14','23','24','34') { throw $script:Msg.NoPair }
            Write-Host ($script:Msg.Pair -f $($route[0]), $($route[1])) -ForegroundColor Green
        }
    }
    $plan = Get-CalibrationPlan $Action $route
    if ($Action -ne 'Undo' -and $plan.From -ne $before.Hash) { throw $script:Msg.DuringCapture }
    $pair = "$($plan.From)-$($plan.To)"
    if ($Worker -and $ExpectedPair -ne $pair) { throw $script:Msg.DuringUac }
    Write-Host ($script:Msg.Before -f $($plan.From))
    if ($Action -ne 'Undo') {
        if ($plan.Changed -eq 0) { Write-Host $script:Msg.Match }
        else { Write-Host ($script:Msg.Preview -f $($plan.Changed), $($plan.Added)) }
        if ($Action -eq 'Detect') { Write-Host $script:Msg.ReadOnly; return }
    }
    if ($plan.From -eq $plan.To) {
        Write-Host $script:Msg.NoChange -ForegroundColor Green
        return
    }
    Write-Host ($script:Msg.After -f $($plan.To))
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    $admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($Worker -and -not $admin) { throw $script:Msg.NeedsAdmin }
    if (-not $Worker) {
        Write-Host $script:Msg.Interruption -ForegroundColor Yellow
        if ($Action -eq 'Undo') {
            $answer = Read-Host $script:Msg.UndoPrompt
            if ($answer -cne 'YES') { Write-Host $script:Msg.Cancelled; return }
        }
    }
    if ($admin) {
        if (-not $Worker -and $Action -eq 'Repair' -and (Test-MicrophonePath) -ne $endpoint) {
            throw $script:Msg.DeviceChanged
        }
        Save-Calibration $plan
        Restart-MicrophoneServices
    } else {
        Write-Host $script:Msg.Uac
        $exe = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        $params = '-NoLogo -NoProfile -NonInteractive -File "' + $PSCommandPath + '" -Action ' + $Action + ' -Worker -ExpectedPair ' + $pair
        if ($Action -eq 'Repair') { $params += " -MeasuredRoute $route -MeasuredEndpoint $endpoint" }
        $child = Start-Process -FilePath $exe -ArgumentList $params -Verb RunAs -WindowStyle Hidden -PassThru -Wait
        $script:Stage = $child.ExitCode
        switch ($child.ExitCode) {
            0 { break }
            2 { throw $script:Msg.BackupFailed }
            3 { throw $script:Msg.ReplaceFailed }
            4 { throw $script:Msg.RestartFailed }
            default { throw $script:Msg.WorkerFailed }
        }
    }
    $script:Stage = 3
    if ((Read-CalibrationFile $script:Target).Hash -ne $plan.To) { throw $script:Msg.FinalMismatch }
    if ($Action -eq 'Repair') { Write-Host ($script:Msg.Applied -f $($route[0]), $($route[1])) -ForegroundColor Green }
    else { Write-Host $script:Msg.Restored }
    Write-Host ($script:Msg.BackupFolder -f $script:BackupDir)
    Write-Host $script:Msg.Reopen
}

if ($MyInvocation.InvocationName -ne '.') {
    $result = 0
    try { Invoke-MicrophoneFix }
    catch {
        $result = $script:Stage
        Write-Host $_.Exception.Message -ForegroundColor Red
        if ($result -ge 3) { Write-Host ($script:Msg.KeepBackup -f $script:BackupDir) }
    }
    if ($Action -eq 'Repair' -and -not $Worker) {
        Write-Host $script:Msg.Discord
    }
    exit $result
}
