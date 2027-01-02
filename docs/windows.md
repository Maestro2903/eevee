# On your Windows PC

The same Eevee, made for Windows 11. It needs no Mac: the PC runs Eevee by itself, and your phone can join it just as it joins a Mac.

<img src="windows.webp" width="100%" alt="Eevee on Windows 11: the home page with mail, the day, the current song and recent folders, and a chat where a command waits for a yes" />

## What you need

- Windows 11, version 22H2 or later
- A free [Cloudflare](https://dash.cloudflare.com/sign-up) account, where your keys are kept locked
- A key or sign-in for the AI it thinks with. [Getting started](getting-started.md) says which, and what they cost

## Setting it up

1. Download `Eevee-…-Windows-x64.exe` from the [latest release](https://github.com/Maestro2903/eevee/releases/latest) and open it. For a PC with a Snapdragon or another ARM chip, take `Windows-ARM64`.
2. Windows says it protected your PC, because Eevee isn't signed by a company it knows. Choose **More info**, then **Run anyway**.
3. Follow the [four steps](getting-started.md#the-first-time): Cloudflare, AI, voice, accounts.
4. Say "Eevee", or press <kbd>Ctrl</kbd><kbd>Alt</kbd><kbd>Space</kbd>.

It installs for you alone and never asks for an administrator. It hears and speaks without a key, with Windows' own voices. For a better voice, choose Deepgram or ElevenLabs.

## Keys to press

| Press | What happens |
| --- | --- |
| <kbd>Ctrl</kbd><kbd>Alt</kbd><kbd>Space</kbd> | Talk to Eevee, or stop |
| <kbd>Ctrl</kbd><kbd>Alt</kbd><kbd>W</kbd> | Write what you say into any app. Hold it while you speak, or press it once to start and once to stop |
| <kbd>Ctrl</kbd><kbd>Alt</kbd><kbd>S</kbd> | Shorten, fix, translate or explain the selected text |
| <kbd>Ctrl</kbd><kbd>Alt</kbd><kbd>D</kbd> | Circle something on the screen and ask about it |
| <kbd>Esc</kbd> | Stop Eevee when it's using an app, or dictation |
| <kbd>Ctrl</kbd><kbd>K</kbd> | In the window: find a page, a file or a chat, or ask Eevee |

The first four can be changed or turned off under **Settings > Shortcuts**, which lists the rest. If another app already uses one, or it types a letter on your keyboard, Eevee takes the next free one.

## Your phone

Choose **Settings > Phone > Add phone** and scan the code. [On your iPhone](iphone.md) and [On your Android phone](android.md) have the rest. What they say about the Mac holds for the PC. Where they say **Works without this Mac**, the PC says **Works without this PC**. A PC goes to sleep as usual, and then your phone works by itself. To reach the PC at any time, turn on **Settings > Phone > Keep this PC awake**. A PC and a Mac can be on the same Cloudflare account, each with a relay of its own, and a phone talks to one of them.

Adding a phone asks for Windows Hello, and it can then use your keys, chats and accounts while the PC is off. Turning on Files or Terminal asks again. If Windows Hello isn't set up on your PC, Eevee asks with a box of its own.

## What's different from the Mac

- Eevee floats over your apps, where you drag it, and has an icon by the clock. There's no notch.
- The terminal and commands use PowerShell.
- Reading texts in Messages isn't there, because Windows has no such app.
- Coding agents work in a Windows account of their own. See below.
- Dictation is in English.
- Settings has no **This Mac** or **About**. Updates are under **General**, and other computers under **Connectors**.
- Eevee doesn't use apps that run as an administrator. Windows keeps it out.
- Staying awake with the lid closed changes what Windows does when you close it, for as long as the switch is on and Eevee runs. Eevee puts your own setting back.

## Coding agents

Codex, Antigravity, OpenCode and Copilot change files and run commands by themselves, so Eevee keeps them away from the rest of your PC. They run in a Windows account of their own, which can't read your user folder, and they never touch your project itself:

1. Eevee makes a copy of the project, without the files Git ignores, such as `node_modules` and `.env`.
2. The agent works in the copy. It can install what it needs there.
3. When it's done, Eevee puts the files it changed into your project, and deletes the copy. If you changed a file meanwhile, yours stays, and the agent's version goes to `Eevee\Coding` in your user folder. What you hadn't committed in the files it changed is kept there too.

Files with names like `secrets.json` or `.env` aren't copied, and the card lists them. The history of the branch you're on is, unless such a file was ever part of it. Other branches, stashes and remote addresses stay out.

Press **Stop**, and your project is as it was. One agent works at a time.

Set that account up once under **Settings > Connectors > Coding agents**. Windows asks for an administrator. **Remove** there takes the account away again, so do that before you uninstall Eevee.

Each agent gets its own sign-in and nothing else of its settings. Sign in once in PowerShell. Copilot uses GitHub's `gh`: run `gh auth login`. All four can use the internet.

Files outside your user folder, such as on another drive, can be read by every account on a PC, and so by an agent too.

## Updating

Eevee looks for a new version twice a day and installs it while you aren't using it. It only installs one that Eevee's own key has signed. **Settings > General** has a switch for it.

## Taking it away

**Windows Settings > Apps > Installed apps > Eevee > Uninstall**. It asks if your chats, memories and keys on this PC should go too. Files in your `Eevee` folder stay.

## Building it yourself

You need [.NET 10](https://dotnet.microsoft.com/download), [uv](https://docs.astral.sh/uv/), Visual Studio's C++ tools and [Inno Setup](https://jrsoftware.org/isinfo.php):

```powershell
git clone https://github.com/Maestro2903/eevee.git
cd eevee
./scripts/windows.ps1
```

The installer lands in `dist-windows`.

## If something doesn't work

- **It doesn't hear you.** Turn on **Windows Settings > Privacy & security > Microphone > Let desktop apps access your microphone**.
- **A page or an interactive card says WebView2 is missing.** Windows 11 comes with it. If it was removed, get the [Evergreen runtime](https://developer.microsoft.com/microsoft-edge/webview2/) from Microsoft.
- **Nothing opens.** Look for Eevee's icon by the clock. The logs are in `%LOCALAPPDATA%\Eevee\Logs`.
