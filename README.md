# key-override

Remap any key on macOS. One file of Swift, no dependencies, no GUI installer.

**Why not Karabiner?** Karabiner is powerful but heavy — download an app, grant permissions, learn its JSON DSL. If you just want to remap one key, that's overkill. `key-override` is ~370 lines of Swift that an AI agent can clone, configure, and deploy in under a minute. You just approve the macOS permissions.

## Agent Setup

Agents: read [`AGENTS.md`](AGENTS.md) for how to configure the key mapping and deploy.

## Manual Setup

```bash
git clone https://github.com/ethanwoo/key-override && cd key-override
swift build
./key on        # build, install as login service, start
```

Grant the built binary (and your terminal) access in:
- **System Settings → Privacy & Security → Input Monitoring**
- **System Settings → Privacy & Security → Accessibility**

## Commands

```
./key on         Install + start at login
./key off        Stop + remove from login
./key restart    Restart service
./key status     Show running state
./key logs       Tail logs
./key monitor    See raw key events (find keyCodes)
./key run        Run in foreground
```

## Customizing the Mapping

Edit the constants at the top of [`Sources/key-override/key_override.swift`](Sources/key-override/key_override.swift):

```swift
static let standardF2KeyCode: CGKeyCode = 120      // source key
static let mediaF2KeyCode: CGKeyCode = 144          // alternate source (media key mode)
static let remappedMouseButtonNumber: Int64 = 8     // target output
```

Use `./key monitor` to find the `keyCode` for any key on your keyboard.

## License

MIT
