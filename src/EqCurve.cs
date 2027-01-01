using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace Pubg {
    public sealed class EqCurve : Control {
        private const int Samples = 601;
        private const double SampleRate = 48000;
        private float[] starting = new float[Samples];
        private float[] draft = new float[Samples];
        private float extent = 12;
        private int? hoverX;

        public Color GridColor { get; set; }
        public Color StartingColor { get; set; }
        public Color DraftColor { get; set; }

        public EqCurve() {
            DoubleBuffered = true;
            ResizeRedraw = true;
            AccessibleName = "Preset EQ frequency response at 48 kHz";
            TabStop = false;
        }

        // Graphic points are sorted pairs of Hz/dB. Biquads are type/Hz/dB/Q tuples.
        public static float[] Response(double[] graphic, double[] filters) {
            var result = new float[Samples];
            var biquads = new Filter[filters.Length / 4];
            for (int i = 0; i < biquads.Length; i++) {
                int j = i * 4;
                biquads[i] = new Filter((int)filters[j], filters[j + 1], filters[j + 2], filters[j + 3]);
            }
            int point = 0;
            for (int i = 0; i < Samples; i++) {
                double frequency = 20 * Math.Pow(1000, (double)i / (Samples - 1));
                while (point + 2 < graphic.Length && graphic[point + 2] <= frequency) point += 2;
                double gain = graphic.Length == 0 ? 0 : graphic[point + 1];
                if (graphic.Length > point + 2 && frequency > graphic[point]) {
                    double fraction = Math.Log(frequency / graphic[point]) / Math.Log(graphic[point + 2] / graphic[point]);
                    gain += fraction * (graphic[point + 3] - gain);
                }
                double angle = 2 * Math.PI * frequency / SampleRate;
                double cos = Math.Cos(angle), sin = Math.Sin(angle);
                foreach (var filter in biquads) gain += filter.Gain(cos, sin);
                result[i] = (float)gain;
            }
            return result;
        }

        public void SetCurves(float[] startResponse, float[] draftResponse) {
            starting = startResponse;
            draft = draftResponse;
            // Both curves share a scale. Keep the usual range stable and expand for larger boosts.
            float peak = 12;
            foreach (float v in starting) peak = Math.Max(peak, Math.Abs(v));
            foreach (float v in draft) peak = Math.Max(peak, Math.Abs(v));
            extent = (float)(Math.Ceiling(peak / 6) * 6);
            Invalidate();
        }

        private float Y(float gain, RectangleF area) {
            return area.Top + area.Height * (extent - gain) / (extent * 2);
        }

        private RectangleF PlotArea {
            get { return new RectangleF(49, 35, ClientSize.Width - 75, ClientSize.Height - 64); }
        }

        protected override void OnMouseMove(MouseEventArgs e) {
            base.OnMouseMove(e);
            RectangleF area = PlotArea;
            bool inside = e.X >= area.Left && e.X <= area.Right && e.Y >= area.Top && e.Y <= area.Bottom;
            SetHover(inside ? (int?)e.X : null);
        }

        protected override void OnMouseLeave(EventArgs e) {
            base.OnMouseLeave(e);
            SetHover(null);
        }

        private void SetHover(int? x) {
            if (hoverX == x) return;
            hoverX = x;
            Cursor = x.HasValue ? Cursors.Cross : Cursors.Default;
            Invalidate();
        }

        private static float Interpolate(float[] values, float position) {
            int left = (int)position;
            int right = Math.Min(left + 1, values.Length - 1);
            return values[left] + (values[right] - values[left]) * (position - left);
        }

        private static string FormatGain(float gain) {
            return Math.Round(gain, 2).ToString("+0.00;-0.00;0.00") + " dB";
        }

        private void DrawHover(Graphics g, RectangleF area, float x, Font title, Brush ink) {
            float fraction = (x - area.Left) / area.Width;
            float sample = fraction * (Samples - 1);
            double hz = 20 * Math.Pow(1000, fraction);
            float a = Interpolate(starting, sample);
            float b = Interpolate(draft, sample);
            string frequency = hz < 1000 ? hz.ToString("0.#") + " Hz" : (hz / 1000).ToString("0.###") + " kHz";
            string startText = "Starting  " + FormatGain(a);
            string draftText = "Draft  " + FormatGain(b);
            string changeText = "Change  " + FormatGain(b - a);
            float width = Math.Max(g.MeasureString(startText, Font).Width,
                Math.Max(g.MeasureString(draftText, Font).Width, g.MeasureString(changeText, Font).Width)) + 20;
            float height = Font.Height * 4 + 16;
            float left = x + 12;
            if (left + width > area.Right - 5) left = x - width - 12;
            left = Math.Max(area.Left + 5, Math.Min(left, area.Right - width - 5));
            float top = area.Top + 6;

            using (var rule = new Pen(StartingColor))
            using (var border = new Pen(GridColor))
            using (var startMarker = new Pen(StartingColor, 1.5f))
            using (var draftMarker = new SolidBrush(DraftColor))
            using (var fill = new SolidBrush(Color.FromArgb(248, BackColor))) {
                rule.DashStyle = DashStyle.Dot;
                g.DrawLine(rule, x, area.Top, x, area.Bottom);
                g.DrawEllipse(startMarker, x - 4, Y(a, area) - 4, 8, 8);
                g.FillEllipse(draftMarker, x - 2.5f, Y(b, area) - 2.5f, 5, 5);
                g.FillRectangle(fill, left, top, width, height);
                g.DrawRectangle(border, left, top, width, height);
                g.DrawString(frequency, title, ink, left + 9, top + 6);
                g.DrawString(startText, Font, ink, left + 9, top + 7 + Font.Height);
                g.DrawString(draftText, Font, draftMarker, left + 9, top + 7 + 2 * Font.Height);
                g.DrawString(changeText, Font, ink, left + 9, top + 7 + 3 * Font.Height);
            }
        }

        private void DrawCurve(Graphics g, float[] values, RectangleF area, Pen pen) {
            var points = new PointF[Samples];
            for (int i = 0; i < Samples; i++) {
                points[i] = new PointF(area.Left + area.Width * i / (Samples - 1), Y(values[i], area));
            }
            g.DrawLines(pen, points);
        }

        protected override void OnPaint(PaintEventArgs e) {
            base.OnPaint(e);
            var g = e.Graphics;
            var area = PlotArea;
            if (area.Width <= 0 || area.Height <= 0) return;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var grid = new Pen(GridColor))
            using (var box = new Pen(GridColor))
            using (var zero = new Pen(StartingColor))
            using (var original = new Pen(StartingColor, 2))
            using (var edited = new Pen(DraftColor, 2.5f))
            using (var ink = new SolidBrush(ForeColor))
            using (var title = new Font(Font, FontStyle.Bold))
            using (var centered = new StringFormat { Alignment = StringAlignment.Center })
            using (var right = new StringFormat { Alignment = StringAlignment.Far }) {
                original.DashStyle = DashStyle.Dash;
                g.DrawString("EQ response (dB)", title, ink, 10, 9);
                float legend = Math.Max(145, ClientSize.Width - 230);
                g.DrawLine(original, legend, 17, legend + 22, 17);
                g.DrawString("Starting preset", Font, ink, legend + 28, 8);
                g.DrawLine(edited, legend + 143, 17, legend + 165, 17);
                g.DrawString("Draft", Font, ink, legend + 171, 8);
                g.DrawRectangle(box, area.X, area.Y, area.Width, area.Height);
                for (int tick = -2; tick <= 2; tick++) {
                    float gain = extent * tick / 2;
                    float y = Y(gain, area);
                    g.DrawLine(tick == 0 ? zero : grid, area.Left, y, area.Right, y);
                    g.DrawString(gain.ToString("+0;-0;0"), Font, ink, area.Left - 6, y - Font.Height / 2f, right);
                }
                int[] frequencies = { 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000 };
                foreach (int frequency in frequencies) {
                    float x = area.Left + area.Width * (float)(Math.Log10(frequency / 20.0) / 3);
                    string label = frequency == 20000 ? "20 kHz" :
                        frequency < 1000 ? frequency.ToString() : frequency / 1000 + "k";
                    g.DrawLine(grid, x, area.Top, x, area.Bottom);
                    g.DrawString(label, Font, ink, x, area.Bottom + 4, centered);
                }
                DrawCurve(g, draft, area, edited);
                DrawCurve(g, starting, area, original);
                if (hoverX.HasValue && hoverX.Value >= area.Left && hoverX.Value <= area.Right)
                    DrawHover(g, area, hoverX.Value, title, ink);
            }
        }

        // Standard parametric and shelving biquads at the graph's reference sample rate.
        private struct Filter {
            private readonly double b0, b1, b2, a0, a1, a2;

            public Filter(int type, double frequency, double gain, double q) {
                double w = 2 * Math.PI * frequency / SampleRate;
                double c = Math.Cos(w);
                double alpha = Math.Sin(w) / (2 * q);
                double a = Math.Pow(10, gain / 40);
                double shelf = 2 * Math.Sqrt(a) * alpha;
                switch (type) {
                    case 1: // Low shelf
                        b0 = a * ((a + 1) - (a - 1) * c + shelf);
                        b1 = 2 * a * ((a - 1) - (a + 1) * c);
                        b2 = a * ((a + 1) - (a - 1) * c - shelf);
                        a0 = (a + 1) + (a - 1) * c + shelf;
                        a1 = -2 * ((a - 1) + (a + 1) * c);
                        a2 = (a + 1) + (a - 1) * c - shelf;
                        break;
                    case 2: // High shelf
                        b0 = a * ((a + 1) + (a - 1) * c + shelf);
                        b1 = -2 * a * ((a - 1) + (a + 1) * c);
                        b2 = a * ((a + 1) + (a - 1) * c - shelf);
                        a0 = (a + 1) - (a - 1) * c + shelf;
                        a1 = 2 * ((a - 1) - (a + 1) * c);
                        a2 = (a + 1) - (a - 1) * c - shelf;
                        break;
                    case 3: // Low pass
                        b0 = b2 = (1 - c) / 2;
                        b1 = 2 * b0;
                        a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha;
                        break;
                    case 4: // High pass
                        b0 = b2 = (1 + c) / 2;
                        b1 = -2 * b0;
                        a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha;
                        break;
                    default: // Bell
                        b0 = 1 + alpha * a; b1 = -2 * c; b2 = 1 - alpha * a;
                        a0 = 1 + alpha / a; a1 = -2 * c; a2 = 1 - alpha / a;
                        break;
                }
            }

            public double Gain(double cos, double sin) {
                // Multiplying numerator and denominator by z removes the second harmonic.
                double br = b1 + (b0 + b2) * cos, bi = (b0 - b2) * sin;
                double ar = a1 + (a0 + a2) * cos, ai = (a0 - a2) * sin;
                return 10 * Math.Log10(Math.Max(1e-20, (br * br + bi * bi) / (ar * ar + ai * ai)));
            }
        }
    }
}
