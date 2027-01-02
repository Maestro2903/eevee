using System.Runtime.InteropServices;

namespace Eevee;

internal static class Spelling
{
    [ComImport, Guid("8E018A9D-2415-4677-BF08-794EA61F94BB"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFactory
    {
        void Languages(out nint all);
        void Supports([MarshalAs(UnmanagedType.LPWStr)] string language, out int yes);
        void Make([MarshalAs(UnmanagedType.LPWStr)] string language, out IChecker checker);
    }

    [ComImport, Guid("B6FD0B71-E2BC-4653-8D05-F197E412770B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IChecker
    {
        void Language(out nint language);
        void Check([MarshalAs(UnmanagedType.LPWStr)] string text, out IErrors errors);
    }

    [ComImport, Guid("803E3BD4-2828-4410-8290-418D1D73C762"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IErrors { [PreserveSig] int Next(out nint error); }

    private static IChecker? checker;

    public static bool Knows(string word)
    {
        try
        {
            if (checker is null)
            {
                var factory = (IFactory)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("7AB36653-1796-484B-BDFA-E74F1DB7C1DC"))!)!;
                factory.Supports("en-US", out var yes);
                if (yes == 0) return false;
                factory.Make("en-US", out checker);
            }
            checker.Check(word, out var errors);
            var wrong = errors.Next(out var error) == 0;
            if (error != 0) Marshal.Release(error);
            return !wrong;
        }
        catch (Exception e) when (e is COMException or InvalidCastException or ArgumentException) { return false; }
    }
}
