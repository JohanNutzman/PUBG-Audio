using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Pubg {
    public sealed class EditorPlacement {
        private const int Gap = 10;

        public Rectangle Bounds { get; private set; }
        public Point OwnerLocation { get; private set; }

        private EditorPlacement(Rectangle bounds, Point ownerLocation) {
            Bounds = bounds;
            OwnerLocation = ownerLocation;
        }

        public static EditorPlacement Beside(Rectangle owner, Size desiredSize, Rectangle[] workAreas) {
            // Look beside the owner on its monitor first, then on other monitors.
            foreach (Rectangle area in workAreas) {
                if (desiredSize.Height > area.Height) continue;
                int y = Fit(owner.Top, area.Top, area.Bottom - desiredSize.Height);
                int right = Math.Max(owner.Right + Gap, area.Left);
                if (right + desiredSize.Width <= area.Right)
                    return new EditorPlacement(new Rectangle(new Point(right, y), desiredSize), owner.Location);
                int left = Math.Min(owner.Left - Gap, area.Right) - desiredSize.Width;
                if (left >= area.Left)
                    return new EditorPlacement(new Rectangle(new Point(left, y), desiredSize), owner.Location);
            }

            Rectangle screen = workAreas[0];
            int freeWidth = screen.Width - owner.Width - Gap;
            int freeHeight = screen.Height - owner.Height - Gap;
            if (freeWidth < 390 && freeHeight >= 230) {
                int height = Math.Min(desiredSize.Height, freeHeight);
                int width = Math.Min(desiredSize.Width, screen.Width);
                int x = Fit(owner.Left, screen.Left, screen.Right - owner.Width);
                bool openBelow = owner.Top < screen.Top + freeHeight / 2;
                int ownerY = openBelow ? screen.Top : screen.Bottom - owner.Height;
                int y = openBelow ? ownerY + owner.Height + Gap : ownerY - height - Gap;
                return new EditorPlacement(new Rectangle(Fit(x, screen.Left, screen.Right - width), y, width, height),
                    new Point(x, ownerY));
            }

            // Make room by moving the owner only as far as necessary.
            int editorWidth = Math.Min(desiredSize.Width, Math.Max(SystemInformation.MinimumWindowSize.Width, freeWidth));
            int editorHeight = Math.Min(desiredSize.Height, screen.Height);
            bool openRight = owner.Left - screen.Left <= screen.Right - owner.Right;
            int ownerX = openRight
                ? Fit(owner.Left, screen.Left, screen.Right - editorWidth - Gap - owner.Width)
                : Fit(owner.Left, screen.Left + editorWidth + Gap, screen.Right - owner.Width);
            int ownerTop = Fit(owner.Top, screen.Top, screen.Bottom - owner.Height);
            int editorX = openRight ? ownerX + owner.Width + Gap : ownerX - editorWidth - Gap;
            var editorSize = new Size(editorWidth, editorHeight);
            var editorLocation = new Point(Fit(editorX, screen.Left, screen.Right - editorWidth),
                Fit(ownerTop, screen.Top, screen.Bottom - editorHeight));
            return new EditorPlacement(new Rectangle(editorLocation, editorSize), new Point(ownerX, ownerTop));
        }

        private static int Fit(int value, int minimum, int maximum) {
            return Math.Max(minimum, Math.Min(value, maximum));
        }
    }

    internal static class EditorColors {
        internal static Color Muted(Color foreground, Color background) {
            return Color.FromArgb((foreground.R + background.R) / 2,
                (foreground.G + background.G) / 2, (foreground.B + background.B) / 2);
        }
    }

    internal static class NativeControlPaint {
        internal static void Overlay(Message message, Action<Graphics> paint) {
            const int Paint = 0x000F, Print = 0x0317, PrintClient = 0x0318;
            if (message.Msg == Paint) {
                using (var graphics = Graphics.FromHwnd(message.HWnd)) paint(graphics);
            } else if ((message.Msg == Print || message.Msg == PrintClient) && message.WParam != IntPtr.Zero) {
                using (var graphics = Graphics.FromHdc(message.WParam)) paint(graphics);
            }
        }
    }

    public sealed class EditorButton : Button {
        protected override void OnPaint(PaintEventArgs e) {
            if (Enabled || SystemInformation.HighContrast) {
                base.OnPaint(e);
                return;
            }
            e.Graphics.Clear(BackColor);
            ControlPaint.DrawBorder(e.Graphics, ClientRectangle, FlatAppearance.BorderColor, ButtonBorderStyle.Solid);
            TextRenderer.DrawText(e.Graphics, Text, Font, ClientRectangle,
                EditorColors.Muted(ForeColor, BackColor), TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }
    }

    public sealed class EditorComboBox : ComboBox {
        public Color BorderColor { get; set; }
        public Color ActiveBackColor { get; set; }
        public Color ActiveForeColor { get; set; }
        public Color ActiveBorderColor { get; set; }

        private bool showActiveMark;
        public bool ShowActiveMark {
            get { return showActiveMark; }
            set {
                if (showActiveMark == value) return;
                showActiveMark = value;
                Invalidate();
            }
        }

        public EditorComboBox() {
            if (!SystemInformation.HighContrast) {
                FlatStyle = FlatStyle.Flat;
                DrawMode = DrawMode.OwnerDrawFixed;
            }
        }

        protected override void OnDrawItem(DrawItemEventArgs e) {
            if (SystemInformation.HighContrast) {
                base.OnDrawItem(e);
                return;
            }
            bool listSelection = (e.State & (DrawItemState.Selected | DrawItemState.ComboBoxEdit)) == DrawItemState.Selected;
            Color background = listSelection ? SystemColors.Highlight : BackColor;
            Color foreground = !Enabled ? EditorColors.Muted(ForeColor, BackColor)
                : listSelection ? SystemColors.HighlightText : ForeColor;
            using (var fill = new SolidBrush(background)) e.Graphics.FillRectangle(fill, e.Bounds);
            if (e.Index >= 0) {
                var textBounds = Rectangle.Inflate(e.Bounds, -3, 0);
                TextRenderer.DrawText(e.Graphics, GetItemText(Items[e.Index]), Font, textBounds, foreground,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            }
            if ((e.State & DrawItemState.Focus) != 0 && (e.State & DrawItemState.NoFocusRect) == 0)
                ControlPaint.DrawFocusRectangle(e.Graphics, e.Bounds, foreground, background);
        }

        protected override void OnSelectedIndexChanged(EventArgs e) {
            base.OnSelectedIndexChanged(e);
            Invalidate();
        }

        protected override void WndProc(ref Message m) {
            base.WndProc(ref m);
            if (SystemInformation.HighContrast || !IsHandleCreated || DropDownStyle != ComboBoxStyle.DropDownList) return;
            NativeControlPaint.Overlay(m, DrawClosed);
        }

        private void DrawClosed(Graphics graphics) {
            var client = ClientRectangle;
            int arrowWidth = Math.Min(client.Width, SystemInformation.VerticalScrollBarWidth);
            int x = client.Right - arrowWidth / 2 - 1, y = client.Height / 2;
            bool active = Enabled && ShowActiveMark;
            Color background = active ? ActiveBackColor : BackColor;
            Color foreground = active ? ActiveForeColor : ForeColor;
            Color ink = Enabled ? foreground : EditorColors.Muted(foreground, background);
            Color border = active ? ActiveBorderColor : BorderColor;
            Color edge = Enabled && Focused ? ink : border;
            using (var fill = new SolidBrush(background)) graphics.FillRectangle(fill, client);
            ControlPaint.DrawBorder(graphics, client, edge, ButtonBorderStyle.Solid);
            using (var arrow = new Pen(ink)) {
                graphics.DrawLines(arrow, new[] { new Point(x - 3, y - 1), new Point(x, y + 2), new Point(x + 3, y - 1) });
            }
            if (SelectedIndex < 0) return;
            const TextFormatFlags flags = TextFormatFlags.SingleLine | TextFormatFlags.VerticalCenter |
                TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix;
            int textLeft = 5 + Padding.Left;
            int textRight = client.Right - arrowWidth - 3;
            if (active) {
                var mark = new Rectangle(textRight - 17, 0, 17, client.Height);
                TextRenderer.DrawText(graphics, "\u2713", Font, mark, ink,
                    flags | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPadding);
                textRight = mark.Left - 2;
            }
            var text = new Rectangle(textLeft, 0, Math.Max(0, textRight - textLeft), client.Height);
            TextRenderer.DrawText(graphics, GetItemText(SelectedItem), Font, text, ink, flags);
        }
    }

    public sealed class EditorGrid : DataGridView {
        public Color ScrollThumbColor { get; set; }

        public EditorGrid() {
            if (SystemInformation.HighContrast) return;
            foreach (Control child in Controls) {
                var bar = child as ScrollBar;
                if (bar != null) new ScrollBarChrome(bar, this);
            }
        }

        // Draw over the native chrome, leaving the scroll bar's hit targets and input intact.
        private sealed class ScrollBarChrome : NativeWindow {
            private readonly ScrollBar bar;
            private readonly EditorGrid grid;

            public ScrollBarChrome(ScrollBar bar, EditorGrid grid) {
                this.bar = bar;
                this.grid = grid;
                bar.HandleCreated += delegate { AssignHandle(bar.Handle); };
                bar.HandleDestroyed += delegate { if (Handle != IntPtr.Zero) ReleaseHandle(); };
                bar.ValueChanged += delegate { bar.Invalidate(); };
                if (bar.IsHandleCreated) AssignHandle(bar.Handle);
            }

            protected override void WndProc(ref Message m) {
                base.WndProc(ref m);
                NativeControlPaint.Overlay(m, DrawBar);
            }

            private void DrawBar(Graphics graphics) {
                var info = new ScrollBarInfo { Size = Marshal.SizeOf(typeof(ScrollBarInfo)) };
                const int ClientObject = -4;
                if (!bar.IsHandleCreated || !GetScrollBarInfo(Handle, ClientObject, ref info)) return;
                bool vertical = bar is VScrollBar;
                int length = vertical ? bar.Height : bar.Width;
                int breadth = vertical ? bar.Width : bar.Height;
                int buttonSize = info.ArrowSize;
                if (buttonSize <= 0 || breadth < 5) return;
                using (var track = new SolidBrush(grid.BackgroundColor))
                using (var thumb = new SolidBrush(grid.ScrollThumbColor))
                using (var ink = new Pen(grid.ForeColor)) {
                    graphics.FillRectangle(track, bar.ClientRectangle);
                    if (info.ThumbEnd > info.ThumbStart) {
                        Rectangle grip = vertical
                            ? Rectangle.FromLTRB(3, info.ThumbStart, breadth - 3, info.ThumbEnd)
                            : Rectangle.FromLTRB(info.ThumbStart, 3, info.ThumbEnd, breadth - 3);
                        graphics.FillRectangle(thumb, grip);
                    }
                    for (int direction = -1; direction <= 1; direction += 2) {
                        int along = direction < 0 ? buttonSize / 2 : length - buttonSize / 2 - 1;
                        int across = breadth / 2 - 1;
                        int tip = along + direction * 2;
                        int baseLine = along - direction;
                        Point[] points = vertical
                            ? new[] { new Point(across - 3, baseLine), new Point(across, tip), new Point(across + 3, baseLine) }
                            : new[] { new Point(baseLine, across - 3), new Point(tip, across), new Point(baseLine, across + 3) };
                        graphics.DrawLines(ink, points);
                    }
                }
            }

            [StructLayout(LayoutKind.Sequential)]
            private struct ScrollBarInfo {
                public int Size, Left, Top, Right, Bottom, ArrowSize, ThumbStart, ThumbEnd, Reserved;
                [MarshalAs(UnmanagedType.ByValArray, SizeConst = 6)]
                public int[] State;
            }

            [DllImport("user32.dll")]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool GetScrollBarInfo(IntPtr handle, int objectId, ref ScrollBarInfo info);
        }
    }

    public sealed class EditorNumber : NumericUpDown {
        public Color BorderColor { get; set; }
        private Control spinner;

        public EditorNumber() {
            if (SystemInformation.HighContrast) return;
            foreach (Control child in Controls) {
                if (child is TextBox) continue;
                spinner = child;
                spinner.Paint += DrawSpinner;
                break;
            }
        }

        protected override void OnEnabledChanged(EventArgs e) {
            base.OnEnabledChanged(e);
            if (spinner != null) spinner.Invalidate();
        }

        private void DrawSpinner(object sender, PaintEventArgs e) {
            int mid = spinner.Height / 2;
            int x = spinner.Width / 2;
            int w = Math.Max(2, spinner.Width / 5);
            var mouse = spinner.PointToClient(MousePosition);
            bool hot = Enabled && spinner.ClientRectangle.Contains(mouse);
            int upper = mid / 2;
            int lower = mid + (spinner.Height - mid) / 2;
            Color ink = Enabled ? ForeColor : EditorColors.Muted(ForeColor, BackColor);
            e.Graphics.Clear(BackColor);
            using (var border = new Pen(BorderColor))
            using (var pen = new Pen(ink)) {
                if (hot) {
                    using (var fill = new SolidBrush(BorderColor)) {
                        Rectangle hover = mouse.Y < mid ? new Rectangle(0, 0, spinner.Width, mid)
                            : new Rectangle(0, mid, spinner.Width, spinner.Height - mid);
                        e.Graphics.FillRectangle(fill, hover);
                    }
                }
                e.Graphics.DrawLine(border, 0, 0, 0, spinner.Height);
                e.Graphics.DrawLine(border, 0, mid, spinner.Width, mid);
                e.Graphics.DrawLines(pen, new[] { new Point(x - w, upper + 1), new Point(x, upper - 2), new Point(x + w, upper + 1) });
                e.Graphics.DrawLines(pen, new[] { new Point(x - w, lower - 1), new Point(x, lower + 2), new Point(x + w, lower - 1) });
            }
        }
    }

    public sealed class EditorCheckBox : CheckBox {
        public Color BorderColor { get; set; }

        protected override void OnPaint(PaintEventArgs e) {
            if (SystemInformation.HighContrast) {
                base.OnPaint(e);
                return;
            }
            e.Graphics.Clear(BackColor);
            int side = Math.Max(13, Font.Height - 3);
            var box = new Rectangle(1, (Height - side) / 2, side, side);
            Color ink = Enabled ? ForeColor : EditorColors.Muted(ForeColor, BackColor);
            using (var border = new Pen(Checked || Focused ? ink : BorderColor))
            using (var mark = new Pen(ink, 1.5f)) {
                e.Graphics.DrawRectangle(border, box);
                if (Checked) e.Graphics.DrawLines(mark, new[] {
                    new Point(box.Left + side / 5, box.Top + side / 2),
                    new Point(box.Left + side * 2 / 5, box.Top + side * 3 / 4),
                    new Point(box.Left + side * 4 / 5, box.Top + side / 4)
                });
            }
            var text = new Rectangle(box.Right + 7, 0, Width - box.Right - 7, Height);
            TextRenderer.DrawText(e.Graphics, Text, Font, text, ink,
                TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
            if (Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(e.Graphics, text, ink, BackColor);
        }
    }

    public sealed class EditorTabs : UserControl {
        private readonly TableLayoutPanel strip;
        private readonly Panel content;
        private readonly List<Panel> pages = new List<Panel>();
        private readonly List<RadioButton> buttons = new List<RadioButton>();
        private int selectedIndex = -1;

        public Color EdgeColor { get; set; }
        public Color IdleColor { get; set; }
        public Color SelectedColor { get; set; }
        public Color SelectedTextColor { get; set; }

        public EditorTabs() {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            Padding = new Padding(3);
            content = new Panel { Dock = DockStyle.Fill };
            strip = new TableLayoutPanel {
                Dock = DockStyle.Top, Height = 29, RowCount = 1, GrowStyle = TableLayoutPanelGrowStyle.AddColumns,
                AccessibleName = "Preset editor sections"
            };
            Controls.Add(content);
            Controls.Add(strip);
        }

        public Panel AddPage(string name) {
            int index = pages.Count;
            var page = new Panel { Dock = DockStyle.Fill, Visible = false, AccessibleName = name };
            var button = new RadioButton {
                Text = name, Appearance = Appearance.Button, Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleCenter, Margin = new Padding(0, 0, 5, 2),
                FlatStyle = FlatStyle.Flat, BackColor = IdleColor, ForeColor = ForeColor
            };
            button.FlatAppearance.BorderColor = EdgeColor;
            button.FlatAppearance.CheckedBackColor = SelectedColor;
            button.FlatAppearance.MouseOverBackColor = SelectedColor;
            button.FlatAppearance.MouseDownBackColor = SelectedColor;
            if (SystemInformation.HighContrast) button.FlatStyle = FlatStyle.System;
            button.CheckedChanged += delegate { if (button.Checked) SelectedIndex = index; };
            pages.Add(page);
            buttons.Add(button);
            content.Controls.Add(page);
            strip.ColumnCount++;
            strip.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 1));
            strip.Controls.Add(button, index, 0);
            if (selectedIndex < 0) SelectedIndex = 0;
            return page;
        }

        public int SelectedIndex {
            get { return selectedIndex; }
            set {
                if (value == selectedIndex) return;
                if (value < 0 || value >= pages.Count) throw new ArgumentOutOfRangeException("value");
                if (selectedIndex >= 0) pages[selectedIndex].Hide();
                selectedIndex = value;
                buttons[value].Checked = true;
                for (int i = 0; i < buttons.Count; i++)
                    buttons[i].ForeColor = i == value ? SelectedTextColor : ForeColor;
                pages[value].Show();
            }
        }

        protected override void OnPaint(PaintEventArgs e) {
            base.OnPaint(e);
            if (SystemInformation.HighContrast) return;
            var border = Rectangle.Inflate(content.Bounds, 1, 1);
            ControlPaint.DrawBorder(e.Graphics, border, EdgeColor, ButtonBorderStyle.Solid);
        }
    }
}
