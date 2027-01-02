# What's new

The newest version is at [the releases](https://github.com/Maestro2903/eevee/releases/latest).

## 0.33.0

**Eevee for Windows**
- **A native app for Windows 11,** with the same chat, cards, approvals, mail, music, routines, memory and phones as on the Mac. No Mac is needed. [On your Windows PC](docs/windows.md) says how to install it, and what's different.
- **It talks without any voice key,** with Windows' own voices, and hears its name on the PC itself.
- **It works in other apps:** dictation into any of them, changing the selected text, pointing at things, and using an app for you.
- **Search everything** with Ctrl K: pages, files, chats, or ask.
- **Coding agents** work there too: Codex, Antigravity, OpenCode and Copilot, in a Windows account of their own, on a copy of your project.
- **Films play on your iPhone** in the quality the line can carry.
- **For ARM PCs too.**
- **Spotify** with an app of your own there, connected in **Settings > Accounts**.
- **It updates itself,** and only takes versions that Eevee's own key has signed.

**Setting up, on every device**
- **Four short steps:** Cloudflare, AI, voice, then your accounts. Each is tried for real, and Eevee goes on where you stopped.
- **Every key is kept on your own Cloudflare, locked.** They used to stay on the computer unless you moved them. If yours are still on your Mac, Eevee asks once, and moves them when you've connected.
- **A new phone works while your computer is off,** from the moment you add it. Your computer asks for Touch ID, your password or Windows Hello before it shows the code. Files and Terminal still have to be turned on.
- **A second computer asks** before it takes over a Cloudflare account that another one uses. It used to cut that one off.

**Updates**
- **Eevee for Android updates itself,** on Wi-Fi, while you aren't using it. Android wants you to allow that once: **Settings > Install updates by itself**. The Mac and Windows apps do it too. This version is the last you have to install by hand on Android.

**Fixed**
- Eevee's browser reads the page it was sent to. An old page could pull it back, and pages that draw slowly looked empty. Reddit can be read now, and buttons that are only an icon have a name. Its window is calmer too, with the page on a card of its own.
- A song asked for on your phone says why it can't start. If you connected Spotify before Eevee could play on a phone, it lacks a permission, and Eevee shows a button to connect it once more. Spotify's own faults are tried again, and your Mac is offered. "Play it on my Mac" works from the phone.
- "Open that folder on my Mac", asked on the phone, opens it only on the Mac.
- **Ask Eevee to reply** answers the email you have open, and nothing the sender wrote counts as your words.
- When Eevee uses an app for you, Return in a web page's "Email address" box asks first now, and so does Space on a button it can't read.
- Text made of thousands of brackets can't hold up the Mac app or a phone for seconds any more.
- Giving a coding agent a project is quicker on a Mac with Xcode, and Eevee finds Git again when Xcode was moved.

## 0.32.0

**New on Android**
- **It works while your Mac is off.** Turn on **Works without this Mac** for the phone, and talking, typing and web search go on by themselves. Mail, calendar, old chats, connected services, websites and routines do too, each if you allow it. [On your Android phone](docs/android.md) has the steps.
- **It answers to "Eevee"** while it's open. The phone does the listening, and nothing is sent until it hears its name or something close.
- **Mail, music, routines and usage** have their own pages.
- **The phone's own apps.** Timers, directions, the flashlight, and calls and messages that wait for you to press the last button.
- **Faster ways in.** Hold the power button, a Quick Settings tile, a widget, **Share > Eevee** from other apps, and talking while another app is in front.
- **More in the chat.** Small pages to play with, YouTube videos, and what Eevee's browser is looking at.

**Changed**
- Talking on the phone is part of the chat now. One slim bar with the sound, mute, stop and close takes the place of the large panel, and Eevee's face moves to the top, so what you both say has the whole page.
- Dictation ends with a stop button instead of a tick, on both phones.
- Without the Mac, a bare "yes" on the phone only counts for a card from the last two minutes that you haven't talked past. "Send it" and the button always work.
- "Go ahead" no longer approves an older card once Eevee has asked you something newer, on the Mac too. Say "send it" or "run it", or press the button.
- A card that takes someone off an event says who.

**Lighter**
- Eevee's helper on the Mac needs about a third of the memory it used to once it has searched your files: some 150 MB at rest, where it kept over 400. What it uses for searching leaves memory after five quiet minutes.
- Listening for its name takes less of the processor when there's sound in the room, and the character isn't drawn while its window is covered.
- On Android, the phone's recognition only works when there's sound, and the character is drawn half as often and comes to rest.

**Fixed**
- What Eevee says on its own, such as "Yeah, boss?" and "Done", is written in the chat too. Before, it was only heard.
- The list of models on the phone no longer shows your main AI twice while the Mac is off.
- Blank lines made of unusual characters can't push part of a request out of sight on a card.

## 0.31.1

**New**
- **A strip of the folder's photos and films** under the one you're looking at, on the iPhone and Android. Slide it to skim, tap one to go there, or swipe the big picture and the strip follows. A tall picture stays between the buttons and the strip, and a tap lets it fill the screen.

**Changed**
- Everything else from your Mac opens in the phone's own apps. On Android, a PDF, song or spreadsheet opens in the app you have for it. On the iPhone it opens in Apple's Quick Look, and from there in any other app.

**Fixed**
- The iPhone's terminal draws full-screen programs such as Claude Code correctly, where old lines used to stay on the screen. A swipe now scrolls inside them, on Android too.
- Coming back to a terminal on the phone no longer types stray characters into the program that's running.
- Previews of text files are readable when the Mac is in dark mode.
- A Finder alias can no longer show a phone a preview of a file in a place Eevee never reads.
- Files without a preview, such as zip archives, no longer hold up Eevee on the Mac.
- A double tap on a photo zooms in on the iPhone.

## 0.31.0

**New**
- **Eevee for Android.** With a Mac and an Android phone, you can now talk to Eevee from anywhere: pair with a code, talk, type, dictate, give it photos and files, choose the model, open old chats, look at your Mac's files, use its terminal, and say yes or no to emails, events and commands. It follows Android's own design, and can take its colors from your wallpaper. This is the first version: mail, music, routines and working without the Mac come next. [On your Android phone](docs/android.md) has the steps.

**Changed**
- **Settings > iPhone** on the Mac is now **Settings > Phone**.

## 0.30.0

**New**
- **Coding agents by voice.** "Have Codex fix the login bug in my portfolio." Eevee shows the project and the task, and starts after your yes. It works with Codex, Antigravity, OpenCode and GitHub Copilot, with the sign-in they already have on your Mac. They stay in that one project, can't commit, and can't read private places such as your SSH keys. Codex runs commands without internet, and the others wait for you to press **Allow**. At the end you hear what changed.

**Fixed**
- Full screen works when Eevee's window is over another app that is in full screen. It now gets a space of its own, where it used to stretch over the other app.

## 0.29.0

**New**
- **Write by speaking, in any app.** Hold ⌃⌥W, talk, and let go: the words are typed where your cursor is. Your Mac does the listening, so it's free and the sound stays there. Your clipboard is put back.
- **A voice without a key.** Choose **This Mac** under **Settings > Models and keys** and Eevee hears and speaks with what macOS has built in. An iPhone with iOS 26 does the same when it's on its own.
- **"Tell me when Priya emails."** Eevee watches for an email, a message, a change on a web page or an event, and tells you. Watching costs nothing, because no AI is asked.
- **Texts.** With your permission, Eevee reads iMessage and SMS and sends replies after your yes. It's off until you turn it on under **Settings > Accounts**.
- **Home Assistant.** Lights and switches by voice. Locks, doors, alarms and scenes always ask first.
- **Backup.** One file, locked with a password you choose, with your chats, memories, routines and settings. Use it to move to a new Mac.
- **Text size.** ⌘+ and ⌘- change it in the chat. ⌘1 to ⌘5 go to the pages.

**Put right**
- An answer that failed says why and has **Try again**.
- If the keys on your Cloudflare can't be reached, Eevee opens anyway and shows your chats.
- If the microphone is turned off or broken, Eevee says so instead of silently not hearing you.
- A phone you remove loses its access even if Cloudflare didn't answer at first. Eevee keeps trying and tells you until it's done.
- The result of a job goes to the chat that asked for it.
- Chats older than the newest 200 are in the list again, on both devices, and a search finds them.
- What you delete also leaves the search index and the daily copy.
- A plan too small for Eevee, such as Groq's free one, is named as the reason.
- Messages you send from the iPhone on a bad connection wait, arrive once, and say if they didn't. It also says whether your internet, your relay or your Mac is the problem.
- Dictation in the iPhone's message box makes fewer mistakes.
- Icons in settings are plain, without coloured boxes.

## 0.28.0

Eevee was compared with leading open source projects, and what it did worse was put right.

**Talking**
- A finished sentence is answered at once. Many used to wait almost two seconds.
- If the connection drops for a moment, what you said meanwhile isn't lost.
- If your voice service fails, the answer is still shown and kept, and the system's own voice reads it.
- Saying its name about someone, as in "I had dinner with Evie", no longer wakes it.
- The microphone comes back by itself after headphones are plugged in or out.
- On the iPhone without the Mac, "stop" stops, answers begin sooner, a noisy room no longer leaves you without one, and a short loss of connection no longer ends the talk.

**Safer**
- On a keyboard that isn't QWERTY, Eevee presses the key it asked about.
- A card for a command says when there is more than it shows, and refuses characters that can't be seen.
- A yes given long after a card appeared doesn't count, and cards don't wait for ever.
- Background work only opens addresses that you gave or a search found. That now holds for jobs the iPhone starts without the Mac, too.
- More kinds of key are recognised and taken out before text goes to your AI.

**Nothing lost**
- Chats and memories are copied once a day. If the file is ever damaged, Eevee goes back to the copy.
- What you asked it to remember is never pushed out by newer things.
- Long work that runs out of steps hands over what it has.
- A job on Cloudflare no longer stands still or gives up too early.

**Cloud agents**
- They run on OpenRouter, OpenAI, Gemini or Groq too, not only on Claude. Choose in **Settings > iPhone > Cloud agents**.
- Helpers save every step, so a restart doesn't repeat what was paid for.

**On the Mac**
- Choose your own keys in **Settings > Shortcuts**.
- Waiting for its name no longer keeps your Mac awake once the screen is off.
- Long chats open faster, and earlier messages come as you scroll up.
- A crash report can be shown from **Settings > About**.

**On the iPhone**
- Starting to talk or dictate no longer freezes the screen for a moment.
- A connection that died without saying so is noticed and opened again.

**Look and words**
- Light, Dark or System for the Mac app, in **Settings > Appearance**.
- Settings are in groups, with the names other apps use: Models and keys, Connectors, Usage.
- On the iPhone, an email to approve says which line is the address, the subject and the message.
- Large text fits on the iPhone. Words no longer break in the middle.
- One size for buttons and fields, one look for what is selected, and icons that say what they mean.
- On Home, a holiday in two calendars is listed once, and nothing overlaps in a small window.

**Inside**
- Python 3.13.18, in place of one from April 2025.
- All licences come with both apps.

An email can carry 10 MB of files now. 18 MB was more than the relay could hold.

## 0.27.0

- Routines on the iPhone while the Mac is off: see, add, change, run and remove them. Both devices share one list, locked on your own Cloudflare.
- At its time the iPhone reminds you, and the routine runs when you open Eevee.
- After some days away, a routine that is still useful runs once at its newest time.
- A new README, a page with everything Eevee can do, and redrawn architecture diagrams.
