# AGENTS.md

You are setting up a macOS global key remap. Follow these steps in order.

## 1. Clone and Build

```bash
git clone https://github.com/ethanwoo/key-override && cd key-override
swift build
```

## 2. Find the Source Key's keyCode

Run monitor mode and ask the user to press the key they want to remap:

```bash
./key monitor
```

This prints `keyCode=<number>` for every keypress. Note the number.

## 3. Configure the Mapping

Edit `Sources/key-override/key_override.swift`. Find the `Constants` enum near the top:

```swift
private enum Constants {
    static let standardF2KeyCode: CGKeyCode = 120
    static let mediaF2KeyCode: CGKeyCode = 144
    static let remappedMouseButtonNumber: Int64 = 8
    static let syntheticRemapTag: Int64 = 0x6B65794F76657272
}
```

- Change `standardF2KeyCode` to the keyCode from step 2.
- Change `mediaF2KeyCode` if the key has an alternate media-key code (visible in monitor output with `fn` in flags). If not applicable, set it to an unused value like `0xFFFF`.
- Change `remappedMouseButtonNumber` to the desired output mouse button number.

If remapping to a **keyboard key** instead of a mouse button, you'll need to modify the `handleEvent` method — change the synthetic event from `CGEvent(mouseEventSource:...)` to `CGEvent(keyboardEventSource:...)` with the target keyCode. The structure is the same: create synthetic event, tag it with `syntheticRemapTag`, post it, return `nil` to suppress the original.

## 4. Deploy

```bash
swift build
./key on
```

This installs a launchd service that starts at login.

## 5. Permissions (User Must Do This)

Tell the user to grant access in **System Settings → Privacy & Security** for both:
- **Input Monitoring**
- **Accessibility**

The terminal app AND the built binary need these permissions. Without them, the event tap fails silently.

## 6. Verify

```bash
./key status
```

Should show `state = running` and a pid.

## File Layout

```
Package.swift                              # Swift package definition
Sources/key-override/key_override.swift    # All logic (~370 lines)
key                                        # CLI wrapper for ./key on|off|status|etc
scripts/install-launch-agent.sh            # launchd plist generator
scripts/uninstall-launch-agent.sh          # cleanup script
```

## Troubleshooting

- `Failed to create event tap` → permissions not granted (step 5)
- Key doesn't appear in monitor → enable "Use F1, F2, etc. as standard function keys" in System Settings → Keyboard, or hold Fn
- Service not running after reboot → re-run `./key on`
