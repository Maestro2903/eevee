# Architecture

Eevee is two processes on one computer: an app that owns the screen, sound and permissions, and a Python brain the app starts and stops. On the Mac the app is SwiftUI, and on a PC it's WinUI 3. What's said here about the Mac holds for the PC too, unless it says otherwise. An iPhone app and an Android app are a second way in to the same brain.

They're split because each is good at different things. The app needs what only the system gives: on-device speech, echo cancellation, its own look, and a safe place for keys. The brain needs the voice and agent libraries, which live in Python.

## The system

| Part | Where | What it does |
| --- | --- | --- |
| Mac app | `app/`, Swift | The screen, sound, permissions and the keychain. It hears "Eevee" and starts the brain |
| Windows app | `windows/`, C# | The same for a PC, with the same brain. Part of it, `windows/Core`, holds everything that isn't Windows itself, so it's tested on any computer |
| Brain | `brain/`, Python | The conversation, the tools, approvals, memory, routines and every AI |
| Relay | `cloud/`, TypeScript | One Worker on your own Cloudflare account. It joins the phone and the Mac, and keeps your keys, sign-ins and chats, locked |
| iPhone app | `phone/`, Swift | The same chat and cards. It also works while the Mac is off |
| Android app | `android/`, Kotlin | The same as the iPhone app, made for Android |

<picture>
<source media="(prefers-color-scheme: dark)" srcset="architecture-dark.webp" />
<img src="architecture.webp" width="100%" alt="Hand-drawn diagram. The phone and the computer, a Mac or a PC, each connect to a relay on your own Cloudflare account, encrypted. Keys, sign-ins and chats are kept there, locked on your devices first. On the computer, the app talks to a Python brain over /voice and /control. The brain holds the conversation, the tools, the models and SQLite. What sends, buys, deletes or runs goes through approvals.py and waits for your yes. With the computer off, the phone reaches your AI, your voice service, Google and connected services by itself." />
</picture>

The drawing is an Excalidraw file, [architecture.excalidraw](architecture.excalidraw). Open it on [excalidraw.com](https://excalidraw.com) to change it.

In the diagrams on this page, blue is the phone, violet your Mac or PC, yellow your Cloudflare account, red what waits for your yes, and grey everybody else.

All four apps together, from the first day on:

```mermaid
sequenceDiagram
    actor You
    box rgba(25, 113, 194, 0.18)
    participant I as iPhone<br/>SwiftUI
    participant A as Android<br/>Compose
    end
    box rgba(200, 140, 0, 0.20)
    participant R as Relay on your<br/>Cloudflare
    end
    box rgba(103, 65, 217, 0.18)
    participant M as Mac<br/>SwiftUI and Python
    participant W as Windows PC<br/>WinUI 3 and Python
    end
    box rgba(130, 138, 146, 0.20)
    participant AI as Your AI and<br/>voice service
    end
    Note over M,W: One of them is enough.<br/>Both run the same brain
    M->>R: Every key and sign-in, locked
    W->>R: The same, in a relay of its own
    M->>I: You scan the Mac's code, once
    W->>A: You scan the PC's code, once
    Note over I,A: Any phone can join<br/>either computer
    You->>M: "Eevee, what's on tomorrow?"
    M->>AI: Your words
    AI-->>M: The answer
    M-->>You: Says it
    You->>I: The same, away from home
    I->>R: Your voice, sealed
    R->>M: Passes it on, and can't read it
    M->>AI: Your words
    AI-->>M: The answer
    M-->>R: The answer, sealed
    R-->>I: Passes it on
    I-->>You: Says it
    Note over M,W: Asleep, or off
    You->>A: "And on Friday?"
    A->>R: My locked keys, please
    R-->>A: The keys, locked
    A->>AI: Your words, straight from the phone
    AI-->>A: The answer
    A-->>You: Says it
    Note over M,W: Awake again
    A->>W: What was said, sealed, through the relay
```

While the computer is off, the phone does without it. A new phone may do this from the moment it's added, and you can turn each part off for each phone. Research in the cloud is off until you turn it on, and is then for every paired phone:

```mermaid
sequenceDiagram
    actor You
    box rgba(25, 113, 194, 0.18)
    participant Phone as iPhone or<br/>Android phone
    end
    box rgba(200, 140, 0, 0.20)
    participant Relay as Your Cloudflare
    end
    box rgba(130, 138, 146, 0.20)
    participant AI as Your AI and<br/>voice service
    participant Out as Google, Browserbase<br/>and your services
    end
    Note over Phone: The Mac or PC<br/>can't be reached
    Phone->>Relay: My locked boxes, please
    Relay-->>Phone: Keys, sign-ins, chats and routines, locked
    Note over Phone: Opens them with<br/>the locks it was given
    You->>Phone: "What's on tomorrow?"
    Phone->>AI: Your words
    AI-->>Phone: Look in the calendar
    Phone->>Relay: Tomorrow's events, with the key to the sign-in
    Relay->>Out: Asks Google Calendar
    Out-->>Relay: The events
    Relay-->>Phone: The events
    Phone->>AI: The events
    AI-->>Phone: The answer, out loud
    Phone->>Out: Websites and connected services, straight from the phone
    Phone->>Relay: The chat, locked again
    opt Research in the cloud is on
        You->>Phone: "Research this for me"
        Phone->>Relay: A job for a cloud agent
        Relay->>AI: Thinks, and searches the web
    end
```

Spotify without the computer works on the iPhone only. WhatsApp, Instagram, the computer's files and its apps need the computer.

The app and the brain both run on your Mac or PC. [Privacy](privacy.md) lists everything that leaves it.

## What the tools reach

```mermaid
sequenceDiagram
    actor You
    box rgba(130, 138, 146, 0.20)
    participant AI as Your AI
    end
    box rgba(103, 65, 217, 0.18)
    participant Tools as tools.py on your<br/>Mac or PC
    end
    box rgba(194, 37, 92, 0.18)
    participant Gate as approvals.py
    end
    box rgba(130, 138, 146, 0.20)
    participant World as Files, apps<br/>and services
    end
    You->>AI: What you want, from any of your devices
    AI->>Tools: Picks a tool
    alt It only looks, opens or plays something
        Tools->>World: Straight away
        World-->>Tools: What it found
    else It sends, deletes, invites, runs or uses something
        Tools->>Gate: Proposes it
        Gate->>You: A card with exactly what will happen, on the computer and the phones
        alt You say yes
            You->>Gate: Yes
            Gate->>World: Does it
        else You say no
            You->>Gate: No
            Note over Gate: Nothing happens
        end
    else A website or a connected service
        Tools->>World: Reads straight away
        Tools->>Gate: Before Send, Buy, Delete or any change
        Gate->>You: A card
    else It remembers something, or keeps a routine or a skill
        Tools->>World: Straight away, if you asked for it
        Tools->>Gate: If it has read someone else's text since
        Gate->>You: A card
    end
    Tools-->>AI: What happened
    AI-->>You: Says so
```

| Straight away | Only after your yes |
| --- | --- |
| Reading files, mail, messages, the screen, the web and GitHub | Sending an email or a message, or taking one back |
| Opening things, music, timers, an event without guests | Inviting guests, changing or deleting an event |
| Showing a file on your phone, or copying one to it | Running a command, here or over SSH |
| Opening an app on the phone, or getting a call or message ready | Running a shortcut on the iPhone |
| Looking through sites, and reading from a service you connected | Clicking and typing in one app, and again before Send, Buy or Delete |
| Remembering something, or keeping a routine or a skill, when you ask | Having a coding agent work on one project |

## One question, start to finish

```mermaid
sequenceDiagram
    actor You
    box rgba(103, 65, 217, 0.18)
    participant App as Mac or Windows app
    participant Brain as Python brain
    end
    box rgba(130, 138, 146, 0.20)
    participant DG as Your voice<br/>service
    participant AI as Your AI
    end
    You->>App: "Eevee, reply that I'll be late"
    Note over App: Hears its name on the<br/>computer itself: Apple's<br/>speech on a Mac,<br/>sherpa-onnx on a PC
    App->>Brain: Opens /voice and streams the sound
    Brain->>DG: Sound
    DG-->>Brain: Words, as you speak
    Brain-->>App: Captions
    Note over Brain: Decides you have<br/>finished, not paused
    Brain->>AI: Your words, memories and the tools
    AI-->>Brain: Call draft_email
    Brain-->>App: A card with the draft
    Note over You,App: Nothing is sent yet
    You->>App: Press Send, or say "send it"
    App->>Brain: Your approval
    Note over Brain: Checked in code,<br/>then sent through Gmail
    Brain-->>App: The card says it was sent
```

## The connection

The app launches the brain and hands it settings and keys on standard input, so they never appear in the process list. The brain listens on `127.0.0.1` with a new random token at each launch. It refuses anything without the token, and anything that sends an `Origin` header, which every browser does.

Two WebSockets run between them:

- `/voice` carries raw audio both ways.
- `/control` carries JSON: captions, cards, approvals, and requests only the app can carry out.

## The phone

```mermaid
sequenceDiagram
    box rgba(25, 113, 194, 0.18)
    participant P as iPhone (Link.swift) or<br/>Android (Link.kt)
    end
    box rgba(200, 140, 0, 0.20)
    participant R as Relay on your<br/>Cloudflare
    end
    box rgba(103, 65, 217, 0.18)
    participant C as link.py on your<br/>Mac or PC
    end
    C->>R: Connects out, with the computer's key
    P->>R: Connects out, with the phones' key
    R-->>P: Your computer is here
    P->>C: A new public key, and proof of the pairing secret
    C->>P: A new public key, and proof too
    Note over P,C: Both work out the same new keys. The relay can't.
    P->>C: Sealed: words, sound, approvals
    C->>P: Sealed: answers, sound, cards
```

Nothing on the Mac is open to the internet. The Mac and the phone both connect out to a relay, a Cloudflare Worker. One of its five Durable Objects, `Link` in `cloud/src/index.ts`, passes bytes from one to the other. It sleeps while nothing is sent, which keeps it inside the free plan.

`link.py` is the Mac's end. `phone/Eevee/Link.swift` is the iPhone's and `android/…/core/Link.kt` Android's, and both speak the same. `brain/tests/alike/link.json` holds an example that the Mac's end and Android's have to agree on. Each connection makes new X25519 keys, mixes in the secret from pairing (HKDF, SHA-256), and seals every message with ChaCha20-Poly1305 and a counter. So the relay can't read a message, change one, repeat one or leave one out. The code on the screen holds a secret that is replaced as soon as it has been used.

When it connects, a phone says its name and what kind it is, so Eevee knows what it can do there. A phone then has its own place at `/control` and `/voice`, like the app on the Mac. `FROM_PHONE` in `server.py` is everything it may ask for, and `hub.py` decides which events it's told. What needs the Mac, such as the calendar or the screen, still goes to the app there.

There's one conversation, in one place at a time. When the user talks or types on the phone, a conversation on the Mac ends and goes on there, because the phone is the one in their hand. If the phone only thinks it heard its name, it leaves the Mac alone.

With **Answer out loud** off, Eevee does visible things on the Mac without a word. Someone on their phone can't see that screen, so `quiet()` in `tools.py` always lets Eevee speak there, and files open on the phone, unless they ask for the Mac's screen.

### Files and the terminal

These don't go through `/control`, because they aren't Eevee's to use. `link.py` handles them itself, and only for a phone that was given them in the Mac's Settings:

- **The terminal** (`shell.py`) is a login shell in a terminal of its own, with none of Eevee's keys in its surroundings. The phone says how much it has drawn, and a program that prints without end waits for it. The last 256 KB are sent again when the phone comes back.
- **Files** (`reach.py`) are asked for by number: a folder, a small picture, a piece of a film, or a part of a file. Links are followed before a place is checked.

### Films on a weak connection

```mermaid
sequenceDiagram
    box rgba(25, 113, 194, 0.18)
    participant Player as The phone's<br/>player
    participant Phone as MacFiles.swift<br/>or MacFiles.kt
    end
    box rgba(103, 65, 217, 0.18)
    participant Brain as films.py, reach.py,<br/>pace.py
    participant Maker as Films.swift on a Mac,<br/>Films.cs on Windows
    end
    alt iPhone
        Player->>Phone: The next piece, in this quality
        Phone->>Brain: Asks for it, encrypted, through the relay
        Note over Brain: Checks the place
        Brain->>Maker: Make this piece
        Maker-->>Brain: 3.2 s of film, in one of up to six qualities
        Brain-->>Phone: The most urgent first, no more than the line can take
        Phone-->>Brain: A receipt for what came
        Phone-->>Player: The piece, downloaded once for all who want it
        Note over Player: Picks the next quality by<br/>how fast this one came
    else Android
        Player->>Phone: The next part of the file
        Phone->>Brain: Asks for it, encrypted, through the relay
        Brain-->>Phone: The film as it is
        Phone-->>Player: Plays it in its own quality
    end
```

**On the computer.** It works as Plex and Jellyfin do. The brain starts the app's own program with `--films`. That reads the film and makes the pieces an iPhone asks for, each in the quality it asks for. It keeps three pieces ahead and stops when nobody asks for three minutes.

- **On a Mac,** `Films.swift` uses the Mac's video chip: HEVC, or H.264 where there is none, as in a virtual machine. HDR becomes SDR, and slow motion plays at up to 60 frames.
- **On a Windows PC,** `Films.cs` makes the same pieces with Windows' own encoder (Media Foundation), in H.264. `Fragments.cs` packs the pieces.

`pace.py` is a small version of Google's BBR, for every phone and both computers. The phone says how much has arrived, which gives the speed and the delay of the line. No more is sent than the line holds, so when you swipe on, nothing old is in the way. What's on the screen goes first, then small pictures, then what comes next, then copies.

**On an iPhone.** Apple's player can only change quality by itself when it fetches the pieces over HTTP. So the iPhone has a small server for its own player. It listens on 127.0.0.1 only, and only answers addresses with a secret made at each start. Three things were learned by trying:

- The player starts at the lowest quality as soon as its picture is on screen, unless `preferredMaximumResolution` is set before it loads.
- It never uses qualities whose sound has fewer channels than the others.
- It fills its store with poor quality and stays there, so the store is kept short until the right quality is reached.

The first quality is the best one whose first piece arrives in about a second, judged by the last speed measured on Wi-Fi or on mobile data. A computer with an older Eevee still plays the old way.

**On an Android phone.** `MacSource.kt` gives Android's own player (Media3) the film as it is, half a megabyte at a time, and tries again when the line drops. It has one quality, the film's own, so a large film can stutter on a slow line.

### Sending files both ways

```mermaid
sequenceDiagram
    actor You
    box rgba(25, 113, 194, 0.18)
    participant Phone as iPhone or<br/>Android phone
    end
    box rgba(103, 65, 217, 0.18)
    participant Brain as Brain on your<br/>Mac or PC
    end
    You->>Phone: "Send the ticket to my phone"
    Phone->>Brain: Your words
    Note over Brain: Finds the file, and<br/>checks that this phone<br/>was given Files
    Brain->>Phone: take_files: name, place and size
    loop Until it's all there
        Phone->>Brain: The next part, please
        Brain-->>Phone: Up to 1 MB, in small messages
    end
    Phone->>Brain: It's saved
    Brain-->>Phone: "It's on your phone"
```

`pocket.py` offers the file and the phone fetches it (`Handover.swift`, or `MacFiles.kt` on Android). The phone does the asking, so after a lost connection it goes on from the part it has. If the phone is away, the file's path waits in `for the iPhone.json` and is offered when the phone is back.

The other way, the phone sends a file in pieces and `take()` in `reach.py` puts them together. The size on disk says how much has arrived. It only ever makes a new file, in `~/Eevee/From iPhone`, and never replaces one. This works without **Files** turned on, as a photo does, because it opens nothing on the Mac.

### The phone's own apps

`use_iphone` asks the phone through `hub.ask_phone` and waits for its answer. On the iPhone, `PhoneApps.swift` opens another app by its address, such as `maps://`, or gets a call or message ready. `PhoneApps.kt` does it with Android's intents. Neither system lets an app press anything in another, so the user presses the last button. A shortcut can do anything it was built to, so it waits for a yes first. Contacts are looked up on the phone, and only names go back.

## Setting up

```mermaid
sequenceDiagram
    actor You
    box rgba(103, 65, 217, 0.18)
    participant App as Setup.swift on a Mac,<br/>SetupPage.cs on Windows
    end
    box rgba(200, 140, 0, 0.20)
    participant CF as Your Cloudflare
    end
    box rgba(130, 138, 146, 0.20)
    participant Co as Your AI and<br/>voice service
    end
    box rgba(25, 113, 194, 0.18)
    participant P as iPhone or<br/>Android phone
    end
    Note over App: 1. Cloudflare
    You->>App: Paste one token
    App->>CF: Which account is this token for?
    App->>CF: Is Eevee's relay there already?
    opt Another computer's relay is there
        App->>You: May I take it over?
    end
    App->>CF: Uploads the relay, with its two keys
    CF-->>App: The relay answers
    App->>CF: Two locked boxes for keys
    Note over App: 2. AI
    You->>App: Paste a key, or sign in
    App->>Co: The smallest real request, for a key
    Co-->>App: It works
    App->>CF: The key, locked
    Note over App: 3. Voice
    alt A voice service
        You->>App: Paste a key
        App->>Co: The same test
        App->>CF: The key, locked
    else The computer's own voice
        You->>App: Choose it. No key, no test
    end
    Note over App: 4. Accounts, all optional
    You->>App: Show the code for my phone
    App->>You: Touch ID on a Mac, Windows Hello on a PC
    App-->>P: You scan the code
    P->>App: Joins through the relay
    App->>P: The locks it may have. It works by itself from now on
```

`Setup.swift` is the first run, in four steps: Cloudflare, AI, voice, accounts. Where it goes on is worked out from what works, not from a saved step. `KeysPage.swift` is **Settings > Models and keys**. `KeyRing.swift` holds what's shown there. `Keys.swift` knows each service: how its keys are written, where to get one, and the smallest real request that shows whether one works. Only asking whether a key exists isn't enough, because a key without credit exists too.

Cloudflare has to be done first. Only someone whose keys were on the computer before this step existed can choose **Not now**. The computer's own voice needs no key.

`RelaySetup.swift` puts the relay on the user's Cloudflare account through Cloudflare's own API: find the account, upload the Worker with its two keys, turn on its address, wait until it answers. The Worker is `cloud/relay.js`, which is `cloud/src` packed into one file by `npm run bundle`. CI packs it again and compares, so what ships is what's in the source. An update keeps the keys that are there, so paired phones stay paired. `scripts/cloud.sh` does the same from a terminal.

If a relay is already on the account, the app asks it whether it accepts this computer's key (`isMine`). If it doesn't, the app asks you before it takes the relay over, because the other computer's phones and keys would stop working. A Mac's relay is called `eevee-link` and a PC's `eevee-pc`, so the two can share an account, each with keys of its own.

The code the phone scans carries the relay's address, the key that lets phones in there, and a secret for pairing. Your AI and voice keys aren't in it. Before it's shown, the Mac asks for Touch ID and a PC for Windows Hello. The new phone then has **Works without this Mac**, **Google**, **Chats** and **Accounts** at once (`ALONE` in `link.py`). **Files** and **Terminal** have to be turned on by themselves.

`SignIn.swift` signs in with OpenRouter or a ChatGPT plan. The browser comes back to a listener on `127.0.0.1` that takes one answer at one unguessable path. PKCE makes the code in it useless to anyone else.

## Any AI, in one place

Everything in the brain speaks Claude's message format. `minds.py` holds the list of companies, and a translator that sits under the Claude client as its transport. For any other AI it turns each request into OpenAI's Chat Completions or Responses format, and the answer back again, streaming included. So the voice loop, jobs, helpers, search and memory are written once.

- **What a company wants kept**, such as Gemini's thought signatures or OpenAI's encrypted reasoning, is remembered by tool call and sent back with it.
- **Web search** is Claude's own tool. For the others the translator offers a `web_search` function, runs that company's search when it's called, and gives back the answer with its sources.
- **A model that can't follow a schema** is asked in words after its first refusal. A picture never goes to a model that can't see.
- **Several companies at once.** `Switch` holds a client for each. A model's name carries its company (`claude::claude-sonnet-5-6`), so a job that began with one stays there when you switch the chat. Nothing restarts.
- **What only Claude does** says so: using an app.

`voices.py` does the same for hearing and speaking, on Pipecat's own Deepgram and ElevenLabs services.

## The phone on its own

```mermaid
sequenceDiagram
    box rgba(103, 65, 217, 0.18)
    participant PC as Mac or<br/>Windows PC
    end
    box rgba(200, 140, 0, 0.20)
    participant Relay as Your Cloudflare
    end
    box rgba(25, 113, 194, 0.18)
    participant Phone as iPhone (Alone.swift)<br/>or Android (Alone.kt)
    end
    box rgba(130, 138, 146, 0.20)
    participant AI as Your AI
    participant Voice as Your voice service
    end
    PC->>Phone: The lock, sealed, each time it connects
    Note over Phone: Kept in the iPhone's keychain<br/>or Android's Keystore
    Note over PC: Sleeps, or is off
    Phone->>Relay: The keys, please
    Relay-->>Phone: The keys, locked
    Phone->>Voice: Sound
    Voice-->>Phone: Words
    Phone->>AI: What you said
    AI-->>Phone: The answer
    Phone->>Voice: The answer
    Voice-->>Phone: Eevee's voice
    Note over PC: Wakes
    Phone->>PC: What was said
```

With **Works without this Mac** on, `link.py` hands the phone the lock of its keys, the chosen model and voice, and a prompt (`alone_prompt` in `persona.py`) each time it connects. The phone fetches the locked keys from your Cloudflare itself. Only where the keys haven't moved there yet does it get them over the link. When the Mac can't be reached, `PhoneModel` sends what it would have told the Mac to `Alone.swift`, which answers with the same events. So the screen, the Dynamic Island and the wake word work as before.

- `Thinker.swift` speaks the three formats. `Speech.swift` listens over a WebSocket, decides when a turn is over, and has each sentence spoken as soon as it's written.
- `OwnKeys.swift` keeps the lock (`kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly`) and fetches the keys. They're only in memory, and fetched again when they're over an hour old. The companies' addresses are built in, so nothing the phone is told can send a key elsewhere, and redirects aren't followed.
- The phone keeps the lock only as long as each connection says it may.
- On Android the same parts are in `alone/`. `Own.kt` is the one door between them and the rest of the app, and `Eevee.kt` gets the same events from it as from the Mac. The lock is kept by the Keystore, only while the phone has a screen lock, and gone when it's turned off.
- The rules on addresses, echoes and joining routines exist in Python, Swift and Kotlin. `brain/tests/alike` and the tests named after them hold examples that all three have to pass. What may be pressed on a page is in `BrowserRules.swift`, `Rules.kt` and `Rules.cs`, and tests compare the page scripts of the other two with the Mac's.
- It has `show_in_chat` too, without pictures, videos and links. The Mac checks those cards again when it takes the conversation over.

## Keys on Cloudflare

```mermaid
sequenceDiagram
    box rgba(103, 65, 217, 0.18)
    participant PC as Mac (KeyVault.swift) or<br/>Windows PC (Vault.cs)
    end
    box rgba(200, 140, 0, 0.20)
    participant Relay as Your Cloudflare<br/>keys.ts
    end
    box rgba(25, 113, 194, 0.18)
    participant Phone as iPhone (OwnKeys.swift) or<br/>Android (OwnKeys.kt)
    end
    Note over PC: Makes a lock<br/>for each box
    PC->>Relay: Two locked boxes, "ai" and "mac"
    Note over Relay: Never sees a lock
    PC->>Phone: The lock of "ai", over the encrypted link
    Phone->>Relay: The "ai" box, please
    Relay-->>Phone: "ai", locked
    Note over PC: Starts again
    PC->>Relay: Both boxes, please
    Relay-->>PC: Both, locked
```

`KeyVault.swift` moves the keys and sign-ins in the keychain into two boxes, `ai` and `mac`, each with a lock of its own. `cloud/src/keys.ts` stores them in a Durable Object. Unlike Google's sign-in, nothing is opened there: the devices fetch a box, open it in memory, and call the companies themselves. So a voice conversation isn't slower, and the relay holds nothing it could read.

- **What stays on the Mac:** the locks themselves, the pairing with each phone, the relay's two keys (`cloud.json`) and the Cloudflare token.
- **One door:** every part of the app reads keys with `Keychain.read`. With the vault on, that answers from memory.
- **The only place:** there's no switch. Keys left on a Mac move as soon as Cloudflare is connected, and every new one goes there. If it can't be reached at that moment, the next start finishes the move.
- **Never lost:** the Mac's copies are deleted only after the boxes were read back and compared. A new key waits in the keychain until it's saved.
- **In turn:** each save says which version it changes. If that isn't the newest, the relay refuses, and the Mac fetches and joins them first.
- **When the relay changes:** if the boxes are gone after the relay was set up again, the keys go back into the keychain first and are then moved again, so they're never only in memory. Keys that this computer can't open are only replaced after you say so.
- **Who gets in:** the Mac to both boxes. A phone needs its pass and **Works without this Mac**, and only gets `ai`.

## Accounts on both devices

```mermaid
sequenceDiagram
    box rgba(103, 65, 217, 0.18)
    participant M as Mac or Windows PC<br/>logins.py
    end
    box rgba(200, 140, 0, 0.20)
    participant R as Relay<br/>keys.ts
    end
    box rgba(25, 113, 194, 0.18)
    participant P as iPhone or Android<br/>CloudLogins.swift, .kt
    end
    box rgba(130, 138, 146, 0.20)
    participant S as Spotify,<br/>Notion, others
    end
    M->>P: The lock, over the sealed link, if this phone may
    M->>R: One sealed row for each account
    P->>R: This row says "being renewed by me", if it's still change 7
    R-->>P: Change 8
    P->>S: The old refresh token
    S-->>P: New tokens
    P->>R: The row with the new tokens, if it's still change 8
    M->>R: What's in the row now?
    R-->>M: The new tokens
```

Many services give a new refresh token each time and refuse the old one. Two devices that both renewed would sign each other out. So the row is the one truth while a phone has **Accounts**:

- **Hold it first.** A device writes a hold with an end time into the row before it uses the token. If the row changed, it fetches it again. If someone else holds it, it waits. For MCP services this is the lock of the Python library itself, in its own format, so both sides understand each other.
- **No relay, no renewal.** If the hold can't be written, the token isn't used. One that still works goes on working: a relay that doesn't answer is left alone for a minute. When no phone has **Accounts** any more, the Mac renews by itself again.
- **A hold ends.** Each device counts at most two minutes from when it first saw it, whatever end time is written there, so a wrong clock can't block the other one.
- **Kept first, sent second.** What a renewal gave is written to the device's own keychain before it goes to the relay, with a mark of what it replaces. If the app stops or the relay is away in between, it's sent as soon as the relay answers, also while the Mac is awake, and the used-up one never comes back over it.
- **Refused isn't signed out.** When a service refuses a token, the device first looks whether the other one renewed it, or began to and couldn't save it. Only otherwise is the account signed out.
- **A number inside the seal only rises,** so the relay can't pass off an old row as the newest.
- **The Mac decides what's there.** It adds and removes rows, and never removes one that is being renewed or that changed since it looked. A phone may only change the ones it finds. Programs that run on the Mac, and their keys, are never put there.
- **Taking the right away** shuts the phone out first. Then the Mac waits for a renewal that is under way, fetches the newest, makes a new lock and gives it to the phones that stay. The relay takes the new lock only if nothing changed since the Mac read it, and empties itself in the same step.

On the phone `OwnServices.swift` is a small MCP client with the same loop as `plugs.py`, `OwnSpotify.swift` speaks to Spotify's web API, and `Browser.swift` runs the loop of `browser.py`. `CloudBrowser.swift` and `BrowserRules.swift` are the same files on both, so a page is read and judged in the same way. `Alone.ask` puts what would change something on a card and waits. A spoken yes counts too, in words that fit the card (`CloudGoogle.isYes(_:to:)`, like `_YES` in `approvals.py`), once the card has been up long enough to read. A plain "yes" isn't enough for a service or a website, because it may answer something else, and a tapped choice never is. Face ID is asked for where the button would.

The relay is updated with one Cloudflare token, which the Mac keeps in its keychain after it was pasted once. When a new version of the app brings a newer relay, the app puts it in place while nothing is going on, and only if the relay still accepts this Mac's own key, so an older Mac never takes it from a newer one. A token is forgotten only when Cloudflare itself says it's no longer valid, never because of an error on the way.

## Chats on both devices

```mermaid
sequenceDiagram
    box rgba(103, 65, 217, 0.18)
    participant M as Mac or Windows PC<br/>carried.py
    end
    box rgba(200, 140, 0, 0.20)
    participant R as Relay<br/>chats.ts
    end
    box rgba(25, 113, 194, 0.18)
    participant P as iPhone or Android<br/>CloudChats.swift, .kt
    end
    M->>P: The lock, over the sealed link, if this phone may
    M->>R: Chat 7, sealed, "I had change 41"
    R-->>M: Change 42
    P->>R: What's new after 41?
    R-->>P: Chat 7, sealed, change 42
    P->>R: Chat 7 with more in it, "I had change 42"
```

- **Off until a phone has `chats`.** A new phone has it at once, because Touch ID comes before its code. Until then nothing is sent. When a phone loses it, the relay shuts it out, the Mac fetches what's there, wipes the relay and starts again under a new lock, which the other phones get over the sealed link. Each step is written down first, so it's finished after a restart too.
- **The relay holds sealed text and a number for each change.** AES-256-GCM with the chat's own id bound in, so a chat can't be passed off as another. A count inside the seal means an older copy is never taken for a newer one.
- **A write says which change it is based on.** If there's a newer one, the device fetches it, joins the two by the ids of their messages, and writes again. So both can add at once and nothing is lost.
- **Deleting wins, and is sealed too.** A device deletes a chat only when the lock proves that another of the user's devices did. The relay's word isn't enough.
- **Each relay has a mark of its own.** After it was set up again the mark is another one, so every device sends its chats again. Nothing is lost, because messages are always joined, never replaced.
- **The lock has a name.** Each request carries it, and the relay answers 423 to a device that still has the old lock.
- Cards with files on the Mac are taken out before sealing (`without_files`). What comes back is checked as what a phone sends: only the user's and Eevee's words, cards it could have made itself, and no links that no search found.

## Google

```mermaid
sequenceDiagram
    box rgba(103, 65, 217, 0.18)
    participant PC as Mac or<br/>Windows PC
    end
    box rgba(25, 113, 194, 0.18)
    participant Phone as iPhone or<br/>Android phone
    end
    box rgba(200, 140, 0, 0.20)
    participant Relay as Your Cloudflare<br/>google.ts
    end
    box rgba(130, 138, 146, 0.20)
    participant Google as Gmail and<br/>Google Calendar
    end
    Note over PC: You sign in with Google
    PC->>Relay: The sign-in, locked
    Note over Relay: Can't open it alone
    PC->>Phone: The key, over the encrypted link
    Phone->>Relay: "My newest mail", with the key
    Note over Relay: Opens the sign-in<br/>for this one request
    Relay->>Google: Asks for the mail
    Google-->>Relay: The mail
    Relay-->>Phone: The mail
    PC->>Relay: The same way, with the same key
```

`Google.swift` on the Mac signs in with the user's own Desktop client and PKCE, seals the refresh token (AES-GCM) and puts it on the relay. `cloud/src/google.ts` holds it in a Durable Object of its own, opens it in memory with the key that comes with each request, and speaks to Google. So there's one place that knows Gmail's and Calendar's formats, for both the Mac and the phone.

- **Who gets in:** the Mac, and phones it lists. A phone needs its pass, which comes from its pairing secret, and the key.
- **Sending once:** every email has a number of its own. If it isn't clear whether Google took it, the same number is never sent again.
- **The Mac's calendar:** `EeveeModel.agenda` asks EventKit and the relay at once and joins them. An event that's in both is shown once, and so are copies from calendars that can't be changed. Each event gets a handle that `change_event` and `delete_events` use, and the app only knows the ones it has shown. If one can't be read, Eevee says which.
- **Drafts:** what the user types in a card goes to the brain as `edited`, so `change_draft` builds on it. A phone's edit can't add a file from the Mac, and every path is checked again when it's sent.
- **A yes first:** `google.py` stands in for `mail.py`, so the Mac's `Approvals` work as before. On the phone, `Alone.swift` can only propose. `PhoneModel.carryOut` runs when the user presses the card's button or says yes in so many words.

## Staying in reach

A sleeping Mac can't be reached. `Awake.swift` holds off idle sleep while a phone is paired, as chosen in Settings. When the Mac sleeps all the same, the brain leaves the relay first, which tells the phone at once, and it's back as soon as the Mac wakes. A Mac that fell asleep without saying so still seems to be there, so the phone takes silence to mean asleep and goes on asking. Only an answer from the Mac itself says that the phone was removed.

With the lid closed, macOS sleeps whatever an app asks for. `Lid.swift` turns that off through the kernel's own switch for it (`kPMSetClamshellSleepState`), which needs no password. The switch belongs to nobody, so it would stay on if Eevee crashed. That's why a second, tiny process holds it, which is Eevee started with another argument. It ends, and lets go, when its line to the app closes, however the app came to its end. `Awake.swift` also lets go at 20% battery and when the Mac gets hot.

## The microphone

`AudioIO.swift` hears in two ways. Waiting to be called, it records as any app does (`AVCaptureSession`). In a conversation it uses Apple's voice processing, which takes Eevee's own voice out. That turns the Mac's microphone into raw channels for every other app and lowers their sound, so it's on only then. It takes a second to start, so it starts when you've finished your first sentence, and the plain microphone goes on until the clean one delivers. While Eevee speaks in that second, the plain one is silenced, because nothing takes its voice out there.

An open microphone keeps a Mac awake. So Eevee also lets go of it when the screen turns off, unless the Mac is being kept awake for a phone.

`MicShare.swift` is told by Core Audio when another app starts to record. Eevee lets go of the microphone at once, and takes it back a second after the other app is done. Asked for by its shortcut, it listens all the same. On the iPhone, iOS decides who has the microphone: Eevee stops when it's interrupted, and when the user leaves the app.

## Light on the Mac and the phone

Measured on a MacBook, listening for its name with nothing else going on: the app holds about 50 MB and the brain about 150 MB.

- **Libraries come late.** The brain loads LangGraph with the first background job, and the search model with the first search (`Embedder` in `knowledge.py`). The model leaves after five quiet minutes, as in [Immich](https://github.com/immich-app/immich).
- **Memory goes back.** macOS keeps freed memory with a program in case it's needed again. The app starts the brain with `MallocSpaceEfficient`, which hands it back. With the search model loaded and left again, that's 148 MB and not 426.
- **Silence costs nothing.** Speech recognition only gets sound when there is some, with the half second before it (`Hush` in `WakeWord.swift` and `NameEar.kt`), and in pieces of 80 ms on the Mac and iPhone.
- **Nothing is drawn that can't be seen.** A covered window pauses the character. On Android it turns at 30 frames a second, and rests after half a minute.

## Without a voice service

With **This Mac** chosen, the two socket connections to Deepgram or ElevenLabs are replaced by the app itself. `near.py` takes their place in the voice loop, sends the sound on over the control socket, and `NearVoice.swift` answers with words from Apple's `SpeechTranscriber` or with sound from `AVSpeechSynthesizer`. Each sentence gets a listener of its own: one that is kept open swallows the last words of the second sentence. A finished sentence takes about a tenth of a second.

Dictation into other apps uses the same engine and never reaches the brain, unless the user lets their AI tidy it. `Handing.swift` puts the words on the clipboard as a promise, pastes, and gives the old clipboard back once the other app has really read them.

## Coding agents

`coders.py` starts an agent that the user has installed and signed in to. Eevee never sees that sign-in, and the agent gets none of Eevee's keys.

```mermaid
sequenceDiagram
    actor You
    box rgba(103, 65, 217, 0.18)
    participant E as Brain on your<br/>Mac or PC
    end
    box rgba(130, 138, 146, 0.20)
    participant A as Codex, Antigravity,<br/>OpenCode or Copilot
    end
    box rgba(103, 65, 217, 0.18)
    participant P as One Git project
    end
    You->>E: "Have Copilot fix the login bug"
    E->>You: Card with the project and the task
    You->>E: Yes
    Note over E,A: Put in a wall first: a sandbox on a Mac,<br/>an account of its own on Windows
    E->>A: Starts it, and gives it the task
    A->>P: Changes files. On Windows, in a copy
    opt Antigravity, OpenCode or Copilot. Codex works within fixed limits
        A->>E: May I run "npm test"?
        E->>You: Card with the command
        You->>E: Allow or cancel
    end
    A->>E: What it did
    E->>P: Which files changed?
    E->>You: "It's fixed. Two files changed."
```

- Antigravity, OpenCode and Copilot speak the [Agent Client Protocol](https://agentclientprotocol.com). Each question they ask comes to `judged`: changing a file in the project goes through, a private file or `.git` never does, and everything else waits on a card. They run in a macOS sandbox that lets them write only to the project, their own history and temporary folders. They can't touch `.git`, their own program or settings, or open another app, and they can't read keys, browsers, messages or other agents' sign-ins. OpenCode keeps the commands you told it to always allow in its history, which has to stay writable, so a command you allow could add to them.
- Codex has a sandbox of its own. It gets a profile with the same private places closed and no internet for its commands.
- A command from an agent is approved with **Allow** on its card. Saying "yes" isn't enough, because that could have been meant for something else.
- `git status`, which finds out what changed, runs in a sandbox too: a project's Git settings can name programs to run.
- Stopping one ends everything it started, also what it put in the background.

On Windows there's no such wall to ask for, so `fence.py` makes an account for the agents, as Codex and Anthropic's sandbox-runtime do. Windows asks for an administrator once. The account isn't on the sign-in screen, and can't be used over the network or by the Task Scheduler. Its password is made up, and locked with DPAPI for the user.

```mermaid
sequenceDiagram
    box rgba(103, 65, 217, 0.18)
    participant P as Your project
    participant E as Brain on your<br/>Windows PC
    participant C as The copy
    end
    box rgba(130, 138, 146, 0.20)
    participant A as The agent, in an<br/>account of its own
    end
    E->>C: Copies the files Git knows, and<br/>the history of this branch
    E->>A: Starts it in the copy
    A->>C: Changes files, runs commands
    E->>A: Ends everything it started
    E->>C: What's different?
    E->>P: Puts in the changed files, one by one
    E->>C: Deletes it
```

- **The project is never opened to the agent.** `handover.py` copies it, and looks at each file that comes back: only ordinary files, no links, no names that mean something else to Windows, nothing in a `.git`, nothing Git would ignore, and nothing where the user changed the file meanwhile. If most files are gone, none is deleted.
- **What it may read.** An account reads nothing of another one's user folder. `workshop.py` opens the programs in there that are on the path. The agent's own folder is made up for the job, with only its sign-in in it. Codex gets one that can't be renewed.
- **What it may write.** It runs with Windows' low trust level, as a web page in an old browser did, and the copy is the only folder marked for that. So places where every account may write, like `C:\ProgramData`, are closed too.
- **Its own screen.** It has a window station of its own, so it can't see the user's windows or press keys in them. Everything it starts ends with it. What starts it can't be opened by it.
- **One at a time.** Two agents would share the account, and could reach each other.

## On a PC

- Where this page says keychain, a PC has files locked with Windows' own protection for the account (DPAPI). Data is in `%LOCALAPPDATA%\Eevee`.
- Speech without a voice service is recognised by sherpa-onnx (`Ear.cs`), and spoken with Windows' own voices (`Near.cs`).
- The floating character is a small see-through window on a thread of its own (`Orb.cs`), so it stays smooth while the rest is busy. Cards are solid windows beside it.
- Staying awake with the lid closed is a setting of the power plan (`Lid.cs`). A second process puts your own back.
- The terminal uses pywinpty and PowerShell.

## Updates

```mermaid
sequenceDiagram
    box rgba(25, 113, 194, 0.18)
    participant I as iPhone
    participant A as Android<br/>Renew.kt
    end
    box rgba(103, 65, 217, 0.18)
    participant M as Mac<br/>Updates.swift
    participant W as Windows<br/>Updates.cs
    end
    box rgba(130, 138, 146, 0.20)
    participant G as GitHub's<br/>newest release
    end
    loop Twice a day
        M->>G: Anything newer?
        W->>G: Anything newer?
        A->>G: Anything newer?
    end
    G-->>M: Version and checksum
    M->>G: The .zip
    Note over M: Same certificate as this copy?<br/>Swaps itself and opens again
    G-->>W: Version and checksum
    W->>G: The signature
    Note over W: Made by Eevee's own key,<br/>for this version<br/>and checksum?
    W->>G: The installer
    Note over W: Checksum right? Runs it.<br/>If it fails, the old<br/>copy comes back
    G-->>A: Version and checksum
    A->>G: The .apk, by itself only on Wi-Fi,<br/>or when you tap
    Note over A: Android checks that<br/>the same key signed<br/>it, and puts it in
    Note over I: Can't update itself.<br/>You install the new .ipa
```

Every app but the iPhone's asks GitHub for the newest release twice a day, and replaces itself while you aren't using it. What it downloads has to match the checksum in the release, and the signature decides:

| | Who checks it | What's asked of you |
| --- | --- | --- |
| Mac | `Updates.swift`: the same certificate as the copy that runs | Nothing |
| Windows | `Updates.cs`: a signature by Eevee's own key, over the version and the checksum. `Installer.iss` puts the old copy back if anything fails | Nothing |
| Android | Android itself: the same key as the installed app, and never an older version. `Renew.kt` hands it over | To allow it once |
| iPhone | | Installing the new `.ipa` by hand. Apple doesn't let an app outside its store update itself |

GitHub builds the Windows installers and tries them: installing, updating over an old copy, a broken update, removing. `scripts/windows-release.sh` takes only those of the released commit, and signs them on the Mac that holds the key.

## The voice loop

`brain/eevee_brain/voice.py`, built on Pipecat.

1. The app hears "Eevee" on the device and opens `/voice`. A near miss opens it too, marked as doubtful, and the brain hangs up unless the name is in the transcript.
2. Deepgram Nova-3 transcribes as you speak, and is told which names to expect. The next section has the details.
3. A small local model decides whether you've finished or only paused. `waits` then looks at the words: a question is answered at once, and one that ends mid-thought, as in "close the", is given up to two seconds more.
4. Claude Haiku 5.5 answers or calls tools.
5. Deepgram Aura-2 speaks the reply while it's still being written.

Echo cancelling isn't enough on a loudspeaker, so `echo.py` compares what was heard with what Eevee just said: near words count, numbers written either way count, and so does a stretch that only sounds alike. In the first three seconds of speaking, while the cancelling settles, it takes three words to interrupt, and two after that. "Stop", "wait" and its name always do. `OwnVoice.swift` is the same for the iPhone on its own.

**Typed messages** open the same session with `X-Eevee-Mode: written`. It has no microphone, no hearing and no voice in it. `Pen` sends the text as it's written, and `persona.py` says how to write instead of how to speak. Pressing the voice button or saying the name ends that session and starts one with a voice, in the same chat. Typing during a conversation goes to that conversation.

**When the voice service fails**, the answer is still written and kept, and `PlainVoice.swift` reads it with the system's own voice.

A pause in the middle of a sentence can still arrive as two turns. The app joins them into one bubble when nothing was said in between.

Speaking over Eevee stops its voice at once. Looking something up or writing a draft carries on, and Eevee tells you the result afterwards. An action, such as playing a song, is dropped, because the request may have been cut short. "Stop" or "never mind" ends everything. `work.py` keeps the difference. When something is done, Eevee says so in a few words, and answers to its name (`answers.py`). Never for music, which you hear. With **Answer out loud** off, tools that only do something visible return no spoken result.

## Hearing names right

Speech recognition is weakest on names, and those matter most here. There are four steps:

1. **Expect them.** `expect.py` gives your voice service up to 50 names: people you message, music you play and your folders. When you start on a topic, as in "play", it changes the list to suit.
2. **Correct them.** `words.py` swaps in the spellings you've taught it.
3. **Doubt them.** Words Deepgram was unsure of are marked, so Claude can ask instead of guessing.
4. **Learn them.** "No, it's Nachos, not matches" is remembered.

Eevee's own name is a special case. Recognisers hardly know "Eevee", but they know "Evie", which sounds the same. So both of them listen for "Evie", and `own_name` in `words.py` writes "Eevee". It also catches "AV", "EV" and, only as the first thing said after a call, words like "Early".

## Which model does what

| Work | Model |
| --- | --- |
| Talking, web search, reading the screen, writing messages, a job's helpers | Claude Haiku 5.5 |
| Background jobs, clicking in an app, working through websites, a second try at a message | Claude Sonnet 5.6 |
| A job you ask to be done with the most care | Claude Opus 5.6 |

These are for Claude. `minds.py` has the three for each other company. `settle_models` in `server.py` decides who does what:

- **Talking** is the model picked in this chat, kept with the chat, or else the default for new chats.
- **Small work beside it**, such as searching and noting facts, goes to the quick model of the same company. A chat on a costly model doesn't make everything costly.
- **Background tasks** has a setting of its own, and otherwise belongs to the default company.
- **What the chat's AI can't do** goes to another company that has a key and can.

## Window or overlay

There is one conversation, and two places to show it. If the user is in Eevee's window when it wakes, `Presence.swift` puts the character in the chat. Otherwise it's over the screen: in the camera's notch on a display that has one (`Notch.swift`), and floating on one that doesn't (`Overlay.swift`). Panels hang from whichever it is. What is looked at (`Card.isLookedAt`) or playing stays until it's closed, and the rest goes 20 seconds after a conversation, or at once after a goodbye. Leaving the window mid-conversation moves it out, and coming back moves it in. `EeveeModel.startTalking`, `leftWindow` and `enteredWindow` decide.

## Pointing and drawing

The app takes one picture, shrunk to the largest size Claude reads without shrinking it again. Otherwise every place it names would be off. `pointing.py` asks Claude what is where, in pixels of that picture, and drops anything that couldn't be drawn. The app turns the pixels into places on the screen, asks macOS for the exact control there if it's allowed to, and `Board.swift` flies the pointer over and draws. It then tells the brain how many marks are really on the screen, and Eevee may claim only those.

A lesson is a loop in the brain: look, give one step, wait for a click or **Next**, look again. Nothing in either file can click or type.

## Using an app

`hands.py` runs the loop: a picture of the one app you allowed, Claude's next step, then another picture. `Hands.swift` makes each click or keystroke, and checks it first. It refuses anything outside that app, and hands back whatever would send, buy or delete, which waits for a second yes. Moving the mouse gives the app back to you.

## Its own browser

`Browser.swift` is a window with WebKit, the engine macOS already has, so it adds nothing to the download. On a PC it's WebView2, and `Gate.cs` is its only way out. A packed Chrome would add hundreds of megabytes, and a headless browser would leave you nothing to see or take over. `browser.py` runs the loop: the page as text with a number for each link, box and button, then Claude's next step. The window makes each step and checks it first, and again at the moment it clicks, so a page can't swap a button in between. It opens only addresses you gave, a search found or a page linked to, or the home page of a site you named.

With Browserbase, `CloudBrowser.swift` drives Chrome there over its DevTools protocol, in place of the window's WebKit. `Browser.swift` runs the same scripts and the same checks on it, and each address is looked at before it's requested. The Mac's brain only gets the key to lock it for an iPhone with **Accounts**. When it's the user's turn, the window shows Browserbase's live view, and an iPhone with **Terminal** can be given its address. The page's picture on the chat's card comes from Chrome's screencast or a snapshot of the window. The iPhone asks for the next one when it has shown the last, so a slow line only makes it change less often.

The brain is told which browser it has (`browses`), so Eevee can say so and use it when you ask.

**In the chat** the browser is a card (`BrowserWindow` and `BrowserSteps`, the same in both apps): its window from the first moment, the site, whether it's live, the step it's on, and the list of steps to open. On the iPhone a tap shows it large. The picture is asked for about twice a second and kept only in memory, so the last page stays until the app is restarted.

## Connected services

`plugs.py` speaks MCP with the official SDK. The conversation sees one tool, `use_service`. A second, smaller conversation with only that service's tools does the work, so a hundred tools don't slow down every answer, and what one service returns can't reach another. An allowed tool is remembered by a fingerprint of its whole description, so a changed one asks again. The specs and sign-ins are in the locked `mac` box on your Cloudflare, like every other sign-in.

## Routines and skills

`routines.py` saves the next time before it runs one, so a crash can't repeat it. A routine made or started on a phone has only that phone's rights. Each run uses a short list of Eevee's own tools, and shows its cards nowhere except for what needs a yes.

A phone with **Accounts** has the same routines while the Mac is off (`OwnRoutines.swift`, `OwnRoutines.kt`). Only the iPhone reminds you at the time. They're one more locked row in `logins.py`, and both devices join it by the same rules:

```mermaid
sequenceDiagram
    box rgba(25, 113, 194, 0.18)
    participant P as iPhone or<br/>Android phone
    end
    box rgba(200, 140, 0, 0.20)
    participant R as Relay on your<br/>Cloudflare
    end
    box rgba(103, 65, 217, 0.18)
    participant M as Mac or<br/>Windows PC
    end
    Note over M: Off at 8:00
    Note over P: An iPhone says<br/>that it's time
    Note over P: You open Eevee
    P->>R: "I'm doing the 8:00 run", if nobody else is
    R-->>P: Saved
    Note over P: Looks things up and<br/>writes the result
    P->>R: The result, and "8:00 is done"
    Note over M: On again
    M->>R: Anything new?
    R-->>M: The result
    Note over M: Doesn't run<br/>8:00 again
```

- **Who goes first.** The Mac, when it's there. It asks the relay before it starts, and writes down that this time is taken. A phone writes a claim into the row first, and the relay refuses the second of two. A claim ends after five minutes, so a phone that was closed in between doesn't block it.
- **No connection.** A Mac that just woke may have no Wi-Fi yet. It waits up to five minutes for the relay before it goes on alone, so it doesn't repeat what the phone did.
- **After a while away** only the newest time counts, and only if it's still useful: six hours for daily ones, a day for monthly and single ones, half the gap for hourly ones.
- **Why the phone only reminds.** iOS decides when an app may run unseen, and the keys can't be read while the phone is locked. So the notification comes on time, and the work is done when Eevee is opened.
- **Only looking.** On the phone a routine gets web search, email, calendar and the reading tools of connected services. One that needs more is left for the Mac.
- **Rights.** What a phone wrote into the row, a new name included, runs on the Mac with only what every phone that had **Accounts** at that moment may do. Once one of them is removed or loses a right, so does the routine.
- **Removed stays removed.** The time of removal is kept for 90 days, so an older copy can't bring one back.

`skills.py` reads `SKILL.md` files. Only their names are in each conversation, and the steps are read when one is used. A skill is text, so it can't give Eevee a tool or a permission.

## Music

```mermaid
sequenceDiagram
    actor You
    box rgba(25, 113, 194, 0.18)
    participant P as iPhone or<br/>Android phone
    end
    box rgba(103, 65, 217, 0.18)
    participant Brain as tunes.py on your<br/>Mac or PC
    participant App as Spotify's app there
    end
    box rgba(130, 138, 146, 0.20)
    participant Web as Spotify's web service
    end
    You->>Brain: "Play Midnight City"
    alt On the computer
        opt Spotify is connected
            Brain->>Web: Play it on this computer
            Note over App: Stays in the background
        end
        opt It isn't, or that didn't work
            Brain->>App: Play it. AppleScript on a Mac, a Spotify link on a PC
        end
    else Asked on a phone that plays music itself
        Brain->>Web: Play it on the phone
        alt Spotify is awake there
            Web-->>P: Plays
        else It's asleep
            Brain-->>P: Says so, and puts the song<br/>in the chat as a video
        else A permission is missing
            Brain-->>You: A card to connect Spotify again
        end
    end
```

`tunes.py` decides where a song plays: on the computer, or on the phone that asked. On the computer, Eevee first asks Spotify's web API, so the app stays in the background. If that fails it uses AppleScript on a Mac, and a Spotify link on a PC. When Spotify's own service fails, `spotify.py` tries twice more, after 0.3 and 0.9 seconds, but never for adding to the queue or skipping a song, which could happen twice. If Spotify was connected before it could start songs on a phone, a card asks you to connect it again.

## Messages

WhatsApp and Instagram have no official way in for a personal account, so each uses an unofficial library in a process of its own (`whatsapp_link.py`, `instagram_link.py`). If one crashes, Eevee doesn't. `chats.py` works out whom you mean and holds the sending limits, `replies.py` writes in your voice, and `news.py` decides what may be said aloud.

## Background jobs

`brain/eevee_brain/agent.py` is a LangGraph graph on Claude Sonnet 5.6, for work that takes minutes. It uses Claude Opus 5.6 only when the user asks for the most careful work. Up to three run at once. Each step is saved to disk, so a job survives a restart. It can read your files, search the web and write new documents, and nothing else. On its last step it gets no tools (`last_call` in `loops.py`), so it hands over what it has.

### Several agents

One agent leads each job. When the work splits into parts that don't depend on each other, it calls `send_helpers`, and `helpers.py` runs them side by side on Claude Haiku 5.5. Each has a conversation of its own, gets one complete task and brings back a short report. The lead checks the reports against each other and writes the answer.

- **Limits, in code:** four at once, six in a job, six steps each. Helpers can't send helpers of their own.
- **Web or files, never both.** A helper that reads web pages can't open the user's files, so a hostile page can't talk it into searching for something private.
- **One failing doesn't stop the rest.** The lead is told which part is missing.
- **A restart doesn't repeat finished ones.** Their reports are saved with the job.

### Agents in the cloud

`cloud/src/jobs.ts` is the same idea on the user's own Cloudflare account, for work that should go on while the Mac sleeps. It's another Durable Object in the relay's Worker, and it's off until the user puts the key of an AI there, in Settings.

```mermaid
sequenceDiagram
    box rgba(25, 113, 194, 0.18)
    participant Phone as iPhone or<br/>Android phone
    end
    box rgba(103, 65, 217, 0.18)
    participant PC as cloud.py on your<br/>Mac or PC
    end
    box rgba(200, 140, 0, 0.20)
    participant Jobs as jobs.ts on<br/>your Cloudflare
    end
    box rgba(130, 138, 146, 0.20)
    participant AI as Your AI<br/>and the web
    end
    alt The computer is off
        Phone->>Jobs: A job
    else You ask for the cloud
        PC->>Jobs: A job
    end
    loop Until it's done
        Jobs->>AI: A lead and its helpers think, search and read
        AI-->>Jobs: What they found
    end
    opt The computer is still off
        Phone->>Jobs: How is it going?
        Jobs-->>Phone: The result, on a card
    end
    PC->>Jobs: Anything finished?
    Jobs-->>PC: The result, and what it cost
    Note over PC: Your files, and Usage
    PC->>Jobs: Got it
    Note over Jobs: Erases it
```

- **Saved step by step.** An alarm wakes it for each step, and what came of the last one is already in its database. A restart goes on from there.
- **Any AI that can search.** Claude searches and reads pages by itself. For OpenRouter, OpenAI, Gemini and Groq, `minds.ts` translates as `minds.py` does on the Mac, and gives them `web_search` and `read_page`. What an AI wants back, such as Gemini's thought signatures, is saved with the message it belongs to. When you choose another AI, a job that is under way begins again with it.
- **Small rounds.** Cloudflare's free plan allows 50 requests each time the alarm goes off. So a helper does one thing per alarm, a question or its searches, and that is saved before the next.
- **Only known addresses.** The Mac or phone checks every address in a job (`stray` in `helpers.py`, `Addresses` in `CloudJobs.swift` and `Addresses.kt`) and sends the list along. `read_page` opens those and what a search found, and nothing else. So a page or an email can't have it carry words away in an address.
- **Nothing private to lose.** It has the web and what it was told. It can't reach the Mac, and has no tool that sends anything.
- **Two keys.** The Mac's key and the phones' are different, so a phone can't take the Mac's place. A phone also shows a pass made from its pairing secret. The Mac sends the list of passes, so a phone removed there can't start jobs either.
- **Limits, in code:** two jobs at once, six waiting, 20 a day.

`cloud.py` is the Mac's side: it starts jobs, shows them and brings the results home.

## What the models are told

| Prompt | Where |
| --- | --- |
| Talking | `persona.py`. How to use one tool is in that tool's own description, in `tools.py` |
| Background jobs and helpers | `agent.py`, `helpers.py` |
| The cloud's lead and helpers | `cloud/src/prompts.ts` |
| Pointing, clicking, replies, search, remembering | Beside the code that uses them |

They're written to a few rules, taken from what Anthropic, ElevenLabs and LiveKit publish about their own: a section for each subject, the reason next to the rule, what to do rather than a list of don'ts, each thing said once, and examples of the right length. The research prompts say how to judge a source, how much to look, and what a helper must be told, as in [Anthropic's own](https://github.com/anthropics/claude-cookbooks/tree/main/patterns/agents/prompts). Whatever must never happen is checked in code, not asked for in a prompt.

After changing `persona.py`, compare it with what's on GitHub. Any tag or commit works. This asks real Claude 30 everyday requests and costs a few cents:

```bash
cd brain && uv run python evals/persona.py --before origin/main
```

## Usage

`spending.py` prices each call as it's made and adds it to `spending.db`: the day, the kind of work, the model, how much and what it costs. `Counted` is the Claude client everything shares, so a new tool is counted without doing anything. `paying_for` says what kind of work it is. Talking is counted from what the voice library reports. The prices are in that one file.

## One long conversation

`thread.py` decides which chat you're in and what the AI gets of it. A chat goes on all day, through sleep and restarts. A new one starts after four in the morning if you've been away for half an hour, or when you ask.

```mermaid
sequenceDiagram
    actor You
    box rgba(103, 65, 217, 0.18)
    participant Brain as thread.py on your<br/>Mac or PC
    participant Store as Its database
    end
    box rgba(130, 138, 146, 0.20)
    participant AI as Your AI
    end
    You->>Brain: What you say, on any device
    Brain->>Store: What was said before?
    Store-->>Brain: Notes on the older part
    Store-->>Brain: The newest part, word for word
    Store-->>Brain: What it knows of you
    Brain->>AI: All of it, and your words
    AI-->>Brain: The answer
    Brain-->>You: The answer
    Brain->>Store: Every turn, card and thing done
    opt The older part grew long
        Brain->>AI: Sum it up
        AI-->>Brain: New notes
        Brain->>Store: The notes
    end
```

- **Notes are made in a quiet moment,** before the chat is too long, so nobody waits for them. They have fixed headings: rules you gave in your own words, what's still open, decided, done, and details copied exactly.
- **The newest part stays word for word,** about 2,000 words. Notes come from the notes before them and the turns since, and the turns themselves are never deleted. `recall_conversations` still finds them.
- **What was done is kept too,** with keys taken out. For emails, messages and files that is the question and names, never what was in them.
- If the AI says a request is too long, it's shortened once and tried again, and only if that made it smaller.
- **Each device says which chat it shows** when it opens a conversation (`X-Eevee-Talk`), and `new` when its page is empty. `Memory.at` follows that, so words never land in a chat that isn't on the screen.
- A new chat always gets the end of the last one and its notes (`_before`), and is told not to bring it up by itself.
- The prompt at the front never changes during a chat, so the AI's cache pays for most of it. The time and new facts come as messages at the end.

A phone by itself does the same in `Alone.swift` or `Alone.kt`, with less room.

This is put together from what others publish: [OpenClaw](https://github.com/openclaw/openclaw/blob/main/docs/concepts/compaction.md) (headings, and doing it in the background), [Codex](https://github.com/openai/codex/blob/main/codex-rs/core/src/compact.rs) (your own messages kept as they were), [OpenCode](https://github.com/anomalyco/opencode) (the newest part beside the summary), [Hermes](https://github.com/NousResearch/hermes-agent) (limits on what is remembered) and [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) (one retry, only if smaller).

## Memory and files

`brain/eevee_brain/knowledge.py` keeps one SQLite database in `~/Library/Application Support/Eevee`. Search combines SQLite full-text search with embeddings from a model that runs on your Mac.

`store.py` opens every database, checks it first, and makes a copy once a day. A damaged file is set aside and the copy takes its place. What you delete leaves the copy too.

`learning.py` notes facts after a chat, and every 12 turns in a long one. It gets the facts already known, so it can correct one instead of adding a second that says otherwise. Each fact keeps the chat it came from. It only looks at what you said, never at what Eevee read.

### Across chats and devices

- A new chat gets the end of the last one, whichever device it was on, and the titles from the last two days. `recall_conversations` finds the rest.
- Chats and messages have names (`uid`) that are the same everywhere. When the Mac falls asleep, the phone goes on with the chat on its screen (`bringAlong`), and hands the new part back under the same name.

## Showing things

What Eevee says stays short and speakable. What has a shape goes in the chat, through these tools:

| Tool | What it shows |
| --- | --- |
| `show_in_chat` | Up to a few blocks from a fixed list: text, table, chart, facts, steps, places, pictures, video, choices, code, links |
| `find_pictures`, `find_videos` | What a search found. Pictures: DuckDuckGo, then Bing, then Openverse and Wikipedia, whichever answers first |
| `open_eevee`, `open_on_mac` | A page, a folder or what was shown last, on the Mac's screen, also when asked from a phone (`show_here`) |
| `close_panels` | Closes any of these again, by its name, on the Mac or the phone. `Named.pick` finds what was meant |
| `make_interactive` | A small page of its own, for what the list can't do |

`shown.py` checks each block and says what was wrong with one it leaves out, so the AI can mend it. The apps draw the blocks themselves, in `Shown.swift`, with Swift Charts and MapKit. A list of native parts is safer and looks at home, as in [A2UI](https://github.com/a2ui-project/a2ui).

`make_interactive` has a stronger model write the page (`widget.py`). It runs in `Interactive.swift` in a web view that can reach nothing: no network in its content policy, a second list of blocked addresses in WebKit, no storage, and a new made-up host each time. It can tell its height, report an error, and put a question in the message box. If it breaks when it opens, Eevee gets the error and mends it, once. At most four run at a time. The others start again when you scroll to them.

On Android, `Sealed.kt` does this in a WebView, which has more ways out than WebKit. A content policy doesn't cover WebRTC in an empty frame, or a `<link>` that only looks a name up, and a name can carry words. So the page also has no origin, every address but YouTube's goes to a proxy that isn't there, and no element that reaches out can be made, with copies of the built-in functions taken before the page's own code runs, as [DOMPurify](https://github.com/cure53/DOMPurify) does. About 40 attempts to get a word out were run against it in an emulator, with a name server of our own listening. None got out.

Cards are kept with their chat and come back when it's opened. `hub.py` leaves the Mac's files out of what a phone without **Files** gets.

A picture or link has to come from a search. `Found` in `shown.py` gives each one a short name, and the AI can only use those names. That stops the [known trick](https://simonwillison.net/tags/markdown-exfiltration/) where a hostile page has the AI show a picture whose address carries your words away.

## Approvals

`brain/eevee_brain/approvals.py`. The model can only propose: an email, a message, taking a message back, an invitation, changing or deleting an event, a command, a shortcut on the iPhone, using an app, starting a coding agent and what it asks for, a press on a website that sends or buys, or a change in a connected service. Approval comes from the app's button, or from your own transcribed words matched in code. No tool can approve anything, so text in an email or web page can't talk Eevee into acting.

A yes counts only for a card that has been up for a moment, so an answer to something else can't land on it. On the Mac a bare "yes" is never enough: say "go ahead" or "send it". After two minutes "go ahead" no longer counts either, and you have to name it, as in "send it". Once Eevee has asked you something newer, loose words such as "go ahead" are an answer to that and no longer approve the older card. A phone on its own goes by the same rules, and also takes a bare "yes" for an email or an event, until you've talked about something else. A card that takes guests off an event names them. A command, a click in an app or a press on a website is dropped after half an hour.

## The character

`app/Sources/Eevee/Orb.swift` moves it and `OrbShader.swift` draws it, in Metal. Springs drive the eyes and body. `Feeling.swift` picks a reaction from the words you say, on your Mac.

## Map

The app, in `app/Sources/Eevee`:

| File | What's there |
| --- | --- |
| `EeveeApp.swift` | Launch, the window and the menus |
| `EeveeModel.swift` | The app's state, and every message from the brain |
| `Brain.swift` | Starts and stops the brain, and carries messages to and from it |
| `AudioIO.swift`, `Playback.swift`, `WakeWord.swift`, `HotKey.swift` | Sound in and out, Eevee's voice as one stream, its name, and the shortcuts |
| `PlainVoice.swift`, `NearVoice.swift` | The system's own voice, for when the voice service fails, and hearing and speaking without one |
| `Dictation.swift`, `Dictating.swift`, `Handing.swift` | Turning speech into text on this Mac, writing it into any app, and giving the clipboard back |
| `Hearing.swift` | What keeps Eevee from hearing, when to try again, and the chat's text size |
| `Backup.swift`, `Watch.swift` | The locked backup file, and the list of things Eevee watches for |
| `Overlay.swift`, `Notch.swift`, `Presence.swift` | Eevee over the screen, in the notch, and in the chat |
| `Everywhere.swift` | Keeps those panels on every space, over full-screen apps too |
| `Orb.swift`, `OrbShader.swift`, `Feeling.swift` | The character |
| `Board.swift`, `Sketch.swift` | The sheet Eevee draws on, its pointer and its marks |
| `Selected.swift` | Takes the selected text from any app, shows what to do with it, and puts the answer back |
| `Browser.swift` | Eevee's own browser window, and the checks before each step |
| `Plugs.swift`, `ToolsPart.swift` | Connected services and skills, and their settings |
| `CloudBrowser.swift`, `BrowserRules.swift`, `BrowsePlace.swift` | Chrome at Browserbase, what may be pressed on a page, and choosing where to browse. The first two are shared with the iPhone |
| `Routine.swift`, `RoutinesPage.swift` | Routines |
| `Updates.swift` | Looks for a new version on GitHub, checks who signed it and puts it in place |
| `Root.swift` | The window's frame and sidebar |
| `ChatPage.swift`, `HomePage.swift`, `MailPage.swift`, `MusicPage.swift`, `FilesPage.swift`, `SettingsView.swift`, `Spending.swift` | The window's pages. Memory and Usage are in Settings |
| `Cards.swift`, `CommandLength.swift` | What Eevee can show in a chat or over the screen, and saying when a command is longer than its card |
| `Models.swift` | The list of models, in a chat and in Settings. Shared with the iPhone |
| `Shown.swift` | The blocks: text, tables, charts, pictures, maps and the rest |
| `Interactive.swift` | The sealed page for an interactive card, and the YouTube player |
| `Palette.swift` | Search, from <kbd>⌘</kbd><kbd>K</kbd> |
| `MenuPanel.swift`, `MenuBarIcon.swift` | The menu bar |
| `Photos.swift` | The photo strip, Quick Look and arrow keys |
| `LetterText.swift` | How an email's text is set |
| `Planner.swift` | Calendar, reminders and timers |
| `Screen.swift` | The picture of the screen, and finding the exact control at a place |
| `Setup.swift` | The first run, and connecting Cloudflare |
| `KeysPage.swift`, `KeyRing.swift`, `Keys.swift` | Asking for keys, and finding out whether they work |
| `Google.swift` | Signing in with Google, locking it on the relay, and Google Calendar on the Mac |
| `Field.swift` | The box for typing and pasting, used in the whole window |
| `Choices.swift`, `SignIn.swift` | Choosing an AI, a model and a voice, and signing in with OpenRouter or ChatGPT |
| `RelaySetup.swift` | Putting the relay on the user's Cloudflare account |
| `MicShare.swift` | Leaving the microphone to other apps |
| `Awake.swift`, `Lid.swift` | Staying awake for a paired phone, and with the lid closed |
| `Keychain.swift`, `KeyVault.swift`, `Own.swift` | Keys, locking them on the user's Cloudflare, and settings |
| `Tune.swift`, `StayPut.swift` | Music's colours and bars, and keeping Spotify in the background |
| `Quiet.swift` | Whether this is a moment to speak up |
| `Crashes.swift` | Finding the last crash report |
| `InstagramSignIn.swift` | Instagram's own sign-in page |
| `Films.swift` | Makes a film's pieces for the iPhone, in a process of its own |
| `Hands.swift` | Clicks and types in one approved app, and checks each action first |
| `ChatMotion.swift` | How a conversation moves: sending, words arriving, and following the end |
| `SpendingFigures.swift` | Adding up what was spent |
| `PhonePage.swift` | Adding and removing a phone, and what it may do |
| `Allowed.swift` | What macOS lets Eevee do |
| `Theme.swift`, `Scribble.swift`, `Backdrop.swift`, `Motion.swift` | Type, icons, the character's scribbled eyes, switches, glass, and how everything moves |
| `Moving.swift` | Brings settings and keys over from when Eevee was called Evie |

The brain, in `brain/eevee_brain`:

| File | What's there |
| --- | --- |
| `__main__.py`, `config.py` | Starting up, with the settings the app hands over |
| `server.py`, `hub.py` | The two WebSockets, and events to the app |
| `link.py` | The phone's way in, its encryption, and what each phone was given |
| `shell.py` | The terminal on the phone: a login shell that outlives a lost connection |
| `films.py`, `pace.py` | Films for the iPhone: asking for the pieces, and sending no more than the line holds |
| `carried.py`, `logins.py`, `vault.py` | Chats, accounts and routines locked on the relay, and which phones may open the keys there |
| `reach.py` | This Mac's files on the phone, to look at, and the folder where files from it go |
| `pocket.py` | Showing a file on the phone and copying one to it, now or when it's back |
| `cloud.py` | Starting jobs in the cloud, and bringing their results home |
| `minds.py`, `older.py`, `voices.py` | Any AI in Claude's format, what older Claude models don't know, and hearing and speaking |
| `voice.py`, `turns.py`, `words.py` | The voice loop, every tool call of one answer, and spelling names right, its own included |
| `echo.py`, `answers.py` | Letting go of its own voice, and answering to its name |
| `persona.py` | How it behaves |
| `tools.py`, `kit.py` | What Eevee can do, and what the tools share |
| `approvals.py` | What waits for a yes |
| `agent.py`, `helpers.py`, `loops.py` | Background jobs, the helpers they send out, and how work in steps ends |
| `spending.py` | What everything costs |
| `knowledge.py`, `learning.py` | Chats, memory and files, and noting facts from a chat |
| `store.py` | Opening a database safely, its daily copy, and writing files whole |
| `thread.py` | Which chat you're in, and what the AI gets of it |
| `shown.py`, `pictures.py`, `widget.py` | Checking what's shown in the chat, finding pictures and videos, and writing an interactive card |
| `pointing.py` | Finding things on the screen, and lessons |
| `browser.py` | Working through websites |
| `plugs.py`, `skills.py` | Connected services, and ways of doing things |
| `routines.py` | What runs by itself, and when |
| `touchup.py` | Changing or explaining the selected text |
| `coders.py` | Codex, Antigravity, OpenCode and Copilot, each kept in one project |
| `fence.py`, `workshop.py`, `handover.py` | The same on Windows: an account of its own for them, what it gets for a job, and copying a project out and its changes back |
| `near.py` | Hearing and speaking through the app, without a voice service |
| `watches.py` | "Tell me when…": plain checks, no AI |
| `texts.py` | Messages on this Mac: read only, sent after a yes |
| `home.py` | What may be done in Home Assistant without asking |
| `backup.py` | The locked file with chats, memories, routines and settings |
| `passes.py` | Taking a removed phone's access away at the relay, until it's done |
| `expect.py` | The names Deepgram is told to expect, by topic |
| `work.py` | Keeps work going when the user talks over it |
| `news.py` | Telling about new messages, and what may be said aloud |
| `replies.py` | Writing a reply in a mood, in the user's voice |
| `chats.py` | Telling whom the user means, and the limits on sending |
| `instagram.py`, `instagram_link.py` | Instagram's messages, in a process of its own |
| `whatsapp.py`, `whatsapp_link.py` | Chats and people, and the linked device itself, in a process of its own |
| `hands.py` | Using one approved app: Claude's next step, the second approval, and stopping |
| `computer.py` | Finding files, and the places it never reads |
| `redact.py` | Taking keys and passwords out of text before it goes to Claude |
| `mail.py`, `google.py` | Gmail with an app password, or through the relay with Google's sign-in |
| `spotify.py`, `music.py`, `tunes.py` | Searching Spotify, controlling its Mac app, and whether music plays on the Mac or the phone that asked, with a second try when Spotify's service fails |
| `search.py`, `github.py` | The web, and GitHub. Both only read |
| `moving.py` | Brings data over from when Eevee was called Evie |

The Windows app, in `windows/`. C# and WinUI 3, with the brain from `brain/` packed beside it. `here.py` and `windows.py` are where the brain does things the Windows way, `winmusic.py` is its music:

| File | What's there |
| --- | --- |
| `Core/Assistant.cs`, `Voice.cs`, `Lists.cs`, `Tools.cs`, `Planner.cs`, `Extras.cs` | The app's state, and every message from the brain: chats, talking, mail and music, connected services, the calendar, reading aloud and backups |
| `Core/Introducing.cs`, `App/SetupPage.cs`, `VaultPart.cs`, `KeyBox.cs` | The first run in four steps, moving keys to Cloudflare, and the box for a key |
| `App/Safe.cs` | What opens the keys, locked with Windows' own protection (DPAPI) |
| `App/Reach.cs`, `Apps.cs`, `Spelling.cs` | Answering what the brain asks of the screen, an app or the browser, closing apps, and Windows' spell checker |
| `App/BrowserWindow.cs`, `LiveWindow.cs`, `InstagramWindow.cs` | Eevee's own browser, Browserbase's live page, and Instagram's sign-in |
| `App/Program.cs`, `Starts.cs`, `Awake.cs` | Launch, starting with Windows, and keeping the PC awake |
| `App/ModelPicker.cs` | The list of models |
| `Core/Brain.cs`, `Kept.cs`, `Json.cs` | Starting the brain and the two sockets to it, and the settings |
| `Core/KeyRing.cs`, `KeyCheck.cs`, `Service.cs`, `Vault.cs`, `Signing.cs` | Keys and trying them, the locked boxes on Cloudflare, and the sign-ins of OpenRouter, ChatGPT and Google |
| `Core/Phones.cs`, `Relay.cs` | Phones and their rights, and the relay on the user's Cloudflare |
| `Core/Calling.cs`, `Ears.cs`, `Playback.cs` | Hearing its name, sound, and the voice without clicks |
| `Core/Rules.cs`, `Script.cs`, `Browsing.cs`, `CloudBrowser.cs` | What may be pressed on a web page without asking, the steps of browsing, and Browserbase. The first two are made from `BrowserRules.swift`, and a test compares them |
| `Core/HandRules.cs`, `App/Hands.cs`, `App/Eyes.cs` | Using one approved app: the rules, clicking and typing, and pictures of it |
| `Core/SealedPage.cs`, `App/Sealed.cs` | Interactive cards, with no way to any network, and videos |
| `Core/Sketch.cs`, `App/Board.cs` | Marks on the screen, lessons, and circling something |
| `Core/Tidy.cs`, `App/Dictating.cs`, `Selected.cs`, `Typing.cs`, `Clip.cs`, `Bubble.cs` | Dictation, the selected text, and giving the clipboard back |
| `Core/Updates.cs`, `Installer.iss` | Updates signed with Eevee's own key, and the installer |
| `Core/Words.cs`, `Said.cs`, `Asking.cs` | Text with its marks, chats and models, and what a card asks |
| `App/App.cs`, `MainWindow.cs`, `Sidebar.cs`, `SearchPanel.cs`, `HomeView.cs`, `FilesPage.cs`, `MiniPlayer.cs` | The window, the sidebar, searching everything, the home page, files and the small player |
| `Core/Fragments.cs`, `App/Films.cs`, `Mf.cs` | Films for the iPhone in several qualities, with Windows' own encoder, in a process of its own (`--films`) |
| `Core/More.cs`, `App/Lid.cs` | What the character feels, other computers, finding files, and staying awake with the lid closed |
| `App/ChatPage.cs`, `Composer.cs`, `CardView.cs`, `SettingsPage.cs`, `…Part.cs`, `…Page.cs` | The chat, its message bar, the cards and the other pages |
| `App/Orb.cs`, `Figure.cs` | The floating character, in a small see-through window of its own on its own thread, and how it's drawn there and in the app |
| `App/FloatingWindow.cs`, `Slab.cs`, `Clear.cs`, `Tray.cs`, `Flower.cs` | What floats beside it over other apps, in solid windows, the icon by the clock and the shortcuts, and the character |
| `Core/Gate.cs` | The only way out for Eevee's own browser. It refuses this PC and the home network |
| `App/Sound.cs`, `Ear.cs`, `Near.cs`, `Calm.cs` | Microphone and speaker, recognising speech on the PC, and staying quiet when the PC is locked or another app listens |
| `App/Look.cs`, `WordsView.cs`, `Icons.cs`, `Fonts/` | Type, colours and buttons. `scripts/icons.py` makes the icon font from the Mac's icons |
| `App/Tour.cs` | Clicks through the app on GitHub's Windows and takes pictures |
| `Tests/` | The tests of `Core/` |

The Android app, in `android/app/src/main/java/com/eevee/android`. Kotlin, Jetpack Compose and Material 3 Expressive, with nothing shared with the iPhone's code:

| File | What's there |
| --- | --- |
| `EeveeApp.kt` | Starting, leaving and coming back, the network, and what other apps share |
| `Around.kt` | The tile, the widget, the notifications, and the two services that go on while another app is in front |
| `core/Eevee.kt` | The app's state, and every message from the Mac |
| `core/Link.kt`, `core/Seal.kt`, `core/Pairing.kt` | The encrypted way to the Mac, and the code that's scanned |
| `core/Updates.kt`, `Renew.kt` | Looks for a new version on GitHub twice a day, checks it, and has Android put it in place |
| `core/Keep.kt` | The pairing, locked with Android's Keystore, and the settings |
| `core/Mail.kt`, `core/Music.kt`, `core/Routines.kt`, `core/Spending.kt`, with the pages in `ui/` (usage is `ui/Usage.kt`) | Mail, music, routines and usage |
| `core/PhoneApps.kt` | Opening apps, timers and directions, and getting a call or message ready |
| `core/Glance.kt` | What the widget shows |
| `core/Said.kt`, `core/Card.kt` | Chats, songs, letters, models, and what a card can hold |
| `core/MacFiles.kt`, `core/Kept.kt`, `ui/Files.kt`, `ui/Gallery.kt`, `ui/Strip.kt` | The Mac's files: fetching, saving, photos and films with their strip, and handing the rest to other apps. `sound/MacSource.kt` lets the player read a film piece by piece |
| `core/ShellLine.kt`, `core/Wheel.kt`, `ui/Terminal.kt` | The Mac's terminal. `Wheel` knows when a program takes a swipe as the mouse wheel. The screen itself is [ConnectBot's terminal](https://github.com/connectbot/termlib) |
| `ui/Owner.kt` | Asking for the phone's fingerprint or screen lock |
| `sound/Sound.kt` | Microphone and speaker, and the voice as one stream without clicks |
| `sound/NameEar.kt`, `sound/WakeWord.kt` | Hearing "Eevee" on the phone while the app is open, with the same rules as `WakeWord.swift` |
| `sound/Noise.kt` | Whether a film or video plays, so its words don't wake Eevee |
| `sound/Reader.kt` | Having the phone's own voice read out what came as text |
| `sound/PhoneEar.kt`, `sound/PlainVoice.kt` | The phone's own recognition and voice, for when there's no voice service |
| `alone/Own.kt` | Eevee without the Mac: what it was given, and what is given back when the Mac wakes |
| `alone/Alone.kt`, `alone/Thinker.kt`, `alone/Ears.kt`, `alone/Mouth.kt`, `alone/OwnVoice.kt` | The conversation there: every AI, hearing, speaking, and not taking its own voice for yours |
| `alone/OwnKeys.kt`, `alone/CloudChats.kt`, `alone/CloudLogins.kt`, `alone/CloudGoogle.kt`, `alone/Talks.kt` | Keys, chats, sign-ins and Google, through the relay |
| `alone/OwnServices.kt`, `alone/Browser.kt`, `alone/CloudBrowser.kt`, `alone/Rules.kt`, `alone/Script.kt`, `alone/Addresses.kt` | Connected services, its own browser, and what they may do |
| `alone/OwnRoutines.kt`, `alone/Times.kt` | Routines |
| `alone/Show.kt`, `alone/Net.kt`, `alone/Doc.kt` | Checking what's shown in the chat, and asking over HTTPS |
| `sound/Dictation.kt` | Writing down what is said in the box, with the phone's own recognition |
| `ui/Root.kt`, `ui/Chat.kt`, `ui/Composer.kt`, `ui/Drawer.kt` | The chat, its box, and the old chats beside it |
| `ui/Models.kt` | The list of models, and effort |
| `ui/Motion.kt` | How everything moves, with the springs of Material 3 Expressive |
| `ui/VoiceBar.kt`, `ui/Flower.kt` | The buttons while talking, and the character |
| `ui/Sealed.kt`, `ui/Turn.kt` | Interactive cards, the YouTube player, and the live page when it's your turn |
| `ui/Cards.kt`, `ui/Shown.kt`, `ui/Words.kt` | Cards, charts and tables, and text with its marks |
| `ui/Pairing.kt`, `ui/Settings.kt` | Scanning the code, and Settings |
| `ui/Theme.kt`, `ui/Colors.kt` | Type, and colours made from Eevee's violet |
| `src/debug/…/Demo.kt` | Made-up data, to look at every page without a Mac |

The iPhone app, in `phone/Eevee`. These come from the Mac app's folder: the character, the wake word, the voice's stream, the system's own voice, dictation, how long a command is, the chat's motion, what's shown in the chat, interactive cards, the list of models, routines, music's colours, Browserbase with its rules, and the spending figures.

| File | What's there |
| --- | --- |
| `PhoneModel.swift` | The app's state, and every message from the Mac |
| `Link.swift`, `Keep.swift` | The encrypted way to the Mac, and the pairing in the keychain |
| `Alone.swift`, `Thinker.swift`, `Speech.swift`, `OwnKeys.swift` | Eevee on the phone by itself, with keys of its own |
| `OwnVoice.swift` | `echo.py` for the phone by itself |
| `Google.swift` | Gmail and the calendar while the Mac sleeps |
| `CloudChats.swift` | Chats, locked and matched through the relay |
| `CloudLogins.swift`, `OwnSpotify.swift`, `OwnServices.swift`, `Browser.swift` | The accounts kept on the relay, and using them without the Mac |
| `OwnRoutines.swift`, `RoutinesPage.swift` | Routines without the Mac, the reminders, and their page |
| `CloudJobs.swift` | Agents in the cloud, for when the Mac can't be reached |
| `AudioIO.swift` | Sound in and out |
| `Root.swift` | The chat with the sidebar behind it, and what waits for a yes |
| `PairView.swift`, `TalkView.swift`, `CardView.swift` | Pairing, the conversation with its voice bar, and the cards |
| `MusicPage.swift`, `MailPage.swift`, `SettingsPage.swift` | The pages opened over the chat |
| `Island.swift`, `Shared/TalkActivity.swift`, `Island/` | The Dynamic Island, the Lock Screen and the Control Centre button. `Island/` is an extension of its own |
| `Island/TodayWidget.swift`, `Shared/Today.swift` | The Home Screen widget |
| `Share/`, `Shared/Common.swift` | **Share > Eevee** in other apps, and the part of the keychain that the app, the widget and the share sheet have in common |
| `FilesPage.swift`, `Strip.swift`, `MacFiles.swift` | The Mac's files, the strip of photos and films, and one download for all who want the same |
| `Films.swift` | Playing a film while it comes, and getting the next one ready |
| `TerminalPage.swift` | The terminal and its row of keys. The screen itself is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) |
| `Handover.swift` | Files on their way to or from the Mac |
| `PhoneApps.swift` | Opening other apps, and getting a call or message ready |
| `Attached.swift`, `Levels.swift` | Photos and files for the message box, and the bars that move while you speak |
| `Outbox.swift` | Messages on their way to the Mac, kept until it has them |
| `Prefs.swift` | Choices kept on the phone, haptics and Face ID |
| `Shared/Look.swift`, `Page.swift`, `Rows.swift`, `SidebarPan.swift` | Type, colours and buttons, the frame of every page, rows of settings, and swiping the sidebar |
| `Demo.swift` | Made-up data for tests and pictures, in debug builds only |
| `EeveeApp.swift` | Launch, Siri and the Action button |

The relay, in `cloud/src`:

| File | What's there |
| --- | --- |
| `index.ts` | Who gets in, and passing sealed messages between the Mac and the phones (`Link`) |
| `keys.ts` | The locked boxes of keys, and the locked accounts and routines (`Keys`) |
| `chats.ts` | Locked chats (`Chats`) |
| `google.ts` | Google's sign-in, Gmail and Calendar (`Google`) |
| `jobs.ts`, `prompts.ts` | Cloud agents, and what they're told (`Jobs`) |
| `minds.ts` | Any AI for cloud agents, searching, and reading a page |

The names in brackets are Durable Objects, which are small databases with code of their own.

`brain/tests/standins.py` has a local stand-in for every outside service. The tests and the demo run on those. The demo keeps its own settings and data, and never opens the keychain.

The scripts, in `scripts/`:

| File | What's there |
| --- | --- |
| `setup.sh` | What a Mac needs for building, then builds and installs |
| `build.sh`, `install.sh`, `phone.sh`, `apk.sh`, `windows.ps1` | Building for each system, and installing it on the Mac and the iPhone |
| `demo.sh` | The whole app on stand-ins, without keys |
| `cloud.sh` | The relay, from a terminal |
| `release.sh`, `dmg.sh`, `ipa.sh`, `release-key.sh`, `windows-release.sh` | Releases and signing |
| `icons.py` | The icon font for Windows |
