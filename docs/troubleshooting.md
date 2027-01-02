# Troubleshooting

For an Android phone, see also [On your Android phone](android.md#if-something-doesnt-work). For a PC, see [On your Windows PC](windows.md).

The log is at `~/Library/Logs/Eevee.log`, and on a PC in `%LOCALAPPDATA%\Eevee\Logs`. Read it before sharing it: it can contain what you said.

**Setup stops before it builds.** It lists what your Mac still needs. Fix those, then run `./scripts/setup.sh` again. It's safe to run as often as you like. If the iPhone app doesn't build because iOS isn't installed in Xcode, get it in **Xcode > Settings > Components**.

**macOS won't open the app I downloaded.** This build isn't notarised by Apple. After the first warning, go to **System Settings > Privacy & Security** and choose **Open Anyway**.

**It doesn't wake when I say its name.** Check the menu bar icon. If it's crossed out, Eevee isn't listening: turn on **Settings > General > Wake when I say "Eevee"**, and allow the microphone and speech recognition in System Settings. **Settings > This Mac** shows what is allowed. <kbd>⌃</kbd><kbd>⌥</kbd><kbd>E</kbd> always works.

**It doesn't wake while the screen is off.** Waiting for its name would keep your Mac from sleeping, so Eevee stops when the screen goes off and starts again when it's back. It goes on listening if the Mac is kept awake for your iPhone or with the lid closed.

**It suddenly speaks in another voice.** Your voice service couldn't be reached or refused the key, so Eevee used the one that comes with macOS or iOS. Look in **Settings > Models and keys**.

**Eevee says its memory was damaged.** The file with your chats and memories couldn't be read, for example after the disk was full. Eevee went back to the newest copy, at most a day old. The damaged file is in `~/Library/Application Support/Eevee/damaged`.

**Another app already uses the keys.** Choose others in **Settings > Shortcuts**.

**The menu bar icon is crossed out while I'm in another app.** That app is using the microphone, so Eevee has let go of it. Click the icon to see which one. If an app keeps it all day, such as a noise remover, turn off **Settings > General > Leave the microphone to other apps**.

**A key is right, but Eevee says it has no credit.** API keys are paid for separately from any subscription you have, such as ChatGPT Plus or Claude Pro. Choose **Add credit**, then **Check again**.

**Cloudflare's token isn't accepted.** Make it with **Create a token**, or **Get a token** in Settings, which fills in what it may do, and copy the whole of it. The Global API Key doesn't work, and Eevee refuses it because it can do anything on your account. If the relay "doesn't answer yet", wait a few minutes and choose **Try again**: a new address takes a while to spread.

**It looks up and goes back to sleep.** It heard a "hey" or something like its name, and then wasn't called. If you did call it, say "Eevee" by itself, or leave a tiny gap after "hey".

**It doesn't hear its own name.** Say it as "ee-vee", with a short pause before what you want. It listens for "Evie", which sounds the same and which speech recognisers know better. The shortcut in **Settings > Shortcuts** always works.

**It gets a name wrong.** Eevee expects the names of people you message, music you play and your folders, so it helps to say what you want first: "play", then the song. Say "no, it's Nachos, not matches", or point at your message and choose the pencil to fix it. You can also add names in **Settings > Voice > Names and words**, and choose your accent there. Folder names are read when Eevee opens, so reopen it after adding one.

**It asks for my keychain password after an update.** Eevee's app ID changed with its name, so macOS checks before it hands over the keys saved under the old one. Choose **Allow**. It asks once for each key.

**"Terminal isn't turned on for this phone", or Files isn't.** On the Mac, open **Settings > Phone** and turn it on for that phone. It asks for Touch ID or your password.

**The Mac slept although it should stay awake with the lid closed.** On battery that stops at 20%, and at any time when the Mac gets too hot. It goes on once the Mac is plugged in or has cooled. Eevee has to be running: when it quits, the Mac sleeps as usual again.

**The iPhone keeps losing the Mac.** The Mac has gone to sleep. In Eevee on the Mac, open **Settings > Phone** and set **Keep this Mac awake**. If the lid is closed, turn on **Stay awake with the lid closed** too. For research while the Mac sleeps, turn on **Research in the cloud** there.

**A routine didn't run while the Mac was off.** The iPhone reminds you at its time and runs it when you open Eevee. In Eevee on the Mac, turn on **Settings > Phone > Accounts** and **Works without this Mac** for that phone. If no notification comes, open **Routines** on the iPhone once and allow them, or turn them on for Eevee in the iPhone's Settings. A routine that needs WhatsApp, files or music waits for the Mac.

**The iPhone doesn't answer to "Eevee".** Eevee has to be open on the screen, unless you chose **Always**. It needs iOS 26 and the microphone, and your Mac has to be awake unless this iPhone works without it. Look under **Settings > Answer to "Eevee"** on the phone. The start page says when it's ready to hear its name, and why if it can't. A phone call or another app that records stops it until you open Eevee again.

**The speaker clicks or crackles.** Eevee keeps a little sound in hand, so a busy Mac or a slow network rarely shows. If it still happens while nothing is speaking, look for an iPhone simulator in Xcode: a running one is known to make the Mac's speaker crackle.

**It stops itself while speaking.** It may be hearing its own voice. Try headphones or a lower volume.

**"Spotify needs a client ID first."** Follow [the Spotify steps](getting-started.md#spotify).

**"Spotify is asleep on this iPhone."** iOS lets no app start Spotify in the background. Open Spotify once, and songs start from Eevee until iOS puts it to sleep again. Or choose **Music > Play on > On your Mac**.

**The iPhone says an account needs signing in again.** Do that on the Mac: Spotify in **Settings > Models and keys**, services in **Settings > Connectors**. The iPhone has it a few seconds later. If it says it can't open your accounts any more, open Eevee on the Mac once while the phone is connected.

**Spotify sign-in fails.** It waits five minutes for you to finish in the browser, then you have to choose **Connect** again. Another app may also be using port 8765. The redirect URI must be exactly `http://127.0.0.1:8765/callback`.

**It can't see my screen.** Allow Eevee under **System Settings > Privacy & Security > Screen Recording**, then reopen it.

**Screen says "Turn on" though I allowed it.** macOS tells an app only when it next opens. Choose **Reopen Eevee** in **Settings > This Mac**.

**The notch covers something in my menu bar.** It's only wide while Eevee is awake, a timer runs or music plays. In **Settings > General**, turn off **Show music**, or choose **Floating**.

**I hid the Dock icon and can't find the window.** Click Eevee in the menu bar, or open Eevee again from Applications or Spotlight. Without a Dock icon it isn't in the ⌘Tab list.

**It stopped in the middle of using an app.** Moving the mouse, clicking, scrolling or pressing a key hands the app back to you. Ask again, and leave the mouse alone until it's done.

**It says it needs Accessibility.** Turn it on in **Settings > This Mac**, then ask again.

**My iPhone says my Mac is asleep or offline.** The Mac has to be on, awake and online with Eevee open. With the lid closed most Macs sleep. In **System Settings > Battery > Options** you can stop it sleeping while it's plugged in.

**A cloud agent says your AI refused the key.** The key was cancelled or changed. Put a working one in **Settings > Models and keys**, then turn **Research in the cloud** off and on again in **Settings > Phone**.

**Files or Terminal isn't on my iPhone.** Turn it on for that phone on the Mac, in **Settings > Phone**. If a folder says macOS is keeping Eevee out, turn Eevee on in **System Settings > Privacy & Security > Full Disk Access**. A film that won't play is probably not MP4 or MOV: share it to an app that plays it.

**A file didn't arrive on my iPhone.** **Files** has to be on for that phone, in **Settings > Phone** on the Mac, and Eevee has to be open on the phone. iOS stops the copy soon after you leave the app, and it goes on when you come back. A folder can't be copied: name the files in it, or zip it first.

**Eevee won't open an app on my iPhone.** Eevee has to be the app on the screen, because iOS lets only that one open another. Some apps have no address Eevee knows. Make a shortcut that opens the app, then say "run" and its name.

**The conversation left my Mac.** You talked or typed on your iPhone, so it went on there. Say "Eevee" to the Mac when that one is over.

**My iPhone says it was removed.** Its pairing isn't on the Mac any more. Choose **Scan a new code** on the phone and **Settings > Phone > Add phone** on the Mac.

**Eevee won't open on my iPhone after a week.** With a free Apple account Apple lets an app run for seven days. Renew it in the tool you installed it with, or run `./scripts/phone.sh` again. The pairing stays.

**WhatsApp finds nobody, or only some chats.** Your phone sends recent chats over in the first few minutes after connecting. Keep WhatsApp open on it, then ask again.

**Instagram asked for a break.** Instagram may ask on your phone whether a sign-in was you, so open it there and answer. Eevee leaves the account alone for six hours. If it happens again, disconnect it.

**It doesn't tell me about a message.** It leaves out groups unless you include them, muted and archived chats, and anything older than two minutes. While your Mac is locked or you're talking to Eevee it waits. While another app uses the microphone it shows the message and says nothing.

**It says today's free requests are used up.** OpenRouter allows 50 requests a day to its free models, all of them together, and 1,000 once you've bought $10 of credit there. One question can take several. Pick another model in the message box, or wait for the next day. [Their limits](https://openrouter.ai/docs/api-reference/limits).

**It says the AI can't search the web, see pictures or use an app.** Not every AI can. Add a second one that can, and Eevee uses it for that. Claude does all of it. OpenRouter, OpenAI, a ChatGPT plan and Gemini do everything except using apps. Change it under **Settings > Models and keys > Default model**.

**The iPhone says "Mac asleep" and not "On its own".** Turn on **Works without this Mac** in **Settings > Phone** on the Mac, while the phone is connected. The phone needs a passcode, and an AI that isn't a ChatGPT plan or an address at home.

**Google says Gmail or Calendar isn't turned on.** Choose **Turn them on** in **Settings > Accounts > Google**, and pick the project you made for Eevee at the top of Google's page. It can take a few minutes.

**Eevee says your relay needs an update.** The relay on your Cloudflare is older than the app. Eevee updates it by itself with the Cloudflare token you gave it, when nothing is going on. If it has none, open **Settings > Accounts**, and under Google paste one and choose **Update it**. Your iPhone and Google stay connected.

**Google shows `client_user_mismatch`.** You signed in with another Google account than the one that made the connection. Use the same one.

**Signing in with OpenRouter or ChatGPT doesn't finish.** The browser has to come back to your own Mac, at `127.0.0.1`. A VPN or a strict browser extension can stop that. With OpenRouter you can paste a key instead.

**The Claude bill is higher than I'd like.** Talking and messages use Claude Haiku 5.5, the cheapest. Background jobs, and working in apps and on websites, use Claude Sonnet 5.6, at 20 times the price, so they make up most of a bill. Asking for the "best" or "most careful" job uses Claude Opus 5.6, at twice that again. Each web search is one cent on top. **Settings > Usage** shows where it went. You can set a monthly limit in the Claude Console.

**Usage doesn't match my bill.** It's an estimate at the public prices, counted from when you installed 0.8.0. It leaves out taxes, credits, discounts and anything else that uses the same keys.

**It takes its own voice for mine.** Eevee compares what it hears with what it's saying, and lets its own words go, also when they're misheard. While it speaks, one unclear word doesn't interrupt it. Say "stop", "wait" or its name, or a few words. A very loud speaker close to the microphone makes it harder, so turn it down a little or use headphones.

**"Your keys are on your Cloudflare, and it couldn't be reached."** Eevee needs the internet when it opens. It tries again by itself. If that account is gone, choose **Settings > Models and keys > Paste them again on this Mac** (**on this PC** on Windows).

**It answers before I've finished.** A sentence that sounds finished is answered at once. When it doesn't, Eevee waits about two seconds for the rest.

**It closed or restarted by itself.** The log at `~/Library/Logs/Eevee.previous.log` ends with what asked it to quit.

**It stops partway through something.** Talking doesn't stop it checking or writing, but it does stop an action like playing a song, in case you were cut short. Saying "stop", "cancel" or "never mind" ends all of it, and so does closing Eevee. While it's clicking in an app, moving the mouse, Esc or "stop" ends it, so leave the mouse alone.

**With Ollama it's confused, or says it can't do things.** Ollama gives a model a context length of 4k on most Macs and drops the rest without saying so. Raise **Context length** in Ollama's settings to 32k or more, and choose a model that fits your memory at that size. **Settings > Models and keys** tells you when it's too small.

**It can't unsend a message.** It takes back only messages you sent yourself. On WhatsApp they must be from the last two days, on Instagram among the chat's latest 15. The other person may already have read it, or seen it in a notification.

**WhatsApp signed Eevee out.** It was removed under **Linked devices** on your phone, or WhatsApp ended it. Connect again in **Settings > Accounts**.

**It points a little off.** Turn on Accessibility for Eevee under **Settings > This Mac**, so it can ask macOS where the button is. Some apps, such as games and drawing canvases, don't tell macOS about their buttons.

**A lesson doesn't move on.** Press **Next**, or say "next". A lesson ends by itself after three minutes without a click.

**macOS keeps asking for the same permissions after each build.** Without an Apple Development certificate, each build is signed as a new app. Add a free Apple ID in Xcode under **Settings > Accounts**, then build again.

**Today is empty, but I have events.** Turn on **Calendar** in **Settings > This Mac**. Only today's events and the reminders due today are shown.

**It stopped working after I moved the folder.** Run `./scripts/install.sh` again.
