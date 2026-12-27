# Night-App

A small iPhone app that gets my phone and lights ready for bed with one tap.

> Status: in development. The features below are the plan, not finished work.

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
