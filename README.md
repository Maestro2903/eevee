<div align="center">

<img src="docs/icon.png" width="112" alt="Eevee, a lavender flower with scribbled eyes" />

# Eevee

A voice agent that lives on your Mac. Say its name, ask, and it does the thing.

[![CI](https://github.com/Maestro2903/eevee/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Maestro2903/eevee/actions/workflows/ci.yml) [![macOS 26+](https://img.shields.io/badge/macOS-26%2B-0f0f11?logo=apple&logoColor=white)](#set-it-up) [![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)](app/Package.swift) [![Python 3.13](https://img.shields.io/badge/Python-3.13-3776AB?logo=python&logoColor=white)](brain/pyproject.toml) [![License: MIT](https://img.shields.io/badge/license-MIT-cfb2f0)](LICENSE)

[What it can do](#what-it-can-do) · [Set it up](#set-it-up) · [How it works](#how-it-works) · [Privacy](docs/privacy.md) · [Docs](#documentation)

</div>

<img src="docs/eevee.webp" width="100%" alt="Six Eevees: asleep, listening, thinking, speaking, in love and dancing to music" />

Eevee is a native SwiftUI app with a local Python brain. It floats over whatever you're doing, answers out loud, and opens what it finds beside it: folders, files, emails, songs and search results. You can interrupt it mid-sentence.

> [!NOTE]
> This is an early build. Expect rough edges.

## What it can do

| Say | What happens |
| --- | --- |
| "Eevee, unlock my portfolio folder" | Finds the folder, even if you get the name slightly wrong, and opens it on screen |
| "What's my latest email?" | Reads you the gist and shows the message |
| "Reply that I'll be ten minutes late" | Writes it in your style and waits for you to press Send |
| "Play Midnight City" | Plays it in Spotify |
| "What's this error?" | Looks at your screen once, and explains |
| "Where do I export this?" | Flies a pointer to the button |
| "Explain this screen" | Circles, boxes, arrows and labels, drawn over the app |
| Select text in any app and press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> | Makes it shorter or clearer, fixes it, translates it or explains it, and puts it back if you choose **Replace** |
| "Teach me to do this" | Points at one step, waits until you've done it, then shows the next |
| "Fill in this form in Safari" | Asks first, then clicks and types in that one app. It asks again before anything is sent, bought or deleted |
| "Who messaged me on WhatsApp?" | Reads you the chats waiting for a reply, without marking them as read |
| "Tell Nachos on WhatsApp I'm running late" | Writes it and waits for your yes before sending. Instagram works the same way |
| "Unsend my last message to Nachos on Instagram" | Shows you the message, and takes it back for everyone when you say "unsend it" |
| "How's my battery?", "Is Bluetooth on?" | Tells you at once. It only looks, so there's nothing to approve |
| A new message arrives | If you turn it on, reads it to you and asks how to answer: nice, like you, blunt, or explicit. It writes the reply in your voice and waits for your yes |
| "Read my last text from Dad" | Opens Messages, once you allow it |
| "What's on my calendar tomorrow?" | Shows your day |
| "Set a ten minute timer" | Sets it |
| "Compare these two phones" | Puts a table, a chart and the facts that matter in the chat, and says which it would take |
| "Show me a red panda", "Show me the trailer" | Pictures and videos in the chat. Tap one to see it large or play it |
| "Make me a tip calculator" | Builds a small thing you can play with, right in the chat |
| "Research three laptops and write it up" | Works in the background and leaves you a document |
| "Compare them with three agents" | Sends out up to four helpers at once, each on its own part, and puts their reports together |
| "Send the trip photos to my phone" | Finds them and copies them to your iPhone |
| "Text Nachos that I'm outside", on your iPhone | Gets the message ready in Messages, and you press Send |
| Any of these, from your iPhone | Does it on your Mac, and shows the answer and whatever needs a yes on your phone |
| "Find the best trains to Goa, in the cloud" | An agent on your own Cloudflare account does it, even while your Mac sleeps, and the result is in your files when it wakes. You turn this on yourself |
| "How much have I spent on you?" | Tells you, by model and by kind of work. **Settings > Spending** has the chart |
| "Every Friday at 5, sum up my week" | Makes a routine, which you see and change under **Routines**. It runs only the ones you add |
| "Find the cheapest desk lamp on Amazon" | Looks through the site in a browser window of its own. It asks before it sends or buys, and you do any signing in |
| "Add this to my Notion" | Uses a service you connected. Notion, Todoist, Linear, LinkedIn and anything else with an MCP server work |
| "Learn this as a skill" | Keeps your way of doing something, and follows it next time |
| "Check my home server" | Proposes an SSH command and runs it when you agree |

- **It asks before anything that matters.** Emails and commands wait on a card for your approval. The model has no tool that can approve them.
- **It remembers.** Facts about you, past chats and the files you give it are searched on your Mac. A fact that changes is corrected, not kept twice, and **Settings > Memory** shows the chat each one came from.
- **Long conversations.** By voice, a chat carries on through the day without starting over. Opening the app starts a new one, and the old ones are a click away. When it gets long, Eevee keeps notes of what you decided and what's still open. 
- **It gets names right.** It expects the people you message, the music you play and your folders. Correct one it misheard, by voice or by editing your message, and it's written right from then on.
- **The Mac's screen from your iPhone.** "Show that on my Mac", "open the Trip folder on my Mac", "close it".
- **Your chats on both.** Go on with a chat on your iPhone while the Mac is off. They're kept locked on your own Cloudflare, where nobody can read them.
- **You choose what it thinks with, and can use several at once.** Claude, OpenRouter, OpenAI, Gemini, NVIDIA, Groq, OpenCode, your ChatGPT plan, or Ollama on your own Mac. Switch models in the middle of a chat, from the box on the Mac or the top of the iPhone. The list shows each one's context, price where it's known, and how full the chat is. It speaks with Deepgram or ElevenLabs.
- **It shows what it costs.** Every call is counted on your Mac, and a finished job tells you its price.
- **Type or talk.** Type, and the answer is written, with the microphone and the voice left alone. Press the voice button or say "Eevee", and it's a conversation out loud. Both are the same chat, and any answer can be read aloud.
- **Talk over it.** It stops speaking, and carries on looking things up. Say "stop" to end everything.
- **Chats carry on.** Open an old one, in the window or over the screen, and go on where you stopped. Rename, pin and search them.
- **Files open the Mac's way.** Quick Look for anything, and a filmstrip through a folder's pictures.
- **Your iPhone works without the Mac too,** if you let it. While the Mac sleeps, Eevee answers from the phone itself, with your own keys and any of your models.
- **Spotify, websites and your connected services too.** Your iPhone plays songs, uses a browser in the cloud and works in Notion or Todoist while the Mac is off, with the sign-ins you made on the Mac. It asks before it changes anything.
- **Your routines on both.** With the Mac off, your iPhone reminds you at the time and runs the routine when you open Eevee.
- **Your keys can live on your own Cloudflare.** They're locked on your Mac first, so Cloudflare can't read them, and your iPhone can use them while the Mac is off.
- **Watch it on the web.** When Eevee uses a website you see the page live in the chat, on the Mac and the iPhone. It browses on your Mac, or in the cloud with your own [Browserbase](https://www.browserbase.com) key.
- **It answers when you call.** Say "Eevee" from across the room and it says "Yeah, boss?", and tells you in a few words when something is done. You choose what it calls you, or turn it off.
- **It stays awake when you shut the Mac,** if you want it to, so music, downloads and your iPhone go on. One switch in the menu bar, no password.
- **It leaves your microphone alone.** The moment another app uses it, Eevee stops listening, and it's back when that's done.
- **Its eyes listen too.** They react to your voice and to what you say.

<img src="docs/overlay.webp" width="100%" alt="Two things Eevee shows over the desktop: an answer from the web, and a photo with the rest of its folder in a strip" />

### In the notch

On a Mac with a notch, Eevee lives behind the camera. While you talk, its face and your voice show on either side and its words appear underneath. Point at the notch for the player, your day and quick buttons, or drop files and pictures on it to ask about them. On other displays it floats, and you can have it float everywhere.

<img src="docs/notch.webp" width="100%" alt="Eevee in the notch: speaking, with its words below the camera, and opened, with the current song and four buttons" />

### On your screen

Eevee points and draws right on top of the app you're using, and your clicks go straight through. Press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>D</kbd> to circle something yourself, then ask about it.

<img src="docs/draw.webp" width="100%" alt="Eevee's marks over a made-up drawing app: a box round the tools, a circle round the layers, a number, an arrow and an underline" />

### In its own window

Eevee can show as well as tell: pictures, videos, charts, tables, maps, steps, code, buttons for what you may want next, and small interactive things it makes on the spot. They stay in the chat, on the Mac and the iPhone.

<img src="docs/shown.webp" width="100%" alt="On the Mac, two phones compared with key facts, a table, a bar chart and three buttons. On the iPhone, a tip calculator with a slider" />

Open the window and Eevee moves into the chat. It comes forward while you talk and sits beside its reply while you type. Switch to another app in the middle of a sentence and it comes along.

<img src="docs/chat.webp" width="100%" alt="A spoken question about the weather, its answer, and Eevee speaking above the box to type in" />

<table>
<tr>
<td width="50%"><img src="docs/home.webp" alt="Home: mail, today, the current song, recent folders and recent chats" /></td>
<td width="50%"><img src="docs/music.webp" alt="Music: playlists as a wall of covers, with the player along the bottom" /></td>
</tr>
<tr>
<td align="center">Home</td>
<td align="center">Music</td>
</tr>
</table>

### By itself, when you ask it to

Describe a routine and it runs at that time: a morning briefing, the messages you haven't answered, the news on a topic. Connect Notion, Todoist, LinkedIn or any other MCP server under **Settings > Tools**, and teach it your way of doing things under **Skills**.

<img src="docs/routines.webp" width="100%" alt="Routines: a box to describe a new one, three that run by themselves, and ideas for more" />

### On your iPhone

The iPhone app talks to the Eevee on your Mac, on any network. It has the same chats, cards and approvals, with your mail and music a swipe away. Take a photo and ask about it. Ask for a file and it opens on the phone, or have it copied there. Send one to the Mac the same way. Look through your Mac's files, watch a film that's on it even on a weak connection, or open a terminal. It can open your iPhone's apps and get calls and texts ready, as far as iOS allows. Say "Eevee", or use the Action button, Control Centre or Siri. It stays in the Dynamic Island, also after you leave the app. Pick up the phone in the middle of a conversation with your Mac, and it carries on there.

<img src="docs/phone.webp" width="100%" alt="Eevee on an iPhone: the home screen, a song playing in the chat, and the sidebar with past chats" />

<img src="docs/phone-more.webp" width="100%" alt="Eevee on an iPhone: in the Dynamic Island over the home screen, a folder of photos that are on the Mac, and a terminal" />

<img src="docs/phone-look.webp" width="100%" alt="Eevee on an iPhone: Music in the colours of the album cover, Settings, and Routines in dark mode" />

Files and the terminal are off until you turn them on, on the Mac, with Touch ID.

It goes through a small relay on your own Cloudflare account, on the free plan. Everything is encrypted between the phone and the Mac, so the relay can't read it. Eevee sets it up from one token, and [the guide](docs/iphone.md) explains each step.

While your Mac sleeps, the phone can still ask an agent in the cloud to look something up, if you [turn that on](docs/iphone.md#while-your-mac-is-asleep).

## Set it up

Eevee is yours to run: your Mac, your keys, your accounts. There's nothing to sign up for with Eevee, and nobody in between.

1. **[Download it](https://github.com/Maestro2903/eevee/releases/latest)**: the `.dmg` for your Mac and, if you like, the `.ipa` for your iPhone.
2. **Open it on your Mac.** Choose what it thinks and speaks with. Sign in, or paste a key from the page it opens, and Eevee checks that it works.
3. **For your iPhone,** paste a Cloudflare token the same way. Eevee puts a small relay on your account and shows a code. Scan it, and the phone works too. There's nothing to type on it.

<img src="docs/setup.webp" width="100%" alt="Setting Eevee up: something to think with and something to speak with, both working, and where to paste a Cloudflare token for the iPhone" />

| For | Choose one | Cost |
| --- | --- | --- |
| Thinking | [Claude](https://platform.claude.com/settings/keys), [OpenRouter](https://openrouter.ai), a ChatGPT plan, [OpenAI](https://platform.openai.com/api-keys), [Gemini](https://aistudio.google.com/apikey), [NVIDIA](https://build.nvidia.com/settings/api-keys), [Groq](https://console.groq.com/keys), or your own address | You pay that company for what you use. OpenRouter and NVIDIA have free models |
| Hearing and speaking | [Deepgram](https://console.deepgram.com) or [ElevenLabs](https://elevenlabs.io) | You pay that company. Deepgram starts with free credit |
| Your iPhone | A [Cloudflare](https://dash.cloudflare.com/sign-up) token, if you want it | Free |

You need an Apple silicon Mac with macOS 26 or later. The iPhone needs iOS 18, or iOS 26 to answer to its name.

The first time you open the Mac app, macOS says it can't check it, because this early build isn't notarised by Apple. Choose **Done**, go to **System Settings > Privacy & Security**, scroll down and choose **Open Anyway**. An iPhone can't open an `.ipa` by itself: [how to install it](docs/iphone.md#from-the-ipa).

### Build it from source

You also need Xcode 26 or later. One command checks what's missing, builds Eevee, installs it and opens it:

```bash
git clone https://github.com/Maestro2903/eevee.git
cd eevee
./scripts/setup.sh
```

Keep the folder, because Eevee then runs from it. To update, run `git pull`, then `./scripts/setup.sh` again. [Updating](docs/getting-started.md#updating) keeps your chats, memories and settings.

### Try it without keys

The demo uses local stand-ins, so it needs no keys and no microphone, and sends nothing. Its settings are separate from yours:

```bash
./scripts/build.sh
./scripts/demo.sh "what's the weather in Tokyo?"
```

[Getting started](docs/getting-started.md) covers permissions, Google, Spotify and SSH.

## How it works

```mermaid
flowchart LR
    subgraph Mac["Your Mac"]
        subgraph App["Eevee.app · SwiftUI"]
            Wake["Wake word<br/>on device"]
            UI["Window, notch, overlay,<br/>character"]
            Audio["Microphone and speaker"]
            Web["Its own browser<br/>WebKit"]
        end
        subgraph Brain["Brain · Python"]
            Voice["Voice loop<br/>Pipecat"]
            Tools["Tools and approvals"]
            Jobs["Background jobs<br/>LangGraph"]
            Know["Memory, files and skills<br/>SQLite, local embeddings"]
            Clock["Routines"]
            Link["Encrypted link<br/>to your iPhone"]
        end
    end
    Wake --> Audio
    Audio <-->|"WebSocket"| Voice
    UI <-->|"WebSocket"| Tools
    Voice --> Tools --> Jobs
    Clock --> Tools
    Tools --> Web
    Tools <--> Plugs["Services you connect<br/>MCP"]
    Voice --> Know
    Voice <--> DG["Your voice service<br/>Deepgram or ElevenLabs"]
    Voice <--> Claude["Your AI<br/>a quick model"]
    Jobs <--> Sonnet["Your AI<br/>a stronger model"]
    Tools <-->|"if you turn them on"| Clouds["Agents on your<br/>Cloudflare account"]
    Clouds <--> Only["Claude"]
    Phone["Eevee on your iPhone"] <-->|"encrypted"| Relay["Relay on your<br/>Cloudflare account"]
    Relay <-->|"encrypted"| Link
    Link <-->|"talking, cards,<br/>files, terminal"| Tools
    Phone <-.->|"by itself, while<br/>the Mac is off"| Claude
    Tools <--> Yours["Accounts you connect<br/>Gmail, Spotify, WhatsApp, Instagram"]
```

The wake word is recognised on your Mac. After it, speech is streamed to your voice service and the words to your AI, and the reply is spoken as it's written. [Architecture](docs/architecture.md) has the details.

## Make it yours

Four shapes, six colours and six voices are in Settings, along with what it remembers about you and what macOS lets it do. The character is drawn live in a Metal shader, with a different act for each state.

<img src="docs/settings.webp" width="100%" alt="Appearance in Eevee's settings: a live preview of each act, four shapes and six colours" />

### What it costs

You pay those companies directly. **Settings > Spending** shows how much, on which days, on which model and for what.

<img src="docs/spending.webp" width="100%" alt="Spending in Eevee's settings, with made-up figures: the total, a bar for each day, and what each model costs" />

## Documentation

- [Getting started](docs/getting-started.md): install, permissions and accounts
- [On your iPhone](docs/iphone.md): set up the relay and the app
- [Architecture](docs/architecture.md): the parts, and why they're split that way
- [Design](docs/design.md): the look, and which element to use for what
- [Adding a tool](docs/adding-a-tool.md): teach Eevee something new
- [Privacy and safety](docs/privacy.md): what leaves your Mac, and what Eevee can't do
- [Troubleshooting](docs/troubleshooting.md)
- [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

## Not built yet

- Meeting notes
- The iPhone app in the App Store

## Credits

The companies' marks belong to them, and Eevee isn't made or endorsed by any of them. The drawings are from [Lobe Icons](https://github.com/lobehub/lobe-icons) (MIT) and [Simple Icons](https://github.com/simple-icons/simple-icons) (CC0). The kinds of key that `redact.py` recognises come from [gitleaks](https://github.com/gitleaks/gitleaks) (MIT). Built on [Pipecat](https://github.com/pipecat-ai/pipecat), [LangGraph](https://github.com/langchain-ai/langgraph) and [FastEmbed](https://github.com/qdrant/fastembed). WhatsApp works through [Neonize](https://github.com/krypton-byte/neonize) (Apache 2.0) and [whatsmeow](https://github.com/tulir/whatsmeow) (MPL 2.0). Instagram works through [instagrapi](https://github.com/subzeroid/instagrapi) (MIT). Neither is official, and Eevee isn't connected with WhatsApp or Instagram. The terminal on the iPhone is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT). The typeface is [Geist](https://github.com/vercel/geist-font) (OFL) and the icons are [Lucide](https://github.com/lucide-icons/lucide) (ISC). Their licences are beside them in `app/Resources`.

## License

[MIT](LICENSE)
