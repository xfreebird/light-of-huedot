using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// Where the user builds a show of their own: a row of steps along a timeline, and for the chosen step how
/// long it lasts, how slowly the lights glide into it, and which colours they take. The dots at the top show
/// the chosen step, or the whole show when Preview is pressed. Nothing reaches the lights from here.
/// </summary>
internal sealed class EditorScreen : IScreen
{
    /// <summary>The lengths a step can have, in seconds; the slider moves from one to the next.</summary>
    private static readonly double[] StepLengthsSeconds = [0.3, 0.5, 0.75, 1, 1.5, 2, 3, 4, 5, 6, 8, 10, 15, 20, 30, 45, 60];

    private const int FadeParts = 20;
    private const double TwoPaneWidth = 980;
    private const double PaneMargin = 24;

    private sealed record Swatch(string Name, double Hue, double Saturation);

    private static IReadOnlyList<Swatch> Swatches =>
    [
        new(L10n.ColourWarmWhite, 0.09, 0.25),
        new(L10n.ColourAmber, 0.09, 0.8),
        new(L10n.ColourOrange, 0.06, 1.0),
        new(L10n.ColourRed, 0.0, 1.0),
        new(L10n.ColourRose, 0.95, 0.6),
        new(L10n.ColourMagenta, 0.86, 0.9),
        new(L10n.ColourViolet, 0.75, 0.75),
        new(L10n.ColourBlue, 0.63, 0.9),
        new(L10n.ColourCyan, 0.52, 0.8),
        new(L10n.ColourTeal, 0.46, 0.8),
        new(L10n.ColourGreen, 0.36, 0.85),
        new(L10n.ColourLime, 0.22, 0.8),
    ];

    private readonly AppUi _ui;
    private readonly Grid _page = new();
    private readonly Grid _panes = new() { ColumnSpacing = 24, RowSpacing = 18 };
    private readonly StackPanel _showPart;
    private readonly StackPanel _stepPart;
    private readonly Button _save;
    private readonly TextBox _name;
    private readonly DotStage _stage = new(padding: 16, radius: 24) { Height = 220 };
    private readonly TextBlock _caption;
    private readonly Button _previewButton;
    private readonly StackPanel _timeline = Keys.Arrows(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 }, oneStop: true);
    private readonly TextBlock _loop;
    private readonly Button _duplicate;
    private readonly Button _earlier;
    private readonly Button _later;
    private readonly Button _remove;
    private readonly Slider _length;
    private readonly TextBlock _lengthValue;
    private readonly Slider _fade;
    private readonly TextBlock _fadeValue;
    private readonly TextBlock _tooFast;
    private readonly StackPanel _chips = Keys.Arrows(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 }, oneStop: true);
    private string _timelineLooks = "";
    private string _chipsLooks = "";
    private readonly Button _addColour;
    private readonly Button _removeColour;
    private readonly TextBlock _coloursNote;
    private readonly TextBlock _colourTitle;
    private readonly Button _off;
    private readonly Slider _hue;
    private readonly Slider _strength;
    private readonly TextBlock _strengthValue;
    private readonly LinearGradientBrush _strengthLegend = Legend();
    private readonly Slider _light;
    private readonly TextBlock _lightValue;
    private readonly LinearGradientBrush _lightLegend = Legend();

    private int _stepIndex;
    private int _colourIndex;
    private bool _previewing;
    private ShowEngine? _engine;
    private CustomShow? _shown;
    private int _shownStep = -1;
    private int _shownColour = -1;
    private int _shownPlaying = -2;
    private bool _wide;
    private bool _laidOut;
    private bool _rendering;

    public EditorScreen(AppUi ui)
    {
        _ui = ui;
        var model = ui.Model;

        _save = Look.Primary(L10n.CommonSave, model.SaveDraft, Glyph.Save);
        var share = Look.Symbol(Glyph.Share, L10n.ShareAction, () => ui.Share(model.ShareTextForDraft()));
        var bar = Look.TopBar(model.EditorIsNew ? L10n.HomeNewShow : L10n.EditorEditShow, Close, share, _save);

        // The name, the dots and the timeline: what the show is.
        _name = Look.Field(model.EditorDraft?.Name ?? "", L10n.CommonName, CustomShow.MaxNameLength, text =>
        {
            if (!_rendering && Draft is { } draft) Edit(draft with { Name = text });
        });
        _name.Header = L10n.CommonName;

        _caption = Look.Text("", 13, Rgb.White, bold: true, wrap: false);
        var captionPill = new Border
        {
            Child = _caption,
            Background = Look.Brush(Rgb.White, 0.12),
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(12, 4, 12, 5),
            Margin = new Thickness(12),
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Top,
            IsHitTestVisible = false,
        };
        _previewButton = Look.Tonal(L10n.CommonPreview, () =>
        {
            _previewing = !_previewing;
            Render(force: true);
        }, Glyph.Play, height: 36);
        _previewButton.HorizontalAlignment = HorizontalAlignment.Right;
        _previewButton.VerticalAlignment = VerticalAlignment.Bottom;
        _previewButton.Margin = new Thickness(12);
        // The stage is dark in both appearances, so what sits on it is coloured for the dark.
        Look.Tint(_previewButton, ThemePalette.Dark.SurfaceHigh, ThemePalette.Dark.Text);
        var stage = new Grid();
        stage.Children.Add(_stage);
        stage.Children.Add(captionPill);
        stage.Children.Add(_previewButton);

        _loop = Look.Text("", 13, Look.Dim(), wrap: false);
        var timeline = new ScrollViewer
        {
            Content = _timeline,
            HorizontalScrollMode = ScrollMode.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollMode = ScrollMode.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Padding = new Thickness(0, 0, 0, 14),
        };

        _duplicate = StepAction(Glyph.Copy, L10n.EditorDuplicate, () =>
        {
            if (Draft is not { } draft || draft.Steps.Count >= CustomShow.MaxSteps) return;
            var at = SelectedStep(draft);
            _stepIndex = at + 1;
            Edit(draft.DuplicatingStep(at));
        });
        _earlier = StepAction(Glyph.Earlier, L10n.EditorMoveEarlier, () => Move(-1));
        _later = StepAction(Glyph.Later, L10n.EditorMoveLater, () => Move(1));
        _remove = StepAction(Glyph.Delete, L10n.CommonDelete, () =>
        {
            if (Draft is not { } draft || draft.Steps.Count <= 1) return;
            var at = SelectedStep(draft);
            _stepIndex = Math.Max(0, Math.Min(at, draft.Steps.Count - 2));
            Edit(draft.RemovingStep(at));
        });
        var actions = Look.Row(8, _duplicate, _earlier, _later, _remove);

        _showPart = Look.Column(14, _name, stage, timeline, Look.Split(_loop, null), actions);

        // The chosen step's timing and colours: what is being changed.
        _lengthValue = Look.Text("", 14, Look.Dim(Look.Palette.Surface), wrap: false);
        _length = Look.Slide(0, StepLengthsSeconds.Length - 1, 0, 1, L10n.EditorLength, position =>
        {
            if (_rendering || Draft is not { } draft) return;
            var step = draft.Steps[SelectedStep(draft)];
            var share = step.DurationMs > 0.0 ? Math.Clamp(step.FadeMs / step.DurationMs, 0.0, 1.0) : 0.0;
            var durationMs = StepLengthsSeconds[Math.Clamp(Numbers.RoundToInt(position), 0, StepLengthsSeconds.Length - 1)] * 1_000.0;
            // The fade keeps its share of the step, so a longer step also glides for longer.
            EditStep(step with { DurationMs = durationMs, FadeMs = share * durationMs });
        });
        _fadeValue = Look.Text("", 14, Look.Dim(Look.Palette.Surface), wrap: false);
        _fade = Look.Slide(0, FadeParts, 0, 1, L10n.EditorFade, position =>
        {
            if (_rendering || Draft is not { } draft) return;
            var step = draft.Steps[SelectedStep(draft)];
            var parts = Math.Clamp(Numbers.RoundToInt(position), 0, FadeParts);
            EditStep(step with { FadeMs = step.DurationMs * parts / FadeParts });
        });
        _tooFast = Look.Text("", 13, Look.Palette.Accent);
        var timing = Look.Card(Look.Column(
            4,
            Look.Split(Look.Text(L10n.EditorLength, 14, bold: true, wrap: false), _lengthValue),
            _length,
            Look.Split(Look.Text(L10n.EditorFade, 14, bold: true, wrap: false), _fadeValue),
            _fade,
            Look.Text(L10n.EditorFadeHelp, 13, Look.Dim(Look.Palette.Surface)),
            _tooFast));

        _removeColour = Look.Symbol(Glyph.Delete, L10n.EditorRemoveColour, () =>
        {
            if (Draft is not { } draft) return;
            var step = draft.Steps[SelectedStep(draft)];
            if (step.Colors.Count <= 1) return;
            var at = SelectedColour(step);
            var colours = step.Colors.ToList();
            colours.RemoveAt(at);
            _colourIndex = Math.Max(0, Math.Min(at, colours.Count - 1));
            EditStep(step with { Colors = colours });
        }, size: 36);
        _addColour = Look.Symbol(Glyph.Add, L10n.EditorAddColour, () =>
        {
            if (Draft is not { } draft) return;
            var step = draft.Steps[SelectedStep(draft)];
            if (step.Colors.Count >= CustomShow.MaxColors) return;
            var at = SelectedColour(step);
            var colours = step.Colors.ToList();
            colours.Insert(at + 1, colours[at]);
            _colourIndex = at + 1;
            EditStep(step with { Colors = colours });
        }, size: 36);
        _coloursNote = Look.Text("", 13, Look.Dim(Look.Palette.Surface));
        var colours = Look.Card(Look.Column(
            8,
            Look.Split(Look.Text(L10n.EditorColours, 16, bold: true, wrap: false), Look.Row(2, _removeColour, _addColour)),
            _chips,
            _coloursNote));

        _colourTitle = Look.Text("", 16, bold: true, wrap: false);
        _off = Look.Outlined(L10n.EditorOff, () => EditColour(colour => colour with { Brightness = 0.0 }));
        var swatches = Keys.Arrows(new CardGrid { MinColumnWidth = 44, Spacing = 6 }, oneStop: true);
        foreach (var swatch in Swatches)
        {
            var dot = new Border
            {
                Width = 34,
                Height = 34,
                CornerRadius = new CornerRadius(17),
                Background = Look.Brush(DotColor.Hsv(swatch.Hue, swatch.Saturation, 1.0)),
                BorderBrush = Look.Brush(Look.Palette.Text, 0.18),
                BorderThickness = new Thickness(1),
            };
            var pick = new Button { Content = dot, Padding = new Thickness(4), CornerRadius = new CornerRadius(22), HorizontalAlignment = HorizontalAlignment.Center };
            AutomationProperties.SetName(pick, swatch.Name);
            ToolTipService.SetToolTip(pick, swatch.Name);
            Look.Tint(pick, Look.Palette.Surface, Look.Palette.Text, fillAlpha: 0.0);
            pick.Click += (_, _) => EditColour(colour => colour with
            {
                Hue = swatch.Hue,
                Saturation = swatch.Saturation,
                Brightness = colour.IsLit ? colour.Brightness : 0.8,
            });
            swatches.Children.Add(pick);
        }
        var rainbow = Legend();
        for (var stop = 0; stop <= 6; stop++)
        {
            rainbow.GradientStops.Add(new GradientStop { Offset = stop / 6.0, Color = Look.Color(DotColor.Hsv(stop / 6.0, 1.0, 1.0)) });
        }
        _hue = Look.Slide(0, 1, 0, 0.005, L10n.EditorColour, value => EditColour(colour => colour with { Hue = value }));
        _strengthValue = Look.Text("", 14, Look.Dim(Look.Palette.Surface), wrap: false);
        _strength = Look.Slide(0, 1, 0, 0.01, L10n.EditorColourStrength, value => EditColour(colour => colour with { Saturation = value }));
        _lightValue = Look.Text("", 14, Look.Dim(Look.Palette.Surface), wrap: false);
        _light = Look.Slide(0, 1, 0, 0.01, L10n.CommonBrightness, value => EditColour(colour => colour with { Brightness = value }));
        var colourEditor = Look.Card(Look.Column(
            6,
            Look.Split(_colourTitle, _off),
            swatches,
            new Border { Height = 4 },
            Look.Text(L10n.EditorColour, 14, bold: true, wrap: false),
            Strip(rainbow),
            _hue,
            Look.Split(Look.Text(L10n.EditorColourStrength, 14, bold: true, wrap: false), _strengthValue),
            Strip(_strengthLegend),
            _strength,
            Look.Split(Look.Text(L10n.CommonBrightness, 14, bold: true, wrap: false), _lightValue),
            Strip(_lightLegend),
            _light));

        _stepPart = Look.Column(14, timing, colours, colourEditor);
        if (!model.EditorIsNew)
        {
            var delete = Look.Outlined(L10n.EditorDeleteShow, AskToDelete, Glyph.Delete, Look.Palette.Danger);
            delete.HorizontalAlignment = HorizontalAlignment.Stretch;
            _stepPart.Children.Add(delete);
        }

        _panes.Children.Add(_showPart);
        _panes.Children.Add(_stepPart);
        _panes.HorizontalAlignment = HorizontalAlignment.Left;
        var scroll = new ScrollViewer { Content = _panes, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        _page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _page.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _page.Children.Add(bar);
        Grid.SetRow(scroll, 1);
        _page.Children.Add(scroll);
        _page.SizeChanged += (_, size) => Arrange(size.NewSize.Width);
        Arrange(TwoPaneWidth);
    }

    public FrameworkElement View => _page;

    private CustomShow? Draft => _ui.Model.EditorDraft;

    private static int SelectedStepIn(CustomShow draft, int index) => Math.Clamp(index, 0, draft.Steps.Count - 1);

    private int SelectedStep(CustomShow draft) => SelectedStepIn(draft, _stepIndex);

    private int SelectedColour(TimelineStep step) => Math.Clamp(_colourIndex, 0, step.Colors.Count - 1);

    private void Arrange(double width)
    {
        var wide = width >= TwoPaneWidth;
        // The panes get their width and their place from the window itself, so they stay inside it at any size.
        var room = Math.Max(0, width - 2 * PaneMargin);
        var paneWidth = Math.Min(room, wide ? 1_240 : WindowLayout.ContentMaxWidth);
        _panes.Width = paneWidth;
        _panes.Margin = new Thickness(PaneMargin + (room - paneWidth) / 2, 8, 0, 32);
        if (_laidOut && wide == _wide) return;
        _laidOut = true;
        _wide = wide;
        _panes.ColumnDefinitions.Clear();
        _panes.RowDefinitions.Clear();
        if (wide)
        {
            // With room for it, what the show is stays on the left while the chosen step is changed on the right.
            _panes.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            _panes.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(420) });
            Grid.SetRow(_stepPart, 0);
            Grid.SetColumn(_stepPart, 1);
            _stage.Height = 300;
        }
        else
        {
            _panes.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            _panes.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetRow(_stepPart, 1);
            Grid.SetColumn(_stepPart, 0);
            _stage.Height = 220;
        }
    }

    // region Changes

    /// <summary>Every change goes through here, so a running preview never shows an older version of the show.</summary>
    private void Edit(CustomShow changed)
    {
        if (Draft is not { } draft || changed.Equals(draft)) return;
        _previewing = false;
        _ui.Model.UpdateDraft(changed);
        Render();
    }

    private void EditStep(TimelineStep changed)
    {
        if (Draft is { } draft) Edit(draft.WithStep(SelectedStep(draft), changed));
    }

    private void EditColour(Func<StepColor, StepColor> change)
    {
        if (_rendering || Draft is not { } draft) return;
        var step = draft.Steps[SelectedStep(draft)];
        var at = SelectedColour(step);
        var colours = step.Colors.ToList();
        colours[at] = change(colours[at]);
        EditStep(step with { Colors = colours });
    }

    private void Move(int offset)
    {
        if (Draft is not { } draft) return;
        var at = SelectedStep(draft);
        var to = at + offset;
        if (to < 0 || to >= draft.Steps.Count) return;
        _stepIndex = to;
        Edit(draft.MovingStep(at, offset));
    }

    // endregion

    public void Update() => Render();

    private void Render(bool force = false)
    {
        var model = _ui.Model;
        var draft = model.EditorDraft;
        if (draft is null) return;
        if (draft.Steps.Count == 0 || draft.Steps.Any(step => step.Colors.Count == 0))
        {
            // Not a show that can be edited as it is: repair it first.
            model.UpdateDraft(draft.Sanitized());
            return;
        }
        _rendering = true;
        try
        {
            var stepAt = SelectedStep(draft);
            var step = draft.Steps[stepAt];
            var colourAt = SelectedColour(step);
            var colour = step.Colors[colourAt];
            var count = model.TargetCount > 0 ? model.TargetCount : AppModel.DemoDots;
            var group = model.GroupAvailable;
            var changed = force || !draft.Equals(_shown) || stepAt != _shownStep || colourAt != _shownColour;

            _save.IsEnabled = !string.IsNullOrWhiteSpace(draft.Name);
            if (_name.Text != draft.Name) _name.Text = draft.Name;

            // The dots: the whole show while previewing, otherwise the chosen step as it will look.
            var previewing = _previewing && Animations.Enabled;
            if (previewing && (_engine is null || changed))
            {
                _engine?.Stop();
                _engine = new ShowEngine(draft.ToConfig(), count, group);
                _engine.FrameApplied += OnPreviewFrame;
                _stage.Follow(_engine);
                _engine.Start(_ui.Scheduler);
            }
            else if (!previewing)
            {
                if (_engine is not null)
                {
                    _engine.FrameApplied -= OnPreviewFrame;
                    _engine.Stop();
                    _engine = null;
                }
                _stage.Follow(null);
                var still = new DotVisual[count];
                for (var index = 0; index < count; index++)
                {
                    var shown = step.Colors[index % step.Colors.Count];
                    still[index] = new DotVisual(new DotState(shown.Rgb, shown.Brightness), 300);
                }
                _stage.Set(still, glide: true);
            }
            _stage.Description = previewing ? L10n.EditorPreviewOfShow : L10n.EditorStepAsItWillLook(stepAt + 1, draft.Steps.Count);
            _caption.Text = previewing ? L10n.EditorPreviewing : L10n.EditorStepOf(stepAt + 1, draft.Steps.Count);
            Look.Relabel(_previewButton, previewing ? L10n.EditorStopPreview : L10n.CommonPreview);
            ((FontIcon)((StackPanel)_previewButton.Content).Children[0]).Glyph = previewing ? Glyph.Stop : Glyph.Play;
            _previewButton.Visibility = Animations.Enabled ? Visibility.Visible : Visibility.Collapsed;

            var playing = previewing && _engine is { } running ? (running.Frame % draft.Steps.Count + draft.Steps.Count) % draft.Steps.Count : -1;
            if (changed || playing != _shownPlaying) BuildTimeline(draft, stepAt, playing);
            _shownPlaying = playing;
            if (!changed) return;
            _shown = draft;
            _shownStep = stepAt;
            _shownColour = colourAt;

            _loop.Text = L10n.EditorLoopSummary(Durations.Format(draft.LoopMs), L10n.CountSteps(draft.Steps.Count));
            _duplicate.IsEnabled = draft.Steps.Count < CustomShow.MaxSteps;
            _earlier.IsEnabled = stepAt > 0;
            _later.IsEnabled = stepAt < draft.Steps.Count - 1;
            _remove.IsEnabled = draft.Steps.Count > 1;

            var share = step.DurationMs > 0.0 ? Math.Clamp(step.FadeMs / step.DurationMs, 0.0, 1.0) : 0.0;
            _length.Value = NearestLength(step.DurationMs);
            _lengthValue.Text = Durations.Format(step.DurationMs);
            _fade.Value = Numbers.RoundToInt(share * FadeParts);
            _fadeValue.Text = step.FadeMs <= 0.0 ? L10n.EditorJump : Durations.Format(step.FadeMs);
            var needed = step.NeededMs(count, group);
            _tooFast.Visibility = step.DurationMs < needed ? Visibility.Visible : Visibility.Collapsed;
            if (step.DurationMs < needed) _tooFast.Text = L10n.EditorTooFastNote(AppModel.LightCount(count), Durations.Format(needed));

            BuildChips(step, colourAt);
            _removeColour.IsEnabled = step.Colors.Count > 1;
            _addColour.IsEnabled = step.Colors.Count < CustomShow.MaxColors;
            _coloursNote.Text = step.Colors.Count == 1 ? L10n.EditorOneColourNote : L10n.EditorManyColoursNote;

            _colourTitle.Text = L10n.EditorColourNumber(colourAt + 1);
            _off.IsEnabled = colour.IsLit;
            _hue.Value = colour.Hue;
            _strength.Value = colour.Saturation;
            _strengthValue.Text = L10n.CommonPercent(Numbers.RoundToInt(colour.Saturation * 100));
            _light.Value = colour.Brightness;
            _lightValue.Text = colour.IsLit ? L10n.CommonPercent(Numbers.RoundToInt(colour.Brightness * 100)) : L10n.EditorOff;
            Two(_strengthLegend, Rgb.White, DotColor.Hsv(colour.Hue, 1.0, 1.0));
            Two(_lightLegend, ThemePalette.DotOff, colour.Rgb);
        }
        finally
        {
            _rendering = false;
        }
    }

    /// <summary>The preview moved on a step: the block it is on is marked in the timeline.</summary>
    private void OnPreviewFrame()
    {
        if (_previewing) Render();
    }

    private void BuildTimeline(CustomShow draft, int selected, int playing)
    {
        // Built again only when it would look different: a step that has the keyboard's focus stays what it is.
        var looks = $"{selected}|{playing}|{draft.Steps.Count < CustomShow.MaxSteps}|{L10n.LanguageTag}|{Look.IsDark}|" + string.Join(
            ";", draft.Steps.Select(step => $"{step.DurationMs:R}:" + string.Join(",", step.Colors.Select(colour => $"{colour.Hue:R}/{colour.Saturation:R}/{colour.Brightness:R}"))));
        if (looks == _timelineLooks) return;
        _timelineLooks = looks;
        _timeline.Children.Clear();
        for (var index = 0; index < draft.Steps.Count; index++)
        {
            var at = index;
            var step = draft.Steps[index];
            var colours = new Grid();
            for (var column = 0; column < step.Colors.Count; column++)
            {
                colours.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                var part = new Border { Background = Look.Brush(OnScreen(step.Colors[column])) };
                Grid.SetColumn(part, column);
                colours.Children.Add(part);
            }
            var chosen = index == selected;
            var outline = index == playing ? Look.Palette.Text : chosen ? Look.Palette.Accent : (Rgb?)null;
            var block = new Border
            {
                Child = new Border { Child = colours, CornerRadius = new CornerRadius(9) },
                Height = 60,
                CornerRadius = new CornerRadius(13),
                BorderThickness = new Thickness(3),
                BorderBrush = outline is { } line ? Look.Brush(line) : Look.Clear,
                Padding = new Thickness(1),
            };
            var length = Look.Text(Durations.Format(step.DurationMs), 12, chosen ? Look.Palette.Text : Look.Dim(), bold: chosen, wrap: false);
            length.HorizontalAlignment = HorizontalAlignment.Center;
            var button = new Button
            {
                Content = Look.Column(4, block, length),
                Width = Math.Clamp(step.DurationMs / 1_000.0 * 22.0, 56.0, 200.0) + 8,
                Padding = new Thickness(4),
                CornerRadius = new CornerRadius(16),
                HorizontalContentAlignment = HorizontalAlignment.Stretch,
            };
            AutomationProperties.SetName(button, L10n.EditorStepOfWithLength(index + 1, draft.Steps.Count, Durations.Format(step.DurationMs)));
            Look.Tint(button, Look.Palette.Background, Look.Palette.Text, fillAlpha: 0.0);
            button.Click += (_, _) =>
            {
                _stepIndex = at;
                _colourIndex = 0;
                Render();
            };
            _timeline.Children.Add(button);
        }

        var plus = new Border
        {
            Child = Look.Icon(Glyph.Add, 18, Look.Palette.Accent),
            Height = 60,
            CornerRadius = new CornerRadius(13),
            BorderThickness = new Thickness(1.5),
            BorderBrush = Look.Brush(Look.Palette.Accent, 0.6),
            Background = Look.Brush(Look.Palette.Accent, 0.10),
        };
        var word = Look.Text(L10n.EditorAdd, 12, Look.Dim(), wrap: false);
        word.HorizontalAlignment = HorizontalAlignment.Center;
        var add = new Button
        {
            Content = Look.Column(4, plus, word),
            Width = 72,
            Padding = new Thickness(4),
            CornerRadius = new CornerRadius(16),
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            IsEnabled = draft.Steps.Count < CustomShow.MaxSteps,
        };
        AutomationProperties.SetName(add, L10n.EditorAddStep);
        ToolTipService.SetToolTip(add, L10n.EditorAddStep);
        Look.Tint(add, Look.Palette.Background, Look.Palette.Text, fillAlpha: 0.0);
        add.Click += (_, _) =>
        {
            if (Draft is not { } current || current.Steps.Count >= CustomShow.MaxSteps) return;
            _stepIndex = current.Steps.Count;
            _colourIndex = 0;
            Edit(current.AppendingCopyOfStep(SelectedStepIn(current, selected)));
        };
        _timeline.Children.Add(add);
    }

    private void BuildChips(TimelineStep step, int selected)
    {
        var looks = $"{selected}|{L10n.LanguageTag}|{Look.IsDark}|" + string.Join(",", step.Colors.Select(colour => $"{colour.Hue:R}/{colour.Saturation:R}/{colour.Brightness:R}"));
        if (looks == _chipsLooks) return;
        _chipsLooks = looks;
        _chips.Children.Clear();
        for (var index = 0; index < step.Colors.Count; index++)
        {
            var at = index;
            var chosen = index == selected;
            var dot = new Border
            {
                Width = 40,
                Height = 40,
                CornerRadius = new CornerRadius(20),
                Background = Look.Brush(OnScreen(step.Colors[index])),
                BorderThickness = new Thickness(chosen ? 3 : 1),
                BorderBrush = chosen ? Look.Brush(Look.Palette.Text) : Look.Brush(Look.Dim(Look.Palette.Surface), 0.4),
            };
            var chip = new Button { Content = dot, Padding = new Thickness(4), CornerRadius = new CornerRadius(24) };
            AutomationProperties.SetName(chip, L10n.EditorColourOf(index + 1, step.Colors.Count));
            Look.Tint(chip, Look.Palette.Surface, Look.Palette.Text, fillAlpha: 0.0);
            chip.Click += (_, _) =>
            {
                _colourIndex = at;
                Render();
            };
            _chips.Children.Add(chip);
        }
    }

    // region Leaving

    public bool Back()
    {
        Close();
        return true;
    }

    /// <summary>Leaving with changes that were not saved asks first.</summary>
    private async void Close()
    {
        var model = _ui.Model;
        if (!model.EditorHasChanges)
        {
            model.Back();
            return;
        }
        if (await _ui.Confirm(L10n.EditorDiscardTitle, L10n.EditorDiscardMessage, L10n.EditorDiscard, L10n.EditorKeepEditing)) model.Back();
    }

    private async void AskToDelete()
    {
        if (Draft is not { } draft) return;
        if (await _ui.Confirm(L10n.EditorDeleteTitle, L10n.EditorDeleteMessage(draft.Name), L10n.EditorDeleteShow, L10n.CommonCancel))
        {
            _ui.Model.DeleteDraft();
        }
    }

    public void Leave()
    {
        if (_engine is not null)
        {
            _engine.FrameApplied -= OnPreviewFrame;
            _engine.Stop();
            _engine = null;
        }
        _stage.Follow(null);
    }

    // endregion

    private static Button StepAction(string glyph, string name, Action click)
    {
        var button = Look.Symbol(glyph, name, click, size: 44);
        return Look.Tint(button, Look.Palette.SurfaceHigh, Look.Palette.Text);
    }

    /// <summary>A step colour as the timeline and the chips draw it: dimmer colours sink towards the unlit dot colour.</summary>
    private static Rgb OnScreen(StepColor colour) =>
        colour.IsLit ? Rgb.Lerp(ThemePalette.DotOff, colour.Rgb, 0.15 + 0.85 * colour.Brightness) : ThemePalette.DotOff;

    private static int NearestLength(double durationMs)
    {
        var seconds = durationMs / 1_000.0;
        var best = 0;
        for (var index = 0; index < StepLengthsSeconds.Length; index++)
        {
            if (Math.Abs(StepLengthsSeconds[index] - seconds) < Math.Abs(StepLengthsSeconds[best] - seconds)) best = index;
        }
        return best;
    }

    private static LinearGradientBrush Legend() => new() { StartPoint = new Point(0, 0.5), EndPoint = new Point(1, 0.5) };

    private static void Two(LinearGradientBrush legend, Rgb from, Rgb to)
    {
        legend.GradientStops.Clear();
        legend.GradientStops.Add(new GradientStop { Offset = 0, Color = Look.Color(from) });
        legend.GradientStops.Add(new GradientStop { Offset = 1, Color = Look.Color(to) });
    }

    /// <summary>A strip of colour above a slider that shows what moving it does.</summary>
    private static Border Strip(Brush legend) => new()
    {
        Height = 8,
        CornerRadius = new CornerRadius(4),
        Background = legend,
        Margin = new Thickness(0, 2, 0, -4),
    };
}
