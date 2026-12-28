namespace LightOfHuedot.Core;

/// <summary>The part of the model that knows the sounds of the shows (spec/show-sound.md, sections 1 to 3).</summary>
public sealed partial class AppModel
{
    private readonly SoundFiles? _soundFiles;
    private readonly ISoundPlayer _soundPlayer;
    private readonly Dictionary<string, ShowSound> _sounds = new(StringComparer.Ordinal);

    /// <summary>The shows whose copy turned out not to play: they play silently and say that the sound is missing.</summary>
    private readonly HashSet<string> _brokenSounds = new(StringComparer.Ordinal);

    /// <summary>The show whose sound is heard: the one started last among the playing ones that have a sound.</summary>
    private PlaceSession? _heard;
    private bool _heardPaused;
    private bool _addingSound;

    /// <summary>What a show keeps about its sound, or null when it has none.</summary>
    public ShowSound? SoundOf(string showId) => _sounds.GetValueOrDefault(showId);

    /// <summary>Whether a show can have a sound here. Live Sound never has one: it listens, and would hear itself.</summary>
    public bool CanHaveSound(string showId) => _soundFiles is not null && ShowFor(showId) is { Listens: false };

    /// <summary>The show has a sound that cannot be played any more: its copy is gone or damaged.</summary>
    public bool SoundMissing(string showId) =>
        _sounds.ContainsKey(showId) && (_brokenSounds.Contains(showId) || _soundFiles?.PathOf(showId) is null);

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
        }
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

    /// <summary>Takes a show's sound away and deletes the copy.</summary>
    public void RemoveSound(string showId)
    {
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
        _sounds[showId] = next;
        if (_heard?.Config.Id == showId) _soundPlayer.SetVolume(next.Volume);
        Touch();
    }

    /// <summary>Remembers the volume for next time; called when the slider is let go.</summary>
    public void SaveSoundVolume(string showId)
    {
        if (SoundOf(showId) is { } sound) _storage.SaveSound(showId, sound);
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
            .Where(session => !session.Carried && !session.Config.Listens && _sounds.ContainsKey(session.Config.Id) && !SoundMissing(session.Config.Id))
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
                _soundPlayer.Start(_soundFiles!.PathOf(id)!, _sounds[id].Volume, () => SoundFailed(wanted));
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
