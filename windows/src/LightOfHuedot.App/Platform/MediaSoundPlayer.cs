using LightOfHuedot.Core;
using Windows.Media.Core;
using Windows.Media.Playback;

namespace LightOfHuedot.App.Platform;

/// <summary>
/// Plays a show's sound (spec/show-sound.md, sections 2 and 3): in a loop, on the default output of Windows,
/// fading in and out over half a second. The volume mixer of Windows has it under the app's name. Windows has
/// no button for choosing other speakers that an app could show, so there is none: the output is chosen in
/// the sound settings of Windows, for the whole computer or for this app.
/// </summary>
internal sealed class MediaSoundPlayer(IScheduler scheduler) : ISoundPlayer
{
    private const double FadeMs = 500;
    private const double PauseFadeMs = 150;
    private const int StepMs = 25;

    private readonly List<Voice> _leaving = [];
    private Voice? _voice;
    private double _volume = 1.0;

    /// <summary>One file being played. It is read through a stream of the app's own, so that the file is let go of the moment the app says so.</summary>
    private sealed class Voice(MediaPlayer player, MediaSource source, FileStream file)
    {
        public MediaPlayer Player { get; } = player;

        /// <summary>From 0 to 1: how far it has faded in.</summary>
        public double Gain { get; set; }

        public IDisposable? Fade { get; set; }

        public bool Gone { get; private set; }

        public void LetGo()
        {
            if (Gone) return;
            Gone = true;
            Fade?.Dispose();
            try
            {
                Player.Pause();
                Player.Source = null;
                Player.Dispose();
                source.Dispose();
            }
            catch (Exception error)
            {
                AppLog.Write(error);
            }
            file.Dispose();
        }
    }

    public async Task<bool> CanPlay(string path)
    {
        try
        {
            using var file = Open(path);
            using var source = MediaSource.CreateFromStream(file.AsRandomAccessStream(), MimeOf(path));
            // Windows reads the beginning of the file and says whether it has a decoder for it.
            await source.OpenAsync();
            return source.Duration is { } length && length > TimeSpan.Zero;
        }
        catch (Exception)
        {
            return false;
        }
    }

    public void Start(string path, double volume, Action failed)
    {
        Leave(_voice);
        _voice = null;
        _volume = Math.Clamp(volume, 0.0, 1.0);
        Voice voice;
        try
        {
            var file = Open(path);
            var source = MediaSource.CreateFromStream(file.AsRandomAccessStream(), MimeOf(path));
            var player = new MediaPlayer
            {
                AudioCategory = MediaPlayerAudioCategory.Media,
                IsLoopingEnabled = true,
                AutoPlay = false,
                Volume = 0.0,
            };
            // The show is paused and stopped in the app. The media keys and the media overlay of Windows would
            // pause the sound alone and leave the lights running, so the sound is kept out of them.
            player.CommandManager.IsEnabled = false;
            voice = new Voice(player, source, file);
            player.MediaFailed += (_, failure) =>
            {
                var kind = failure.Error;
                var code = failure.ExtendedErrorCode?.HResult ?? 0;
                scheduler.Post(() =>
                {
                    AppLog.Write($"sound: {kind} 0x{code:X8}");
                    if (!ReferenceEquals(_voice, voice)) return;
                    _voice = null;
                    voice.LetGo();
                    // A computer with nothing to play on is silent, and nothing is wrong with the file: the
                    // show's screen must not say that its sound is missing.
                    if (!NoOutput(code)) failed();
                });
            };
            player.Source = source;
            player.Play();
        }
        catch (Exception error)
        {
            AppLog.Write(error);
            scheduler.Post(failed);
            return;
        }
        _voice = voice;
        FadeTo(voice, 1.0, FadeMs, null);
    }

    public void Pause()
    {
        if (_voice is not { } voice) return;
        FadeTo(voice, 0.0, PauseFadeMs, () => Try(voice.Player.Pause));
    }

    public void Resume()
    {
        if (_voice is not { } voice) return;
        Try(voice.Player.Play);
        FadeTo(voice, 1.0, PauseFadeMs, null);
    }

    public void SetVolume(double volume)
    {
        _volume = Math.Clamp(volume, 0.0, 1.0);
        if (_voice is { } voice) Apply(voice);
    }

    public void Stop(bool atOnce)
    {
        var voice = _voice;
        _voice = null;
        if (!atOnce)
        {
            Leave(voice);
            return;
        }
        voice?.LetGo();
        // The ones that are still fading out may be reading the very file that is about to be replaced.
        foreach (var leaving in _leaving.ToList()) leaving.LetGo();
        _leaving.Clear();
    }

    /// <summary>Fades a voice out and lets go of it.</summary>
    private void Leave(Voice? voice)
    {
        if (voice is null || voice.Gone) return;
        _leaving.Add(voice);
        FadeTo(voice, 0.0, FadeMs, () =>
        {
            _leaving.Remove(voice);
            voice.LetGo();
        });
    }

    private void FadeTo(Voice voice, double target, double overMs, Action? then)
    {
        voice.Fade?.Dispose();
        var from = voice.Gain;
        var steps = Math.Max(1, (int)Math.Ceiling(overMs * Math.Abs(target - from) / StepMs));
        var step = 0;

        void Next()
        {
            if (voice.Gone) return;
            step += 1;
            voice.Gain = step >= steps ? target : from + (target - from) * step / steps;
            Apply(voice);
            if (step >= steps)
            {
                voice.Fade = null;
                then?.Invoke();
                return;
            }
            voice.Fade = scheduler.After(StepMs, Next);
        }

        if (Math.Abs(target - from) < 0.001)
        {
            voice.Fade = null;
            then?.Invoke();
            return;
        }
        voice.Fade = scheduler.After(StepMs, Next);
    }

    private void Apply(Voice voice) => Try(() => voice.Player.Volume = Math.Clamp(voice.Gain * _volume, 0.0, 1.0));

    private static void Try(Action action)
    {
        try
        {
            action();
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
    }

    /// <summary>Whether Windows said that there is no output to play on, as opposed to a file it cannot play.</summary>
    private static bool NoOutput(int code) => unchecked((uint)code) is
        0xC00D36FA      // MF_E_NO_AUDIO_PLAYBACK_DEVICE
        or 0xC00D36FB   // MF_E_AUDIO_PLAYBACK_DEVICE_INVALIDATED
        or 0xC00D36FC   // MF_E_AUDIO_SERVICE_NOT_RUNNING
        or 0x88890004   // AUDCLNT_E_DEVICE_INVALIDATED
        or 0x88890010   // AUDCLNT_E_SERVICE_NOT_RUNNING
        or 0x80070490;  // no such element: there is no default output

    private static FileStream Open(string path) =>
        new(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete, 64 * 1024, FileOptions.Asynchronous);

    /// <summary>What kind of file Windows is told this is. Told nothing, it looks at the bytes itself.</summary>
    private static string MimeOf(string path) => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".mp3" => "audio/mpeg",
        ".m4a" or ".mp4" or ".m4b" => "audio/mp4",
        ".aac" => "audio/aac",
        ".wav" or ".wave" => "audio/wav",
        ".flac" => "audio/flac",
        ".wma" => "audio/x-ms-wma",
        ".ogg" or ".oga" or ".opus" => "audio/ogg",
        _ => "",
    };

    /// <summary>The kinds of file offered when a sound is picked. Whether one plays here is found out by trying.</summary>
    public static readonly IReadOnlyList<string> Picked = [".mp3", ".m4a", ".aac", ".wav", ".flac", ".wma", ".ogg", ".opus", ".mp4"];
}
