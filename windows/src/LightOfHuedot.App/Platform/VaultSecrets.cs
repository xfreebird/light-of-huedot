using LightOfHuedot.Core;
using Windows.Security.Credentials;

namespace LightOfHuedot.App.Platform;

/// <summary>
/// The bridge key in the Windows credential store (Credential Manager, the user's own vault), never in a
/// file. Windows keeps it encrypted for this user account.
/// </summary>
internal sealed class VaultSecrets : ISecretStore
{
    private const string Resource = "LightOfHuedot";
    private const int ElementNotFound = unchecked((int)0x80070490);

    private readonly PasswordVault _vault = new();

    public bool Put(string name, string value)
    {
        try
        {
            Remove(name);
            _vault.Add(new PasswordCredential(Resource, name, value));
            return Get(name) == value;
        }
        catch (Exception)
        {
            return false;
        }
    }

    public string? Get(string name)
    {
        try
        {
            var credential = _vault.Retrieve(Resource, name);
            credential.RetrievePassword();
            return credential.Password;
        }
        catch (Exception error) when (error.HResult == ElementNotFound)
        {
            return null;
        }
        catch (Exception)
        {
            return null;
        }
    }

    public void Remove(string name)
    {
        try
        {
            _vault.Remove(_vault.Retrieve(Resource, name));
        }
        catch (Exception)
        {
            // Nothing was stored under that name.
        }
    }
}
