namespace Eevee;

public enum SetupStep { Cloud, Mind, Voice, More }

public sealed partial class Assistant
{
    private SetupStep? at;
    public bool Introducing { get; private set; }
    public bool OnCloudflare => vault?.On == true;
    public bool PastCloud => OnCloudflare || prefs.Yes("askedCloud") || prefs.Yes("hadKeys") && !Ring.Works(Ring.Mind);
    private SetupStep Needed => FirstStep(PastCloud, Ring.Works(Ring.Mind), Ring.Works(Ring.Speech));
    public SetupStep Step { get => at ?? Needed; set { at = value; Say(Part.Setup); } }

    public static SetupStep FirstStep(bool cloud, bool mind, bool voice) => !cloud ? SetupStep.Cloud : !mind ? SetupStep.Mind : !voice ? SetupStep.Voice : SetupStep.More;

    public void Introduce(SetupStep? first = null)
    {
        if (Introducing) { at = first ?? at ?? Needed; Say(Part.Setup); return; }
        (Introducing, at) = (true, first ?? Needed);
        prefs.Set("introducing", true);
        Say(Part.Setup);
    }

    public void EndSetup()
    {
        (Introducing, at) = (false, null);
        prefs.Set("introducing", false);
        prefs.Set("askedCloud", true);
        Say(Part.Setup);
    }

    private void Invites()
    {
        if (!Ring.CanWrite || prefs.Yes("introducing") || vault is { On: false, HasRelay: false } && !prefs.Yes("askedCloud")) Introduce();
        if (Introducing && Ring.CanWrite && !OnCloudflare) prefs.Set("hadKeys", true);
    }
}
