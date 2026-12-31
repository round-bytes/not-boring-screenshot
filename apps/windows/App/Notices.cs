using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;
using NotBoringScreenshot.Core;

namespace NotBoringScreenshot;

static class Notices
{
    static readonly bool ready = Register();

    public static void Show(AppEffect.Notice notice)
    {
        if (ready)
            AppNotificationManager.Default.Show(new AppNotificationBuilder().AddText(notice.Title).AddText(notice.Detail).BuildNotification());
    }

    static bool Register()
    {
        try { AppNotificationManager.Default.Register(); return true; }
        // Not there when the app runs as an administrator.
        catch (Exception) { return false; }
    }
}
