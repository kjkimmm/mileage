# Mileage Log for iPhone

Records trips with GPS **in the background** (screen off, other apps open), shows the route on Apple Maps, and exports PDF reports (single trip or several trips combined), GPX, CSV, and verifiable JSON. Everything is stored on the phone. No server, no hosting.

Needs: a Mac with Xcode (free, Mac App Store), an iPhone on iOS 17 or later, and a USB cable.

## 1. Create the project (about 5 minutes)

1. Open Xcode → **File → New → Project… → iOS → App** → Next.
2. Product Name: **MileageLog**. Team: your Apple ID (click *Add Account…* if none). Organization Identifier: something like `com.yourname`. Interface: **SwiftUI**, Language: **Swift**, Storage: **None**. Save it anywhere.
3. In the left sidebar, delete the two files Xcode made: **ContentView.swift** and **MileageLogApp.swift** (right-click → Delete → Move to Trash).
4. Drag all 7 `.swift` files from this `MileageLog` folder into the sidebar's **MileageLog** folder. If asked, tick **Copy items if needed** and the **MileageLog** target.

## 2. Turn on background GPS (required, or the app will crash on Start)

Click the blue **MileageLog** project icon at the top of the sidebar → select the **MileageLog** target.

1. **Signing & Capabilities** tab → **+ Capability** → **Background Modes** → tick **Location updates**.
2. **Info** tab → hover any row → click **+** and add these two keys (type the name; Xcode autocompletes):
   - `Privacy - Location When In Use Usage Description` → `Mileage Log records your route and miles while you drive.`
   - `Privacy - Location Always and When In Use Usage Description` → `Mileage Log records your route and miles while you drive, even with the screen off.`
3. **General** tab → **Minimum Deployments** → iOS **17.0**.

## 3. Install on her iPhone

1. On her iPhone: **Settings → Privacy & Security → Developer Mode → On** (the phone restarts; confirm). If you don't see Developer Mode, plug the phone into the Mac first and open Xcode, then look again.
2. Plug the iPhone into the Mac, unlock it, tap **Trust**.
3. In Xcode's top bar, pick her iPhone as the run destination, then press **▶ (Run)**.
4. First time only, on the iPhone: **Settings → General → VPN & Device Management** → tap your Apple ID → **Trust**. Then open Mileage Log.
5. Tap **Start trip** → **Allow While Using App**.

**Free Apple ID:** the app stops opening after 7 days. Plug the phone in and press ▶ again (about a minute). **Her trips are kept** as long as you don't delete the app.
**$99/yr Apple Developer account:** lasts a year, and you can install through TestFlight without the cable.

## 4. Bring over trips from the website version (optional)

On the website: **Trips → Backup all (JSON)** → save to Files.
In the app: **Trips → ⋯ (top right) → Import trips (JSON)** → pick that file. Trips keep their fingerprints and verify in both apps.

## Using it

- **Drive tab:** Start → drive (lock the phone, use other apps; a blue location pill shows while recording) → Stop → **End & save trip**.
- **Trips tab:** tap circles or use **This month / Last month / This year / All**, then **Export PDF report** for one combined PDF. Tap a trip for its own PDF, GPX, CSV, or JSON.
- **Back up** now and then: Trips → ⋯ → **Back up all trips** (save to iCloud Drive or email it to yourself).

## If Xcode shows a red error

Copy the error text and the file and line it points to, and send it back to Claude to fix.
