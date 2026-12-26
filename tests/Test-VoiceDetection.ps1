param([string]$Package = (Join-Path $PSScriptRoot '..'))
$ErrorActionPreference = 'Stop'
$files = (Resolve-Path -LiteralPath (Join-Path $Package 'files')).Path
. (Join-Path $files 'MicFix.ps1')
# All samples are mathematical test signals. This test never constructs RawInput.
$source = [IO.File]::ReadAllText((Join-Path $files 'VoiceProbe.cs'))
$fixture = @'
public static class SyntheticVoice
{
    public static ForteMic.VoiceMeter Generate(string kind, string active, int seed)
    {
        var m=new ForteMic.VoiceMeter();
        var rng=new Random(seed);
        float[] samples=new float[4*480];
        double phase=0;
        for (int packet=0;packet<400;packet++) {
            for (int i=0;i<480;i++) {
                double t=(480*packet+i)/48000.0;
                double hz=163+31*Math.Sin(4.8*t)+16*Math.Sin(16*t);
                phase+=2*Math.PI*hz/48000;
                double amp=0.0004+0.010*Math.Pow(0.5+0.5*Math.Cos(17*t),2);
                double v=amp*(Math.Sin(phase)+0.5*Math.Sin(3*phase)+0.35*Math.Sin(6*phase));
                if (kind=="tone") v=amp*Math.Sin(2*Math.PI*800*t);
                if (kind=="noise") v=amp*(rng.NextDouble()*2-1);
                if (kind=="clip") v=Math.Sign(v);
                if (kind=="impulse") v=i==0 && packet%50==0 ? 0.7 : 0;
                for (int c=0;c<4;c++) {
                    double noise=0.000035*(rng.NextDouble()*2-1);
                    int index=active.IndexOf((c+1).ToString());
                    double value=index>=0 && kind!="fanQuiet" ? v : 0;
                    if (kind=="invert" && index==1) value=-value;
                    if ((kind=="fan" || kind=="fanQuiet") && index<0) noise+=0.032*Math.Sin(2*Math.PI*220*t);
                    samples[4*i+c]=(float)(value+noise);
                }
            }
            m.Feed(samples,480);
        }
        return m;
    }
}
'@
Add-Type -TypeDefinition ($source + [Environment]::NewLine + $fixture)
$quiet = [SyntheticVoice]::Generate('quiet','',42)
$results = @{}
foreach ($route in '12','13','14','23','24','34') {
    $one = [SyntheticVoice]::Generate('fan',$route,11).Compare([SyntheticVoice]::Generate('fanQuiet',$route,10))
    $two = [SyntheticVoice]::Generate('speech',$route,12).Compare($quiet)
    $resolved = Resolve-VoiceRoute $one $two
    if ($route -ne $resolved) { throw "Wrong pair for $route" }
    $results[$route] = $two
}
foreach ($kind in 'quiet','tone','noise','clip','impulse','invert','one','three','four','continuous') {
    $mask = switch ($kind) {
        'quiet' { '' }
        'one' { '2' }
        'three' { '124' }
        'four' { '1234' }
        default { '24' }
    }
    $bg = if ($kind -eq 'continuous') { [SyntheticVoice]::Generate('speech',$mask,46) } else { $quiet }
    $decision = [SyntheticVoice]::Generate($kind,$mask,13).Compare($bg)
    if ($decision.Route) { throw "False detection for $kind" }
}
$rejected=$false
try { Resolve-VoiceRoute $results['13'] $results['34'] } catch { $rejected=$true }
if (-not $rejected) { throw 'Conflicting rounds' }
Write-Host 'PASS: 6 pairs, louder stationary interferer, 10 negative signals, disagreement between rounds.'
