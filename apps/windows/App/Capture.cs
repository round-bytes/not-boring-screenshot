using System.Runtime.InteropServices;

namespace NotBoringScreenshot;

record Picture(byte[] Bgra, uint Width, uint Height, float Scale);

/// Pictures of the screen.
static class Capture
{
    public static Picture Display()
    {
        var (info, scale) = Displays.UnderPointer();
        var area = info.Monitor;
        return Area(area.Left, area.Top, area.Right - area.Left, area.Bottom - area.Top, (float)scale);
    }

    /// In the pixels of the whole desktop.
    static unsafe Picture Area(int x, int y, int width, int height, float scale)
    {
        const uint copyWithLayered = 0x00CC0020 | 0x40000000;
        var screen = Native.GetDC(0);
        var memory = Native.CreateCompatibleDC(screen);
        // A negative height puts the first row at the top.
        var info = new Native.BitmapInfo { Size = sizeof(Native.BitmapInfo) - sizeof(int), Width = width, Height = -height, Planes = 1, BitCount = 32 };
        var bitmap = Native.CreateDIBSection(memory, info, 0, out var bits, 0, 0);
        try
        {
            if (bitmap == 0) throw new InvalidOperationException("There is not enough memory for the capture");
            var before = Native.SelectObject(memory, bitmap);
            var copied = Native.BitBlt(memory, 0, 0, width, height, screen, x, y, copyWithLayered);
            Native.SelectObject(memory, before);
            if (!copied) throw new InvalidOperationException("Windows did not allow the capture");
            var pixels = new byte[width * height * 4];
            Marshal.Copy(bits, pixels, 0, pixels.Length);
            return new Picture(pixels, (uint)width, (uint)height, scale);
        }
        finally
        {
            Native.DeleteObject(bitmap);
            Native.DeleteDC(memory);
            Native.ReleaseDC(0, screen);
        }
    }
}
