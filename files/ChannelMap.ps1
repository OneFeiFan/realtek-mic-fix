# 该机型 Fortemedia DAT 使用小端序。文件头之后是 28 组
# DWORD 条目数 + (WORD 参数号, WORD 参数值)。系数可能重复，不做字典化。
function Read-ForteProfiles([byte[]]$Data) {
    if ($Data.Length -lt 8 -or [BitConverter]::ToString($Data, 0, 8) -ne '6C-DA-82-91-00-00-00-00') {
        throw $script:Msg.Header
    }
    $pos = 8
    for ($number = 1; $number -le 28; $number++) {
        if ($pos + 4 -gt $Data.Length) { throw ($script:Msg.MissingGroup -f $number) }
        $count = [BitConverter]::ToUInt32($Data, $pos)
        if ($count -eq 0 -or $count -ge 0x4000 -or $pos + 4 + 4 * $count -gt $Data.Length) {
            throw ($script:Msg.Length -f $number)
        }
        $end = $pos + 4 + 4 * [int]$count
        $flag = -1
        $seen = 0
        $values = @(-1,-1,-1)
        $offsets = @(-1,-1,-1)
        for ($i = $pos + 4; $i -lt $end; $i += 4) {
            $key = [BitConverter]::ToUInt16($Data, $i)
            if ($key -eq 0x149) {
                if ($flag -ge 0) { throw ($script:Msg.Flags -f $number) }
                $flag = $i + 3  # WORD 的 bit 8 是高字节的最低位
            } elseif ($key -ge 0x180 -and $key -le 0x182) {
                $slot = $key - 0x180
                $bit = 1 -shl $slot
                $value = [BitConverter]::ToUInt16($Data, $i + 2)
                if (($seen -band $bit) -or ($slot -lt 2 -and $value -gt 3) -or ($slot -eq 2 -and $value -ne 65535)) {
                    throw ($script:Msg.BadMap -f $number)
                }
                $values[$slot] = [int]$value
                $offsets[$slot] = $i + 2
                $seen = $seen -bor $bit
            }
        }
        if ($flag -lt 0) { throw ($script:Msg.NoFlag -f $number) }
        $enabled = ($Data[$flag] -band 1) -ne 0
        if (($seen -ne 0 -and $seen -ne 7) -or ($enabled -and $seen -eq 0)) {
            throw ($script:Msg.Incomplete -f $number)
        }
        if ($seen -eq 0 -and $count + 3 -ge 0x4000) { throw ($script:Msg.Full -f $number) }
        $pair = ''
        if ($seen -eq 7) {
            if ($values[0] -eq $values[1]) { throw ($script:Msg.SameChannel -f $number) }
            # 两个输入的顺序不影响选路，已有反序表时保留厂商的左右顺序。
            $pair = '{0}{1}' -f (1+[Math]::Min($values[0],$values[1])),(1+[Math]::Max($values[0],$values[1]))
        }
        [pscustomobject]@{
            Start = $pos
            Count = [int]$count
            Size = $end - $pos
            Flag = $flag
            Enabled = $enabled
            HasTable = ($seen -eq 7)
            Route = $pair
            Left = $offsets[0]
            Right = $offsets[1]
        }
        $pos = $end
    }
    if ($pos -ne $Data.Length) { throw $script:Msg.MoreData }
}

function Get-ForteLayout([byte[]]$Data) {
    $profiles = @(Read-ForteProfiles $Data)
    $pairs = @($profiles | Where-Object HasTable | Select-Object -ExpandProperty Route -Unique)
    if ($pairs.Count -gt 1) { throw $script:Msg.Mixed }
    return [pscustomobject]@{
        Profiles=$profiles
        Route=($pairs -join '')
        Enabled=@($profiles | Where-Object Enabled).Count
    }
}

function New-ChannelMapUpdate([byte[]]$Data, [string]$Route) {
    if ($Route -notin '12','13','14','23','24','34') { throw $script:Msg.NeedPair }
    $layout = Get-ForteLayout $Data
    $profiles = $layout.Profiles
    $left = [int]$Route.Substring(0,1) - 1
    $right = [int]$Route.Substring(1,1) - 1
    $added = @($profiles | Where-Object { -not $_.HasTable }).Count
    $changed = @($profiles | Where-Object { -not $_.Enabled -or $_.Route -ne $Route }).Count
    if ($changed -eq 0) {
        return [pscustomobject]@{ Bytes=$Data; Changed=0; Added=0 }
    }
    $table = [byte[]](0x80,1,$left,0, 0x81,1,$right,0, 0x82,1,255,255)
    $output = [byte[]]::new($Data.Length + $table.Length * $added)
    [Array]::Copy($Data, $output, 8)
    $pos = 8
    foreach ($p in $profiles) {
        [Array]::Copy($Data, $p.Start, $output, $pos, $p.Size)
        $output[$pos + $p.Flag - $p.Start] = $Data[$p.Flag] -bor 1
        if (-not $p.HasTable) {
            [BitConverter]::GetBytes([uint32]($p.Count + 3)).CopyTo($output, $pos)
            $table.CopyTo($output, $pos + $p.Size)
            $pos += $table.Length
        } elseif ($p.Route -ne $Route) {
            $output[$pos + $p.Left - $p.Start] = $left
            $output[$pos + $p.Right - $p.Start] = $right
        }
        $pos += $p.Size
    }

    # 重读结果。原有条目只允许指定开关位和两处声道索引变化。
    $after = @(Read-ForteProfiles $output)
    for ($index = 0; $index -lt $profiles.Count; $index++) {
        $p = $profiles[$index]
        $q = $after[$index]
        $extra = if ($p.HasTable) { 0 } else { 3 }
        if (-not $q.Enabled -or $q.Route -ne $Route -or $q.Count -ne ($p.Count + $extra)) {
            throw ($script:Msg.VerifyMap -f $($index + 1))
        }
        for ($offset = 4; $offset -lt $p.Size; $offset++) {
            $expected = $Data[$p.Start + $offset]
            if ($p.Start + $offset -eq $p.Flag) { $expected = $expected -bor 1 }
            if ($p.Route -ne $Route -and $p.Start + $offset -eq $p.Left) { $expected = $left }
            if ($p.Route -ne $Route -and $p.Start + $offset -eq $p.Right) { $expected = $right }
            if ($output[$q.Start + $offset] -ne $expected) {
                throw ($script:Msg.OtherChange -f $($index + 1))
            }
        }
    }
    return [pscustomobject]@{ Bytes=$output; Changed=$changed; Added=$added }
}
