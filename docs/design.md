# Design

How Eevee looks and behaves, in both apps, so that a new page fits with the others. The choices follow what [Carbon](https://carbondesignsystem.com), [Primer](https://primer.style), [Polaris](https://polaris-react.shopify.com) and Apple's guidelines agree on. Names of pages and sizes were compared with [LibreChat](https://github.com/LibreChat-AI/LibreChat), [Open WebUI](https://github.com/open-webui/open-webui), [LobeHub](https://github.com/lobehub/lobe-chat), [Jan](https://github.com/janhq/jan) and [shadcn/ui](https://github.com/shadcn-ui/ui).

## The look

- The colours come from [Radix Colors](https://www.radix-ui.com/colors): its mauve greys, which are made to go with purple, and one violet. Every pair is at least 4.5 to 1.
- Lavender marks what matters: the main button, switches that are on, what is selected, and what is connected. It always comes with a word, a tick or a shape, so it never carries the meaning alone.
- Music wears the colour of its cover, adjusted until it can be read (`Tune.swift`). A grey cover keeps Eevee's own.
- Red is only for deleting and for errors.
- Text is set in Geist. A page has one large title, sections have a medium one, and explanations are smaller and grey.
- Icons are from [Lucide](https://lucide.dev), with lines 1.75 thick on its 24-point grid, which matches the weight of the text beside them. They stand on their own, never in a tinted box: a box behind every icon is what made the settings look generated. In a row they're 20 points and grey. A selected one is lightly filled. Play, pause, stop and skip are solid. Companies have their own logo, in one ink colour.
- The character's eyes are the only scribbles.

## Colours

| Name | For | Light | Dark |
| --- | --- | --- | --- |
| `page` | The window or screen | `#FEFDFF` | `#121116` |
| `panel` | Cards | `#F6F4F8` | `#1E1C21` |
| `ink` | Text | `#211F26` | `#EEEEF0` |
| `quiet` | Explanations | `#65636D` | `#B5B2BC` |
| `marker` | The main button, switches, selected icons | `#6E4FC6` | `#CDB4F2` |
| `onMarker` | Text and icons on `marker` | `#FFFFFF` | `#1A1326` |
| `soft` | Behind what is selected, and your own messages | `marker` at 15% | `marker` at 15% |

Never put `marker` on a large area, and never put `ink` on `marker`.

## Which element for what

| When | Use |
| --- | --- |
| The one thing to do next | A filled button, `InkButton`. One in each card or page |
| Anything else you can do | A quiet button, `QuietButton` |
| A well-known action in a tight place | An icon button with a name for VoiceOver |
| On or off, at once | A switch. Its label says what it is, not its state |
| One of a few that fit side by side | `Segments`, the same in both apps |
| One of several | A round drop-down: `Choice` on the Mac, `PickRow` on the iPhone |
| Related settings | A card of rows: `Group_` on the Mac, `RowCard` on the iPhone |
| Something went well, or a small problem | A short notice. It goes by itself |
| Text that isn't right | A line under the box it is about |
| Something that can't be undone | A dialog. The title asks the question, the text says what is lost, and the button names the action |
| Sending, deleting or running for the user | An approval card in the chat, with everything it is about to do |
| Numbers, a comparison, steps or places in an answer | A block in the chat (`Shown.swift`). Up to five series in a chart, six parts in a pie |
| What no block can show | An interactive card. It uses the same colours and type, without a frame of its own |
| A task of its own | A sheet on the iPhone, a page on the Mac |

A dialog never opens by itself to report something, and never has only **OK**.

## Names

People know these words from other apps, so Eevee uses them too.

| Say | Not |
| --- | --- |
| Usage | Spending |
| Connectors | Tools, plug-ins |
| AI provider, voice provider | Thinks with, speaks with |
| Default model, background tasks | New chats, longer work |
| Theme: System, Light, Dark | Appearance: Automatic |
| Connected | Works, saved |
| Edit, delete | Change, remove (for what the user made) |
| Import, view | Add a file, look |
| Repeat, custom, results | How often, chosen days, what it found |

## Words

A label is enough. Text under it is the exception, as in [Apple's guidelines](https://developer.apple.com/design/human-interface-guidelines/writing), and it has to say one of these:

- What it costs or risks: a key that leaves the Mac, an account that could be banned, a battery that empties sooner.
- What has to be done first.
- What the label can't say and nobody would guess.

One short sentence, never two that say the same. No introduction under a page's title, no text that says what a button does, and nothing about how Eevee works inside.

## Spacing

| | Mac | iPhone |
| --- | --- | --- |
| Smallest row | 56 | 58 |
| Inside a card, left and right | 15 | 16 |
| Between cards | 24 | 28 |
| Corner of a card | 16 | 24 |
| Smallest thing to press | 26 | 44 |
| Buttons, fields and drop-downs | 34 | 50, and 40 for a round one |

Corners are 6, 10, 12, 16 or 24, and 18 for your own message. A search field is a capsule. Icons are 12, 14, 16, 18, 20 or 24. Text on the Mac is 12 or 13 for explanations, 14 for rows, 17 for a heading and 24 for a page's title.

What is selected is lavender at 15%, in every list, tab and segmented control. A main button that can't be pressed yet is grey with readable text, not a faded lavender.

On the iPhone, text follows the size chosen in iOS. At the largest sizes a row puts its value under its name.

Dividers start at the text and end where the content ends. They never touch the card's edge. Cards don't stretch to fill a window.

In the sidebar, a thin line separates the chats from Settings. No fade, box or shadow there.

On Windows the sizes, colours, type and icons are the Mac's (`windows/App/Look.cs`). Only the window's own buttons, menus and dialogs are Windows' own.

## Movement

Things move with the springs in `Motion.swift` and `ChatMotion.swift`. A new message rises into the chat. A chat that is opened again appears at its end, without moving. With Reduce Motion on, things fade.

On Android everything moves with the springs of Material 3 Expressive (`MaterialTheme.motionScheme`), through `ui/Motion.kt`: spatial springs for place and size, effects springs for colour and fading, never a fixed time. Whole pages use the same spring without the bounce, or the page behind would show at the edge. Pages are solid and slide over each other, and follow the finger on the way back. A photo grows out of its tile. What is counted per frame (`eased`) goes by time, so it's the same at 60 and 120 Hz.
