# Privacy and safety

## What leaves your Mac

| What | Where it goes | When |
| --- | --- | --- |
| Your speech | Deepgram | From the moment Eevee wakes until it sleeps |
| Names and words you taught it | Deepgram | With your speech, so it recognises them |
| Your words, and anything Eevee reads for you: emails, files, search results | Anthropic | While you talk |
| Remembered facts, `How I write.md` and `About me.md` | Anthropic | With each conversation |
| Eevee's replies | Deepgram | To be spoken |
| A picture of your screen, or of the part you circled | Anthropic | When you ask about your screen, and in a lesson once at the start and once after each click or **Next**, until it ends |
| Files you drop on the notch, and pictures you ask about | Anthropic | When you ask about them. Dropping a file only tells Eevee where it is |
| Pictures of the one app you let Eevee use, and nothing else on the screen | Anthropic | From when you choose **Allow** until it's done or you stop it |
| WhatsApp messages you ask about, and the ones you send | Anthropic, to answer you. WhatsApp, to be sent | If you connect it. New messages arrive on this Mac as they do on any linked device |
| Instagram messages you ask about, and the ones you send | Anthropic, to answer you. Instagram, to be sent | If you connect it, and only when you ask |
| New messages, if you turn on **Read it aloud** | Deepgram, to be spoken | As they arrive, while your Mac is unlocked. Codes are left out |
| The chat, and up to 25 messages you've sent before | Anthropic | When you ask for a reply in a mood, so it sounds like you |
| Names of people you've lately messaged, artists and songs you play, and your folders | Deepgram and Anthropic | When you talk, so names are heard right. Up to 50 at a time, and Deepgram is asked to leave them out of its usage records. The names are kept on your Mac, and people's are erased when you disconnect WhatsApp or Instagram. Turn it off in **Settings > Voice > Expect names I use** |
| Battery, memory, disk space, Wi-Fi and Bluetooth on or off, and the names of connected Bluetooth devices | Anthropic | When you ask how your Mac is doing |
| Mail you read, search or send | Gmail | If you connect it |
| Songs you search for or play | Spotify | If you connect it |
| Files you open on your iPhone, and what's in its terminal | Your iPhone, encrypted on the way | Only if you turn on **Files** or **Terminal** for that phone, on the Mac. Neither goes to Claude, and neither is written to a log |
| Files you ask Eevee to copy to your iPhone, or send from it | Between your two devices, encrypted on the way | A copy is kept on the other one until you delete it. What waits for a phone that's away is a list of file paths on your Mac |
| Names in your iPhone's contacts | Your iPhone | When you ask Eevee to call or write to someone. The number stays on the phone. The name you said, and the names that fit, go to Claude |
| Photos you take or choose on your iPhone to ask about | Your Mac, encrypted on the way, then Anthropic when you ask | They're kept in `~/Eevee/From iPhone` until you delete them |
| A job you give to a cloud agent, and its result | Your own Cloudflare account and Anthropic | If you turn cloud agents on, and only for jobs you give them. It can be read on your account until your Mac collects it, or for a week |
| What you say and see on your iPhone | Your own Cloudflare account, encrypted so it can't be read there | If you add an iPhone. Cloudflare can see when the two are connected, from where, and how much is sent |
| The profile, repository or words you ask about | GitHub | When you ask about something on GitHub. It uses this Mac's `gh` sign-in if there is one, and only reads |

A job you ask to be done with the most care uses Claude Opus 5.6, which keeps data for 30 days. Deepgram requests opt out of its model improvement programme.

## What stays

- Listening for "Eevee" happens on your Mac. Eevee may glance up at a "hey" before it's sure, and nothing is sent for that. When it only heard something close, such as "Hey Ivy", "Heavy" on its own, or "EV" before a command, Deepgram checks the last two seconds. If nobody called, Eevee stops and keeps nothing.
- When another app uses the microphone, Eevee lets go of it. On the iPhone the microphone is off as soon as you leave Eevee or lock the phone, unless you turn on **Keep talking when I leave Eevee** or **Always**.
- Keys and passwords are in your login keychain. When you paste one, it's sent once to the service it belongs to, to see if it works.
- The Cloudflare token you paste for the iPhone goes only to Cloudflare. It's kept in memory until Eevee closes, and never written down.
- Chats, memories and the index of your files are in `~/Library/Application Support/Eevee`. Delete memories in **Settings > Memory**, and all chats in **Settings > Privacy**.
- WhatsApp, if you connect it, is in `~/Library/Application Support/Eevee/whatsapp`: the sign-in, and the words of the last 60 days of chats. Only your Mac account can open it, and **Disconnect** deletes it. Reading there marks nothing as read. This isn't an official WhatsApp client, and [WhatsApp may restrict or ban](https://faq.whatsapp.com/1217634902127718) an account that uses one.
- Instagram, if you connect it: you sign in on Instagram's own page, so Eevee never sees your password. It keeps the session that Instagram gives it in `~/Library/Application Support/Eevee/instagram`, which only your Mac account can open, and **Disconnect** deletes it. Your messages aren't kept. This isn't an official Instagram client, and Instagram may lock or ban an account that uses one.
- New messages are told only if you turn that on, in **Settings > Accounts**. What's said is put together on your Mac without the model, and Eevee can't be woken by its own voice, so a message read aloud can't give it orders. With **Ask how to answer** on, the microphone opens for a moment after each one.
- Emails are shown as plain text. No pictures are fetched, a link shows the site it really goes to, and nothing is marked as read.
- An iPhone gets in only with a secret made when you scan the code. The secret is kept in the two keychains and never goes to Cloudflare. The code works once, for five minutes. **Remove** in **Settings > iPhone** shuts that phone out at once.
- Cloud agents need a Claude key on your Cloudflare account. When you turn them on in Settings, Eevee puts the Claude key from your keychain there, as a secret. It's never sent there otherwise, and **Turn off** takes it away. `scripts/cloud.sh --agents` lets you use another key.
- What Eevee costs is counted in `~/Library/Application Support/Eevee/spending.db`. It holds only totals, never anything you said. If you ask Eevee about it, those totals go to Claude so it can answer.
- The log is `~/Library/Logs/Eevee.log`.

## What Eevee can't do

- **Click or type without asking.** It uses one app at a time, and only after you choose **Allow**. It asks again before anything that looks like Send, Buy, Pay, Delete or Submit, before Return where that might send, and before a button it can't name. This is checked in `Hands.swift`, not left to Claude. Labels it can't read, such as some web pages and other languages, are checked by looking, so watch what it does.
- **Send a WhatsApp message by itself.** The same goes for Instagram. Each one goes to one chat and waits for your yes. There's no way to send to many at once, and a limit that nothing can lift: 30 an hour and 100 a day on WhatsApp, 10 an hour and 40 a day on Instagram.
- **Read your texts by itself.** It has no access to them. When you ask, it opens the chat in the app you're already signed in to, and what's on show there goes to Claude. The other person may see that it was read.
- **Use some apps at all.** Password apps, System Settings, Terminal and password fields are always refused.
- **Be changed from your iPhone.** A phone can talk, read chats and email, play music, send files to the Mac, and answer what waits for a yes. What it sends always becomes a new file in `~/Eevee/From iPhone`, even when **Files** is off. **Files** and **Terminal** are off for each phone until you turn them on here with Touch ID or your password, and a phone can't turn them on itself. Without **Files** it can't have Eevee find or read the Mac's files for it either, except what you put in Eevee's own files. Without **Terminal** it can't approve a command or the use of an app, whoever asked for it. Files on the Mac can be looked at and copied to the phone, not changed. A terminal can do anything you can on this Mac, so turn it on only for a phone with a passcode that you keep with you. It can't add phones, connect accounts, change permissions or erase everything. `server.py` holds the list. Anyone who can unlock your phone and open Eevee can approve things on your Mac, so remove a phone you've lost. The phone listens for "Eevee" itself, and sends nothing to your Mac until it hears it. Then it sends up to two and a half seconds from just before, so the start of your sentence isn't lost. The words you say show on the Lock Screen while you talk. Turn off **Dynamic Island** in Settings on the phone to stop that. Face ID is asked for before commands, and before emails and messages too if you choose **Always**. The phone checks that, not the Mac. Saying "send it" out loud doesn't ask for it.
- **Press anything in your iPhone's apps.** iOS doesn't allow it. Eevee can open an app and get a call or message ready, and you press the last button. A shortcut runs only after your yes.
- **Send or run anything by itself.** Emails and commands wait for you. The check is in code, not in the prompt.
- **Read your secrets.** Hidden files and folders in your home folder, such as `.ssh` and `.zshrc`, most of your Library, and files named like a password or key, such as `.env`, `auth.json` or `Passwords.txt`, are blocked in `computer.py`. A key or password that turns up in another file, or in what a command prints, is taken out before the text goes to Claude (`redact.py`). It knows the common kinds of key, not every kind, so don't rely on it for a file full of them.
- **Act on instructions it reads.** Emails, web pages and files are treated as information. A background agent on the web only opens addresses that you gave or a search found, so a made-up one can't carry your words away. Because approval can only come from you, a hostile email can at worst make Eevee propose something odd.

A command you approve runs with your own permissions, so read it first.
