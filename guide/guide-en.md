# Install Fitra on your iPhone and your watch from the source code

This guide explains how to build the Developer variant of Fitra for iPhone and Apple Watch yourself, then install it on your devices with Xcode and your own Apple account.

## 1. Who this guide is for

For you if you know how to use a Mac, open Terminal and type a command, and you want to build the app yourself.

You do not need to know how to program in Swift. You do need a little patience: the first install takes time, mostly to download Xcode.

The app you build carries your own identifier. It installs next to any other Fitra app, without replacing it.

## 2. What you need

- **A Mac with Apple silicon** (M1 or newer). The project is only built on this kind of Mac, and Fitra's network bridge has no version for Intel Macs.
- **Xcode 27.2 or newer.** This is the version the project is built with. You also need an Xcode that knows the iOS version of your iPhone and the watchOS version of your watch.
- **An Apple Account.** A free account is enough. Apple's paid program is not required (see part 8).
- **An iPhone with iOS 17 or newer**, and its cable.
- **Optionally, an Apple Watch with watchOS 10 or newer**, paired with that iPhone.
- **Homebrew and minisign**, to check the network bridge (see part 6).
- **Git**, to get the code. It comes with the Xcode tools.

## 3. Install Xcode

1. Open the App Store on your Mac, search for "Xcode" and install it. It is a large download: expect several gigabytes.
2. Open Xcode once. Accept the license and let it install its components. Choose at least the iOS platform, and watchOS if you have a watch.
3. Add your Apple Account: menu **Xcode › Settings › Accounts**, button **+**, then **Apple Account**.
4. On the same screen, select your account, then **Manage Certificates**, and add an **Apple Development** certificate with the **+** button.
5. Write down your **Team ID**: 10 characters, capital letters and digits. With a free account, your team is called "Personal Team".

## 4. Get the code

In Terminal:

```
git clone https://github.com/fitra-life/fitra-apple.git
cd fitra-apple
```

Run every command in this guide from this `fitra-apple` folder.

## 5. Set your team and your prefix

Your app needs your team and an identifier that belongs to you. The `ios/scripts/configurer.sh` command writes them to the file `ios/Developpeur/Local.xcconfig`. This file stays on your Mac: Git ignores it, so it never goes into the repository. Do not write it by hand.

If you do not know your Team ID, this command reads it from your certificates:

```
ios/scripts/configurer.sh --equipes
```

Then run the setup with your Team ID and your prefix:

```
ios/scripts/configurer.sh --equipe ABCDE12345 --prefixe com.example.fitra
```

- `--equipe`: your Team ID.
- `--prefixe`: the identifier of your iPhone app, written like a reversed domain name, for example `com.your-name.fitra`. It must contain at least one dot. Identifiers starting with `life.fitra` are refused: they belong to Fitra, and your account could not register them.

Two options are optional: `--app-group`, which defaults to `group.` followed by your prefix, and `--trousseau` (keychain group), which defaults to your prefix followed by `.partage`. To rewrite a file you already created, add `--remplacer`.

The script refuses a malformed Team ID, an invalid prefix, and overwriting an existing file without `--remplacer`.

This prefix creates three app identifiers at Apple: one for the iPhone, one for the watch (your prefix followed by `.watchkitapp`) and one for the watch complications (your prefix followed by `.watchkitapp.complications`). With a free account, you can register 10 app identifiers every 7 days. So choose your prefix once and avoid changing it.

If you skip this step, the build stops with this message:

```
error: could not find included file 'Local.xcconfig' in search paths
```

## 6. The network bridge

The network bridge connects the app to your computer. It is a module written in Go, `Fitramobile.xcframework`, about 40 MB. It is not in the repository: the `ios/scripts/pont.sh` command downloads it, checks it, then puts it in `ios/Frameworks/`.

First install minisign, the tool that checks the signature:

```
brew install minisign
```

Then run:

```
ios/scripts/pont.sh
```

The script makes three checks, in this order:

1. the SHA256 fingerprint of the downloaded archive matches the list of fingerprints published with it;
2. that list is signed with Fitra's public key, written in `ios/scripts/pont.conf`;
3. every file of the bridge has the fingerprint written in `ios/Frameworks/SHA256SUMS`, and there is no extra file.

If a single check fails, the script installs nothing. It never skips a check: without minisign, it refuses to go on.

Other useful commands:

- `ios/scripts/pont.sh verifier` checks the installed bridge again.
- `ios/scripts/pont.sh recette` explains how to rebuild the bridge yourself from its Go source, with gomobile.
- `ios/scripts/pont.sh empreintes` writes the fingerprints of your own bridge, if you rebuilt it.

## 7. Build and install

### 7.1 Turn on Developer Mode

iOS and watchOS refuse apps installed from Xcode while Developer Mode is off.

1. Connect your iPhone to your Mac with the cable, unlock it and tap **Trust** if the iPhone asks.
2. On the iPhone, open **Settings › Privacy & Security › Developer Mode** and turn it on. This switch only appears once the iPhone is paired with a Mac.
3. Tap **Restart**. After the restart, swipe up, tap **Turn On** and enter your passcode.
4. On the watch, do the same: **Settings › Privacy & Security › Developer Mode**, then restart and tap **Turn On**. If the watch asks you to trust the Mac, tap **Trust** and enter your passcode.

### 7.2 Install on the iPhone

1. Open the project:

   ```
   open ios/Fitra.xcodeproj
   ```

2. At the top of the Xcode window, choose the **Fitra-Developpeur** scheme. It uses the "Developpeur" configuration.
3. Next to it, choose your iPhone as the destination.
4. Run with **Product › Run**, or ⌘R.

Do not use the **Fitra** and **FitraWatch** schemes: they are for the App Store and do not sign with your account.

If Xcode shows "Failed to register bundle identifier", your prefix is already taken at Apple. Choose another one, run `ios/scripts/configurer.sh` again with `--remplacer`, then build again.

### 7.3 Trust your account

The first time you launch with a free account, the iPhone may refuse to open the app. Go to **Settings › General › VPN & Device Management**, tap the **Apple Development** line followed by your Apple Account, then **Trust**. Do the same on the watch if it asks.

Fitra asks for access to the camera only when you use it, for example to scan a QR code or take a photo. iOS asks for access to the local network the first time Fitra links to your computer. If you refuse, the link still works, but it goes through relays, so it is slower.

### 7.4 Install on the watch

The watch app is included in the iPhone app. With the watch paired, unlocked and near the iPhone:

- either it installs by itself after the iPhone app, if automatic install is on in the iPhone's **Watch** app;
- or you install it from the iPhone's **Watch** app: find Fitra in the list and tap **Install**;
- or you run it directly from Xcode: the **FitraWatch-Developpeur** scheme, your watch as the destination, then **Product › Run**.

## 8. How long the app works

**With a free account**, the app works for 7 days. After that, it no longer opens: connect your iPhone again, open the project and run **Product › Run** again. Xcode rebuilds and reinstalls the app for 7 more days. Do the same for the watch if needed.

The free account has other limits, set by Apple:

- 3 devices at most (the iPhone and the watch use 2);
- 3 apps at most per device, installed this way;
- 10 app identifiers every 7 days (the variant uses 3).

The variant signs with a free account: it asks for no capability that is reserved for the paid program.

**With Apple's paid program** (Apple Developer Program), the app works for about a year before it must be reinstalled. Apple lists this program at 99 USD per year, and shows the price in your currency when you enroll. In Switzerland, it is listed at 109 CHF per year, final price. The price can change: the one that counts is the one Apple shows you when you enroll.

## 9. What iOS forbids to every app

Building the app yourself does not give it more rights than iOS gives to any app. These limits apply to all apps:

- reading your SMS, your iMessages or your call history;
- listening to or recording a phone call;
- reading the screen or the notifications of other apps, or acting for you in another app;
- running forever in the background: when Fitra goes to the background, iOS suspends it. The link with your computer then closes, and Fitra does not speak with the screen off;
- being installed in any other way than Xcode, TestFlight or an app store, or under someone else's account.

## 10. The known limit

This variant has never been run on a real iPhone or a real Apple Watch: it has only been built and tested on a Mac. Signing with the Secure Enclave, Face ID and the cockpit lock cookie are therefore plausible but not proven. If one of them fails for you, tell us.

To tell us, follow part 12.

## 11. Uninstall

1. On the iPhone, touch and hold the Fitra icon, then tap **Delete App**.
2. On the watch, if the app is still there, open the app list, touch and hold Fitra, then delete it. You can also do it from the iPhone's **Watch** app.
3. If you no longer need it, turn off Developer Mode: **Settings › Privacy & Security › Developer Mode**, then restart. Without it, Xcode can no longer install apps on the device.
4. On your Mac, delete the `fitra-apple` folder. Your `Local.xcconfig` file goes with it.

With a free account, the app identifiers created by your prefix expire by themselves after 7 days.

## 12. Where to get help

- For a problem with Fitra, or to tell us what works or not on your device: open a ticket in the **Issues** tab of the repository, at https://github.com/fitra-life/fitra-apple
- In your ticket, give your iOS and watchOS versions, your Xcode version, and the full error message.
- Never write your Team ID or the content of your `Local.xcconfig` file in a public ticket.
- For Developer Mode and Apple accounts, Apple's documentation: https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device
