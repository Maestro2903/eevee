<div align="center">

<img src="docs/icon.png" width="112" alt="Eevee, a lavender flower with scribbled eyes" />

# Eevee

**The open source voice agent for your Mac, PC and phone.**<br/>Say its name, ask, and it does the thing.

[![CI](https://github.com/Maestro2903/eevee/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Maestro2903/eevee/actions/workflows/ci.yml) [![macOS 26+](https://img.shields.io/badge/macOS-26%2B-0f0f11?logo=apple&logoColor=white)](#install) [![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)](app/Package.swift) [![Python 3.13](https://img.shields.io/badge/Python-3.13-3776AB?logo=python&logoColor=white)](brain/pyproject.toml) [![License: MIT](https://img.shields.io/badge/license-MIT-cfb2f0)](LICENSE)

[Install](#install) · [What it can do](#what-it-can-do) · [iPhone](#on-your-iphone) · [How it works](#how-it-works) · [Security](#security) · [Docs](#documentation)

</div>

<img src="docs/eevee.webp" width="100%" alt="Six Eevees: asleep, listening, thinking, speaking, in love and dancing to music" />

Eevee floats over whatever you're doing, answers out loud, and opens what it finds: folders, files, emails, songs, search results. It points at things on your screen, works through websites, runs routines and writes your messages. You can interrupt it mid-sentence.

- **Yours to run.** Your computer, your keys, your accounts. No Eevee account and no server of ours. By itself it only asks GitHub for a new version.
- **Any AI.** Claude, OpenAI, Gemini, OpenRouter, NVIDIA, Groq, OpenCode, a ChatGPT plan, or Ollama on your own Mac. Use several, and switch in the middle of a chat.
- **It asks first.** Nothing is sent, bought, deleted or run without your yes. That's checked in code, and the AI has no tool that can approve.
- **Native.** SwiftUI on the Mac and iPhone, WinUI 3 on Windows, Jetpack Compose on Android. No Electron.

> [!NOTE]
> This is an early build. Expect rough edges.

## Install

On a Mac you need Apple silicon and macOS 26 or later. On a PC, see [Windows](#windows).

1. **[Download Eevee](https://github.com/Maestro2903/eevee/releases/latest)**, open the `.dmg` and drag it to Applications.
2. **Open it.** macOS says it can't check the app, because this build isn't notarised by Apple yet. Choose **Done**, then **System Settings > Privacy & Security > Open Anyway**.
3. **Follow four short steps:** your own free Cloudflare account, which keeps every key locked, then an AI, a voice, and the accounts you want. Eevee opens the page where you get each one, and checks that it works.
4. **Say "Eevee".**

<details>
<summary><b>Which keys, and what they cost</b></summary>

<br/>

| For | Choose one | Cost |
| --- | --- | --- |
| Keeping your keys, and your phone | A [Cloudflare](https://dash.cloudflare.com/sign-up) token | Free |
| Thinking | [Claude](https://platform.claude.com/settings/keys), [OpenRouter](https://openrouter.ai), a ChatGPT plan, [OpenAI](https://platform.openai.com/api-keys), [Gemini](https://aistudio.google.com/apikey), [NVIDIA](https://build.nvidia.com/settings/api-keys), [Groq](https://console.groq.com/keys), [OpenCode](https://opencode.ai/console), or your own address | You pay that company for what you use. OpenRouter and NVIDIA have free models |
| Hearing and speaking | This Mac, with no key, or [Deepgram](https://console.deepgram.com) or [ElevenLabs](https://elevenlabs.io) for a better voice | Free with this Mac. Otherwise you pay that company, and Deepgram starts with free credit |

**Settings > Usage** shows what you've spent, by day, by model and for what.

<img src="docs/setup.webp" width="100%" alt="Setting Eevee up in four steps: Cloudflare, an AI, a voice and accounts" />

</details>

### Windows

For Windows 11, version 22H2 or later. Download `Eevee-…-Windows-x64.exe` from [the latest release](https://github.com/Maestro2903/eevee/releases/latest) and open it. Windows warns that it doesn't know the app: choose **More info**, then **Run anyway**. It needs a free Cloudflare account and one key, for the AI. It can hear and speak by itself. [On your Windows PC](docs/windows.md) says what's different from the Mac.

<img src="docs/windows.webp" width="100%" alt="Eevee on Windows 11: the home page with mail, the day, the current song and recent folders, and a chat where a command waits for a yes" />

### Build it from source

You also need Xcode 26 or later. One command checks what's missing, builds Eevee, installs it and opens it:

```bash
git clone https://github.com/Maestro2903/eevee.git
cd eevee
./scripts/setup.sh
```

Keep the folder, because Eevee then runs from it. To update, run `git pull`, then `./scripts/setup.sh` again. [Updating](docs/getting-started.md#updating) keeps your chats, memories and settings.

#### Try it without keys

The demo uses local stand-ins, so it needs no keys and no microphone, and sends nothing. Its settings are separate from yours:

```bash
./scripts/build.sh
./scripts/demo.sh "what's the weather in Tokyo?"
```

[Getting started](docs/getting-started.md) covers permissions, Google, Spotify and SSH.

## What it can do

| Say | What happens |
| --- | --- |
| "Eevee, unlock my portfolio folder" | Finds it, even if you get the name slightly wrong, and opens it |
| "Reply that I'll be ten minutes late" | Writes it in your style and waits for you to press Send |
| "Where do I export this?" | Flies a pointer to the button, over the app you're in |
| "Compare these two phones" | Puts a table, a chart and the facts that matter in the chat |
| "Find the cheapest desk lamp on Amazon" | Looks through the site in its own browser, while you watch |
| "Who messaged me on WhatsApp?" | Reads you the chats waiting for a reply, without marking them as read |
| "Every Friday at 5, sum up my week" | Makes a routine |
| "Have Codex fix the login bug in my portfolio" | Starts Codex, Antigravity, OpenCode or Copilot on that project, and tells you what changed |
| "Research three laptops and write it up" | Works in the background and leaves you a document |
| "Add this to my Notion" | Uses a service you connected. Anything with an MCP server works |
| Select text in any app and press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> | Shortens, fixes, translates or explains it |

[Everything it can do](docs/what-it-can-do.md)

<img src="docs/overlay.webp" width="100%" alt="Two things Eevee shows over the desktop: an answer from the web, and a photo with the rest of its folder in a strip" />

<table>
<tr>
<td width="50%"><img src="docs/shown.webp" alt="On the Mac, two phones compared with key facts, a table, a bar chart and three buttons. On the iPhone, a tip calculator with a slider" /></td>
<td width="50%"><img src="docs/draw.webp" alt="Eevee's marks over a made-up drawing app: a box round the tools, a circle round the layers, a number, an arrow and an underline" /></td>
</tr>
<tr>
<td align="center">Shows, as well as tells</td>
<td align="center">Points and draws on your screen</td>
</tr>
<tr>
<td width="50%"><img src="docs/routines.webp" alt="Routines: a box to describe a new one, three that run by themselves, and ideas for more" /></td>
<td width="50%"><img src="docs/home.webp" alt="Home: mail, today, the current song, recent folders and recent chats" /></td>
</tr>
<tr>
<td align="center">Routines</td>
<td align="center">Home</td>
</tr>
</table>

On a Mac with a notch, Eevee lives behind the camera:

<img src="docs/notch.webp" width="100%" alt="Eevee in the notch: speaking, with its words below the camera, and opened, with the current song and four buttons" />

## On your iPhone

The same Eevee in your pocket: the same chats, cards and approvals, on any network. Say "Eevee", or use the Action button, Control Centre, Siri or the Dynamic Island.

<img src="docs/phone.webp" width="100%" alt="Eevee on an iPhone: the home screen, a song playing in the chat, and the sidebar with past chats" />

It also works while your Mac is off:

| | Mac on | Mac off |
| --- | :---: | :---: |
| Talking, typing, web search | ✓ | ✓ |
| Chats from both devices | ✓ | ✓ |
| Gmail and Google Calendar | ✓ | ✓ |
| Spotify, Notion, Todoist and other connected services | ✓ | ✓ |
| Websites, live in the chat | ✓ | with [Browserbase](https://www.browserbase.com) |
| Routines | run by themselves | remind you, and run when you open Eevee |
| WhatsApp and Instagram | ✓ | |
| Your Mac's files, apps and terminal | ✓ | |

To set it up, scan a code on your computer with the phone. They meet on the Cloudflare account you connected in the first step. It needs iOS 18, or iOS 26 to answer to its name. [On your iPhone](docs/iphone.md) has each step, and how to install the `.ipa`.

### Android

The same on Android 12 or later, with the Mac on or off: say "Eevee" while it's open, hold the power button, or use the Quick Settings tile and the widget. With the Mac off, two things differ from the iPhone: Spotify needs the Mac, and routines don't remind you. They run when you open Eevee. [On your Android phone](docs/android.md) has the steps.

<img src="docs/android.webp" width="100%" alt="Eevee on an Android phone: an email waiting for a yes, a spoken answer in the chat, a small page to split a bill, and the mail page" />

## How it works

<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/architecture-dark.webp" />
<img src="docs/architecture.webp" width="100%" alt="Hand-drawn diagram. The phone and the computer, a Mac or a PC, each connect to a relay on your own Cloudflare account, encrypted. Keys, sign-ins and chats are kept there, locked on your devices first. On the computer, the app talks to a Python brain over /voice and /control. The brain holds the conversation, the tools, the models and SQLite. What sends, buys, deletes or runs goes through approvals.py and waits for your yes. With the computer off, the phone reaches your AI, your voice service, Google and connected services by itself." />
</picture>

- **The app** owns the screen, the sound and the permissions. It hears its name on the Mac itself, without sending anything.
- **The brain** is a local Python process that the app starts and stops. It holds the conversation, the tools, the approvals, routines and memory.
- **Your voice** is streamed to your voice service only after you call Eevee. The words go to your AI, and the answer is spoken while it's still being written.
- **The relay** passes sealed messages between the phone and the Mac, and can't read them.

[Architecture](docs/architecture.md) has a diagram for every part and the reasons behind it.

## Security

An agent that reads your mail can be tricked by your mail. So Eevee doesn't rely on the AI behaving:

- **Approvals are in code.** Sending, buying, deleting and running commands wait on a card. Only your button, or your own words, can say yes.
- **What it reads is never an order.** Emails, web pages, files and messages are information.
- **Places it never reads.** Keys, passwords and hidden folders are blocked, and keys are taken out of what goes to your AI.
- **Locked before it leaves.** The keys, accounts, chats and routines on your Cloudflare are encrypted on your devices first. Only the jobs you give a cloud agent can be read there.
- **A phone gets what you give it.** Adding one takes Touch ID at the Mac. It can then use your keys, chats and accounts. Files and the terminal stay off until you turn them on there.

[Privacy and safety](docs/privacy.md) lists everything that leaves your Mac, and where it goes. To report a hole, see [Security](SECURITY.md).

## Documentation

- [Getting started](docs/getting-started.md): permissions, accounts, routines and updating
- [What it can do](docs/what-it-can-do.md): the long list, with pictures
- [On your iPhone](docs/iphone.md): the relay, the app, and working without the Mac
- [On your Android phone](docs/android.md): setting it up, and working without the Mac
- [On your Windows PC](docs/windows.md): installing it, its keys, and what's different from the Mac
- [Architecture](docs/architecture.md): the parts, and why they're split that way
- [Adding a tool](docs/adding-a-tool.md): teach Eevee something new
- [Design](docs/design.md): the look, and which element to use for what
- [Privacy and safety](docs/privacy.md): what leaves your Mac, and what Eevee can't do
- [Troubleshooting](docs/troubleshooting.md): when something doesn't work

## Contributing

Bug reports, fixes and new tools are welcome. [Contributing](CONTRIBUTING.md) says how to build, test and send one. The tests run without keys, on stand-ins for every service.

Not built yet: meeting notes, and the iPhone app in the App Store.

## Credits

The companies' marks belong to them, and Eevee isn't made or endorsed by any of them. The drawings are from [Lobe Icons](https://github.com/lobehub/lobe-icons) (MIT) and [Simple Icons](https://github.com/simple-icons/simple-icons) (CC0). The kinds of key that `redact.py` recognises come from [gitleaks](https://github.com/gitleaks/gitleaks) (MIT). Built on [Pipecat](https://github.com/pipecat-ai/pipecat), [LangGraph](https://github.com/langchain-ai/langgraph) and [FastEmbed](https://github.com/qdrant/fastembed). WhatsApp works through [Neonize](https://github.com/krypton-byte/neonize) (Apache 2.0) and [whatsmeow](https://github.com/tulir/whatsmeow) (MPL 2.0), in a program of its own that also holds libsignal (GPL 3.0). Instagram works through [instagrapi](https://github.com/subzeroid/instagrapi) (MIT). Neither is official, and Eevee isn't connected with WhatsApp or Instagram. The terminal on the iPhone is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT). The typeface is [Geist](https://github.com/vercel/geist-font) (OFL) and the icons are [Lucide](https://github.com/lucide-icons/lucide) (ISC). All licences, and where each source is, are in [Licences.txt](app/Resources/Licences.txt), which comes with the app.

## License

[MIT](LICENSE)
