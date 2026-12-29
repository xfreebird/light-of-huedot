using System.Text;

namespace LightOfHuedot.Core;

/// <summary>
/// What a show keeps about its sound, next to its speed and brightness (spec/show-sound.md, section 1): the
/// name the file had, which is only for showing, and a volume from 0 to 1.
/// </summary>
/// <param name="CameWithApp">True for the sound a built-in show comes with (section 5); it has no file name to show.</param>
public sealed record ShowSound(string FileName, double Volume = 1.0, bool CameWithApp = false)
{
    public const double MinVolume = 0.0;
    public const double MaxVolume = 1.0;
}

/// <summary>
/// What plays a show's sound on this device. The app says which file is to be heard; fading in and out over
/// half a second, and looping without a gap where that can be done, is the player's business.
/// </summary>
public interface ISoundPlayer
{
    /// <summary>Whether this device can play the file at all.</summary>
    Task<bool> CanPlay(string path);

    /// <summary>
    /// Plays the file from its beginning, in a loop, in place of whatever was playing.
    /// <paramref name="failed"/> is called, on the app's thread, when it turns out that it cannot be played.
    /// </summary>
    void Start(string path, double volume, Action failed);

    void Pause();

    /// <summary>Carries on from where it was paused.</summary>
    void Resume();

    /// <summary>Acts at once.</summary>
    void SetVolume(double volume);

    /// <summary>
    /// Fades out and is silent. With <paramref name="atOnce"/> there is no fade, and the file is let go of
    /// before this returns, so that it can be replaced or deleted.
    /// </summary>
    void Stop(bool atOnce);
}

/// <summary>A device that plays nothing: every file is refused.</summary>
public sealed class NoSoundPlayer : ISoundPlayer
{
    public Task<bool> CanPlay(string path) => Task.FromResult(false);

    public void Start(string path, double volume, Action failed)
    {
    }

    public void Pause()
    {
    }

    public void Resume()
    {
    }

    public void SetVolume(double volume)
    {
    }

    public void Stop(bool atOnce)
    {
    }
}

/// <summary>
/// The copies of the audio files, kept beside the app's other data under each show's id. The app plays the
/// copy, so the original can be moved or deleted.
/// </summary>
/// <param name="folder">Where the copies are.</param>
/// <param name="inBackground">Whether a file is copied off the app's thread; tests copy in place.</param>
public sealed class SoundFiles(string folder, bool inBackground = true)
{
    /// <summary>A larger file is refused.</summary>
    public const long MaxBytes = 100L * 1024 * 1024;

    private const string IncomingMark = ".incoming";
    private const int MaxNameLength = 120;
    private const int MaxExtensionLength = 8;

    public enum Outcome
    {
        /// <summary>The copy is there, not yet kept: see <see cref="Keep"/> and <see cref="Discard"/>.</summary>
        Copied,
        TooLarge,
        Unreadable,
    }

    /// <summary>The kept copy of a show's sound, or null when there is none.</summary>
    public string? PathOf(string showId)
    {
        try
        {
            if (!Directory.Exists(folder)) return null;
            var name = FileName(showId);
            return Directory.EnumerateFiles(folder, name + "*")
                .Where(path => IsCopyOf(name, Path.GetFileName(path)))
                .OrderBy(path => path, StringComparer.Ordinal)
                .FirstOrDefault();
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    /// <summary>
    /// Copies a file the person picked in, beside the copy the show has now, which stays until
    /// <see cref="Keep"/>. The second value is where the new copy is.
    /// </summary>
    public async Task<(Outcome Outcome, string? Path)> CopyIn(string showId, string source)
    {
        (Outcome, string?) Copy()
        {
            string? target = null;
            try
            {
                var file = new FileInfo(source);
                if (!file.Exists) return (Outcome.Unreadable, null);
                if (file.Length > MaxBytes) return (Outcome.TooLarge, null);
                Directory.CreateDirectory(folder);
                target = Path.Combine(folder, FileName(showId) + IncomingMark + Extension(source));
                File.Copy(source, target, overwrite: true);
                // It may have grown while it was read.
                if (new FileInfo(target).Length > MaxBytes)
                {
                    File.Delete(target);
                    return (Outcome.TooLarge, null);
                }
                return (Outcome.Copied, target);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException)
            {
                if (target is not null) Discard(target);
                return (Outcome.Unreadable, null);
            }
        }

        return inBackground ? await Task.Run(Copy) : Copy();
    }

    /// <summary>
    /// Writes what was fetched for a show beside the copy the show has now, as <see cref="CopyIn"/> does with
    /// a picked file. Returns where it is, or null when it could not be written.
    /// </summary>
    public async Task<string?> TakeIn(string showId, byte[] bytes, string nameOnTheWebsite)
    {
        string? Write()
        {
            string? target = null;
            try
            {
                Directory.CreateDirectory(folder);
                target = Path.Combine(folder, FileName(showId) + IncomingMark + Extension(nameOnTheWebsite));
                File.WriteAllBytes(target, bytes);
                return target;
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException)
            {
                if (target is not null) Discard(target);
                return null;
            }
        }

        return inBackground ? await Task.Run(Write) : Write();
    }

    /// <summary>The new copy becomes the show's sound, in place of the one it had. Returns where it is now.</summary>
    public string? Keep(string showId, string incoming)
    {
        try
        {
            var name = FileName(showId);
            foreach (var old in Directory.EnumerateFiles(folder, name + "*").ToList())
            {
                if (IsCopyOf(name, Path.GetFileName(old))) File.Delete(old);
            }
            var kept = Path.Combine(folder, name + Path.GetExtension(incoming));
            File.Move(incoming, kept, overwrite: true);
            return kept;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Discard(incoming);
            return null;
        }
    }

    /// <summary>The new copy is not wanted after all.</summary>
    public void Discard(string incoming)
    {
        try
        {
            File.Delete(incoming);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            // It is cleared away at the next start.
        }
    }

    /// <summary>Deletes the copy a show has, if it has one.</summary>
    public void Delete(string showId)
    {
        try
        {
            if (!Directory.Exists(folder)) return;
            var name = FileName(showId);
            foreach (var path in Directory.EnumerateFiles(folder, name + "*").ToList())
            {
                var file = Path.GetFileName(path);
                if (IsCopyOf(name, file) || file.StartsWith(name + IncomingMark, StringComparison.Ordinal)) File.Delete(path);
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            // The show has no sound any more all the same; the file is only space.
        }
    }

    /// <summary>Deletes what a copy that was never finished has left behind.</summary>
    public void ClearLeftovers()
    {
        try
        {
            if (!Directory.Exists(folder)) return;
            foreach (var path in Directory.EnumerateFiles(folder, "*" + IncomingMark + "*").ToList()) File.Delete(path);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            // Next time.
        }
    }

    /// <summary>
    /// The name a show's copy has, without its extension: the show's id, with everything but small letters,
    /// digits, "-" and "_" written as its bytes. A point never stays, so what follows the name is told apart.
    /// </summary>
    public static string FileName(string showId)
    {
        var name = new StringBuilder();
        foreach (var value in Encoding.UTF8.GetBytes(showId))
        {
            var letter = (char)value;
            if (letter is >= 'a' and <= 'z' or >= '0' and <= '9' or '-' or '_') name.Append(letter);
            else name.Append('%').Append(value.ToString("X2"));
            if (name.Length >= MaxNameLength) break;
        }
        return name.Length == 0 ? "%" : name.ToString();
    }

    private static bool IsCopyOf(string name, string file) =>
        file == name || (file.StartsWith(name + ".", StringComparison.Ordinal) && !file.StartsWith(name + IncomingMark, StringComparison.Ordinal));

    /// <summary>The file's extension as the platform needs it to know what it is playing: short, plain, small letters.</summary>
    private static string Extension(string source)
    {
        var extension = Path.GetExtension(source).ToLowerInvariant();
        if (extension.Length < 2 || extension.Length > MaxExtensionLength + 1) return "";
        return extension.Skip(1).All(letter => letter is >= 'a' and <= 'z' or >= '0' and <= '9') ? extension : "";
    }
}
