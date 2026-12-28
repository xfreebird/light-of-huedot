using System.Reflection;

namespace LightOfHuedot.Core.Tests;

/// <summary>Where the repository is, so tests can read the files every app shares from their place in it.</summary>
public static class Repo
{
    public static string Root { get; } = typeof(Repo).Assembly
        .GetCustomAttributes<AssemblyMetadataAttribute>()
        .First(attribute => attribute.Key == "RepoRoot").Value!;

    /// <summary>A file of the repository as text. Line ends are always "\n", however git checked the file out.</summary>
    public static string Read(params string[] parts) =>
        File.ReadAllText(Path.Combine([Root, .. parts])).Replace("\r\n", "\n", StringComparison.Ordinal);
}
