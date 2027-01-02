using System.Security.Cryptography;
using System.Text;

namespace Eevee;

public sealed class Safe(string folder) : ISafe
{
    private static readonly byte[] Ours = "Eevee"u8.ToArray();
    private string At(string name) => Path.Combine(folder, name + ".key");

    public string Read(string name)
    {
        try { return File.Exists(At(name)) ? Encoding.UTF8.GetString(ProtectedData.Unprotect(File.ReadAllBytes(At(name)), Ours, DataProtectionScope.CurrentUser)) : ""; }
        catch (Exception e) when (e is CryptographicException or IOException or UnauthorizedAccessException) { return ""; }
    }

    public bool Write(string name, string value)
    {
        try
        {
            if (value.Length == 0) { File.Delete(At(name)); return true; }
            Directory.CreateDirectory(folder);
            File.WriteAllBytes(At(name) + ".new", ProtectedData.Protect(Encoding.UTF8.GetBytes(value), Ours, DataProtectionScope.CurrentUser));
            File.Move(At(name) + ".new", At(name), true);
            return Read(name) == value;
        }
        catch (Exception e) when (e is CryptographicException or IOException or UnauthorizedAccessException) { return false; }
    }
}
