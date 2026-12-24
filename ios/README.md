# Pocket Print for iOS (native prototype)

Standalone SwiftUI utility for the Phomemo M02, using Core Bluetooth directly. No Bluefy, no server, no account, no subscription.

## Open and run
1. Install full Xcode from the Mac App Store.
2. Open `PocketPrint.xcodeproj` in Xcode.
3. Choose the PocketPrint target > Signing & Capabilities > Team, and select your personal Apple Developer team. Change the bundle identifier if it is already in use.
4. Connect an iPhone running iOS 17 or newer, select it as the run destination, enable Developer Mode if requested, then Run.
5. On the iPhone, close Phomemo and Bluefy, switch on the M02, allow Bluetooth, and tap Connect printer. Try the test strip, then a photo.

## Share Sheet (via Shortcuts)
Once the app is installed and the intent appears in Shortcuts, create a shortcut called Pocket Print. Enable Show in Share Sheet, accept Images, convert the shortcut input to JPEG if needed, and pass that file to the app's Open photo in Pocket Print action. This opens Pocket Print for review; nothing is printed without pressing Print photo. The intent uses a transient local file to bring the image into the app and deletes it when consumed. This first native build does not yet add a dedicated Share Extension.

## Confirmed on the web version
Mr.in_M02; FF00 service; FF02 characteristic; 384 dots (48 bytes per line); 128 byte writes without response with 25 ms pacing; 240-line raster blocks. The native transport clamps writes to the negotiated Bluetooth packet size, checks the local write queue, and acknowledges command packets.

Protocol reference: DeepCoreSystem/myphomemo, MIT; previously validated on the web version by physical printing. The native implementation is new and needs an iPhone build and printer test. The web version is unchanged.

## Protocol test
On macOS with Swift installed, run from this folder:
`swiftc PocketPrint/PrintProtocol.swift Tests/main.swift -o /tmp/pocketprint-test && /tmp/pocketprint-test`

The test validates the 512-row photo packet layout, byte order, payload reconstruction, and exact raster byte count.
