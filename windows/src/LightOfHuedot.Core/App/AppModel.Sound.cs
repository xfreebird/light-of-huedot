namespace LightOfHuedot.Core;

/// <summary>
/// The part of the model that knows the sounds of the shows: a file of the person's own (spec/show-sound.md,
/// sections 1 to 3), the sound a built-in show comes with and the two ways to silence (section 5), and the
/// sound a community show brings in its link (spec/community-sound.md, section 4).
/// </summary>
public sealed partial class AppModel
{
    private readonly SoundFiles? _soundFiles;
    private readonly ISoundPlayer _soundPlayer;
    private readonly ISoundFetcher? _soundFetcher;

    /// <summary>The files of the person's own, by show.</summary>
    private readonly Dictionary<string, ShowSound> _sounds = new(StringComparer.Ordinal);

    /// <summary>Where the sound each built-in show came with is, by show.</summary>
    private readonly IReadOnlyDictionary<string, string> _builtInSounds;

    /// <summary>How loud the sound that came with the app is for a show; 1 where nothing is kept.</summary>
    private readonly Dictionary<string, double> _builtInVolumes = new(StringComparer.Ordinal);

    /// <summary>The built-in shows whose sound is switched off.</summary>
    private readonly HashSet<string> _soundOff = new(StringComparer.Ordinal);

    /// <summary>The sounds of community shows that are wanted and not there yet: on the way, or failed.</summary>
    private readonly Dictionary<string, CommunitySound> _soundOffers = new(StringComparer.Ordinal);
    private readonly HashSet<string> _fetchingSounds = new(StringComparer.Ordinal);
    private bool _playSounds = true;
    private CommunitySound? _pendingImportSound;

    /// <summary>The shows whose copy turned out not to play: they play silently and say that the sound is missing.</summary>
    private readonly HashSet<string> _brokenSounds = new(StringComparer.Ordinal);

    /// <summary>The show whose sound is heard: the one started last among the playing ones that have a sound.</summary>
    private PlaceSession? _heard;
    private bool _heardPaused;
    private bool _addingSound;

    /// <summary>
    /// What a show keeps about its sound, or null when it has none: the file the person picked, or else the
    /// sound a built-in show came with. A sound that is switched off is still the show's sound.
    /// </summary>
    public ShowSound? SoundOf(string showId) =>
        _sounds.GetValueOrDefault(showId) ??
        (_builtInSounds.ContainsKey(showId) ? new ShowSound("", _builtInVolumes.GetValueOrDefault(showId, ShowSound.MaxVolume), CameWithApp: true) : null);

    /// <summary>Whether a show came with a sound: every built-in show but Live Sound.</summary>
    public bool ComesWithSound(string showId) => _soundFiles is not null && _builtInSounds.ContainsKey(showId);

    /// <summary>Whether a built-in show's sound is switched on. It is, until the person switches it off.</summary>
    public bool SoundOn(string showId) => !_soundOff.Contains(showId);

    /// <summary>"Play sounds with shows": off, no show makes a sound, and every show keeps the one it has.</summary>
    public bool PlaySounds => _playSounds;

    /// <summary>
    /// Whether a show's sound would really be heard when the show plays: it has one that can be played, it is
    /// not switched off, sounds are not switched off for the whole app, and its volume is above 0. Only such
    /// a sound counts wherever a show with a sound is treated differently (section 5).
    /// </summary>
    public bool SoundHeard(string showId) =>
        Sounds(showId) && SoundOf(showId) is { Volume: > ShowSound.MinVolume };

    /// <summary>Whether a show's sound is to be played with it, however loud.</summary>
    private bool Sounds(string showId) =>
        _playSounds && SoundOn(showId) && SoundOf(showId) is not null && !SoundMissing(showId) && ShowFor(showId) is { Listens: false };

    /// <summary>The file a show's sound is played from: the person's copy, or else the one that came with the app.</summary>
    private string? SoundPath(string showId) =>
        _sounds.ContainsKey(showId) ? _soundFiles?.PathOf(showId) : _builtInSounds.GetValueOrDefault(showId);

    /// <summary>The sound the link of the offered show names beside it, or null (spec/community-sound.md, section 3).</summary>
    public CommunitySound? PendingImportSound { get => _pendingImportSound; private set => Set(ref _pendingImportSound, value); }

    /// <summary>True while the sound a community show came with is being fetched from the website.</summary>
    public bool FetchingSound(string showId) => _fetchingSounds.Contains(showId);

    /// <summary>The sound a community show came with could not be fetched: its screen offers to try again or to leave it.</summary>
    public bool SoundFetchFailed(string showId) => _soundOffers.ContainsKey(showId) && !_fetchingSounds.Contains(showId);

    /// <summary>Whether a show can have a sound here. Live Sound never has one: it listens, and would hear itself.</summary>
    public bool CanHaveSound(string showId) => _soundFiles is not null && ShowFor(showId) is { Listens: false };

    /// <summary>The show has a sound that cannot be played any more: its copy is gone or damaged.</summary>
    public bool SoundMissing(string showId) =>
        _sounds.ContainsKey(showId)
            ? _brokenSounds.Contains(showId) || _soundFiles?.PathOf(showId) is null
            : _builtInSounds.ContainsKey(showId) && _brokenSounds.Contains(showId);

    /// <summary>True while a picked file is being copied in and tried.</summary>
    public bool AddingSound { get => _addingSound; private set => Set(ref _addingSound, value); }

    /// <summary>The place whose show's sound is heard now, as its key, or null when no sound plays.</summary>
    public string? HeardPlace => _heard?.Place.Key;

    private void ReadSounds()
    {
        _soundFiles?.ClearLeftovers();
        foreach (var id in ShowCatalog.All.Select(show => show.Id).Concat(_customShows.Select(show => show.Id)))
        {
            if (_storage.LoadSound(id) is { } sound) _sounds[id] = sound;
            else if (_builtInSounds.ContainsKey(id) && _storage.LoadSoundVolume(id) is { } volume) _builtInVolumes[id] = volume;
            if (_builtInSounds.ContainsKey(id) && _storage.SoundOff(id)) _soundOff.Add(id);
        }
        _playSounds = _storage.PlaySounds;
        // A fetch that the app's end cut short is one that failed: the show's screen offers it again.
        foreach (var (id, sound) in _storage.LoadSoundOffers())
        {
            if (_soundFiles is not null && _customShows.Any(show => show.Id == id) && !_sounds.ContainsKey(id)) _soundOffers[id] = sound;
        }
    }

    /// <summary>Switches "Play sounds with shows". Every show's sound is left as it is for when it is on again.</summary>
    public void UpdatePlaySounds(bool on)
    {
        if (_playSounds == on) return;
        _playSounds = on;
        _storage.PlaySounds = on;
        SettleSound();
        Touch();
    }

    /// <summary>Switches a built-in show's sound off, or on again. The sound stays the show's either way.</summary>
    public void SetSoundOn(string showId, bool on)
    {
        if (!ComesWithSound(showId) || SoundOn(showId) == on) return;
        if (on) _soundOff.Remove(showId);
        else _soundOff.Add(showId);
        _storage.SetSoundOff(showId, !on);
        SettleSound();
        Touch();
    }

    /// <summary>
    /// Gives a built-in show the sound that came with the app again, in place of the file the person picked,
    /// and deletes their copy. It plays at volume 1, as it came.
    /// </summary>
    public void BackToBuiltInSound(string showId)
    {
        if (!ComesWithSound(showId) || !_sounds.Remove(showId)) return;
        _brokenSounds.Remove(showId);
        _builtInVolumes.Remove(showId);
        Unhear(showId);
        _soundFiles?.Delete(showId);
        _storage.SaveSound(showId, null);
        SettleSound();
        Touch();
    }

    /// <summary>
    /// Fetches the sound a community show came with from the website, checks it and makes it the show's sound
    /// (spec/community-sound.md, section 4). The show can be played meanwhile; when the sound arrives it is as
    /// if it had just been added. If the fetch or a check fails the show stays without a sound, and
    /// <see cref="SoundFetchFailed"/> says so until <see cref="FetchSoundAgain"/> or <see cref="LeaveSound"/>.
    /// </summary>
    private async Task FetchSound(string showId, CommunitySound sound)
    {
        if (_soundFiles is not { } files || _soundFetcher is not { } fetcher || !_fetchingSounds.Add(showId)) return;
        _soundOffers[showId] = sound;
        _storage.SaveSoundOffers(_soundOffers);
        Touch();
        var kept = false;
        try
        {
            // The address is the app's own; nothing but the file's name comes from the link.
            var bytes = await fetcher.Fetch(sound.Address, sound.Size);
            if (!sound.Is(bytes) || !StillWanted(showId, sound)) return;
            if (await files.TakeIn(showId, bytes, sound.File) is not { } incoming) return;
            if (!await _soundPlayer.CanPlay(incoming) || !StillWanted(showId, sound))
            {
                files.Discard(incoming);
                return;
            }
            Unhear(showId);
            if (files.Keep(showId, incoming) is null) return;
            var added = new ShowSound(sound.File, ShowSound.MaxVolume);
            _sounds[showId] = added;
            _brokenSounds.Remove(showId);
            _storage.SaveSound(showId, added);
            kept = true;
        }
        catch (SoundFetchRefused)
        {
            // Whatever the reason, the show's screen says one thing: the sound could not be fetched.
        }
        finally
        {
            _fetchingSounds.Remove(showId);
            if (kept || !_customShows.Any(show => show.Id == showId))
            {
                if (_soundOffers.GetValueOrDefault(showId) == sound) _soundOffers.Remove(showId);
                _storage.SaveSoundOffers(_soundOffers);
            }
            SettleSound();
            Touch();
        }
    }

    /// <summary>The show is still there and still waits for this very sound: the person has not left it or picked a file meanwhile.</summary>
    private bool StillWanted(string showId, CommunitySound sound) =>
        _soundOffers.GetValueOrDefault(showId) == sound && CanHaveSound(showId);

    /// <summary>"Try again": fetches the sound of a community show once more.</summary>
    public Task FetchSoundAgain(string showId) =>
        SoundFetchFailed(showId) ? FetchSound(showId, _soundOffers[showId]) : Task.CompletedTask;

    /// <summary>"Leave it": the person does not want the sound after all. The show stays, without a sound.</summary>
    public void LeaveSound(string showId)
    {
        if (!_soundOffers.Remove(showId)) return;
        _storage.SaveSoundOffers(_soundOffers);
        Touch();
    }

    /// <summary>The size of a file as Windows writes sizes: 403 KB, 1.2 MB.</summary>
    public static string SizeText(long bytes)
    {
        var kilobytes = Math.Max(1, (long)Math.Ceiling(bytes / 1024.0));
        return kilobytes < 1024
            ? kilobytes.ToString("N0", System.Globalization.CultureInfo.CurrentCulture) + " KB"
            : (bytes / (1024.0 * 1024.0)).ToString("0.#", System.Globalization.CultureInfo.CurrentCulture) + " MB";
    }

    /// <summary>
    /// Gives a show the audio file at <paramref name="sourcePath"/> as its sound, in place of the one it has:
    /// the file is copied in, and the copy is what plays. Returns null when that is done, or the message that
    /// says why the file was refused; then nothing has changed.
    /// </summary>
    public async Task<string?> AddSound(string showId, string sourcePath)
    {
        if (_soundFiles is not { } files || !CanHaveSound(showId) || AddingSound) return L10n.ShowSoundUnplayable;
        AddingSound = true;
        try
        {
            var (outcome, incoming) = await files.CopyIn(showId, sourcePath);
            if (outcome == SoundFiles.Outcome.TooLarge) return L10n.ShowSoundTooLarge;
            if (outcome != SoundFiles.Outcome.Copied || incoming is null) return L10n.ShowSoundUnplayable;
            if (!await _soundPlayer.CanPlay(incoming) || !CanHaveSound(showId))
            {
                files.Discard(incoming);
                return L10n.ShowSoundUnplayable;
            }
            // The copy that plays now is let go before it is replaced.
            Unhear(showId);
            if (files.Keep(showId, incoming) is null)
            {
                SettleSound();
                return L10n.ShowSoundUnplayable;
            }
            var sound = new ShowSound(Path.GetFileName(sourcePath), SoundOf(showId)?.Volume ?? ShowSound.MaxVolume);
            _sounds[showId] = sound;
            _brokenSounds.Remove(showId);
            _builtInVolumes.Remove(showId);
            // A file of the person's own ends the wait for the one the show came with.
            if (_soundOffers.Remove(showId)) _storage.SaveSoundOffers(_soundOffers);
            _storage.SaveSound(showId, sound);
            SettleSound();
            Touch();
            return null;
        }
        finally
        {
            AddingSound = false;
        }
    }

    /// <summary>
    /// Takes a show's sound away and deletes the copy. A built-in show then has the sound that came with the
    /// app again: that one is never taken away, only switched off.
    /// </summary>
    public void RemoveSound(string showId)
    {
        if (_soundOffers.Remove(showId)) _storage.SaveSoundOffers(_soundOffers);
        if (!_sounds.Remove(showId)) return;
        _brokenSounds.Remove(showId);
        Unhear(showId);
        _soundFiles?.Delete(showId);
        _storage.SaveSound(showId, null);
        SettleSound();
        Touch();
    }

    /// <summary>Changes how loud a show's sound is, from 0 to 1. It acts at once.</summary>
    public void SetSoundVolume(string showId, double volume)
    {
        if (SoundOf(showId) is not { } sound) return;
        var next = sound with { Volume = Math.Clamp(volume, ShowSound.MinVolume, ShowSound.MaxVolume) };
        if (next.CameWithApp) _builtInVolumes[showId] = next.Volume;
        else _sounds[showId] = next;
        if (_heard?.Config.Id == showId) _soundPlayer.SetVolume(next.Volume);
        Touch();
    }

    /// <summary>Remembers the volume for next time; called when the slider is let go.</summary>
    public void SaveSoundVolume(string showId)
    {
        if (SoundOf(showId) is not { } sound) return;
        if (sound.CameWithApp) _storage.SaveSoundVolume(showId, sound.Volume < ShowSound.MaxVolume ? sound.Volume : null);
        else _storage.SaveSound(showId, sound);
    }

    /// <summary>The copy of this show's sound is about to change: if it is the one heard, the player lets go of it now.</summary>
    private void Unhear(string showId)
    {
        if (_heard?.Config.Id != showId) return;
        _heard = null;
        _soundPlayer.Stop(atOnce: true);
    }

    /// <summary>
    /// Brings what is heard into line with what plays. One sound at a time: that of the show started last
    /// among those that have one. When that show stops, the sound of the one started before it comes back,
    /// from its beginning.
    /// </summary>
    private void SettleSound()
    {
        var wanted = _playing.Sessions
            .Where(session => !session.Carried && Sounds(session.Config.Id) && SoundPath(session.Config.Id) is not null)
            .MaxBy(session => session.Order);
        if (!ReferenceEquals(wanted, _heard))
        {
            _heard = wanted;
            _heardPaused = false;
            if (wanted is null)
            {
                _soundPlayer.Stop(atOnce: false);
            }
            else
            {
                var id = wanted.Config.Id;
                _soundPlayer.Start(SoundPath(id)!, SoundOf(id)!.Volume, () => SoundFailed(wanted));
            }
            Touch();
        }
        if (_heard is { } heard && heard.Engine.IsPaused != _heardPaused)
        {
            _heardPaused = heard.Engine.IsPaused;
            if (_heardPaused) _soundPlayer.Pause();
            else _soundPlayer.Resume();
        }
    }

    /// <summary>The copy could not be played after all: the show plays on without it.</summary>
    private void SoundFailed(PlaceSession session)
    {
        _brokenSounds.Add(session.Config.Id);
        if (ReferenceEquals(_heard, session))
        {
            _heard = null;
            _soundPlayer.Stop(atOnce: true);
        }
        SettleSound();
        Touch();
    }
}
