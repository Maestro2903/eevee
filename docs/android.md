# On your Android phone

Eevee for Android talks to the Eevee on your Mac, from anywhere. You need a Mac with Eevee, and an Android phone. No iPhone is needed.

This is its first version. It talks, chats, shows cards and asks for your yes. [What's missing](#what-it-cant-do-yet) is below.

<img src="android.webp" width="100%" alt="Eevee on an Android phone: an email waiting for a yes, a chart with a table, a conversation, and the list of models" />

## What you need

- Eevee set up on your Mac, with something to think with and something to speak with
- A free [Cloudflare](https://dash.cloudflare.com/sign-up) account
- A phone with Android 12 or later

## Set it up

1. In Eevee on your Mac, open **Settings > Phone**. Choose **Get a token**. Cloudflare opens with everything filled in: choose **Continue to summary**, **Create Token**, and copy it.
2. Paste it in the box and choose **Set it up**. Eevee puts a small relay on your own Cloudflare account, which takes about a minute.
3. On the phone, download the `.apk` from the [latest release](https://github.com/Maestro2903/eevee/releases/latest) and open it. Android asks if your browser may install apps: allow it once.
4. On the Mac, choose **Add phone**. Open Eevee on the phone, choose **Scan the code**, and point it at the Mac.

The code works once, for five minutes. Up to four phones can use one Mac, iPhones and Android phones together.

## What it can do

- **Talk.** Press the button with the sound wave at the top right, or Eevee itself, and speak. You can interrupt. Headphones, hearing aids and Bluetooth are used when they're connected. The microphone is off as soon as you leave the app.
- **Type.** Answers to typed questions are written, and silent. The microphone in the box writes down what you say, so you can read it before you send it.
- **Give it photos and files.** Press **+** in the box. Press a message of yours longer to copy it, or to change it and send it again.
- **Say yes or no.** An email, a message, an event or a command waits on a card, where you can change it first. To allow commands from the phone, turn on **Terminal** for it in **Settings > Phone** on the Mac. The phone then asks for your fingerprint, face or screen lock before each one.
- **See things.** Tables, charts, steps, pictures, places and search results are in the chat. A video opens in YouTube.
- **See your Mac's files.** Turn on **Files** for the phone in **Settings > Phone** on the Mac. Then choose **Files** in the menu at the top left. Look at photos and films, and slide through a whole folder of them with the strip at the bottom. Anything else, such as a PDF, a song or a spreadsheet, opens in the app your phone has for it. You can also search, and save or share what you find. "Send the invoice to my phone" puts it in Downloads, in the folder Eevee.
- **Use your Mac's terminal.** Turn on **Terminal** there too, then choose **Terminal** in the same menu. It asks for your screen lock each time. Swipe to scroll, also inside programs such as Claude Code. What's running goes on when you leave, for half an hour.
- **Go on with old chats.** Open them from the menu at the top left. Press one longer to pin, rename or delete it.
- **Change the model** by pressing its name in the box. How much it thinks before a typed answer is there too.

**Colors from your wallpaper**, in Settings, gives it your phone's own colors.

## What it can't do yet

These work on the iPhone and come to Android later: answering to its name, mail and music pages, calls, texts and timers, routines, and working while the Mac is off.

## Build it yourself

With [Android Studio](https://developer.android.com/studio) installed and the phone connected:

```bash
cd android
JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home" ./gradlew installDebug
```

## If something doesn't work

- **"Your Mac is asleep".** Wake it. **Settings > Phone > Keep this Mac awake** stops it from sleeping.
- **"Not paired any more".** The phone was removed on the Mac. In Eevee on the phone, choose **Settings > Unpair this phone**, then scan a new code.
- **It doesn't hear you.** In the phone's own Settings, open **Apps > Eevee > Permissions** and allow the microphone.

## How it's kept private

Everything between the phone and the Mac is encrypted on the one and opened on the other. Cloudflare passes it on and can't read it. The key is locked by Android's Keystore, and isn't in the phone's backups. [Privacy](privacy.md) has the rest.
