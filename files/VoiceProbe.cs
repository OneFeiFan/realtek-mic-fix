using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

namespace ForteMic
{
    // Statistics only. The 40 ms sample buffer is cleared after each frame.
    public sealed class VoiceMeter
    {
        private const int N = 320;
        private readonly double[][] x = { new double[N], new double[N], new double[N], new double[N] };
        private readonly double[] dc = new double[4];
        private int samples, clipped;
        private sealed class Frame
        {
            public double[] Level = new double[4];
            public bool[] Voiced = new bool[4];
            public double[,] Corr = new double[4,4];
        }
        private readonly List<Frame> frames = new List<Frame>();
        public int Count { get { return frames.Count; } }

        // 48 kHz interleaved float -> DC rejection and six-sample averaging at 8 kHz.
        public void Feed(float[] buffer, int count)
        {
            for (int f = 0; f < count; f++) {
                for (int c = 0; c < 4; c++) {
                    double v = buffer[f*4+c];
                    if (Double.IsNaN(v) || Double.IsInfinity(v)) throw new InvalidOperationException("Invalid audio sample.");
                    if (Math.Abs(v) > 0.997) clipped++;
                    dc[c] += 0.012 * (v-dc[c]);
                    x[c][samples/6] += (v-dc[c])/6;
                }
                if (++samples == 6*N) {
                    MeasureFrame();
                    for (int c=0; c<4; c++) Array.Clear(x[c],0,N);
                    samples=0;
                }
            }
        }

        // Detect recurring, spectrally complex waveforms. A single sinusoid satisfies
        // x[n-1]+x[n+1] = a*x[n] and is discarded even if strongly periodic.
        private static bool HasVoicing(double[] y, double power)
        {
            double xy=0, xx=0, yy=0;
            for (int i=1; i<N-1; i++) {
                double adjacent=y[i-1]+y[i+1];
                xx+=y[i]*y[i]; xy+=y[i]*adjacent; yy+=adjacent*adjacent;
            }
            if (yy - xy*xy/Math.Max(xx,1e-20) < 0.0008*power) return false;
            double a=power,b=power;
            for (int lag=1; lag<=110; lag++) {
                a-=y[N-lag]*y[N-lag]; b-=y[lag-1]*y[lag-1];
                if (lag<20 || a<0.25*power || b<0.25*power) continue;
                double cross=0;
                for (int i=lag; i<N; i++) cross+=y[i]*y[i-lag];
                if (cross>=0.56*Math.Sqrt(a*b)) return true;
            }
            return false;
        }
        private void MeasureFrame()
        {
            Frame frame = new Frame();
            double[] power = new double[4];
            for (int c=0; c<4; c++) {
                for (int i=0; i<N; i++) power[c]+=x[c][i]*x[c][i];
                frame.Level[c]=10*Math.Log10(Math.Max(1e-12,power[c]/N));
                frame.Voiced[c]=frame.Level[c]>=-64 && HasVoicing(x[c],power[c]);
                for (int other=0; other<c; other++) {
                    double cross=0;
                    for (int i=0; i<N; i++) cross+=x[c][i]*x[other][i];
                    frame.Corr[other,c]=cross/Math.Max(1e-20,Math.Sqrt(power[c]*power[other]));
                }
            }
            frames.Add(frame);
        }
        private double Quantile(int c,double p)
        {
            double[] levels=new double[frames.Count];
            for (int i=0; i<levels.Length; i++) levels[i]=frames[i].Level[c];
            Array.Sort(levels);
            return levels[(int)((levels.Length-1)*p)];
        }
        public sealed class Decision
        {
            public string Route="", Reason="";
            public double[] Noise=new double[4], Speech=new double[4];
            public int[] Voiced=new int[4];
            public double Correlation;
        }
        public Decision Compare(VoiceMeter quiet)
        {
            Decision d=new Decision();
            if (quiet.Count<35 || Count<72) throw new InvalidOperationException("Insufficient audio frames.");
            double[] gate=new double[4];
            List<int> selected=new List<int>();
            for (int c=0; c<4; c++) {
                d.Noise[c]=quiet.Quantile(c,0.75);
                d.Speech[c]=Quantile(c,0.85);
                gate[c]=Math.Max(-64, d.Noise[c]+9);
                foreach (Frame f in frames) if (f.Voiced[c] && f.Level[c]>=gate[c]) d.Voiced[c]++;
                if (d.Voiced[c]>=10 && d.Speech[c]>=gate[c] && d.Speech[c]-Quantile(c,0.15)>=4) selected.Add(c);
            }
            if (clipped>Count*N*6*0.002 || quiet.clipped>quiet.Count*N*6*0.002) {
                d.Reason="Clipping"; return d;
            }
            if (selected.Count!=2) { d.Reason="Ambiguous"; return d; }
            int l=selected[0],r=selected[1], overlap=0;
            for (int c=0; c<4; c++) {
                if (c!=l && c!=r && d.Voiced[c]>=6 && d.Speech[c]>=Math.Min(d.Speech[l],d.Speech[r])-6) {
                    d.Reason="Ambiguous"; return d;
                }
            }
            foreach (Frame f in frames) {
                if (f.Voiced[l] && f.Voiced[r] && f.Level[l]>=gate[l] && f.Level[r]>=gate[r]) {
                    overlap++; d.Correlation+=f.Corr[l,r];
                }
            }
            d.Correlation/=Math.Max(1,overlap);
            if (overlap<8 || overlap<0.65*Math.Max(d.Voiced[l],d.Voiced[r]) ||
                d.Correlation<0.50 || Math.Abs(d.Speech[l]-d.Speech[r])>10) {
                d.Reason="Mismatch"; return d;
            }
            d.Route=(l+1).ToString()+(r+1).ToString();
            return d;
        }
    }

    // Open the exact Realtek capture endpoint, never the user's default device.
    public sealed class RawInput : IDisposable
    {
        private Client client;
        private Capture capture;
        private bool started,first=true;
        private float[] buffer=new float[0];
        public RawInput(string endpoint)
        {
            Enumerator enumerator=null;
            Device device=null;
            IntPtr format=IntPtr.Zero;
            try {
                enumerator=(Enumerator)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")));
                Check(enumerator.GetDevice(endpoint,out device));
                Guid iid=typeof(Client).GUID;
                object obj;
                Check(device.Activate(ref iid,23,IntPtr.Zero,out obj));
                client=(Client)obj;
                Properties props=new Properties { Size=Marshal.SizeOf(typeof(Properties)), Category=3, Options=1 };
                Check(client.SetClientProperties(ref props));
                Check(client.GetMixFormat(out format));
                if ((ushort)Marshal.ReadInt16(format)!=0xfffe || Marshal.ReadInt16(format,16)<22 ||
                    Marshal.ReadInt16(format,2)!=4 || Marshal.ReadInt32(format,4)!=48000 ||
                    Marshal.ReadInt16(format,12)!=16 || Marshal.ReadInt16(format,14)!=32 ||
                    Marshal.ReadInt32(format,20)!=0 ||
                    (Guid)Marshal.PtrToStructure(IntPtr.Add(format,24),typeof(Guid))!=new Guid("00000003-0000-0010-8000-00AA00389B71"))
                    throw new NotSupportedException("Expected RAW 4ch 48 kHz float32, mask 0.");
                Check(client.Initialize(0,0,2000000,0,format,IntPtr.Zero));
                iid=typeof(Capture).GUID;
                Check(client.GetService(ref iid,out obj));
                capture=(Capture)obj;
                Check(client.Start());
                started=true;
            } catch { Dispose(); throw; }
            finally {
                if (format!=IntPtr.Zero) Marshal.FreeCoTaskMem(format);
                if (device!=null) Marshal.ReleaseComObject(device);
                if (enumerator!=null) Marshal.ReleaseComObject(enumerator);
            }
        }
        public VoiceMeter Measure(bool speak)
        {
            VoiceMeter meter=new VoiceMeter();
            Stopwatch timer=Stopwatch.StartNew();
            int skip=48000, needed=(speak ? 4 : 2)*48000;
            while (needed>0) {
                if (timer.Elapsed.TotalSeconds>(speak ? 7.0 : 5.0)) throw new TimeoutException("Audio capture stalled.");
                uint pending,count,flags;
                ulong position,stamp;
                IntPtr data;
                Check(capture.GetNextPacketSize(out pending));
                if (pending==0) { Thread.Sleep(4); continue; }
                int hr=capture.GetBuffer(out data,out count,out flags,out position,out stamp);
                Check(hr);
                if (count==0) continue;
                try {
                    if (!first && (flags&1)!=0) throw new InvalidOperationException("Audio data discontinuity.");
                    first=false;
                    int skipNow=Math.Min((int)count,skip);
                    skip-=skipNow;
                    int take=Math.Min((int)count-skipNow,needed);
                    if (take==0) continue;
                    if (buffer.Length<take*4) buffer=new float[take*4];
                    if ((flags&2)==0) Marshal.Copy(IntPtr.Add(data,skipNow*16),buffer,0,take*4);
                    meter.Feed(buffer,take);
                    needed-=take;
                } finally {
                    Array.Clear(buffer,0,buffer.Length);
                    Check(capture.ReleaseBuffer(count));
                }
            }
            return meter;
        }
        public void Dispose()
        {
            if (started) { client.Stop(); started=false; }
            if (capture!=null) { Marshal.ReleaseComObject(capture); capture=null; }
            if (client!=null) { Marshal.ReleaseComObject(client); client=null; }
        }
        private static void Check(int hr) { if (hr<0) Marshal.ThrowExceptionForHR(hr); }
        // WASAPI interfaces below are shared with the previously tested four-channel probe.
        [StructLayout(LayoutKind.Sequential)]
        private struct Properties { public int Size, Offload, Category, Options; }
        [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface Enumerator
        {
            [PreserveSig] int EnumAudioEndpoints(int flow, uint state, out IntPtr devices);
            [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out Device device);
            [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out Device device);
        }
        [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface Device
        {
            [PreserveSig] int Activate(ref Guid iid, uint context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object obj);
        }
        [ComImport, Guid("726778CD-F60A-4EDA-82DE-E47610CD78AA"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface Client
        {
            [PreserveSig] int Initialize(int mode, uint flags, long duration, long period, IntPtr format, IntPtr session);
            [PreserveSig] int GetBufferSize(out uint frames);
            [PreserveSig] int GetStreamLatency(out long latency);
            [PreserveSig] int GetCurrentPadding(out uint padding);
            [PreserveSig] int IsFormatSupported(int mode, IntPtr format, out IntPtr closest);
            [PreserveSig] int GetMixFormat(out IntPtr format);
            [PreserveSig] int GetDevicePeriod(out long standard, out long minimum);
            [PreserveSig] int Start();
            [PreserveSig] int Stop();
            [PreserveSig] int Reset();
            [PreserveSig] int SetEventHandle(IntPtr handle);
            [PreserveSig] int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object obj);
            [PreserveSig] int IsOffloadCapable(int category, out int capable);
            [PreserveSig] int SetClientProperties(ref Properties properties);
        }
        [ComImport, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface Capture
        {
            [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong position, out ulong timestamp);
            [PreserveSig] int ReleaseBuffer(uint frames);
            [PreserveSig] int GetNextPacketSize(out uint frames);
        }
    }
}
