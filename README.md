# Device Check-In

A free, open-source Mac app for checking in iPhones and iPads that come back from the field.
Plug a device in (one at a time or several on a USB hub) and it records the serial number,
IMEI, phone number and more **straight from the device**, even when it's locked or
MDM-managed, without restoring it. Then tick off cancelling the line, removing it from your
MDM, and releasing it from Apple Business Manager.

![Device Check-In](docs/screenshot.png)

**By default it only reads devices over USB.** Nothing leaves your Mac. If your organization uses
Jamf Pro or Apple Business Manager, you can optionally connect them (read-only) to fill in what the
device can't tell you.

## What it can read

| How | What you get | What it needs |
|---|---|---|
| **USB, locked device** | Model, iOS version, UDID, ECID | Nothing. Works without the passcode. |
| **USB, unlocked + "Trust"** | Serial, IMEI(s), phone number(s), ICCID, supervision | [Apple Configurator](https://apps.apple.com/app/apple-configurator/id1037126344) installed (free) |
| **Recovery mode** | Serial number (and IMEI on some models) | Nothing. Nothing is erased; the app restarts the device normally afterwards. |
| **Jamf Pro** *(optional)* | Phone number, assigned user, Activation Lock, still-in-Jamf | A read-only Jamf Pro API client |
| **Apple Business Manager** *(optional)* | IMEI, model, still-in-ABM, assigned MDM server | An ABM API account |

### Locked devices and USB Restricted Mode

An iPhone or iPad that's been locked for more than an hour turns off its USB data connection
(*USB Restricted Mode*). The Mac can't see it at all, so no app can talk to it. For those devices,
put them in **recovery mode** with the buttons:

- **iPhone 8 and later, iPads without a Home button:** press and release Volume Up, then Volume Down,
  then hold the Side/Top button until you see the computer-and-cable screen.
- **iPads with a Home button:** hold Home + Top button until the computer-and-cable screen appears.

The app reads the serial number from recovery mode and then **Restart Normally** brings the device back
untouched. Newer models don't show their IMEI in recovery mode; the optional Apple Business Manager
lookup fills it in from the serial.

A device that's still visible (locked for less than an hour) can be switched into recovery mode by the
app itself: **Read via Recovery Mode**, no buttons needed.

## Install

Requirements: macOS 14 or later, Xcode 16 or later to build. Apple Configurator is optional but recommended.

```bash
git clone https://github.com/MooreOfNick/iOSCheckIn.git
cd iOSCheckIn
./build.sh            # runs the tests, builds, and installs to /Applications
```

Or open `DeviceCheckIn.xcodeproj` in Xcode and press Run. The project signs the app to run locally
(no Apple developer account needed).

## Using it

- **Top strip:** a card for each connected device. Green = done; orange = needs a click or a look.
- **List:** every check-in, with tick boxes for **Carrier** (line cancelled), **Jamf** (removed from MDM)
  and **ABM** (released from Apple Business Manager). *Not Finished* shows anything still to do.
- **Click a row** for every detail, editable identifiers and copy buttons. **Right-click rows** to copy
  serials, IMEIs or phone numbers (one per line, ready for a carrier portal).
- **Add Manually** (pencil): for a device that won't connect. Barcode scanners work in the fields.
- **Export** (share): the rows shown, as Excel (.xlsx, IMEIs kept as text) or CSV.
- **Settings > General:** automatic recovery mode, Apple Configurator, an optional supervision identity, sounds.

## Optional: Jamf Pro

1. In Jamf Pro: **Settings > System > API roles and clients**.
2. Create an **API role** with only **Read Mobile Devices**.
3. Create an **API client** with that role, enable it, and generate a client secret.
4. In Device Check-In: **Settings > Jamf Pro** - enter your Jamf Pro URL, the client ID and secret,
   click **Test Connection**, then **Save**, and switch on **Look devices up in Jamf Pro**.

A Jamf Pro user account also works, but an API client with a read-only role is safer.
Devices are found by UDID, then by serial number. The app never changes anything in Jamf Pro.

## Optional: Apple Business Manager

1. In Apple Business Manager: click your name > **Preferences > API**.
2. Create an **API account**, download its **private key** (.pem), and copy the **Client ID**
   (`BUSINESSAPI.…`) and **Key ID**.
3. In Device Check-In: **Settings > Apple Business Manager** - enter the Client ID and Key ID,
   **Choose .pem File…**, **Test Connection**, **Save**, and switch on the lookup.
   The key is copied into your Keychain, so you can delete the downloaded file.

Devices are looked up by serial number. The app never changes anything in Apple Business Manager.

## Privacy and security

- **Default: no network.** With Jamf Pro and ABM switched off, the app only talks to devices over USB.
- **Secrets stay in your Keychain.** The Jamf client secret/password and the ABM private key are stored
  in your login keychain (items named "Device Check-In (…)"), never in files or settings.
- **Read-only.** Neither integration can change or delete anything.
- **Your data stays local.** Check-ins are saved in `~/Library/Application Support/Device Check-In/`
  (`checkins.json`, one rolling backup, and `activity.log`). No telemetry.

## Troubleshooting

- **Nothing shows up when I plug in a device.** It's probably in USB Restricted Mode (see above), or the
  cable only charges. Use recovery mode, or a cable that syncs with Finder.
- **A device is stuck in recovery mode.** Close Finder's "update or restore" message and quit Apple
  Configurator, then click **Restart Normally** again. As a backup, install
  [libirecovery](https://github.com/libimobiledevice/libirecovery) (`brew install libirecovery`); the app
  uses it automatically, or run `irecovery -n` yourself. The serial number is already saved by then.
- **The details didn't fill in after unlocking.** Tap **Trust** on the device, then **Read Again** on its card.
- **Help > Show Activity Log** shows everything the app saw and did.

## Development

- `DeviceCheckIn/Core` - no UI: the usbmuxd/lockdown protocol (`Usbmux.swift`), recovery-mode parsing
  (`IBoot.swift`), Apple Configurator (`Configurator.swift`), Jamf Pro (`Jamf.swift`), Apple Business
  Manager (`ABM.swift`), Keychain, records and export.
- `DeviceCheckIn/Device` - USB watching (IOKit) and the recovery-mode restart (IOUSBHost).
- `DeviceCheckIn/App`, `DeviceCheckIn/Views` - the SwiftUI app.
- `Tests/run.sh` - core tests without a device: the device protocol against a fake usbmuxd
  (`Tests/fake_usbmuxd.py`), and the ABM sign-in token verified with openssl.
- Debug builds only: `DEVICECHECKIN_FOLDER=<dir>` (scratch data folder), `DEVICECHECKIN_DEMO=1`
  (sample device cards), `DEVICECHECKIN_SIMULATE=<socket>` (scripted recovery round trip against the fake
  usbmuxd), `DEVICECHECKIN_SNAPSHOT=<png>` (the app captures its own windows),
  `DEVICECHECKIN_SETTINGS_TAB=jamf|abm` (open Settings on that tab).

## License

MIT - see [LICENSE](LICENSE). Not affiliated with Apple or Jamf. Apple, iPhone, iPad, Apple Business
Manager and Apple Configurator are trademarks of Apple Inc. Jamf and Jamf Pro are trademarks of Jamf.
