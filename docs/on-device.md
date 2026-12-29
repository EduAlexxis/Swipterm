# Building and installing on the device

Xcode in a macOS container can build an app and install it on the device that runs Swipterm, without a Mac.

## Requirements

- A sideloaded build of Swipterm, with a macOS container and Xcode installed in it.
- [LocalDevVPN](#how-it-works), connected.
- Developer Mode on: **Settings > Privacy & Security > Developer Mode**.
- An Apple Account. The App IDs of the build need the Extended Virtual Addressing and Increased Memory Limit
  capabilities.

## Setup

Open **Settings > This Device** in Swipterm.

1. **Pair.** On iOS 27 or later, tap **Pair**, then open the iOS Settings app, go to Developer Mode and tap
   **Pair with Swipterm**. On earlier versions, make a pairing file on a computer with
   [idevice_pair](https://github.com/jkcoxson/idevice_pair) and tap **Import Pairing File**.
2. **Check Connection.**
3. **Sign In** with your Apple Account. Start the container and install Xcode first.
4. **Register This Device.** This adds it to your developer team, so that provisioning profiles include it.

## Commands

Run these in the folder that holds your `.xcodeproj`. A `.xcworkspace` of the same name is used if there is one.

| Command    | What it does                |
|------------|-----------------------------|
| `build`    | Builds the project          |
| `iinstall` | Installs the last build     |
| `binstall` | Builds, then installs       |

They ask which project or scheme to use if there is more than one. If your accounts have more than one team, name it:
`binstall <team ID>`. The team is passed to `xcodebuild`, so the project file stays unchanged.

Open the app from the Home Screen after it installs.

The Apple tools work too:

```sh
xcodebuild -scheme MyApp -destination 'generic/platform=iOS' -allowProvisioningUpdates build
xcrun devicectl list devices
xcrun devicectl device install app --device <identifier> MyApp.app
```

`swipterm device` offers the steps one at a time: `list`, `pair`, `import`, `register` and `install`.

## How it works

iOS does not serve developer services to its own addresses. A loopback VPN such as LocalDevVPN gives the device a
second one, and Swipterm connects to it with [jkcoxson/idevice](https://github.com/jkcoxson/idevice), as a computer
would.

`devicectl` cannot see the device from inside the container. Registering replaces it in the installed Xcode with a
script that handles this device and passes everything else to the original, kept as `devicectl.xcode`. Register again
after installing another version of Xcode.

## Limits

- Apps can be installed, but not launched.
- `xcodebuild` does not list the device as a destination, so tests cannot run on it.
- Not tested yet: pairing files from before iOS 27, adding a device that the team did not have, and free Apple
  Accounts.

## Building Swipterm with this

Device builds need two libraries that Git does not carry. `make` builds them; before building in Xcode, run:

```sh
sh ThirdParty/idevice/build.sh        # needs Rust, https://rustup.rs
sh ThirdParty/SwiptermKit/build.sh
```

See [idevice](../ThirdParty/idevice/README.md) and [the patched runner](../ThirdParty/SwiptermKit/README.md).
