using Microsoft.UI.Xaml;
using NotBoringScreenshot.Core;

namespace NotBoringScreenshot;

/// Global shortcuts, received by a window that is never shown.
sealed class Shortcuts
{
    readonly Window window = new();
    readonly Native.SubclassProc proc;
    /// The keys another app already has.
    public List<string> Taken { get; } = [];

    public Shortcuts(AppShortcut[] shortcuts, Action<AppCommand> run)
    {
        const uint hotKey = 0x0312;
        var handle = WinRT.Interop.WindowNative.GetWindowHandle(window);
        // Held in a field, or it is collected while Windows still calls it.
        proc = (w, message, wide, l, _, _) =>
        {
            if (message == hotKey) run(shortcuts[(int)wide].Command);
            return Native.DefSubclassProc(w, message, wide, l);
        };
        Native.SetWindowSubclass(handle, proc, 1, 0);
        for (var i = 0; i < shortcuts.Length; i++)
            if (Parse(shortcuts[i].Keys) is not { } keys || !Native.RegisterHotKey(handle, i, keys.Modifiers, keys.Key))
                Taken.Add(shortcuts[i].Keys);
    }

    /// "Alt+Shift+3" as Windows wants it.
    static (uint Modifiers, uint Key)? Parse(string text)
    {
        const uint noRepeat = 0x4000;
        var (modifiers, key) = (noRepeat, 0u);
        foreach (var part in text.Split('+'))
        {
            switch (part)
            {
                case "Alt": modifiers |= 1; break;
                case "Ctrl": modifiers |= 2; break;
                case "Shift": modifiers |= 4; break;
                case "Super": modifiers |= 8; break;
                case [var c] when char.IsAsciiLetterOrDigit(c): key = char.ToUpperInvariant(c); break;
                default: return null;
            }
        }
        return key == 0 ? null : (modifiers, key);
    }
}
