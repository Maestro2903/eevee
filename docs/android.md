# On your Android phone

Eevee for Android talks to the Eevee on your Mac or PC, from anywhere, and goes on by itself while the computer is off. You need a Mac or a Windows 11 PC with Eevee, and an Android phone. No iPhone is needed.

<img src="android.webp" width="100%" alt="Eevee on an Android phone: an email waiting for a yes, a spoken answer in the chat, a small page to split a bill, and the mail page" />

## What you need

- Eevee set up on your Mac or PC, with something to think with and something to speak with
- A free [Cloudflare](https://dash.cloudflare.com/sign-up) account
- A phone with Android 12 or later

## Set it up

1. Connect Cloudflare, if you haven't yet. It's the [first step](getting-started.md#the-first-time) when you open Eevee on your computer.
2. On the phone, download the `.apk` from the [latest release](https://github.com/Maestro2903/eevee/releases/latest) and open it. Android asks if your browser may install apps: allow it once.
3. On the Mac, choose **Settings > Phone > Add phone**, and confirm with Touch ID or your password. On a PC it's Windows Hello. Open Eevee on the phone, choose **Scan the code**, and point it at the Mac.

The code works once, for five minutes. Up to four phones can use one Mac, iPhones and Android phones together.

## What it can do

- **Talk.** Say "Eevee" while the app is open, or press the button with the sound wave at the top right, and speak. You can interrupt. The chat shows what you both say. Headphones, hearing aids and Bluetooth are used when they're connected. The microphone is off as soon as you leave the app.
- **Type.** Answers to typed questions are written, and silent. **Read replies aloud** in Settings changes that. The microphone in the box writes down what you say, so you can read it before you send it.
- **Give it photos and files.** Press **+** in the box, or **Share > Eevee** in another app. Press a message of yours longer to copy it, or to change it and send it again.
- **Say yes or no.** An email, a message, an event or a command waits on a card, where you can change it first. To allow commands from the phone, turn on **Terminal** for it in **Settings > Phone** on the Mac. The phone asks for your fingerprint, face or screen lock before each one. **Settings > Ask for approvals** makes it ask for everything, or for nothing.
- **See things.** Tables, charts, steps, pictures, places, search results and small pages to play with are in the chat. Videos play there too.
- **Mail, music and routines** have pages of their own in the menu at the top left. So does what Eevee costs, in Settings.
- **Use the phone's own apps.** "Set a timer for ten minutes", "text Asha I'm late", "how do I get to the station", "turn on the flashlight". A call or message is only got ready. You press the last button.
- **See your Mac's files.** Turn on **Files** for the phone in **Settings > Phone** on the Mac. Then choose **Files** in the menu. Look at photos and films, and slide through a whole folder of them with the strip at the bottom. A film plays while it comes, in its own quality, so a large one needs a good connection. Anything else, such as a PDF, a song or a spreadsheet, opens in the app your phone has for it. You can also search, and save or share what you find. "Send the invoice to my phone" puts it in Downloads, in the folder Eevee.
- **Use your Mac's terminal.** Turn on **Terminal** there too, then choose **Terminal** in the same menu. It asks for your screen lock each time. Swipe to scroll, also inside programs such as Claude Code. What's running goes on when you leave, for half an hour.
- **Go on with old chats.** Open them from the menu. Press one longer to pin, rename or delete it.
- **Change the model** by pressing its name in the box. How much it thinks before a typed answer is there too.

**Colors from your wallpaper**, in Settings, gives it your phone's own colors.

### Faster ways in

- **Hold the power button.** In **Settings > Hold the power button to talk**, choose Eevee as the assistant app.
- **Quick Settings.** Edit the tiles and add **Talk to Eevee**.
- **The widget** shows what's next today, new email and what's playing. What's next and new email need **Google**, below.
- **Talk in the background**, in Settings, goes on with a conversation in other apps. A notification shows it, with **Mute** and **End**.

## While your Mac is off

A phone you add has these from the start, because the Mac asks for Touch ID or your password before it shows the code. You can turn each off in **Settings > Phone** on the Mac. For a phone you added before 0.33.0, turn them on there. The phone needs a screen lock, or it won't keep them.

- **Works without this Mac** gives the phone your AI and voice keys. A ChatGPT plan, and an AI at home such as Ollama, only work through the Mac. Talking, typing, web search and the phone's own apps then work by themselves. The top of the chat says **Without your Mac**. When the Mac wakes, it gets the conversation.
- **Google** is for your mail and calendar. Sending, and changing an event, wait for your yes.
- **Chats** lets you open old ones and go on with them.
- **Accounts** is for connected services such as Notion, websites with [Browserbase](https://www.browserbase.com), and routines. A routine that's due runs when you open Eevee. It needs **Works without this Mac** too.
- **Research in the cloud**, on the same page, is for every paired phone. An agent on your Cloudflare account does longer research while the Mac is off.

The Music page, WhatsApp, Instagram, and your Mac's files and terminal need the Mac. Eevee can still ask the phone's own music app to play something. To have the phone on its own even while the Mac is on, turn on **Settings > Work on this phone alone**.

## What it can't do

- It hears its name only while it's open, on phones that can recognise speech by themselves. Most with Android 13 or later can.
- It doesn't remind you when a routine is due while the Mac is off.
- A PDF you give it is only read while the Mac is on.

## Build it yourself

With [Android Studio](https://developer.android.com/studio) installed and the phone connected:

```bash
cd android
JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home" ./gradlew installDebug
```

## Updating

Eevee looks for a new version twice a day and installs it on Wi-Fi while you aren't using it. Version 0.33.0 is the first that can, so install that one by hand.

Android wants you to allow it once. Press **Install updates by itself** in **Settings**, and turn on **Allow from this source**. Until then, Eevee shows a notification when a new version is ready, and Android asks before it installs it. Android only accepts an update that was signed with the same key as the app you have.

## If something doesn't work

- **"Your Mac isn't answering".** Wake it, or let the phone [work without it](#while-your-mac-is-off). **Settings > Phone > Keep this Mac awake** stops it from sleeping.
- **"Not paired any more".** The phone was removed on the Mac. In Eevee on the phone, choose **Settings > Unpair this phone**, then scan a new code.
- **It doesn't hear you.** In the phone's own Settings, open **Apps > Eevee > Permissions** and allow the microphone.

## How it's kept private

Everything between the phone and the Mac is encrypted on the one and opened on the other. Cloudflare passes it on and can't read it. The key is locked by Android's Keystore, as are the keys for working without the Mac, and none of it is in the phone's backups. [Privacy](privacy.md) has the rest.
