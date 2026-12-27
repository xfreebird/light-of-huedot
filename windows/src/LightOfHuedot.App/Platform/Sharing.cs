using Windows.ApplicationModel.DataTransfer;

namespace LightOfHuedot.App.Platform;

/// <summary>Hands a text to the Windows share sheet, or puts it on the clipboard.</summary>
internal static class Sharing
{
    private static string? _title;
    private static string? _text;
    private static readonly HashSet<nint> Hooked = [];

    /// <summary>Opens the share sheet for <paramref name="text"/>. False when Windows would not open it.</summary>
    public static bool Share(nint window, string title, string text)
    {
        try
        {
            _title = title;
            _text = text;
            if (Hooked.Add(window))
            {
                DataTransferManagerInterop.GetForWindow(window).DataRequested += (_, asked) =>
                {
                    if (_text is null) return;
                    asked.Request.Data.Properties.Title = _title ?? "";
                    asked.Request.Data.SetText(_text);
                };
            }
            if (!DataTransferManager.IsSupported()) return false;
            DataTransferManagerInterop.ShowShareUIForWindow(window);
            return true;
        }
        catch (Exception error)
        {
            AppLog.Write(error);
            return false;
        }
    }

    public static bool Copy(string text)
    {
        try
        {
            var package = new DataPackage();
            package.SetText(text);
            Clipboard.SetContent(package);
            Clipboard.Flush();
            return true;
        }
        catch (Exception error)
        {
            AppLog.Write(error);
            return false;
        }
    }

    /// <summary>The text on the clipboard, or null when it holds none.</summary>
    public static async Task<string?> Pasted()
    {
        try
        {
            var content = Clipboard.GetContent();
            return content.Contains(StandardDataFormats.Text) ? await content.GetTextAsync() : null;
        }
        catch (Exception)
        {
            return null;
        }
    }
}
