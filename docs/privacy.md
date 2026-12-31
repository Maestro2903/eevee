# Privacy and safety

## What leaves your Mac

**Your AI** is the company you chose under **Thinks with** in **Settings > Keys**: Anthropic (Claude), OpenRouter, OpenAI, Google (Gemini), NVIDIA, Groq, or an address of your own, such as Ollama on your Mac. **Your voice service** is Deepgram or ElevenLabs. Eevee only ever sends to the ones you chose, and each has its own rules for what it keeps. OpenRouter passes your words on to whoever runs the model. Free models often allow more to be kept, so read their terms first.

| What | Where it goes | When |
| --- | --- | --- |
| Your speech | Your voice service | From the moment Eevee wakes until it sleeps |
| Names and words you taught it | Your voice service | With your speech, so it recognises them |
| Your words, and anything Eevee reads for you: emails, files, search results | Your AI | While you talk |
| Remembered facts, `How I write.md` and `About me.md` | Your AI | With each conversation |
| Eevee's replies | Your voice service | To be spoken |
| A picture of your screen, or of the part you circled | Your AI | When you ask about your screen, and in a lesson once at the start and once after each click or **Next**, until it ends |
| Files you drop on the notch, and pictures you ask about | Your AI | When you ask about them. Dropping a file only tells Eevee where it is |
| Pictures of the one app you let Eevee use, and nothing else on the screen | Your AI | From when you choose **Allow** until it's done or you stop it |
| Text you select, when you press ⌃⌥S | Your AI | When you choose what to do with it. If it looks like it has a password or key in it, it isn't sent. What was on your clipboard is put back |
| A question to GitHub about the newest version, and the download | GitHub | Twice a day. GitHub sees your internet address, as any site does. Turn off **Install updates by itself** in **Settings > About** and Eevee only tells you |
| WhatsApp messages you ask about, and the ones you send | Your AI, to answer you. WhatsApp, to be sent | If you connect it. New messages arrive on this Mac as they do on any linked device |
| Instagram messages you ask about, and the ones you send | Your AI, to answer you. Instagram, to be sent | If you connect it, and only when you ask |
| New messages, if you turn on **Read it aloud** | Your voice service, to be spoken | As they arrive, while your Mac is unlocked. Codes are left out |
| The chat, and up to 25 messages you've sent before | Your AI | When you ask for a reply in a mood, so it sounds like you |
| Names of people you've lately messaged, artists and songs you play, and your folders | Your voice service and your AI | When you talk, so names are heard right. Up to 50 at a time, and Deepgram is asked to leave them out of its usage records. The names are kept on your Mac, and people's are erased when you disconnect WhatsApp or Instagram. Turn it off in **Settings > Voice > Expect names I use** |
| Battery, memory, disk space, Wi-Fi and Bluetooth on or off, and the names of connected Bluetooth devices | Your AI | When you ask how your Mac is doing |
| What a routine looks at, such as your calendar or email | Your AI | When it runs, and only for routines you added |
| What you ask of a service you connected under **Tools**, and what it answers | That service, and your AI | When you ask, or when a routine of yours needs it |
| Pages Eevee opens in its own browser, and what it searches for | The sites, DuckDuckGo, and your AI | When you ask it to do something on the web |
| Your skills' names, and the steps of one that is used | Your AI | While you talk |
| Mail you read, search or send | Gmail | If you connect it |
| Email and calendar events you ask about, and what you send or add | Google, through your own Cloudflare account, then your AI to answer you | If you connect Google. They pass through your relay's memory and aren't stored there |
| Songs you search for or play | Spotify | If you connect it |
| Files you open on your iPhone, and what's in its terminal | Your iPhone, encrypted on the way | Only if you turn on **Files** or **Terminal** for that phone, on the Mac. Neither goes to your AI, and neither is written to a log |
| Files you ask Eevee to copy to your iPhone, or send from it | Between your two devices, encrypted on the way | A copy is kept on the other one until you delete it. What waits for a phone that's away is a list of file paths on your Mac |
| Names in your iPhone's contacts | Your iPhone | When you ask Eevee to call or write to someone. The number stays on the phone. The name you said, and the names that fit, go to your AI |
| Photos and files you give Eevee on your iPhone | Your Mac, encrypted on the way, then your AI when you ask. Straight to your AI when the phone is on its own | They're kept in `~/Eevee/From iPhone` until you delete them |
| A job you give to a cloud agent, and its result | Your own Cloudflare account and Anthropic | If you turn cloud agents on, and only for jobs you give them. It can be read on your account until your Mac collects it, or for a week |
| What you say and see on your iPhone | Your own Cloudflare account, encrypted so it can't be read there | If you add an iPhone. Cloudflare can see when the two are connected, from where, and how much is sent |
| The profile, repository or words you ask about | GitHub | When you ask about something on GitHub. It uses this Mac's `gh` sign-in if there is one, and only reads |
| What you say to Eevee on your iPhone while the Mac sleeps, and up to 40 things it remembers about you | Straight from the iPhone to your AI and your voice service | Only if you turn on **Works without this Mac**. Your Mac gets the conversation when it wakes |
| Your AI and voice keys | Your iPhone, encrypted on the way | Only if you turn on **Works without this Mac**, with Touch ID on the Mac |

With Claude, a job you ask to be done with the most care uses Claude Opus 5.6, which keeps data for 30 days. Deepgram requests opt out of its model improvement programme.

## What stays

- Listening for "Eevee" happens on your Mac. Eevee may glance up at a "hey" before it's sure, and nothing is sent for that. When it only heard something close, such as "Hey Ivy", "Heavy" on its own, or "EV" before a command, your voice service checks the last two seconds. If nobody called, Eevee stops and keeps nothing.
- When another app uses the microphone, Eevee lets go of it. On the iPhone the microphone is off as soon as you leave Eevee or lock the phone, unless you turn on **Talk in the background** or **Always**. What you dictate into the iPhone's box is written down by the iPhone itself. The sound isn't kept or sent. Only the text is, once you press Send.
- Keys and passwords are in your login keychain. When you paste one, it's sent once to the service it belongs to, to see if it works.
- Signing in with OpenRouter or ChatGPT happens in your browser. Eevee gets a key or a pass made for it alone, never your password. You can end it on their site at any time.
- Google's sign-in is kept on your own Cloudflare account, locked with AES-GCM. The key to it is made on your Mac and kept in its keychain, and in the keychain of each iPhone you allow with Touch ID. It's sent with each request, used in memory and not saved, so what's stored there can't be opened by itself. Someone who can change the relay's code on your account could still catch the key, so protect that account with two-factor sign-in. Eevee may read and send email and change calendar events. It can't delete email or change Gmail's settings. A deleted event stays in Google Calendar's bin for about 30 days. **Disconnect** erases it there and ends it at Google, and you can end it yourself at [myaccount.google.com/connections](https://myaccount.google.com/connections).
- **Works without this Mac** copies your AI and voice keys to one iPhone. It's off for each phone until you turn it on at the Mac with Touch ID or your password, and a phone can't ask for it. The keys travel inside the same encryption as everything else, so Cloudflare can't read them. On the iPhone they're in the keychain, marked for this device only: they open only while it's unlocked, need a passcode to be set, and are never in a backup or in iCloud. They're sent only to the companies they belong to. Turning it off, or removing the phone, deletes them the next time it connects. An iPhone that's lost can't be told to delete anything, so make new keys on those companies' sites.
- The Cloudflare token you paste for the iPhone goes only to Cloudflare. It's kept in memory until Eevee closes, and never written down.
- Chats, memories and the index of your files are in `~/Library/Application Support/Eevee`. Delete memories in **Settings > Memory**, and all chats in **Settings > Privacy**.
- WhatsApp, if you connect it, is in `~/Library/Application Support/Eevee/whatsapp`: the sign-in, and the words of the last 60 days of chats. Only your Mac account can open it, and **Disconnect** deletes it. Reading there marks nothing as read. This isn't an official WhatsApp client, and [WhatsApp may restrict or ban](https://faq.whatsapp.com/1217634902127718) an account that uses one.
- Instagram, if you connect it: you sign in on Instagram's own page, so Eevee never sees your password. It keeps the session that Instagram gives it in `~/Library/Application Support/Eevee/instagram`, which only your Mac account can open, and **Disconnect** deletes it. Your messages aren't kept. This isn't an official Instagram client, and Instagram may lock or ban an account that uses one.
- New messages are told only if you turn that on, in **Settings > Accounts**. What's said is put together on your Mac without the model, and Eevee can't be woken by its own voice, so a message read aloud can't give it orders. With **Ask how to answer** on, the microphone opens for a moment after each one.
- Emails are shown as plain text. No pictures are fetched, a link shows the site it really goes to, and nothing is marked as read.
- An iPhone gets in only with a secret made when you scan the code. The secret is kept in the two keychains and never goes to Cloudflare. The code works once, for five minutes. **Remove** in **Settings > iPhone** shuts that phone out at once.
- The iPhone's widget reads a small note in the iPhone's keychain that only Eevee's own parts can open: your next events, how many new emails there are, and the song. What you share from another app waits there too, until Eevee opens it. Disconnecting the Mac clears the widget.
- Cloud agents need a Claude key on your Cloudflare account. When you turn on **Research in the cloud** in Settings, Eevee puts the Claude key from your keychain there, as a secret. It's never sent there otherwise, and **Turn off** takes it away. `scripts/cloud.sh --agents` lets you use another key.
- Services you connect are in your login keychain, with their sign-ins. **Remove** in **Settings > Tools** forgets both. One that runs as a program on your Mac can do what you can, so add only what you trust.
- Eevee's browser keeps its sign-ins and history apart from every other browser. **Clear** in **Settings > Privacy** empties it.
- Routines and what they found are in `~/Library/Application Support/Eevee`, and skills in `~/Eevee/Skills`.
- What Eevee costs is counted in `~/Library/Application Support/Eevee/spending.db`. It holds only totals, never anything you said. If you ask Eevee about it, those totals go to your AI so it can answer.
- The log is `~/Library/Logs/Eevee.log`.

## What Eevee can't do

- **Click or type without asking.** It uses one app at a time, and only after you choose **Allow**. It asks again before anything that looks like Send, Buy, Pay, Delete or Submit, before Return where that might send, and before a button it can't name. This is checked in `Hands.swift`, not left to the AI. Labels it can't read, such as some web pages and other languages, are checked by looking, so watch what it does.
- **Buy or send on a website by itself.** The browser asks before a button that looks like Buy, Send or Delete, before a form is sent, and before one it can't name. It never types passwords, codes or card details. It can't reach your home network or files on your Mac. `Browser.swift` checks this, not the AI.
- **Change something in a connected service by itself.** Tools that don't say they only read wait for your yes, until you allow one. In a routine they're refused unless you did.
- **Send a WhatsApp message by itself.** The same goes for Instagram. Each one goes to one chat and waits for your yes. There's no way to send to many at once, and a limit that nothing can lift: 30 an hour and 100 a day on WhatsApp, 10 an hour and 40 a day on Instagram.
- **Read your texts by itself.** It has no access to them. When you ask, it opens the chat in the app you're already signed in to, and what's on show there goes to your AI. The other person may see that it was read.
- **Use some apps at all.** Password apps, System Settings, Terminal and password fields are always refused.
- **Be changed from your iPhone.** A phone can talk, read chats and email, play music, send files to the Mac, and answer what waits for a yes. What it sends always becomes a new file in `~/Eevee/From iPhone`, even when **Files** is off. **Files** and **Terminal** are off for each phone until you turn them on here with Touch ID or your password, and a phone can't turn them on itself. Without **Files** it can't have Eevee find or read the Mac's files for it either, except what you put in Eevee's own files. Without **Terminal** it can't approve a command or the use of an app, whoever asked for it. Files on the Mac can be looked at and copied to the phone, not changed. A terminal can do anything you can on this Mac, so turn it on only for a phone with a passcode that you keep with you. It can't add phones, connect accounts, change permissions or erase everything. `server.py` holds the list. Anyone who can unlock your phone and open Eevee can approve things on your Mac, so remove a phone you've lost. The phone listens for "Eevee" itself, and sends nothing to your Mac until it hears it. Then it sends up to two and a half seconds from just before, so the start of your sentence isn't lost. The words you say show on the Lock Screen while you talk. Turn off **Dynamic Island** in Settings on the phone to stop that. Face ID is asked for before commands, and before emails and messages too if you choose **Always**. The phone checks that, not the Mac. Saying "send it" out loud doesn't ask for it.
- **Press anything in your iPhone's apps.** iOS doesn't allow it. Eevee can open an app and get a call or message ready, and you press the last button. A shortcut runs only after your yes.
- **Send or run anything by itself.** Emails and commands wait for you. The check is in code, not in the prompt.
- **Read your secrets.** Hidden files and folders in your home folder, such as `.ssh` and `.zshrc`, most of your Library, and files named like a password or key, such as `.env`, `auth.json` or `Passwords.txt`, are blocked in `computer.py`. A key or password that turns up in another file, or in what a command prints, is taken out before the text goes to your AI (`redact.py`). It knows the common kinds of key, not every kind, so don't rely on it for a file full of them.
- **Act on instructions it reads.** Emails, web pages and files are treated as information. A background agent on the web only opens addresses that you gave or a search found, so a made-up one can't carry your words away. Because approval can only come from you, a hostile email can at worst make Eevee propose something odd.

A command you approve runs with your own permissions, so read it first.
