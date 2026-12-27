using System.Globalization;

namespace LightOfHuedot.Core;

/// <summary>
/// How the texts of <c>Generated/L10n.cs</c> are looked up: in the language the app runs in when the source
/// has it, otherwise in the source language. Values are filled in the same way in every language.
/// </summary>
public static partial class L10n
{
    private static string? s_language;

    /// <summary>
    /// The language the texts are in right now. It follows the language Windows shows the app in until it is
    /// set; a language the source does not have falls back to the source language.
    /// </summary>
    public static string LanguageTag
    {
        get => s_language ??= Choose(CultureInfo.CurrentUICulture.Name);
        set => s_language = Choose(value);
    }

    /// <summary>The languages the source has texts in.</summary>
    public static IReadOnlyCollection<string> Languages => Tables.Keys;

    private static string Choose(string? tag)
    {
        if (!string.IsNullOrEmpty(tag))
        {
            foreach (var language in Tables.Keys)
            {
                if (string.Equals(language, tag, StringComparison.OrdinalIgnoreCase)) return language;
            }
            var primary = tag.Split('-', '_')[0];
            foreach (var language in Tables.Keys)
            {
                if (string.Equals(language.Split('-', '_')[0], primary, StringComparison.OrdinalIgnoreCase)) return language;
            }
        }
        return SourceLanguage;
    }

    private static string? Lookup(string key)
    {
        if (Tables.TryGetValue(LanguageTag, out var table) && table.TryGetValue(key, out var text)) return text;
        return Tables[SourceLanguage].TryGetValue(key, out var fallback) ? fallback : null;
    }

    private static string Text(string key) => Lookup(key) ?? key;

    private static string Text(string key, params object[] arguments) =>
        string.Format(CultureInfo.InvariantCulture, Text(key), arguments);

    private static string Plural(string key, int count)
    {
        var text = Lookup(key + "/" + PluralForm(LanguageTag, count)) ?? Lookup(key + "/other") ?? key;
        return string.Format(CultureInfo.InvariantCulture, text, count);
    }

    /// <summary>
    /// The plural form a whole number takes in a language, as the Unicode plural rules name the forms. Languages
    /// not listed here count the way English does.
    /// </summary>
    internal static string PluralForm(string language, int count)
    {
        var n = Math.Abs((long)count);
        switch (language.Split('-', '_')[0].ToLowerInvariant())
        {
            case "fr":
            case "pt":
                return n <= 1 ? "one" : "other";
            case "ro":
                if (n == 1) return "one";
                return n == 0 || (n % 100 >= 1 && n % 100 <= 19) ? "few" : "other";
            case "ru":
            case "uk":
                if (n % 10 == 1 && n % 100 != 11) return "one";
                return n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? "few" : "many";
            case "pl":
                if (n == 1) return "one";
                return n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? "few" : "many";
            case "ja":
            case "zh":
            case "ko":
            case "tr":
                return "other";
            default:
                return n == 1 ? "one" : "other";
        }
    }
}
