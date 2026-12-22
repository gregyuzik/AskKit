# iPhone Duo

For testing AskUI on iPhone Duo. The layout rule, how the screen sits around the fold and what the bars
do are in [docs/ARCHITECTURE.md](../../docs/ARCHITECTURE.md#platforms-and-sizes) and the doc comments of
`AskFold.swift` and `AskFoldPanes.swift`.

- **The simulator** is device type `com.apple.CoreSimulator.SimDeviceType.iPhone-Duo`. `scripts/duo.sh`
  (its header lists every command) drives the demo on the one booted Duo, or the one `ASKKIT_DUO_UDID`
  names, and writes under `tmp/duo/`, which git ignores.
- **Set the pose first**, in Device Hub: neither the script nor a UI test opens, closes or turns the Duo.
  `scripts/duo.sh orient` shows what the displays made of the pose.
- **Two displays.** `simctl io` takes `--display=1` for the outer one, 466 × 678 points upright, and
  `--display=3` for the inner one, 669 × 951.
- **Without a Duo**, `-askFold` ([DEMO-PROJECT.md](../../docs/DEMO-PROJECT.md#running-it)'s
  launch-argument table) shows the arrangement alone: say so wherever a capture of it is used. Two panes
  need 240 points for the chats and 320 for the conversation (`AskFoldArrangement`).
- **UI tests** (`AskKitDemoUITests`) tell the Duo by `SIMULATOR_MODEL_IDENTIFIER` (`iPhone19,4`), and a
  test whose assumption fails there skips and says which.
