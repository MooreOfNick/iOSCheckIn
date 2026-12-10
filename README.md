# Device Check-In (Mac app)

Check in iPhones and iPads that come back from the field. Plug them in and it records the
serial number, IMEI, phone number and more **straight from the device**, even when it's passcode-locked,
MDM-managed, or already deleted from Jamf. No restore needed.

Installed at **/Applications/Device Check-In.app**. Your check-ins are saved in
`~/Library/Application Support/Device Check-In/checkins.json` (with one rolling backup).

## How it gets the details

| Step | What it reads | Needs |
|---|---|---|
| 1. Plugged in (normal mode) | Model, iOS version, name, UDID, ECID | Nothing. Works on a locked device. |
| 2. Apple Configurator (`cfgutil`) | Serial, IMEI(s), phone number(s), ICCID | Device trusts this Mac, **or** it's supervised and the supervision identity is set in Settings |
| 3. Recovery mode | **Serial and IMEI** | Nothing. The app restarts the device into recovery mode, reads them, and restarts it normally. Nothing is erased. |
| 4. Jamf (optional, off by default) | Fills blanks such as phone number and assigned user | Jamf login in the keychain |

A locked device usually stops after step 1. Its card then shows **Read via Recovery Mode**.
Turn on *Settings → Use recovery mode automatically* to skip that click when doing a stack of devices.

The **phone number** isn't available in recovery mode. If the device can't give it (step 2), look the IMEI up
in the carrier's portal, or turn on the Jamf lookup.

## Using it

- **Top strip:** one card per connected device. Green = done, orange = needs a click or a look.
  Several devices on a hub are handled at once.
- **List:** every check-in. Tick **Carrier / Jamf / ABM** as you finish each removal step.
  *Not Finished* shows anything with a box still unticked.
- **Click a row** for all its details. Identifiers can be corrected by hand there, and each has a copy button.
- **Right-click rows** to copy serials / IMEIs / phone numbers (one per line, ready to paste into a
  carrier portal) or mark several as done.
- **Add Manually** (pencil button): for a device that won't connect. A barcode scanner works in the fields.
- **Export** (share button): the rows currently shown, as Excel (.xlsx, IMEIs kept as text) or CSV.
- **Help → Show Activity Log:** everything the app saw and did, for troubleshooting.

## If a device gets stuck in recovery mode

The app sends the "restart normally" commands itself. If that fails (for example, Finder's
"update or restore" message or Apple Configurator is holding the device), close Finder's message,
quit Apple Configurator, and click **Restart Normally** again. As a backup, install the free libirecovery
tool once; the app then uses it automatically when its own attempt fails:

```bash
brew install libirecovery
irecovery -n          # manual fallback: restarts a connected recovery-mode device normally
```

The serial and IMEI are already saved by then, so nothing is lost.

## Building

Open `DeviceCheckIn.xcodeproj` in Xcode and press Run. Or from Terminal, `./build.sh` runs the tests,
builds the Release version and installs it in /Applications (quit the app first).

- `DeviceCheckIn/Core`: device protocols (usbmuxd/lockdown, recovery-mode parsing, cfgutil, Jamf, export). No UI.
- `DeviceCheckIn/Device`: USB watching (IOKit) and the recovery-mode restart (IOUSBHost).
- `DeviceCheckIn/App`, `Views`: the app.
- `Tests/run.sh`: core tests, including the device protocol against a fake device (`Tests/fake_usbmuxd.py`).
- Debug builds only: `DEVICECHECKIN_FOLDER=<dir>` (scratch data folder), `DEVICECHECKIN_DEMO=1` (sample cards),
  `DEVICECHECKIN_SIMULATE=<socket>` (scripted recovery round trip against the fake device),
  `DEVICECHECKIN_SNAPSHOT=<png>` (the app screenshots its own window).
