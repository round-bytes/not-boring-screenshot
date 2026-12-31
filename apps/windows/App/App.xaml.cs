using Microsoft.UI.Xaml;
using NotBoringScreenshot.Core;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Streams;

namespace NotBoringScreenshot;

/// The loop: a command captures, the shell decides, `Perform` does it.
public partial class App : Application
{
    readonly string[] firstWords;
    /// The oldest first, as the shell places them.
    readonly List<CardWindow> cards = [];
    readonly AppShell shell = new(
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Not Boring Screenshot"),
        Environment.GetFolderPath(Environment.SpecialFolder.MyPictures));
    Shortcuts? shortcuts;

    public App(string[] words)
    {
        firstWords = words;
        InitializeComponent();
        // The app lives on without a window.
        DispatcherShutdownMode = DispatcherShutdownMode.OnExplicitShutdown;
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        shortcuts = new Shortcuts(shell.Shortcuts(), Run);
        foreach (var keys in shortcuts.Taken)
            Perform(shell.Failed($"Another app already uses {keys}"));
        Run(firstWords);
    }

    /// Words from the command line; the program's own path may be among them.
    public void Run(string[] words)
    {
        foreach (var word in words)
            if (NbsBridgeMethods.CommandFromId(word.Trim('"')) is { } command)
                Run(command);
    }

    async void Run(AppCommand command)
    {
        switch (command)
        {
            case AppCommand.CaptureDisplay:
                await Ask(() =>
                {
                    var shot = Capture.Display();
                    return shell.Captured(shot.Bgra, shot.Width, shot.Height, shot.Scale);
                });
                break;
            default: throw new NotImplementedException(command.ToString());
        }
    }

    public async void Act(string id, AppCardAction action) => await Ask(() => shell.Act(id, action));

    /// Asks the shell away from the UI's thread, then performs the answer.
    async Task Ask(Func<AppEffect[]> question)
    {
        AppEffect[] effects;
        try { effects = await Task.Run(question); }
        catch (Exception error) { effects = shell.Failed(error.Message); }
        Perform(effects);
    }

    async void Perform(AppEffect[] effects)
    {
        foreach (var effect in effects)
        {
            switch (effect)
            {
                case AppEffect.ShowCard card:
                    cards.Add(new CardWindow(this, card));
                    if (cards.Count > NbsBridgeMethods.MostCards()) CloseCard(cards[0]);
                    PlaceCards();
                    break;
                case AppEffect.CloseCard close:
                    if (cards.Find(card => card.Id == close.Id) is { } closing) CloseCard(closing);
                    PlaceCards();
                    break;
                case AppEffect.CopyImage copy:
                    var picture = new DataPackage();
                    picture.SetBitmap(RandomAccessStreamReference.CreateFromFile(await StorageFile.GetFileFromPathAsync(copy.File)));
                    Clipboard.SetContent(picture);
                    Clipboard.Flush();
                    break;
                case AppEffect.Notice notice:
                    Notices.Show(notice);
                    break;
                default: throw new NotImplementedException(effect.ToString());
            }
        }
    }

    void CloseCard(CardWindow card)
    {
        cards.Remove(card);
        card.Close();
    }

    void PlaceCards()
    {
        var (work, scale) = Displays.Primary();
        var frames = shell.Cards(work, (uint)cards.Count);
        foreach (var (card, frame) in cards.Zip(frames)) card.Place(frame, scale);
    }
}
