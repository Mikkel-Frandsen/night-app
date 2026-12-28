# Night-App

A small iPhone app that gets my phone and lights ready for bed with one tap.

> Status: every must-have is built and works on an iPhone with iOS 26.1 and a Hue light strip.

<img src="docs/screenshots/done.jpg" width="240" alt="Night after tapping Bedtime"> <img src="docs/screenshots/settings.jpg" width="240" alt="Settings for volume and lights">

## Why
Even the lowest volume step on my iPhone is too loud at night, and I dont want to fiddle, with the soundbar in bed. Furthermore my wife _can_ hear the stories, if it is **not** on the lowest setting; and as we know happy wife happy life. 

## Must have
1. One screen with one large "Bedtime" button, built in SwiftUI.
2. Tapping it sets the volume to a saved level, which can be lower than the lowest button step.
3. It also dims or turns off the Philips Hue lights I chose.
4. Settings for the volume level, the lights and their brightness.
5. Connects to the Hue bulbs over Bluetooth, without a Hue Bridge.
6. If a bulb can't be reached, the volume still changes and a clear error appears.
7. Runs on iOS 26.1, with iOS 26.0 as the minimum version.
8. Every push builds an unsigned `.ipa` with GitHub Actions that installs through SideStore.

## Nice to have
- A fine volume slider
- Presets
- A check of whether the Philips AC0650 air purifier can be controlled from within the APP.

## Not included
Payments, accounts and an App Store release.

## Known risks
- Apple has no official way for apps to set the system volume. The usual workaround uses Apple's own volume slider and needs the app to be open.
- Hue control over Bluetooth is reverse-engineered, so an update from Philips could break it.

## Install
1. Open the newest green run under [Actions](https://github.com/Mikkel-Frandsen/night-app/actions/workflows/build.yml) and download `NightApp.ipa` from its artifacts. You have to be signed in to GitHub.
2. Install it with iloader or SideStore. With a free Apple ID it has to be refreshed every 7 days.

## Add a light
1. Turn the light on and stand close to it.
2. If the light is already in the Hue app, open **Settings > Voice Assistants** there, choose Amazon Alexa or Google Home, and tap **Make Discoverable**. The Hue app keeps working afterwards.
3. In Night, open **Settings > Add Light**, tap the light and accept the pairing request.

Resetting a bulb gives it a new identity, so it has to be removed and added again.

## Add the air purifier
The Philips AC0650 doesn't answer on the local network, so Night controls it through Philips' cloud. That needs internet and the Philips account that the purifier is set up with.

1. Save a GitHub Actions secret named `PHILIPS_IDS` with the IDs that Philips' apps sign in with, as `tenant,Air+ client,HomeID client`. They are in the `const.py` of [this project](https://github.com/ShorMeneses/philips-airplus-homeassistant). A build without the secret has no purifier control.
2. In Night, open **Settings > Add Purifier** and sign in with the code Philips emails you.

## How it works
- **Volume:** `SpeakerVolume.swift` moves the slider inside Apple's `MPVolumeView`, then reads the volume back to check that it changed. It only touches the iPhone's own speaker and says so if sound is set to play somewhere else.
- **Hue:** `HueBluetooth.swift` connects to each bulb for a moment, sends the command and disconnects. The protocol comes from [HueBLE](https://github.com/flip-dots/HueBLE) and [these notes](https://gist.github.com/shinyquagsire23/f7907fdf6b470200702e75a30135caf3).
- **Purifier:** `PhilipsAccount.swift` signs in and keeps the session in the Keychain. `PhilipsPurifier.swift` sends the command and waits until the purifier confirms it.
- **Build:** `.github/workflows/build.yml` makes the `.ipa`, runs the tests in the simulator and takes screenshots. The simulator has no Bluetooth or real speaker, so those screenshots use example data.
