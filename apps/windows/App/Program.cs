using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using NotBoringScreenshot.Core;

namespace NotBoringScreenshot;

/// One copy of the app runs. A second start hands its words to it and ends.
public static class Program
{
    [STAThread]
    static int Main(string[] words)
    {
        WinRT.ComWrappersSupport.InitializeComWrappers();
        if (words.FirstOrDefault(word => NbsBridgeMethods.CommandFromId(word) is null) is { } unknown)
        {
            Console.Error.WriteLine($"Unknown command {unknown}");
            return 1;
        }
        var first = AppInstance.FindOrRegisterForKey("main");
        if (!first.IsCurrent)
        {
            var here = AppInstance.GetCurrent().GetActivatedEventArgs();
            Task.Run(() => first.RedirectActivationToAsync(here).AsTask()).Wait();
            return 0;
        }
        Application.Start(_ =>
        {
            var queue = DispatcherQueue.GetForCurrentThread();
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(queue));
            var app = new App(words);
            first.Activated += (_, args) =>
            {
                if (args.Data is Windows.ApplicationModel.Activation.ILaunchActivatedEventArgs launch)
                    queue.TryEnqueue(() => app.Run(launch.Arguments.Split(' ')));
            };
        });
        return 0;
    }
}
