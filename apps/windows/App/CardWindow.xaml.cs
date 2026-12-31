using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using NotBoringScreenshot.Core;
using Windows.Graphics;

namespace NotBoringScreenshot;

public sealed partial class CardWindow : Window
{
    readonly App app;
    public string Id { get; }

    public CardWindow(App app, AppEffect.ShowCard card)
    {
        this.app = app;
        Id = card.Id;
        InitializeComponent();
        Title = card.Name;
        Picture.Source = new BitmapImage(new Uri(card.Thumbnail));
        var presenter = OverlappedPresenter.CreateForContextMenu();
        presenter.IsAlwaysOnTop = true;
        AppWindow.SetPresenter(presenter);
        AppWindow.IsShownInSwitchers = false;
        Native.MakeFloating(WinRT.Interop.WindowNative.GetWindowHandle(this));
    }

    public void Place(Frame frame, double scale)
    {
        AppWindow.MoveAndResize(new RectInt32(
            (int)(frame.X * scale), (int)(frame.Y * scale), (int)(frame.W * scale), (int)(frame.H * scale)));
        // Without taking the keyboard from the app in front.
        AppWindow.Show(false);
    }

    void PointerCame(object sender, PointerRoutedEventArgs e) => Controls.Opacity = 1;
    void PointerLeft(object sender, PointerRoutedEventArgs e) => Controls.Opacity = 0;
    void Copy(object sender, RoutedEventArgs e) => app.Act(Id, AppCardAction.Copy);
    void Save(object sender, RoutedEventArgs e) => app.Act(Id, AppCardAction.Save);
    void CloseCard(object sender, RoutedEventArgs e) => app.Act(Id, AppCardAction.Close);
}
