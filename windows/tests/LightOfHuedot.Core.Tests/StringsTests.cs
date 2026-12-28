using System.Text.Json;

namespace LightOfHuedot.Core.Tests;

/// <summary>
/// The texts come from strings/strings.json through generated code. These pin down what a slip in the
/// generator would break: plural forms, values filled in, and a literal percent sign.
/// </summary>
public class StringsTests
{
    [Fact]
    public void PluralFormsFollowTheNumber()
    {
        Assert.Equal("1 light", L10n.CountLights(1));
        Assert.Equal("3 lights", L10n.CountLights(3));
        Assert.Equal("6 dots", L10n.CountDots(6));
        Assert.Equal("Your own show. Its one step repeats for as long as it plays.", L10n.CustomDescription(1));
        Assert.Equal("Your own show. Its 4 steps repeat for as long as it plays.", L10n.CustomDescription(4));
    }

    [Fact]
    public void ValuesAreFilledInInOrder()
    {
        Assert.Equal("Office · 3 lights", L10n.CommonTwoParts("Office", L10n.CountLights(3)));
        Assert.Equal("Step 2 of 5, 4 s", L10n.EditorStepOfWithLength(2, 5, "4 s"));
        Assert.Equal("Waiting for the button… 12 s", L10n.PairWaiting(12));
        Assert.Equal("1 min 12 s", L10n.DurationMinutesSeconds(1, 12));
        Assert.Equal("“Evening glow”, a light show for Light of Huedot", L10n.ShareMessage("Evening glow"));
    }

    [Fact]
    public void APercentSignStaysAPercentSign()
    {
        Assert.Equal("40 %", L10n.CommonPercent(40));
    }

    [Fact]
    public void EveryBuiltInShowHasItsWords()
    {
        foreach (var show in ShowCatalog.All)
        {
            Assert.False(string.IsNullOrWhiteSpace(show.Name), show.Id);
            Assert.False(string.IsNullOrWhiteSpace(show.Tagline), show.Id);
            Assert.False(string.IsNullOrWhiteSpace(show.Description), show.Id);
        }
        Assert.Equal("Aurora", ShowCatalog.All[0].Name);
        Assert.Equal("Live Sound", ShowCatalog.All[^1].Name);
    }

    [Fact]
    public void ALanguageTheSourceDoesNotHaveFallsBackToTheSourceLanguage()
    {
        var before = L10n.LanguageTag;
        try
        {
            L10n.LanguageTag = "xx-YY";
            Assert.Equal("en", L10n.LanguageTag);
            Assert.Equal("1 light", L10n.CountLights(1));
            L10n.LanguageTag = "EN-gb";
            Assert.Equal("en", L10n.LanguageTag);
        }
        finally
        {
            L10n.LanguageTag = before;
        }
        Assert.Contains("en", L10n.Languages);
    }

    [Fact]
    public void PluralFormsAreChosenAsEachLanguageCounts()
    {
        Assert.Equal("one", L10n.PluralForm("en", 1));
        Assert.Equal("other", L10n.PluralForm("en", 0));
        Assert.Equal("other", L10n.PluralForm("en", 2));
        Assert.Equal("one", L10n.PluralForm("fr", 0));
        Assert.Equal("few", L10n.PluralForm("ro", 0));
        Assert.Equal("few", L10n.PluralForm("ro", 19));
        Assert.Equal("other", L10n.PluralForm("ro", 20));
        Assert.Equal("one", L10n.PluralForm("ru", 21));
        Assert.Equal("few", L10n.PluralForm("ru", 3));
        Assert.Equal("many", L10n.PluralForm("ru", 11));
    }

    /// <summary>The texts the spec fixes for sharing are the ones in the source, word for word.</summary>
    [Fact]
    public void TheSharingTextsAreTheOnesTheContractNames()
    {
        Assert.Equal("Share", L10n.ShareAction);
        Assert.Equal("Add from a link", L10n.ImportAction);
        Assert.Equal("Paste a show link", L10n.ImportPrompt);
        Assert.Equal("Paste", L10n.ImportPaste);
        Assert.Equal("Add this show?", L10n.ImportTitle);
        Assert.Equal("It is added to your shows. Nothing plays until you press Play.", L10n.ImportNote);
        Assert.Equal("Add to my shows", L10n.ImportAdd);
        Assert.Equal("This link does not hold a show that Light of Huedot can read.", L10n.ImportInvalid);
        Assert.Equal("You already have this show.", L10n.ImportAlready);
    }

    /// <summary>
    /// The generated code carries the English text of every entry of the source that is for Windows, as the
    /// source has it now: the file was not left behind by a change to strings/strings.json.
    /// </summary>
    [Fact]
    public void TheGeneratedTextsAreTheOnesInTheSource()
    {
        using var source = JsonDocument.Parse(Repo.Read("strings", "strings.json"));
        var generated = Repo.Read("windows", "src", "LightOfHuedot.Core", "Generated", "L10n.cs");
        var checkedTexts = 0;
        foreach (var member in source.RootElement.GetProperty("strings").EnumerateObject())
        {
            var entry = member.Value;
            if (entry.TryGetProperty("verbatim", out var verbatim) && verbatim.ValueKind == JsonValueKind.True) continue;
            if (entry.TryGetProperty("only", out var only))
            {
                var names = only.ValueKind == JsonValueKind.Array
                    ? only.EnumerateArray().Select(name => name.GetString()).ToList()
                    : [only.GetString()];
                if (!names.Contains("windows")) continue;
            }
            var english = entry.GetProperty("en");
            if (english.ValueKind == JsonValueKind.String)
            {
                Assert.True(generated.Contains($"[\"{member.Name}\"] = ", StringComparison.Ordinal), $"{member.Name} is missing from the generated texts");
                // A text without values to fill in is carried word for word.
                var text = english.GetString()!;
                if (!text.Contains('{') && !text.Contains('"') && !text.Contains('\\') && !text.Contains('\n'))
                {
                    Assert.True(
                        generated.Contains($"[\"{member.Name}\"] = \"{text}\"", StringComparison.Ordinal),
                        $"{member.Name} does not have the text of the source");
                }
            }
            else
            {
                foreach (var form in english.EnumerateObject())
                {
                    Assert.True(
                        generated.Contains($"[\"{member.Name}/{form.Name}\"] = ", StringComparison.Ordinal),
                        $"{member.Name}/{form.Name} is missing from the generated texts");
                }
            }
            checkedTexts += 1;
        }
        Assert.True(checkedTexts > 150, $"only {checkedTexts} texts were found in the source");
    }
}
