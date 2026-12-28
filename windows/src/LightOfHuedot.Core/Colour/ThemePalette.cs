namespace LightOfHuedot.Core;

/// <summary>Whether the app looks light, dark, or the way Windows does. Chosen in Settings.</summary>
public enum Appearance
{
    /// <summary>Follows Windows.</summary>
    System,
    Light,
    Dark,
}

public static class AppearanceKeys
{
    public static readonly IReadOnlyList<Appearance> All = [Appearance.System, Appearance.Light, Appearance.Dark];

    /// <summary>The plain word the choice is stored as; the same three words the other apps store.</summary>
    public static string Key(this Appearance appearance) => appearance switch
    {
        Appearance.Light => "light",
        Appearance.Dark => "dark",
        _ => "system",
    };

    /// <summary>Whether the dark colours are used, given what the device itself is set to.</summary>
    public static bool IsDark(this Appearance appearance, bool deviceIsDark) => appearance switch
    {
        Appearance.Light => false,
        Appearance.Dark => true,
        _ => deviceIsDark,
    };

    /// <summary>Anything but the three words counts as following the device.</summary>
    public static Appearance FromKey(string? key) => key switch
    {
        "light" => Appearance.Light,
        "dark" => Appearance.Dark,
        _ => Appearance.System,
    };
}

/// <summary>The colours of one appearance, as plain numbers so that tests can measure them.</summary>
public sealed record ThemePalette(
    // The page.
    Rgb Background,
    // Cards and panels on the page.
    Rgb Surface,
    // Controls that sit on a card.
    Rgb SurfaceHigh,
    // What the lights are previewed on. Lights glow on dark, so it is dark in both appearances.
    Rgb Stage,
    Rgb Text,
    // How strongly quieter text is drawn, as a share of Text.
    double TextDimAlpha,
    // The tint: links, symbols, switches, what is selected, and the fill of the main button.
    Rgb Accent,
    // The label on something filled with the tint.
    Rgb OnAccent,
    Rgb Danger,
    // A caution about what a show does, such as flashing. Not the tint: a caution must not look like a link.
    Rgb Warning,
    // The thin line around a card that is not selected.
    Rgb Outline,
    // The fill of the Stop button, and its label.
    Rgb QuietButton,
    Rgb OnQuietButton)
{
    /// <summary>A dot with no light in it.</summary>
    public static readonly Rgb DotOff = Rgb.Hex("#23273A");

    /// <summary>Quieter text as it comes out on <paramref name="backdrop"/>.</summary>
    public Rgb TextDim(Rgb backdrop) => Rgb.Lerp(backdrop, Text, TextDimAlpha);

    public static readonly ThemePalette Dark = new(
        Background: Rgb.Hex("#0B0D17"),
        Surface: Rgb.Hex("#151826"),
        SurfaceHigh: Rgb.Hex("#222638"),
        Stage: Rgb.Hex("#07080F"),
        Text: Rgb.White,
        TextDimAlpha: 0.7,
        Accent: Rgb.Hex("#8C9EFF"),
        OnAccent: Rgb.Hex("#0B0D2B"),
        Danger: Rgb.Hex("#FF8A80"),
        Warning: Rgb.Hex("#FF8A65"),
        Outline: Rgb.Hex("#151826"),
        QuietButton: Rgb.Hex("#222638"),
        OnQuietButton: Rgb.White);

    public static readonly ThemePalette Light = new(
        Background: Rgb.Hex("#F3F4FA"),
        Surface: Rgb.Hex("#FFFFFF"),
        SurfaceHigh: Rgb.Hex("#E9EBF5"),
        Stage: Rgb.Hex("#0B0D17"),
        Text: Rgb.Hex("#12142A"),
        TextDimAlpha: 0.66,
        Accent: Rgb.Hex("#3D4ED8"),
        OnAccent: Rgb.White,
        Danger: Rgb.Hex("#B3261E"),
        Warning: Rgb.Hex("#A8340E"),
        Outline: Rgb.Hex("#DFE2EE"),
        QuietButton: Rgb.Hex("#12142A"),
        OnQuietButton: Rgb.Hex("#F3F4FA"));

    public static ThemePalette Of(bool dark) => dark ? Dark : Light;
}
