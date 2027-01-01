# On your iPhone

The iPhone app is a second place to talk to the Eevee on your Mac. The work is done on the Mac, so your accounts and files stay there. While the Mac sleeps, the phone can also [work on its own](#while-your-mac-is-asleep), if you let it.

<img src="phone-more.webp" width="100%" alt="Eevee on an iPhone: in the Dynamic Island over the home screen, a folder of photos that are on the Mac, and a terminal" />

## What you need

- Eevee set up on your Mac, with something to think with and something to speak with
- A free [Cloudflare](https://dash.cloudflare.com/sign-up) account
- An iPhone with iOS 18 or later

## Set it up

1. In Eevee on your Mac, open **Settings > Models and keys** and find **For your phone**. Choose **Get a token**. Cloudflare opens with everything filled in: choose **Continue to summary**, **Create Token**, and copy it.
2. Paste it in the box and choose **Set it up**. Eevee finds your account, puts the relay there and waits until it answers, which takes about a minute. Then it shows a code.
3. Install Eevee on your iPhone, in one of the two ways below.
4. Scan the code with Eevee on the iPhone, or with the iPhone's Camera. That's all: the phone uses the keys on your Mac.

You're only asked once. The token may only change Workers and read the account's name. Eevee keeps it in your Mac's keychain, and uses it again when a new version of Eevee needs a newer relay, or when you turn on cloud agents. **Settings > Phone > Cloudflare token > Forget** removes it from the Mac. To end it for good, delete it at Cloudflare too.

### From the .ipa

Download the `.ipa` from the [latest release](https://github.com/Maestro2903/eevee/releases/latest). It isn't signed by Apple, and an iPhone won't open it as it is. A tool such as [AltStore](https://altstore.io) or [Sideloadly](https://sideloadly.io) signs it with your Apple account and installs it. If the tool asks, keep the app's extensions, which are the widget, the Dynamic Island and **Share > Eevee**. These tools aren't part of Eevee. With a free Apple account the app has to be renewed every seven days.

### From the source

This needs the project on your Mac, and Xcode with your Apple account in **Settings > Accounts**. Plug in the iPhone, unlock it, then:

```bash
./scripts/phone.sh
```

The first time, the iPhone may ask for two things: turn on **Settings > Privacy & Security > Developer Mode**, and trust your account in **Settings > General > VPN & Device Management**. With a free account you have to do this again every seven days.

## Use it

- Tap the sound waves at the top right, or the character, and talk. The bar at the bottom mutes, ends the conversation or switches to typing.
- Swipe from the left edge, or tap the button at the top left, for your chats, Mail, Music, Routines and Settings. Touch and hold a chat to pin, rename or delete it.
- Tap **+** to take or choose a photo, then ask about it. Your Mac keeps it in `~/Eevee/From iPhone`.
- In Mail, open an email and tell Eevee what to answer. It writes the reply on a card for you to check.
- For the Action button, choose **Settings > Action Button > Shortcut > Talk to Eevee** on the iPhone. Or say "Hey Siri, talk to Eevee".
- What needs a yes shows on the phone, also when you asked for it on the Mac. While the Mac is away you can still cancel it. Press the button, or say "send it". Commands, and using an app on the Mac, can be approved here only when **Terminal** is on for this phone. Face ID is asked for before commands. Change that in **Settings > Face ID**.
- Ask for a file or folder and it opens on the phone, with a card to open it again. Say "on my Mac" and it comes to the front there. So do Eevee's own pages ("switch to my mail on the Mac") and what it showed you last ("show that on my Mac"). If the Mac is locked, Eevee says so. "Close the 12B folder", "close the video" or "close everything" works for whatever Eevee opened, on the phone and on the Mac. Music you ask for on the phone plays in Spotify on the phone, which needs Spotify Premium. Eevee never opens the Spotify app unless you ask it to. If Spotify is asleep on the phone, iOS lets no other app start it, so Eevee puts the song in the chat as a video instead. Choose **On your Mac** in **Music** to hear it there. If you connected Spotify before 0.18, connect it again once in **Settings > Accounts** on the Mac.
- Say "send it to my phone" to keep a copy. It's in the Files app under **On My iPhone > Eevee**, and a picture or video can be saved to Photos from its card. You can ask from the Mac too. If the phone is away, it's copied the next time Eevee is open there.
- To show Eevee something, tap **+**: **Camera**, **Photos**, **Paste picture**, **Scan a document**, **Files on this iPhone** or **Your Mac's files**. Up to eight wait above the box until you send, so you can add a question or take one off. They go to the Mac, in `~/Eevee/From iPhone`. When the phone is on its own they go straight to your AI, and it reads pictures, PDFs and text.
- What Eevee shows is in the chat here too: charts, tables, maps, pictures, videos and interactive cards. Tap a picture to see it large. Press a button under an answer to ask that next.
- To talk instead of typing, tap the sound waves at the top right. The chat goes on.
- The model's name is in the message box. Press it to switch, among the companies you added on the Mac. That works while the phone is on its own too, except with a ChatGPT plan or an AI at home.
- To write by speaking, press the microphone in the box. Your words appear as you say them. Press the stop button to change them first, or the arrow to send. This happens on the iPhone and needs iOS 26 or later. The button with sound waves starts a conversation instead.
- To stop Eevee while it thinks, answers or works, press **Stop**. It's beside the microphone in the box, and beside Send while you type. While you talk, the row at the bottom has **Type**, **Mute**, **Stop** and **End**. What Eevee had already said stays in the chat. A background job has a Stop on its card, and above the box once the card has scrolled away.
- Past chats are the same on both. **Delete all** in the sidebar deletes every chat, on both.
- Say "Eevee" while the app is open and it answers, as on the Mac. In **Settings > Answer to "Eevee"** you can turn that off, or choose **Always** to be heard in other apps and with the phone locked. Always keeps the microphone on, so the orange dot stays, it uses more battery, and Eevee steps aside only when iOS gives the microphone to another app. iOS stops it if you close the app in the app switcher. This needs iOS 26.
- **Your Mac has to be awake.** While an iPhone is paired, Eevee keeps a plugged-in Mac awake, and one on battery only while you're using it from the phone. The screen still turns off. Change that in **Settings > Phone > Keep this Mac awake**. With its lid closed a Mac sleeps all the same, unless you turn on **Stay awake with the lid closed**. The phone then says **Mac asleep** and connects by itself when it wakes.
- **Leave Eevee or lock the iPhone, and the microphone is off.** If Eevee is in the middle of an answer, you hear it to the end. To go on talking in other apps, turn on **Settings > Talk in the background**.
- **Files** has to be on for this phone, in Settings on the Mac, before Eevee finds or reads the Mac's files when you ask here. Looking at them asks for Face ID, then not again for five minutes. Turn that off in **Settings > Face ID**.
- Eevee stays in the Dynamic Island and on the Lock Screen after you leave the app. Tap it to talk. Touch and hold it to mute or end. The microphone is off until you do. **Settings > Dynamic Island** has **While talking** and **Off** too. iOS takes it away after 8 hours, and it's back when you next open Eevee.
- Add **Talk to Eevee** to Control Centre or the Lock Screen from their own edit screens.
- Add the Eevee widget to your Home Screen. Touch and hold the Home Screen, choose **Edit > Add Widget** and look for Eevee. It shows what's next in your calendar, how much new email there is and what's playing. It catches up each time you open Eevee.
- Opening Eevee starts a new chat. If you were away for less than five minutes, or an answer is still coming, you're back where you were. Older chats are in the sidebar.
- In another app, choose **Share > Eevee** to give it a photo, link, file or some text. Say what to do with it, and Eevee opens with the answer.
- Vibration works while Eevee listens. The keyboard's own is in the iPhone's **Settings > Sounds & Haptics > Keyboard Feedback**. If you'd rather have Eevee do it, turn on **Tap on every key** in its Settings.
- Settings on the phone has its character and colours, light and dark, Usage, and whether it listens as soon as it opens. The voice and accounts are set on the Mac.

Eevee talks with you in one place at a time. Talk or type on the phone and the conversation moves there from the Mac.

<img src="phone-look.webp" width="100%" alt="Eevee on an iPhone: Music in the colours of the album cover, Settings, and Routines in dark mode" />

## Your Mac's files

Turn on **Settings > Phone > Files** on the Mac. It asks for Touch ID or your password. **Files** then shows in the phone's sidebar.

- Go through your folders, iCloud Drive and external disks, or search the whole Mac.
- A folder of photos opens as photos. Swipe for the next one, which is already on its way, and pinch to look closer. Along the bottom is a strip with all photos and films in the folder: slide it to skim, or tap one. The Mac sends them at the size of the phone's screen, and larger when you pinch.
- Films (MP4, MOV) play while they come. The Mac makes them smaller to fit your connection, from 240p on a very weak one up to 1080p, and changes the quality while you watch. If the connection drops, it goes on where it stopped. Skip ahead as you like: only what you're about to watch is fetched.
- Anything else, such as a PDF, a song or a spreadsheet, opens in Apple's Quick Look, and from there in any app that can use it. What Quick Look can't show goes straight to your other apps. The most is 500 MB. Eevee can also copy a file to the phone when you ask.

It's for looking. Nothing on the phone can change, move or delete a file. Hidden folders, Library and the [places Eevee never reads](privacy.md) stay closed. An hour of film uses about 80 MB at the lowest quality, 400 MB at 480p and 1.9 GB at 1080p. On mobile data it never goes above that, and Low Data Mode keeps it under 480p.

## Watch it on the web

While Eevee uses a website, its window is live in the chat, with each step and **Stop** under it. Tap it to see it large and zoom in. This needs **Terminal** turned on for the phone, because the pages can be ones you're signed in to. When the phone browses by itself, [Accounts](#your-accounts) is enough. When a page needs you, such as to sign in, the card says so. If it browses with Browserbase, **Do it here** lets you do that part on the phone. Otherwise do it on the Mac.

## The iPhone's own apps

iOS lets no app see or press anything inside another, so Eevee can't use your iPhone's apps the way it uses the Mac's. This is what it can do, while it's open on the screen:

- **Open an app:** "open WhatsApp", "open Maps". It knows about sixty.
- **Call, text or WhatsApp someone** in your contacts. The call or message is only got ready. You press the last button.
- **Directions** in Maps, **a timer**, the **flashlight**, and how much battery is left.
- **Run a shortcut** by its name, after you approve it. Anything you can build in the Shortcuts app, Eevee can start.

## A terminal

Turn on **Settings > Phone > Terminal** on the Mac, which asks for Touch ID or your password. **Terminal** then shows in the phone's sidebar. It needs no SSH, no open port and no other app.

- It's your own login shell. The keys a phone lacks are in a row above the keyboard: esc, ctrl, tab, arrows and more. Tap **ctrl**, then a letter. Pinch to change the text size.
- The phone asks for Face ID each time you open it or come back to it.
- What's running goes on if you close it or lose the network, and is there when you're back. After half an hour without the phone the shell ends. For something longer, use `tmux`.

**What you type runs at once, as you.** Eevee's approval cards don't apply here, because it's you typing and not Eevee. Eevee can't use this terminal or see what's in it.

## While your Mac is asleep

### Eevee on its own

The first time an iPhone connects, Eevee on the Mac offers this on a card. You can also turn on **Settings > Phone > Works without this Mac** there. It asks for Touch ID or your password, then copies your AI and voice keys to the phone, encrypted. From then on, when the Mac can't be reached, the phone says **On its own** and Eevee answers from the phone itself. You can talk, type, look things up on the web, and use [the iPhone's own apps](#the-iphones-own-apps). It knows your name and what it remembers about you.

- With [Google](getting-started.md#google) connected and turned on for this phone, it reads and searches your Gmail, sees your calendar, writes emails with files from this iPhone, and adds, changes and deletes events. Each goes on a card and waits for your yes. Without that, email waits for the Mac.
- To have it on its own even while the Mac is awake, turn on **Settings > Only use this iPhone** on the phone.
- It can't reach the Mac's files, apps or messages until the Mac is awake. Music, websites and connected services work with [your accounts](#your-accounts). Without them it can only open a song in Spotify, so it asks first.
- A chat goes on when the Mac falls asleep or wakes. Eevee knows what was said before, and it stays one chat, with the charts and tables it showed.
- It needs a passcode on the iPhone. [Privacy](privacy.md) says how the keys are kept.
- A ChatGPT plan, and an AI at home such as Ollama, only work through the Mac.
- You can switch to any of your models here too, such as a lighter one, from the model's name in the message box.
- With **Settings > Models and keys > Your Cloudflare** chosen on the Mac, the phone fetches your keys from there when it needs them, and doesn't keep them.
- What it costs is on those companies' bills, but isn't counted in **Usage**.
- When you change a key or an AI on the Mac, the phone gets it the next time it connects.

### Your accounts

Turn on **Settings > Phone > Accounts** on the Mac, next to **Works without this Mac**. The phone can then use these by itself, with the sign-ins you made on the Mac:

- **Spotify.** Play, pause, skip, queue and ask what's playing, without the app opening. iOS puts Spotify to sleep, so it has to have been opened once. Eevee asks before it opens it.
- **Browserbase.** Eevee uses websites in a browser in the cloud. You watch it live in the chat, and take over when a page needs you to sign in.
- **Notion, Todoist and other services** you connected by their address, under **Settings > Connectors**. Those that run as a program on the Mac, such as LinkedIn, need the Mac.

Before something is changed, sent or bought, it's on a card, and nothing happens without your yes. Press **Allow**, or say "go ahead". A tool you set to **Allowed** on the Mac still asks here.

- The sign-ins are kept on your own Cloudflare account, locked on the Mac first. Some change every hour. Whichever device renews one saves it there, so you stay signed in on both.
- You add, sign in to and remove accounts on the Mac.
- WhatsApp and Instagram need the Mac.
- It needs the newest relay. The Mac updates it with the token you gave it, or asks for one if it has none.
- Turning it off shuts the phone out at once and changes the lock.
- Leave Eevee open while it uses a website. iOS stops it soon after you leave.

### Your routines

With **Accounts** and **Works without this Mac** turned on for this iPhone, **Routines** works here while the Mac is off. You see, add, change and remove the same routines as on the Mac, and can run one at once.

- At its time the iPhone shows a notification, whether the Mac is on or not. With the Mac off, open Eevee and the routine runs. The result is a card in the chat and under the routine. iOS doesn't let an app do this by itself while the phone is locked. Turn the notifications off with **Remind me here**.
- If you open Eevee more than six hours late, a daily routine is skipped until its next time. For one that runs once or monthly it's a day, and for one every few hours half the gap.
- One that repeats every few hours has no notification. It runs when you open Eevee.
- It can search the web if your AI can, and look in Gmail, your calendar and connected services if this iPhone may use them. It changes nothing.
- One that needs WhatsApp, Instagram, files, music or an app waits for the Mac, and says so.
- Only one device does each run. If the Mac is awake, it's the Mac. If the two are in different time zones, each goes by its own clock, so both may do it.
- Open Eevee on the Mac once after you turn it on, so your routines are there.

### Your chats

Turn on **Settings > Phone > Chats** on the Mac. Your chats are then on the phone too while the Mac is off: open one, read it, and go on with it if the phone works on its own. What you add there is in the same chat on the Mac when it's back, and a chat deleted on one is deleted on both.

- They're kept on your own Cloudflare account, locked on your device first. Cloudflare can't read them.
- The words and what was shown go along. Cards with files on them stay on the Mac. If you or Eevee said a file's name, it's in the words.
- It needs the newest relay. The Mac updates it with the token you gave it, or asks for one if it has none.
- Turning it off for an iPhone shuts it out at once and changes the lock. After the last one, the copies on Cloudflare are deleted. The Mac fetches everything first and keeps it.

### Cloud agents

You can let agents work on your Cloudflare account, so research goes on without the Mac. They're off until you turn them on, in **Settings > Phone > Research in the cloud** on the Mac. Eevee uses the token you gave it, or asks for one if it has none.

They run on Claude, OpenRouter, OpenAI, Gemini or Groq. With more than one of them connected, choose under **AI provider** in the same place. The others can't do it: NVIDIA, OpenCode and your own address can't search the web, and a ChatGPT plan may only be used on your own Mac.

Eevee stores that AI's key as a secret on your Cloudflare account. To use another Claude key only for this, with a monthly limit of its own, run `./scripts/cloud.sh --agents` from the project instead.

- **On the iPhone,** when the Mac can't be reached and Eevee isn't on its own there, type what you want to know. If it is, ask it to start an agent. An agent works on it, and you can close the app meanwhile.
- **On the Mac,** say "in the cloud", as in "compare these phones in the cloud".
- **When the Mac is awake,** Eevee collects the result, saves it as a document in your files and erases it from Cloudflare. If the Mac stays off, it's erased after a week.

These agents can search the web, read pages and send up to four helpers at once. They can't see your files, email or calendar, or send anything. Unlike the rest of what passes through Cloudflare, a job isn't encrypted from it: your request and the result can be read on your account until they're collected.

Limits: two jobs at a time, six waiting, and 20 a day. **Turn off** takes the key away again.

## What it costs

The relay fits in Cloudflare's free plan, which allows 100,000 requests a day. While you talk, 20 messages count as one, so an hour of talking is under 10,000. An hour of film is about 5,000. If the limit is reached, the relay stops until the next day, and nothing is charged. Claude and Deepgram cost the same as on the Mac. What cloud agents used is added to **Settings > Usage** when their results are collected.

## Take it away

- One phone: **Settings > Phone > Remove** on the Mac.
- The relay itself, and with it every phone: delete **eevee-link** under **Workers** in Cloudflare's dashboard, and `cloud.json` in `~/Library/Application Support/Eevee`.

If you have the project, `scripts/cloud.sh` does from a terminal what Settings does, and `--new-key` shuts out every phone at once.
