# Adding a tool

A tool is one async function in `brain/eevee_brain/tools.py`. Its docstring is what Claude reads to decide when to use it, so write it for a person who has never seen the code.

```python
async def roll_dice(params: FunctionCallParams, sides: int = 6):
    """Roll one die, when the user asks for a random roll.

    Args:
        sides: How many sides the die has.
    """
    await params.result_callback({"rolled": random.randint(1, sides)})
```

Define it beside the others and add it to one of the three lists at the end of `build_tools`:

| List | For | If the user talks over it |
| --- | --- | --- |
| `looking` | Reading and searching | It carries on, and Eevee tells the result afterwards |
| `writing` | Drafts that wait for a yes | It carries on, unless the user asks for it again |
| `acting` | Anything that happens at once | It's dropped, as the request may have been cut short |

## Speak or stay quiet

The result goes back to Claude, which says something about it. If the user can already see what happened, pass `properties=unsaid()` and Eevee stays silent:

```python
await params.result_callback({"done": True}, properties=unsaid())
```

On the iPhone nobody can see the Mac's screen, so there `quiet()` lets Eevee say what happened. Don't pass `QUIET` itself.

## On the iPhone

Every tool works from the iPhone too, unless you say otherwise in `voice.py`: put its name in `ON_THE_MAC` if it needs the Mac's screen, or in `IN_THE_HAND` if it needs the phone. `from_phone.get()` is the phone that asked, and empty on the Mac. To have the phone do something and answer, use `hub.ask_phone(...)`, as `use_iphone` does.

## Show something

If a table, chart, list or map will do, there's nothing to add: Eevee has `show_in_chat`. For a card of its own:

Send a card with `hub.card(...)`, and draw it in `app/Sources/Eevee/Cards.swift`, `phone/Eevee/CardView.swift` for the iPhone, `windows/App/CardView.cs` for Windows, and the Android app's `Card.kt` and `Cards.kt`. Look at how `web_search` does it.

## Ask first

Anything that sends, deletes, buys, or runs a command must go through `Approvals`. Propose it with the exact text the user will see, and do the work in the function you hand over. `draft_email` is the example to follow. Never add a tool that approves.

## Count what it costs

If your tool calls the AI, use `kit.claude`, which works with whichever one the user chose, and wrap the call, so it shows up under the right heading in **Settings > Usage**:

```python
with paying_for("Your screen"):
    reply = await kit.claude.messages.create(...)
```

A new heading goes in `WORK` in `spending.py`.

## Test it

Add a line to `brain/tests/standins.py` that makes the stand-in Claude call your tool, then a test in `test_brain.py`, or `test_link.py` for the iPhone. If the tool sends anything to a new place, add it to [Privacy](privacy.md). The tests talk to local servers and never use a real key.

```bash
cd brain && uv run pytest -n 4
```
