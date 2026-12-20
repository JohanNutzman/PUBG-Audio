using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Collections.Generic;

// Minimal WASAPI loopback capture of the default render endpoint (shared mode, float mix format).
public static class Loopback
{
    public static double LastToneDb;
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumeratorCo { }
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
    interface IMMDeviceEnumerator { int NotImpl1(); [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice dev); }
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("D666063F-1587-4E43-81F1-B948E807363F")]
    interface IMMDevice { [PreserveSig] int Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2")]
    interface IAudioClient
    {
        [PreserveSig] int Initialize(int shareMode, int flags, long bufDur, long period, IntPtr fmt, IntPtr session);
        [PreserveSig] int GetBufferSize(out uint n);
        [PreserveSig] int GetStreamLatency(out long l);
        [PreserveSig] int GetCurrentPadding(out uint p);
        [PreserveSig] int IsFormatSupported(int m, IntPtr f, IntPtr c);
        [PreserveSig] int GetMixFormat(out IntPtr f);
        [PreserveSig] int GetDevicePeriod(out long d, out long m);
        [PreserveSig] int Start();
        [PreserveSig] int Stop();
        [PreserveSig] int Reset();
        [PreserveSig] int SetEventHandle(IntPtr h);
        [PreserveSig] int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object o);
    }
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317")]
    interface IAudioCaptureClient
    {
        [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong pos, out ulong qpc);
        [PreserveSig] int ReleaseBuffer(uint frames);
        [PreserveSig] int GetNextPacketSize(out uint n);
    }

    // Captures for 'ms' milliseconds; returns the loudest 500 ms RMS window (dBFS, left channel) and format info.
    public static string Capture(int ms, out double loudestDb)
    {
        var en = (IMMDeviceEnumerator)new MMDeviceEnumeratorCo();
        IMMDevice dev; Marshal.ThrowExceptionForHR(en.GetDefaultAudioEndpoint(0, 0, out dev));
        Guid iidAC = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"); object o;
        Marshal.ThrowExceptionForHR(dev.Activate(ref iidAC, 23, IntPtr.Zero, out o));
        var ac = (IAudioClient)o; IntPtr fmt; Marshal.ThrowExceptionForHR(ac.GetMixFormat(out fmt));
        int ch = Marshal.ReadInt16(fmt, 2), sr = Marshal.ReadInt32(fmt, 4), bits = Marshal.ReadInt16(fmt, 14);
        Marshal.ThrowExceptionForHR(ac.Initialize(0, 0x00020000, 10000000, 0, fmt, IntPtr.Zero));
        Guid iidCC = new Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"); object o2;
        Marshal.ThrowExceptionForHR(ac.GetService(ref iidCC, out o2)); var cc = (IAudioCaptureClient)o2;
        var samples = new List<float>();
        ac.Start();
        var end = DateTime.Now.AddMilliseconds(ms);
        while (DateTime.Now < end)
        {
            Thread.Sleep(10); uint pk; cc.GetNextPacketSize(out pk);
            while (pk > 0)
            {
                IntPtr d; uint fr, fl; ulong p1, p2; cc.GetBuffer(out d, out fr, out fl, out p1, out p2);
                float[] buf = new float[fr * ch];
                if ((fl & 2) == 0 && bits == 32) Marshal.Copy(d, buf, 0, buf.Length);
                for (int i = 0; i < fr; i++) samples.Add(buf[i * ch]);
                cc.ReleaseBuffer(fr); cc.GetNextPacketSize(out pk);
            }
        }
        ac.Stop();
        int w = sr / 2; double best = 0;
        for (int s = 0; s + w <= samples.Count; s += w / 4) { double e = 0; for (int i = s; i < s + w; i++) e += samples[i] * samples[i]; best = Math.Max(best, e / w); }
        loudestDb = 10 * Math.Log10(best + 1e-30);
        // 1 kHz tone level only (Goertzel, 4800-sample blocks = 10 Hz bins), loudest block, as sine RMS dBFS.
        int nb = sr / 10; double bestTone = 0;
        for (int s = 0; s + nb <= samples.Count; s += nb)
        {
            double k = 2 * Math.Cos(2 * Math.PI * 1000.0 / sr), q1 = 0, q2 = 0;
            for (int i = s; i < s + nb; i++) { double q0 = k * q1 - q2 + samples[i]; q2 = q1; q1 = q0; }
            double mag = Math.Sqrt(q1 * q1 + q2 * q2 - k * q1 * q2);
            double rms = (2 * mag / nb) / Math.Sqrt(2);
            bestTone = Math.Max(bestTone, rms);
        }
        LastToneDb = 20 * Math.Log10(bestTone + 1e-30);
        return "mix format: " + ch + " ch, " + sr + " Hz, " + bits + " bit; captured " + samples.Count + " frames";
    }

    // 16-bit PCM stereo sine WAV for SoundPlayer.
    public static void ToneWav(string path, double dbfs, double seconds)
    {
        int sr = 48000, n = (int)(sr * seconds);
        using (var bw = new System.IO.BinaryWriter(System.IO.File.Create(path)))
        {
            bw.Write("RIFF".ToCharArray()); bw.Write(36 + n * 4); bw.Write("WAVE".ToCharArray());
            bw.Write("fmt ".ToCharArray()); bw.Write(16); bw.Write((short)1); bw.Write((short)2); bw.Write(sr); bw.Write(sr * 4); bw.Write((short)4); bw.Write((short)16);
            bw.Write("data".ToCharArray()); bw.Write(n * 4);
            double a = Math.Pow(10, dbfs / 20) * Math.Sqrt(2) * 32767;
            for (int i = 0; i < n; i++) { double f = Math.Min(1, Math.Min(i, n - i) / (0.02 * sr)); short v = (short)(a * f * Math.Sin(2 * Math.PI * 1000 * i / sr)); bw.Write(v); bw.Write(v); }
        }
    }
}
