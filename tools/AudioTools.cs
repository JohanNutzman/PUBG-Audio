using System;
using System.IO;
using System.Collections.Generic;

// Test-signal generator and analyzer for PUBG preset measurements (48 kHz stereo float WAV).
public static class AudioTools
{
    public const int SR = 48000;

    // ---- Timeline (seconds) ----
    // A  0-6  : ambient (-45 dBFS pink) + footsteps
    // B  6-12 : footsteps + gunshots every 1.0 s (footsteps 0.5 s after each shot)
    // C 12-18 : footsteps + vehicle/explosion rumble (<200 Hz, -14 dBFS RMS)
    // D 18-24 : footsteps alone again (recovery)
    // Footsteps: 60 ms band-limited bursts (500-4000 Hz), peak -24 dBFS, every 0.5 s,
    //            left channel 6 dB louder than right (a source on your left).
    public static double FootPeakDb = -24;      // footstep peak level (default: nearby footsteps)
    public static double FootHighHz = 4000;     // footstep band upper edge
    public static List<double> FootTimes = new List<double>();
    public static List<double> ShotTimes = new List<double>();

    class Biquad
    {
        double b0, b1, b2, a1, a2, z1, z2;
        public static Biquad LP(double f, double q) { return Make(f, q, 0); }
        public static Biquad HP(double f, double q) { return Make(f, q, 1); }
        static Biquad Make(double f, double q, int type)
        {
            double w = 2 * Math.PI * f / SR, c = Math.Cos(w), al = Math.Sin(w) / (2 * q), a0 = 1 + al;
            var bq = new Biquad();
            if (type == 0) { bq.b0 = (1 - c) / 2; bq.b1 = 1 - c; bq.b2 = (1 - c) / 2; }
            else { bq.b0 = (1 + c) / 2; bq.b1 = -(1 + c); bq.b2 = (1 + c) / 2; }
            bq.a1 = -2 * c; bq.a2 = 1 - al;
            bq.b0 /= a0; bq.b1 /= a0; bq.b2 /= a0; bq.a1 /= a0; bq.a2 /= a0;
            return bq;
        }
        public static Biquad Raw(double b0, double b1, double b2, double a1, double a2) { var q = new Biquad(); q.b0 = b0; q.b1 = b1; q.b2 = b2; q.a1 = a1; q.a2 = a2; return q; }
        public double P(double x) { double y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y; }
    }

    static double Db(double lin) { return 20 * Math.Log10(lin + 1e-30); }
    static double Lin(double db) { return Math.Pow(10, db / 20); }

    static double[] Pink(int n, double rmsDb, Func<double> white)
    {
        double b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0, sum = 0;
        double[] dst = new double[n];
        for (int i = 0; i < n; i++)
        {
            double w = white();
            b0 = 0.99886 * b0 + w * 0.0555179; b1 = 0.99332 * b1 + w * 0.0750759; b2 = 0.96900 * b2 + w * 0.1538520;
            b3 = 0.86650 * b3 + w * 0.3104856; b4 = 0.55000 * b4 + w * 0.5329522; b5 = -0.7616 * b5 - w * 0.0168980;
            dst[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362; b6 = w * 0.115926; sum += dst[i] * dst[i];
        }
        double k = Lin(rmsDb) / Math.Sqrt(sum / n);
        for (int i = 0; i < n; i++) dst[i] *= k;
        return dst;
    }

    // Steady pink-ish noise at a given RMS level: the loudness reference for compressor presets,
    // whose gain depends on the input level.
    public static void GenerateLevel(string path, double rmsDb)
    {
        int n = SR * 10; var rnd = new Random(54321); Func<double> white = () => rnd.NextDouble() * 2 - 1;
        double[] l = Pink(n, rmsDb, white), r = Pink(n, rmsDb, white);
        WriteWav(path, Array.ConvertAll(l, x => (float)x), Array.ConvertAll(r, x => (float)x));
    }

    public static double FileLoudness(string path) { float[] L, R; ReadWav(path, out L, out R); return Loudness(L, R); }

    public static void Generate(string path)
    {
        int n = SR * 24;
        float[] L = new float[n], R = new float[n];
        var rnd = new Random(12345);
        Func<double> white = () => rnd.NextDouble() * 2 - 1;

        // Pink-ish ambient noise (Paul Kellet), normalised to -45 dBFS RMS, slightly decorrelated L/R.
        double[] amb = Pink(n, -45, white), amb2 = Pink(n, -45, white);
        for (int i = 0; i < n; i++) { L[i] += (float)amb[i]; R[i] += (float)amb2[i]; }

        // Footsteps every 0.5 s across the whole file.
        FootTimes.Clear(); ShotTimes.Clear();
        int fl = (int)(0.060 * SR);
        for (double t = 0.25; t < 24 - 0.1; t += 0.5)
        {
            FootTimes.Add(t);
            var hp = Biquad.HP(500, 0.707); var hp2 = Biquad.HP(500, 0.707); var lp = Biquad.LP(FootHighHz, 0.707); var lp2 = Biquad.LP(FootHighHz, 0.707);
            double[] burst = new double[fl]; double pk = 0;
            for (int i = 0; i < fl; i++) { double env = 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / (fl - 1)); burst[i] = lp2.P(lp.P(hp2.P(hp.P(white())))) * env; pk = Math.Max(pk, Math.Abs(burst[i])); }
            double g = Lin(FootPeakDb) / pk; int s0 = (int)(t * SR);
            for (int i = 0; i < fl; i++) { L[s0 + i] += (float)(burst[i] * g); R[s0 + i] += (float)(burst[i] * g * Lin(-6)); }
        }

        // Gunshots in segment B, at 6.0, 7.0 ... 11.0 s (footsteps fall 0.25/0.75 s after).
        int gl = (int)(0.4 * SR);
        for (double t = 6.0; t < 11.5; t += 1.0)
        {
            ShotTimes.Add(t);
            double[] shot = new double[gl]; double pk = 0; var lp = Biquad.LP(9000, 0.707);
            for (int i = 0; i < gl; i++) { double ts = (double)i / SR; double env = (1 - Math.Exp(-ts / 0.0005)) * Math.Exp(-ts / 0.040); shot[i] = lp.P(white()) * env; pk = Math.Max(pk, Math.Abs(shot[i])); }
            double g = Lin(-1) / pk; int s0 = (int)(t * SR);
            for (int i = 0; i < gl; i++) { L[s0 + i] += (float)(shot[i] * g); R[s0 + i] += (float)(shot[i] * g); }
        }

        // Vehicle / explosion rumble in segment C.
        {
            var lp1 = Biquad.LP(200, 0.707); var lp2 = Biquad.LP(200, 0.707);
            int s0 = 12 * SR, s1 = 18 * SR; double[] r = new double[s1 - s0]; double sum = 0;
            for (int i = 0; i < r.Length; i++) { r[i] = lp2.P(lp1.P(white())); sum += r[i] * r[i]; }
            double k = Lin(-14) / Math.Sqrt(sum / r.Length);
            for (int i = 0; i < r.Length; i++) { double fade = Math.Min(1, Math.Min(i, r.Length - i) / (0.05 * SR)); L[s0 + i] += (float)(r[i] * k * fade); R[s0 + i] += (float)(r[i] * k * fade); }
        }
        WriteWav(path, L, R);
    }

    public static void WriteWav(string path, float[] L, float[] R)
    {
        using (var bw = new BinaryWriter(File.Create(path)))
        {
            int n = L.Length, data = n * 2 * 4;
            bw.Write("RIFF".ToCharArray()); bw.Write(36 + data); bw.Write("WAVE".ToCharArray());
            bw.Write("fmt ".ToCharArray()); bw.Write(16); bw.Write((short)3); bw.Write((short)2); bw.Write(SR); bw.Write(SR * 8); bw.Write((short)8); bw.Write((short)32);
            bw.Write("data".ToCharArray()); bw.Write(data);
            for (int i = 0; i < n; i++) { bw.Write(L[i]); bw.Write(R[i]); }
        }
    }

    public static void ReadWav(string path, out float[] L, out float[] R)
    {
        byte[] b = File.ReadAllBytes(path);
        int pos = 12, fmt = 0, ch = 0, bits = 0; L = null; R = null;
        while (pos < b.Length - 8)
        {
            string id = System.Text.Encoding.ASCII.GetString(b, pos, 4); int len = BitConverter.ToInt32(b, pos + 4);
            if (id == "fmt ") { fmt = BitConverter.ToInt16(b, pos + 8); ch = BitConverter.ToInt16(b, pos + 10); bits = BitConverter.ToInt16(b, pos + 22); if (fmt == -2) fmt = BitConverter.ToInt16(b, pos + 32); }
            if (id == "data")
            {
                int bps = bits / 8, frames = len / (bps * ch); L = new float[frames]; R = new float[frames];
                for (int i = 0; i < frames; i++)
                    for (int c = 0; c < 2; c++)
                    {
                        int o = pos + 8 + (i * ch + c) * bps; float v;
                        if (fmt == 3 && bits == 32) v = BitConverter.ToSingle(b, o);
                        else if (bits == 16) v = BitConverter.ToInt16(b, o) / 32768f;
                        else if (bits == 24) v = ((b[o] | (b[o + 1] << 8) | ((sbyte)b[o + 2] << 16))) / 8388608f;
                        else v = BitConverter.ToInt32(b, o) / 2147483648f;
                        if (c == 0) L[i] = v; else R[i] = v;
                    }
                return;
            }
            pos += 8 + len + (len & 1);
        }
        throw new Exception("no data chunk in " + path);
    }

    // ITU-R BS.1770 integrated loudness (K-weighted, gated), stereo.
    public static double Loudness(float[] L, float[] R)
    {
        int n = L.Length; double[] kl = new double[n], kr = new double[n];
        var s1l = Biquad.Raw(1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585);
        var s2l = Biquad.Raw(1, -2, 1, -1.99004745483398, 0.99007225036621);
        var s1r = Biquad.Raw(1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585);
        var s2r = Biquad.Raw(1, -2, 1, -1.99004745483398, 0.99007225036621);
        for (int i = 0; i < n; i++) { kl[i] = s2l.P(s1l.P(L[i])); kr[i] = s2r.P(s1r.P(R[i])); }
        int blk = (int)(0.4 * SR), hop = (int)(0.1 * SR); var z = new List<double>();
        for (int s = 0; s + blk <= n; s += hop) { double e = 0; for (int i = s; i < s + blk; i++) e += kl[i] * kl[i] + kr[i] * kr[i]; z.Add(e / blk); }
        Func<double, double> lufs = e => -0.691 + 10 * Math.Log10(e + 1e-30);
        var g1 = z.FindAll(e => lufs(e) > -70); double m1 = 0; foreach (var e in g1) m1 += e; m1 /= Math.Max(1, g1.Count);
        double rel = lufs(m1) - 10; var g2 = g1.FindAll(e => lufs(e) > rel); double m2 = 0; foreach (var e in g2) m2 += e; m2 /= Math.Max(1, g2.Count);
        return lufs(m2);
    }

    // Returns: [loudness LUFS, sample peak dBFS, footA, footB, footC, footD (dB RMS of L in footstep windows, 400 Hz HP),
    //           shot (dB RMS first 30 ms of shots), ILD (footstep L-R dB in segment A)]
    public static double[] Analyze(string path)
    {
        float[] L, R; ReadWav(path, out L, out R);
        if (FootTimes.Count == 0) Generate(Path.Combine(Path.GetTempPath(), "pubg_dummy.wav"));
        double lu = Loudness(L, R), pk = 0;
        for (int i = 0; i < L.Length; i++) pk = Math.Max(pk, Math.Max(Math.Abs(L[i]), Math.Abs(R[i])));
        double[] hl = new double[L.Length], hr = new double[L.Length];
        var h1 = Biquad.HP(400, 0.707); var h2 = Biquad.HP(400, 0.707); var h3 = Biquad.HP(400, 0.707); var h4 = Biquad.HP(400, 0.707);
        for (int i = 0; i < L.Length; i++) { hl[i] = h2.P(h1.P(L[i])); hr[i] = h4.P(h3.P(R[i])); }
        int fl = (int)(0.060 * SR);
        Func<double, double, double[]> foot = (a, b) =>
        {
            double el = 0, er = 0; long c = 0;
            foreach (var t in FootTimes) if (t >= a && t < b) { int s0 = (int)(t * SR); for (int i = s0; i < s0 + fl; i++) { el += hl[i] * hl[i]; er += hr[i] * hr[i]; c++; } }
            return new double[] { 10 * Math.Log10(el / c + 1e-30), 10 * Math.Log10(er / c + 1e-30) };
        };
        var fa = foot(0.5, 6); var fb = foot(6, 12); var fc = foot(12.2, 18); var fd = foot(18.2, 24);
        double es = 0; long cs = 0; int sl = (int)(0.030 * SR);
        foreach (var t in ShotTimes) { int s0 = (int)(t * SR); for (int i = s0; i < s0 + sl; i++) { es += L[i] * L[i]; cs++; } }
        return new double[] { lu, Db(pk), fa[0], fb[0], fc[0], fd[0], 10 * Math.Log10(es / cs + 1e-30), fa[0] - fa[1] };
    }
}
