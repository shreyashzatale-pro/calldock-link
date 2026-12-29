# CallDock Link 2.1

Remote control of ordinary Android SIM calls from a Mac. After USB pairing, it supports TLS-authenticated control over local Wi-Fi/IPv4 or compatible direct IPv6. **The audio remains on the Android phone/headset; the Mac cannot carry SIM-call voice audio.** Outgoing calls require explicit enablement and confirmation.

See [START-HERE.txt](START-HERE.txt) for capabilities, pairing, permission and troubleshooting details. Unlike the historical binary distribution described there, this repository contains source only. Build both applications before running the original install script:

```bash
bash build.sh
bash install.sh
```

Requirements: Apple Command Line Tools, JDK, Android SDK platform 29 or newer, Android SDK build-tools, and authorized USB ADB. The source build generates a local development signing key; a newly signed APK cannot update an app signed with a different key. Back up and unlink the old app before removing it if Android reports a signature mismatch. No signing keys are distributed. The Mac build is ad hoc signed, not Apple notarized.

Use only your own paired phone; never publish pairing data. Direct public IPv6 connectivity is not guaranteed because carriers can block inbound traffic. Physical call behavior, Mac UI, battery and network performance require tests. Tests use mocks rather than placing real calls.
