using System;
using System.Runtime.InteropServices;
using System.Text;

namespace ChatVoiceSender
{
    // Select a waveOut device for this WAV only. Never fall back to the system mapper.
    public sealed class CablePlayer : IDisposable
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct Caps
        {
            public ushort Manufacturer, Product;
            public uint DriverVersion;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string Name;
            public uint Formats;
            public ushort Channels, Reserved;
            public uint Support;
        }

        [DllImport("winmm.dll")] private static extern uint waveOutGetNumDevs();
        [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
        private static extern uint waveOutGetDevCaps(UIntPtr id, out Caps caps, uint size);
        [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
        private static extern int mciSendString(string command, StringBuilder result, int size, IntPtr window);
        [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
        private static extern bool mciGetErrorString(int error, StringBuilder result, int size);

        private static string Send(string command)
        {
            var text = new StringBuilder(512);
            int error = mciSendString(command, text, text.Capacity, IntPtr.Zero);
            if (error != 0)
            {
                mciGetErrorString(error, text, text.Capacity);
                throw new InvalidOperationException("WinMM " + error + ": " + text);
            }
            return text.ToString();
        }

        private static uint FindOutput(string name)
        {
            // WAVEOUTCAPS only has room for 31 characters and a terminator.
            string expected = name.Substring(0, Math.Min(31, name.Length));
            uint? match = null;
            for (uint i = 0; i < waveOutGetNumDevs(); i++)
            {
                Caps caps;
                if (waveOutGetDevCaps((UIntPtr)i, out caps, (uint)Marshal.SizeOf(typeof(Caps))) != 0)
                    continue;
                if (!String.Equals(caps.Name, expected, StringComparison.OrdinalIgnoreCase)) continue;
                if (match.HasValue) throw new InvalidOperationException("Ambiguous waveOut device: " + name);
                match = i;
            }
            if (!match.HasValue) throw new InvalidOperationException("Missing waveOut device: " + name);
            return match.Value;
        }

        private readonly string alias = "voice" + Guid.NewGuid().ToString("N");
        private bool open;

        public CablePlayer(string path, string deviceName)
        {
            uint output = FindOutput(deviceName);
            Send("open \"" + path + "\" type waveaudio alias " + alias);
            open = true;
            try
            {
                Send("set " + alias + " output " + output);
                if (Send("status " + alias + " output") != output.ToString())
                    throw new InvalidOperationException("Cannot select " + deviceName);
            }
            catch { Dispose(); throw; }
        }

        public void Play(bool wait)
        {
            Send("play " + alias + (wait ? " wait" : ""));
        }

        public void Dispose()
        {
            if (!open) return;
            Send("close " + alias);
            open = false;
        }
    }
}
