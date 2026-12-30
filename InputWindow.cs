using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace DisplayOffIdle
{
    public sealed class InputWindow : NativeWindow
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct Device
        {
            public ushort Page, Usage;
            public uint Flags;
            public IntPtr Target;
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool RegisterRawInputDevices(Device[] devices, uint count, uint size);

        [DllImport("user32.dll")]
        private static extern uint GetRawInputData(IntPtr input, uint command, IntPtr data,
                                                   ref uint size, uint headerSize);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr RegisterPowerSettingNotification(IntPtr window, ref Guid setting, uint flags);

        private static readonly Guid SessionDisplay = new Guid("2B84C20E-AD23-4DDF-93DB-05FFBD7EFCA5");
        private readonly ManualResetEvent ready = new ManualResetEvent(false);
        private Exception failure;
        private volatile int lastInput = Environment.TickCount;
        private volatile int display = -1;
        private Thread thread;

        public int DisplayState { get { return display; } }
        public double GetIdleSeconds()
        {
            if (!thread.IsAlive) throw new InvalidOperationException("Input listener stopped.", failure);
            int previous = lastInput;
            return unchecked((uint)(Environment.TickCount - previous)) / 1000.0;
        }

        public void Start()
        {
            thread = new Thread(Listen);
            thread.IsBackground = true;
            thread.Start();
            if (!ready.WaitOne(5000)) throw new TimeoutException("Input listener startup timed out.");
            if (failure != null) throw failure;
        }

        // The hidden window and registrations live for the monitor process.
        private void Listen()
        {
            try
            {
                CreateHandle(new CreateParams());
                const uint InputSink = 0x100;
                Device[] devices = {
                    new Device { Page = 1, Usage = 2, Flags = InputSink, Target = Handle },
                    new Device { Page = 1, Usage = 6, Flags = InputSink, Target = Handle }
                };
                if (!RegisterRawInputDevices(devices, 2, (uint)Marshal.SizeOf(typeof(Device))))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                Guid setting = SessionDisplay;
                if (RegisterPowerSettingNotification(Handle, ref setting, 0) == IntPtr.Zero)
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                ready.Set();
                Application.Run();
            }
            catch (Exception ex) { failure = ex; ready.Set(); }
        }

        private int dx, dy, motionStart, samples;
        private bool absoluteMode, havePosition;
        private int previousX, previousY;

        private bool IsMotion(bool absolute, int x, int y, int now)
        {
            if (absolute)
            {
                int oldX = previousX, oldY = previousY;
                previousX = x;
                previousY = y;
                if (!havePosition)
                {
                    havePosition = true;
                    return false;
                }
                x -= oldX;
                y -= oldY;
            }
            if (x == 0 && y == 0) return false;
            if (absoluteMode != absolute || unchecked((uint)(now - motionStart)) > 250)
            {
                absoluteMode = absolute;
                motionStart = now;
                samples = dx = dy = 0;
            }
            dx += x;
            dy += y;
            // Ignore isolated reports and small sensor drift. Absolute units span 0..65535.
            int threshold = absolute ? 64 : 8;
            return ++samples >= 2 &&
                (dx <= -threshold || dx >= threshold || dy <= -threshold || dy >= threshold);
        }

        private bool IsActivity(IntPtr input)
        {
            // RAWINPUTHEADER followed by RAWMOUSE or RAWKEYBOARD. Never inspect key values.
            uint header = (uint)(8 + 2 * IntPtr.Size);
            uint size = header + 24;
            IntPtr data = Marshal.AllocHGlobal((int)size);
            try
            {
                uint read = GetRawInputData(input, 0x10000003, data, ref size, header);
                if (read == uint.MaxValue || read < header) return true;
                if (Marshal.ReadInt32(data) != 0 || read < header + 24) return true;
                IntPtr mouse = IntPtr.Add(data, (int)header);
                if (Marshal.ReadInt16(mouse, 4) != 0) return true;
                return IsMotion((Marshal.ReadInt16(mouse) & 1) != 0,
                    Marshal.ReadInt32(mouse, 12), Marshal.ReadInt32(mouse, 16), Environment.TickCount);
            }
            finally { Marshal.FreeHGlobal(data); }
        }

        protected override void WndProc(ref Message message)
        {
            if (message.Msg == 0x00FF && IsActivity(message.LParam))
                lastInput = Environment.TickCount;
            if (message.Msg == 0x0218 && message.WParam.ToInt64() == 0x8013 &&
                message.LParam != IntPtr.Zero &&
                (Guid)Marshal.PtrToStructure(message.LParam, typeof(Guid)) == SessionDisplay &&
                Marshal.ReadInt32(message.LParam, 16) == 4)
                display = Marshal.ReadInt32(message.LParam, 20);
            base.WndProc(ref message);
        }
    }
}
