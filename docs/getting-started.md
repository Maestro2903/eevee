# Getting started

## Install

[Download the `.dmg`](https://github.com/Maestro2903/eevee/releases/latest), open it and drag Eevee into Applications. You need an Apple silicon Mac with macOS 26 or later. The first time, choose **Done** when macOS says it can't check the app, then **Open Anyway** in **System Settings > Privacy & Security**.

To build it yourself you also need Xcode 26 or later:

```bash
git clone https://github.com/Maestro2903/eevee.git
cd eevee
./scripts/setup.sh
```

That checks what your Mac needs, offers to install [uv](https://docs.astral.sh/uv/) if it isn't there, builds Eevee, puts it in Applications and opens it. `./scripts/setup.sh --check` only says what's missing. The app runs the project's `brain` folder in place, so if you move the project, run it again.

## Updating

- **Downloaded, 0.20.0 or later:** Eevee looks for a new version twice a day and installs it when you aren't using it. To choose the moment yourself, turn off **Install updates by itself** in **Settings > About**. It takes a new version only if it was signed with the same key as the one you have.
- **Downloaded before that:** quit Eevee, replace it in Applications with the [latest version](https://github.com/Maestro2903/eevee/releases/latest), and choose **Open Anyway** again. macOS may ask for its permissions again too, this once.
- **Built from source:** `git pull`, then `./scripts/setup.sh`.
- **On Windows and Android:** Eevee updates itself there too. [Windows](windows.md#updating), [Android](android.md#updating)
- **On an iPhone:** Apple doesn't let an app outside its store update itself. Install the new `.ipa` the way you installed the first.

Your chats, memories, settings and keys are kept outside the app, so they stay. If you used Eevee when it was called Evie, they move across the first time you open it, and you can delete the old app.

## The first time

Eevee opens with four short steps. You can go back, and if you close it halfway, it goes on where you were.

1. **Cloudflare.** A free account is enough. **Create a token** opens the right page with everything filled in. Copy the token and paste it. Eevee puts its own small part there, and from then on every key and sign-in is locked on your computer and kept on your account. Cloudflare can't read them, and your phone can use them while the computer is off.
2. **AI.** What Eevee thinks with. Paste a key, or sign in with OpenRouter or ChatGPT.
3. **Voice.** What hears you and speaks: Deepgram, ElevenLabs, or the computer's own voice, which is free and needs no key.
4. **Accounts.** Your phone, Google, Spotify, Notion and others. Leave out what you like. All of it is in Settings too.

What opens your keys, and the Cloudflare token itself, stay in the keychain of your Mac, or locked by Windows on a PC. If you lose the computer, or start again on another one, the keys on Cloudflare can't be opened. You then make new ones. Eevee needs the internet when it opens, to fetch them.

If you used Eevee before it asked for Cloudflare, it asks once. Your keys stay where they are until you've connected it, and then move by themselves.

## Keys

In **Settings > Models and keys** you can add as many companies to think with as you like, and use them side by side:

- **Default model** is the one a chat starts with. **Auto** talks with a quick one and uses a stronger one for longer work.
- **Background tasks** can have another model, from another company too: talk with a fast one, and have jobs done by a strong one.
- To switch in a chat, press the model's name in the message box. That holds for this chat. **Use for new chats too** makes it the default. **Effort**, under the list, is how long it thinks about typed answers. More takes longer and costs more. Talking stays quick.
- What the chat's AI can't do, such as searching the web or seeing pictures, goes to another one you've added that can. Using apps always goes to Claude.

| AI provider | How | Good to know |
| --- | --- | --- |
| [Claude](https://platform.claude.com/settings/keys) | Paste a key | Eevee was made for it. Only Claude can click and type in your apps |
| [OpenRouter](https://openrouter.ai) | Sign in, or paste a key | One account for Claude, GPT, Gemini and hundreds more, some of them free |
| ChatGPT plan | Sign in | Uses the plan you already pay for. New at OpenAI, so it may change. Not for the iPhone on its own |
| [OpenAI](https://platform.openai.com/api-keys), [Gemini](https://aistudio.google.com/apikey) | Paste a key | Paid by use. Gemini has a free tier |
| [NVIDIA](https://build.nvidia.com/settings/api-keys) | Paste a key | Open models, free to try. Can't search the web |
| [Groq](https://console.groq.com/keys) | Paste a key | Open models, very fast. Its free plan is too small for Eevee. Can't see pictures or your screen |
| [OpenCode](https://opencode.ai/console) | Paste a key | GPT, Claude, Gemini and open models on one bill. Can't search the web. A key for their Go plan doesn't work here |
| Your own address | Type it | Ollama, LM Studio, or anything that speaks OpenAI's format. Can't search the web. Plain `http` only on your Mac or your own network. In Ollama, set **Settings > Context length** to 32k or more: most Macs start at 4k, which is too little |

| Speaks with | |
| --- | --- |
| [Deepgram](https://console.deepgram.com) | New accounts come with free credit |
| [ElevenLabs](https://elevenlabs.io/app/settings/api-keys) | Any voice in your account. Choose it in **Settings > Voice** |
| This Mac, or This PC | Free, and needs no key. The sound stays on your computer |

**Get a key** opens the right page. Copy the key, paste it in the box and choose **Check**. Eevee uses it once, for a tiny fraction of a cent, to see that it really works, and says what's wrong if it doesn't. A key pasted in another's place goes where it belongs. Eevee picks good models by itself. Under **Default model** you can choose any other the company has.

A Claude Pro or Max plan can't be used. [Anthropic doesn't allow it](https://code.claude.com/docs/en/legal-and-compliance) in other apps, so Eevee needs an API key.

Your email and music are optional: a Gmail app password, or [Google](#google), and a Spotify Client ID.

You pay those companies directly. The demo (`./scripts/demo.sh`) needs no keys. [Privacy](privacy.md#what-stays) says how they're locked.

## Permissions

macOS asks for each of these when it's first needed. **Settings > This Mac** shows which ones are on. Screen takes effect after Eevee reopens, and there's a button for that.

| Permission | Why |
| --- | --- |
| Microphone, Speech Recognition | To hear its name on your Mac, then what you say |
| Files and folders | To find and open what you ask for. Full Disk Access is optional |
| Screen Recording | To look when you ask about your screen, and during a lesson. Reopen Eevee after allowing it |
| Accessibility | Optional. To click and type in an app for you, to change selected text, and to point at the exact button |
| Calendars, Reminders | To show today and add to it |
| Automation | To control Spotify, and other apps through commands you approve |

## Google

This gives Eevee your Gmail and calendar, on the Mac, and from your [iPhone](iphone.md) or [Android phone](android.md) while the Mac sleeps. It's kept on your Cloudflare, like your keys.

1. In **Settings > Accounts > Google**, choose **Connect**. If your relay is older than this feature, Eevee updates it first, and asks for a Cloudflare token if it has none. Paired iPhones stay paired.
2. Choose **Open Google's page**. Google calls this *Personal mode*: a connection that only your own account can use, with nothing for Google to review. Choose **Desktop app** and create it.
3. Choose **Turn them on**, pick the same project, and enable Gmail and Calendar.
4. Bring the Client ID and Client secret to Eevee: paste them, drop the file Google gave you, or choose it. Then **Sign in with Google**, and allow what it asks for: reading and sending email, and calendar events.
5. A phone you add can use it at once. For one you added before 0.33.0, turn on **Settings > Phone > Google**.

On the Mac, Eevee then shows Google Calendar together with the Mac's own, and puts new events in Google. A new event has **Undo**.

- **Change or delete an event:** ask Eevee, and it shows a card that waits for your yes. Or use the pencil and bin beside an event in its calendar card. Of an event that repeats, only the one you chose is touched. Calendars you only follow, such as holidays, can't be changed.
- **Guests:** Google emails them when you invite them, change the event or delete it.
- **Emails:** a draft is on a card until you send it. You can edit it, copy people in, and attach files with **Attach a file** or by dropping them on it. You can also ask: "attach my resume", "make it shorter", "copy in Asha". Eevee doesn't attach files from places that hold passwords or keys.

A work or school account may need its administrator to allow this. The app password below does the same for email on the Mac alone.

## Gmail with an app password

1. Turn on 2-Step Verification for your Google account.
2. Create an [app password](https://myaccount.google.com/apppasswords).
3. In Eevee, open **Mail** and enter your address and that password.

## Spotify

Playback uses the Spotify app on your Mac, which stays in the background. Searching needs a free Spotify developer app of your own:

1. Create an app in the [Spotify dashboard](https://developer.spotify.com/dashboard) with the redirect URI `http://127.0.0.1:8765/callback`.
2. Copy its Client ID. There is no secret to copy. In Eevee, choose **Settings > Models and keys > Spotify > Paste**.
3. Choose **Connect** beside it. Finish in the browser within five minutes.

## Routines

Open **Routines** in the sidebar, on the Mac or the iPhone, and describe one: "Every Friday at 5, sum up my week". Eevee fills in the form, and you check it before you save. You can also ask for one while you talk, or start from an idea.

- A routine runs once, on days you choose, each month, or every few hours. It runs on your Mac while that's awake. One that was missed runs once when it wakes, if that's still useful. With the Mac off, your [iPhone](iphone.md#your-routines) or [Android phone](android.md#while-your-mac-is-off) can do it.
- What it found stays under the routine, with what it cost. A dot marks what you haven't seen. **Say it out loud** reads it to you when you're at the Mac and not in a call.
- Anything that would send or change something still waits on a card.
- One that you haven't looked at 12 times in a row pauses by itself.

## Tools

**Settings > Connectors** connects other services through MCP, the common way for an AI to use them.

- Press **Add** beside Notion, Todoist, Linear, Jira and Confluence, Miro or Swiggy, and sign in on their page.
- LinkedIn is a project by other people that runs on your Mac and needs [uv](https://docs.astral.sh/uv). LinkedIn may restrict accounts that use tools like it.
- For any other, paste its address, its command, or the settings its page tells you to copy.

A tool that only reads runs at once. The others ask each time, unless you choose **Allowed** beside one. If the service changes that tool later, Eevee asks again.

## Skills

A skill is a way of doing something, written down: a name, when to use it, and the steps. Say "learn this as a skill", or write one in **Settings > Skills**. A folder with a `SKILL.md` works too, from your disk or a GitHub link. They're in `~/Eevee/Skills`.

## Eevee's browser

Ask for something on a website and Eevee does it in a window of its own. It has its own sign-ins, and never touches Chrome or Safari. When a page needs you to sign in, type a code or prove you're human, it hands you the window, and you press **Done**. Google doesn't allow signing in there.

The chat shows its window live while it works, with each step under it. Press it to open the real one. What it saw last stays in the chat until Eevee is restarted.

To have it browse in the cloud instead, choose **Browserbase** in **Settings > Connectors** and paste a key from [browserbase.com](https://www.browserbase.com/settings). Its free plan has one hour a month. Everything asks you first in the same way, and when it's your turn you do it in the live view.

Open it yourself from Search (<kbd>⌘</kbd><kbd>K</kbd>), and empty it in **Settings > Privacy**.

## Other computers

Set up SSH key sign-in to the machine first. Then add its name and address under **Settings > This Mac**. You approve every command Eevee wants to run there.

## Your phone

Eevee also has an app for iPhone and one for Android. They talk to your Mac from anywhere, with one token from a free Cloudflare account. [On your iPhone](iphone.md) and [On your Android phone](android.md) explain how.

## Teach it your style

Drop files on Eevee's window outside a chat, or put them in `~/Eevee/Files`. Two names are special:

- `How I write.md`: how you write. Eevee follows it in every email and document.
- `About me.md`: links and facts it can use, so drafts have no blanks.

Both are sent to your AI when you talk. **Settings > Memory** lists the files Eevee knows and the facts it has remembered.

## Talking to it

- To ask about a picture or file, press **+** in the box, drop it on the chat, or paste it. It reads pictures, PDF, Word, Excel, PowerPoint and text. Up to eight wait above the box until you send.
- Ask for a channel's videos by name: "the latest from NASA".
- Pictures, videos, charts and emails that float over the screen stay until you close them. The chat button on a card goes on with it in the chat, also in the middle of a video. The globe under a video opens it in a browser you choose, at the same place. Smaller news goes by itself.
- Type in the box for a written answer. The microphone and the voice stay out of it. Point at an answer to have it read aloud.
- For a conversation, say "Eevee", press the voice button in the box, or press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>E</kbd>.
- To shut your Mac and have it go on, for music, downloads or your iPhone, turn on **Awake with lid closed** in the menu bar, or in **Settings > This Mac**. The screen turns off. Don't put it in a bag like that, because it stays warm.
- When another app uses the microphone, Eevee stops listening at once and is back when that's done. The shortcut still works meanwhile. To have it listen all the same, turn off **Settings > General > Leave the microphone to other apps**.
- In its window, Eevee appears in the chat. Anywhere else it's in the notch, or floats over the screen on a display without one. It moves between them when you switch.
- To have it float on every display, choose **Settings > General > Position > Floating**. The notch can also open on a click instead of when you point at it.
- To hide the Dock icon or the menu bar icon, use **Settings > General**. One of the two always stays.
- To connect WhatsApp, choose **Settings > Accounts > WhatsApp > Connect** and scan the code with your phone. It isn't an official client, so read the warning first.
- To connect Instagram, choose **Settings > Accounts > Instagram > Connect**, read the same kind of warning, and sign in on Instagram's page. It finds people only among your 20 most recent chats, and can't read end-to-end encrypted ones.
- To hear new WhatsApp messages as they come, use **Settings > Accounts > New messages**. Turn on **Ask how to answer** to reply on the spot in a mood. Swearing is a separate switch, **Explicit replies**.
- To make replies sound like you, put a file called `How I text.md` among your files, with a few rules and things you've really written.
- To have it click and type for you, ask it to do something in an app, such as "fill in this form in Safari", and choose **Allow**. It needs **Accessibility** in **Settings > This Mac**. Move the mouse, press Esc or say "stop" to stop it.
- What it opened on screen goes away when an app opens. Pin a panel to keep it.
- To have several agents work on something, ask for them: "compare these three with three agents". Their card shows what each is doing. Up to three jobs run at once.
- To see what it costs, open **Settings > Usage** or ask "how much have I spent?".
- Talk over it to interrupt. It carries on looking things up or writing, until you say "stop".
- Open a past chat from the sidebar and type or talk to go on with it. Point at one for its menu: pin, rename or delete.
- Type during a conversation, and it still answers out loud. End it to go back to writing.
- Say "open chat" to type instead.
- Say "close that" or "clear the screen", or press Esc after clicking a panel.
- Say goodbye, or stay quiet for 15 seconds, and it goes back to sleep.

## Pointing, drawing and lessons

- **"Where do I…?"** has Eevee point at it. **"Explain this"** has it draw. The marks go when you click after a few seconds, or when you say "clear the screen".
- **"Teach me to…"** starts a lesson. Do the step, or press **Next**, and Eevee looks again and shows the one after. Press the cross or say "stop" to end it.
- **To know it's listening** without looking, say "Eevee" and wait: it answers "Yeah, boss?". Or say it all at once, "Eevee, open my portfolio", and it tells you when that's done. What it calls you, and whether it answers out loud at all, is in **Settings > Voice**. An iPhone does the same as your Mac.
- **To show Eevee something,** press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>D</kbd> or say "let me show you", circle it, then ask. Press Esc to cancel.
- **To change or explain text,** select it in any app and press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd>. Pick what to do or type it. Nothing in the app changes until you choose **Replace**. It needs **Accessibility**, which is in **Settings > This Mac**.

Eevee reads the screen from a picture, so it can be a little off on very small buttons. Allowing Accessibility helps.

## Shortcuts

| Keys | What they do |
| --- | --- |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>E</kbd> | Talk or stop, from anywhere |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>D</kbd> | Circle something to ask about, from anywhere |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> | Change or explain the selected text, from anywhere |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>W</kbd> | Write what you say, in any app |
| <kbd>⌘</kbd><kbd>K</kbd> | Search chats and files, or jump to any page |
| <kbd>⌘</kbd><kbd>N</kbd> | New chat |
| <kbd>⌘</kbd><kbd>.</kbd> | Stop what Eevee is doing |
| <kbd>⌘</kbd><kbd>1</kbd> to <kbd>5</kbd> | Home, Mail, Music, Files, Routines |
| <kbd>⌃</kbd><kbd>⌘</kbd><kbd>S</kbd> | Show or hide the sidebar |
| Arrow keys | Move through files, pictures and emails, with Quick Look open or not |
| <kbd>Space</kbd> | Quick Look at the chosen file |

The full list is in **Settings > Shortcuts**. The ones that work from anywhere can be changed there: press one, then the keys you want.

## Remove Eevee

1. Your keys are on your Cloudflare and go with the relay. Make sure you can get new ones.
2. Disconnect the accounts you connected, in **Settings > Accounts**, and [take away the relay](iphone.md#take-it-away) if you have one.
3. Quit Eevee and put it in the Bin.
4. Its data is in `~/Library/Application Support/Eevee` and its log in `~/Library/Logs`. `~/Eevee` holds your files and what Eevee wrote for you, so look there before you delete it.
5. What's left of its keys is in Keychain Access, under **com.eevee.app**.
