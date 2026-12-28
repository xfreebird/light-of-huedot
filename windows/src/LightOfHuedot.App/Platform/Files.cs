namespace LightOfHuedot.App.Platform;

/// <summary>The file dialog of Windows.</summary>
internal static class Files
{
    /// <summary>Asks for one audio file. Null when none was chosen, or when what was chosen is not a file on a disk.</summary>
    public static async Task<string?> PickSound(nint window)
    {
        try
        {
            var picker = new Windows.Storage.Pickers.FileOpenPicker
            {
                SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.MusicLibrary,
                ViewMode = Windows.Storage.Pickers.PickerViewMode.List,
            };
            foreach (var kind in MediaSoundPlayer.Picked) picker.FileTypeFilter.Add(kind);
            // A desktop app says which window the dialog belongs to.
            WinRT.Interop.InitializeWithWindow.Initialize(picker, window);
            var file = await picker.PickSingleFileAsync();
            return string.IsNullOrEmpty(file?.Path) ? null : file.Path;
        }
        catch (Exception error)
        {
            AppLog.Write(error);
            return null;
        }
    }
}
