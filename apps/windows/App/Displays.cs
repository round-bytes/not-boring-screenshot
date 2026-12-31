using NotBoringScreenshot.Core;

namespace NotBoringScreenshot;

static class Displays
{
    /// The display under the pointer, in pixels, and its pixels per point.
    public static (Native.MonitorInfo Info, double Scale) UnderPointer()
    {
        const uint nearest = 2;
        Native.GetCursorPos(out var pointer);
        return Read(Native.MonitorFromPoint(pointer, nearest));
    }

    /// The main display without its taskbar, in points.
    public static (Frame Work, double Scale) Primary()
    {
        const uint primary = 1;
        var (info, scale) = Read(Native.MonitorFromPoint(default, primary));
        var work = info.Work;
        return (new Frame(work.Left / scale, work.Top / scale, (work.Right - work.Left) / scale, (work.Bottom - work.Top) / scale), scale);
    }

    static unsafe (Native.MonitorInfo, double) Read(nint monitor)
    {
        var info = new Native.MonitorInfo { Size = sizeof(Native.MonitorInfo) };
        if (!Native.GetMonitorInfo(monitor, ref info)) throw new InvalidOperationException("There is no display");
        return (info, Native.GetDpiForMonitor(monitor, 0, out var dpi, out _) == 0 ? dpi / 96.0 : 1);
    }
}
