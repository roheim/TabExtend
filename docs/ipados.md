# TabExtend on iPad and iPhone

The app in `ios/` runs on iPad and iPhone and does what the Android app does: it is a second screen
for a Linux computer running TabExtend. There is no download for it. You build
it on a Mac and install it on your own device. The steps below say iPad; they are the
same on an iPhone (where Settings says iOS).

> **Status: work in progress.** The app has been tested in the iOS Simulator
> against the test-pattern host only. It has not yet run on a real iPad or
> iPhone, or with a real Linux desktop.

## What you need

- A Mac with Xcode.
- An iPad with iPadOS 26 or later, or an iPhone with iOS 26 or later, and a
  cable for the first install.
- An Apple ID. A free one is enough.
- A Linux computer running TabExtend (see [setup.md](setup.md)), on the same
  network as the iPad.

## Install

1. Open `ios/TabExtend.xcodeproj` in Xcode.
2. Add your Apple ID: **Xcode > Settings > Accounts**.
3. Select the **TabExtend** target, open **Signing & Capabilities** and choose
   your **Personal Team**. If Xcode says the bundle identifier is not
   available, change it to one of your own.
4. Connect the iPad with a cable and unlock it. Tap **Trust** if it asks.
5. On the iPad, turn on **Settings > Privacy & Security > Developer Mode** and
   restart when asked. The entry appears once Xcode has seen the iPad.
6. In Xcode, choose the iPad as the run destination and press **Run**.
7. If iPadOS says the developer is not trusted, allow it under
   **Settings > General > VPN & Device Management**, then open the app again.

Your team is saved in the project file. Do not commit that change.

With a free Apple ID the app stops opening after **7 days**. Press **Run** in
Xcode again to renew it; the pairing is kept. A paid Apple Developer
membership makes it last a year.

## First use

1. On the computer, open TabExtend and choose **Pair a Tablet**.
2. On the iPad, allow the camera and the local network when asked.
3. Scan the QR code, or pick the computer from the list and check that both
   show the same code.

If the computer is not found, check **Settings > Privacy & Security > Local
Network** on the iPad.

To leave the picture, swipe up from the bottom edge twice, or press the Home
button on a phone that has one.

## On an iPhone

- The picture keeps clear of the Dynamic Island or notch, with black around it.
  An iPad shows it edge to edge.
- The computer gets a monitor the shape of the phone as you hold it. Hold the
  phone on its side for a wide one.
- The monitor is small for a desktop: raise its scale on the computer if text
  is too small to read or windows too small to hit.
- There is no on-screen keyboard. Typing needs a hardware keyboard, as on iPad
  and Android.

## Developing without a Linux computer

`ios/testhost/run.sh start` runs a host that streams a test pattern in a Colima
VM, at `127.0.0.1:47420` for the simulator. It prints a pairing link with
`host=0.0.0.0`: change that to `127.0.0.1` before using it. It has no virtual
monitor, and input reaches it but moves nothing.
