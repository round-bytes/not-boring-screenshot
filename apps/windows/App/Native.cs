using System.Runtime.InteropServices;

namespace NotBoringScreenshot;

/// Every call to Windows itself. No other file imports a DLL.
static partial class Native
{
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct MonitorInfo { public int Size; public Rect Monitor, Work; public uint Flags; }
    [StructLayout(LayoutKind.Sequential)] public struct BitmapInfo
    {
        public int Size, Width, Height; public short Planes, BitCount;
        public int Compression, SizeImage, XPerMeter, YPerMeter, Used, Important, Colors;
    }
    public delegate nint SubclassProc(nint window, uint message, nint w, nint l, nuint id, nuint data);

    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool GetCursorPos(out Point point);
    [LibraryImport("user32")] public static partial nint MonitorFromPoint(Point point, uint flags);
    [LibraryImport("user32", EntryPoint = "GetMonitorInfoW")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool GetMonitorInfo(nint monitor, ref MonitorInfo info);
    [LibraryImport("shcore")] public static partial int GetDpiForMonitor(nint monitor, int type, out uint x, out uint y);
    [LibraryImport("user32")] public static partial nint GetDC(nint window);
    [LibraryImport("user32")] public static partial int ReleaseDC(nint window, nint dc);
    [LibraryImport("gdi32")] public static partial nint CreateCompatibleDC(nint dc);
    [LibraryImport("gdi32")] public static partial nint CreateDIBSection(nint dc, in BitmapInfo info, uint usage, out nint bits, nint section, uint offset);
    [LibraryImport("gdi32")] public static partial nint SelectObject(nint dc, nint thing);
    [LibraryImport("gdi32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool DeleteObject(nint thing);
    [LibraryImport("gdi32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool DeleteDC(nint dc);
    [LibraryImport("gdi32", SetLastError = true)] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool BitBlt(nint to, int x, int y, int w, int h, nint from, int fromX, int fromY, uint how);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool RegisterHotKey(nint window, int id, uint modifiers, uint key);
    [LibraryImport("user32", EntryPoint = "GetWindowLongPtrW")] private static partial nint GetWindowLongPtr(nint window, int index);
    [LibraryImport("user32", EntryPoint = "SetWindowLongPtrW")] private static partial nint SetWindowLongPtr(nint window, int index, nint value);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool SetWindowDisplayAffinity(nint window, uint affinity);
    [LibraryImport("dwmapi")] private static partial int DwmSetWindowAttribute(nint window, int attribute, in int value, int size);
    [DllImport("comctl32")] public static extern bool SetWindowSubclass(nint window, SubclassProc proc, nuint id, nuint data);
    [DllImport("comctl32")] public static extern nint DefSubclassProc(nint window, uint message, nint w, nint l);

    /// No keyboard, no taskbar button, round corners, and left out of captures.
    public static void MakeFloating(nint window)
    {
        const int exStyle = -20, toolWindow = 0x80, noActivate = 0x08000000;
        SetWindowLongPtr(window, exStyle, GetWindowLongPtr(window, exStyle) | toolWindow | noActivate);
        const int cornerPreference = 33, round = 2;
        _ = DwmSetWindowAttribute(window, cornerPreference, round, sizeof(int));
        const uint excludeFromCapture = 0x11;
        // check.ps1 sets this, to have the cards in its picture of the desktop.
        if (Environment.GetEnvironmentVariable("NBS_CARDS_IN_CAPTURES") is null)
            SetWindowDisplayAffinity(window, excludeFromCapture);
    }
}
