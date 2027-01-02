# What Eevee can do

Say it or type it, on the Mac or the iPhone. You don't need these exact words.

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
| "Read my last text from Dad" | Reads it to you, once you turn on Messages in **Settings > Accounts** |
| "Text Dad that I landed" | Writes it and waits for your yes, then sends it as iMessage or SMS |
| "Tell me when Priya emails", "Tell me when this page changes" | Watches for it and tells you, once or every time. It's listed under **Routines** |
| "Turn off the bedroom lights" | Does it through your own Home Assistant. Locks and doors ask first |
| Hold <kbd>⌃</kbd><kbd>⌥</kbd><kbd>W</kbd> in any app and speak | Types what you say where your cursor is |
| "What's on my calendar tomorrow?" | Shows your day |
| "Set a ten minute timer" | Sets it |
| "Compare these two phones" | Puts a table, a chart and the facts that matter in the chat, and says which it would take |
| "Show me a red panda", "Show me the trailer" | Pictures and videos in the chat. Tap one to see it large or play it |
| "Make me a tip calculator" | Builds a small thing you can play with, right in the chat |
| "Research three laptops and write it up" | Works in the background and leaves you a document |
| "Compare them with three agents" | Sends out up to four helpers at once, each on its own part, and puts their reports together |
| "Have Codex fix the login bug in my portfolio" | Shows the project and the task, and starts after your yes. It works with Codex, Antigravity, OpenCode and GitHub Copilot, if they're on your Mac and signed in |
| "Now have it add tests" | Goes on with the same agent, which still knows what it did |
| "Send the trip photos to my phone" | Finds them and copies them to your iPhone |
| "Text Nachos that I'm outside", on your iPhone | Gets the message ready in Messages, and you press Send |
| Any of these, from your iPhone | Does it on your Mac, and shows the answer and whatever needs a yes on your phone |
| "Find the best trains to Goa, in the cloud" | An agent on your own Cloudflare account does it, even while your Mac sleeps, and the result is in your files when it wakes. You turn this on yourself |
| "How much have I spent on you?" | Tells you, by model and by kind of work. **Settings > Usage** has the chart |
| "Every Friday at 5, sum up my week" | Makes a routine, which you see and change under **Routines**. It runs only the ones you add |
| "Find the cheapest desk lamp on Amazon" | Looks through the site in a browser window of its own. It asks before it sends or buys, and you do any signing in |
| "Add this to my Notion" | Uses a service you connected. Notion, Todoist, Linear, LinkedIn and anything else with an MCP server work |
| "Learn this as a skill" | Keeps your way of doing something, and follows it next time |
| "Check my home server" | Proposes an SSH command and runs it when you agree |

## Good to know

- **It asks before anything that matters.** Emails and commands wait on a card for your approval. The model has no tool that can approve them.
- **Coding agents stay in one project.** They change files there and nowhere else on your Mac, and never commit. Codex runs commands without internet, except on a PC. The others show you a command that could change something, and run it when you press **Allow**. You can stop one at any time, and at the end Eevee lists the files that changed, except ones that Git ignores.
- **It remembers.** Facts about you, past chats and the files you give it are searched on your Mac. A fact that changes is corrected, not kept twice, and **Settings > Memory** shows the chat each one came from.
- **Long conversations.** By voice, a chat carries on through the day without starting over. Opening the app starts a new one, and the old ones are a click away. When it gets long, Eevee keeps notes of what you decided and what's still open.
- **It gets names right.** It expects the people you message, the music you play and your folders. Correct one it misheard, by voice or by editing your message, and it's written right from then on.
- **The Mac's screen from your iPhone.** "Show that on my Mac", "open the Trip folder on my Mac", "close it".
- **Your chats on both.** Go on with a chat on your phone while the Mac is off. They're kept locked on your own Cloudflare, where nobody can read them.
- **You choose what it thinks with, and can use several at once.** Claude, OpenRouter, OpenAI, Gemini, NVIDIA, Groq, OpenCode, your ChatGPT plan, or Ollama on your own Mac. Switch models in the middle of a chat, from the message box. The list shows each one's context, price where it's known, and how full the chat is. It speaks with Deepgram or ElevenLabs.
- **It shows what it costs.** Every call is counted on your Mac, and a finished job tells you its price.
- **It can hear and speak without a key.** Choose **This Mac** as the voice and macOS does both, free and on your Mac.
- **It can move.** **Settings > Memory > Backup** puts your chats, memories, routines and settings in one locked file, which a new Mac can open. Your keys and sign-ins aren't in it.
- **Type or talk.** Type, and the answer is written, with the microphone and the voice left alone. Press the voice button or say "Eevee", and it's a conversation out loud. Both are the same chat, and any answer can be read aloud.
- **Talk over it.** It stops speaking, and carries on looking things up. Say "stop" to end everything.
- **Chats carry on.** Open an old one, in the window or over the screen, and go on where you stopped. Rename, pin and search them.
- **Files open the Mac's way.** Quick Look for anything, and a filmstrip through a folder's pictures.
- **Your phone works without the Mac too,** iPhone or Android, if you let it. While the Mac sleeps, Eevee answers from the phone itself, with your own keys and any of your models.
- **Spotify, websites and your connected services too.** Your phone uses a browser in the cloud and works in Notion or Todoist while the Mac is off, and an iPhone plays songs too, with the sign-ins you made on the Mac. It asks before it changes anything.
- **Your routines on both.** With the Mac off, your phone runs what's due when you open Eevee. An iPhone also reminds you at the time.
- **Your keys can live on your own Cloudflare.** They're locked on your Mac first, so Cloudflare can't read them, and your iPhone can use them while the Mac is off.
- **Watch it on the web.** When Eevee uses a website you see the page live in the chat, on the Mac and the iPhone. It browses on your Mac, or in the cloud with your own [Browserbase](https://www.browserbase.com) key.
- **It answers when you call.** Say "Eevee" from across the room and it says "Yeah, boss?", and tells you in a few words when something is done. You choose what it calls you, or turn it off.
- **It stays awake when you shut the Mac,** if you want it to, so music, downloads and your iPhone go on. One switch in the menu bar, no password.
- **It leaves your microphone alone.** The moment another app uses it, Eevee stops listening, and it's back when that's done.
- **Its eyes listen too.** They react to your voice and to what you say.

## In the notch

On a Mac with a notch, Eevee lives behind the camera. While you talk, its face and your voice show on either side and its words appear underneath. Point at the notch for the player, your day and quick buttons, or drop files and pictures on it to ask about them. On other displays it floats, and you can have it float everywhere.

<img src="notch.webp" width="100%" alt="Eevee in the notch: speaking, with its words below the camera, and opened, with the current song and four buttons" />

## On your screen

Eevee points and draws right on top of the app you're using, and your clicks go straight through. Press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>D</kbd> to circle something yourself, then ask about it.

<img src="draw.webp" width="100%" alt="Eevee's marks over a made-up drawing app: a box round the tools, a circle round the layers, a number, an arrow and an underline" />

## In its own window

Eevee can show as well as tell: pictures, videos, charts, tables, maps, steps, code, buttons for what you may want next, and small interactive things it makes on the spot. They stay in the chat, on the Mac and the iPhone.

<img src="shown.webp" width="100%" alt="On the Mac, two phones compared with key facts, a table, a bar chart and three buttons. On the iPhone, a tip calculator with a slider" />

Open the window and Eevee moves into the chat. It comes forward while you talk and sits beside its reply while you type. Switch to another app in the middle of a sentence and it comes along.

<img src="chat.webp" width="100%" alt="A question about the weather, what the search found with its sources, and the answer" />

<table>
<tr>
<td width="50%"><img src="home.webp" alt="Home: mail, today, the current song, recent folders and recent chats" /></td>
<td width="50%"><img src="music.webp" alt="Music: playlists as a wall of covers, with the player along the bottom" /></td>
</tr>
<tr>
<td align="center">Home</td>
<td align="center">Music</td>
</tr>
</table>

## Make it yours

Four shapes, six colours and six voices are in Settings, along with what it remembers about you and what macOS lets it do. The character is drawn live in a Metal shader, with a different act for each state.

<img src="settings.webp" width="100%" alt="Appearance in Eevee's settings: a live preview of each act, the theme, four shapes and six colours" />

**Settings > Usage** shows what you've paid those companies, on which days, on which model and for what.

<img src="spending.webp" width="100%" alt="Usage in Eevee's settings, with made-up figures: the total, a bar for each day, and what each model costs" />
