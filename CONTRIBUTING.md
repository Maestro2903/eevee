# Contributing

Bug reports, ideas and pull requests are welcome.

## Set up

You need a Mac with Apple silicon, macOS 26, Xcode 26, [uv](https://docs.astral.sh/uv/) and, for the relay, Node 22. For the Windows app alone you need [what Windows needs](docs/windows.md#building-it-yourself). `./scripts/setup.sh --check` says what's missing.

```bash
./scripts/build.sh
./scripts/demo.sh
./scripts/install.sh
```

The first builds the app, the second runs all of it on local stand-ins, with no keys, and the third puts it in Applications in place of the version there. The demo has its own settings and data, so it never changes the ones you use.

## Test

```bash
(cd brain && uv run pytest -n 3)
(cd app && swift test)
(cd cloud && npm ci && npm run check && npm test)
(cd brain && uvx ruff check)
```

None of them needs keys, a microphone or a Cloudflare account. For the iPhone app, open `phone/Eevee.xcodeproj`, choose a simulator and press <kbd>⌘</kbd><kbd>U</kbd>.

## Make a release

`./scripts/release.sh` fills `dist/` with a self-contained Mac app, as a `.dmg` and a `.zip`, an unsigned `.ipa` for the iPhone, and an `.apk` for Android. `./scripts/windows-release.sh` adds the Windows installers that GitHub built, and signs them. It stops if a build mentions your home folder, if the versions differ, or if `CHANGELOG.md` has no entry for it.

After changing `cloud/src`, run `npm run bundle` in `cloud`, which makes the `relay.js` that ships in the app. CI checks that they match.

## Before you open a pull request

- Keep each change to one thing, and say why it's needed.
- Add a test when you change behaviour.
- Anything that sends, deletes, buys or runs a command must wait for the user in code. See [Adding a tool](docs/adding-a-tool.md).
- Never commit keys, logs or real emails. Use made-up names in tests.
- For a change to the interface, include a screenshot from the demo, and see [Design](docs/design.md) for which element to use.
- The code has no comments. Names and tests say what it does, and the pull request says why.
