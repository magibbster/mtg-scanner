# MTG Scanner

An iPhone app that scans Magic: The Gathering cards into a collection, shows their prices, and exports the list to a file.

- **Scan**: reads the title, set code and collector number with the camera. If only the title is readable, it asks which printing you have.
- **Collection**: search, sort and filter, with total value. Cards can also be added by name.
- **Binders and decks**: record where each card is kept, down to the copy. Scan, import or move cards straight into one.
- **Prices**: USD or EUR from [Scryfall](https://scryfall.com), refreshed daily. No account or key is needed.
- **Export**: spreadsheet CSV, Moxfield-style CSV, or a text list, for everything, one binder or deck, or just the filtered cards.
- **Import**: this app's own CSV as a backup, CSV files from other card apps, or text lists. You see what was found before anything is added.

The collection is stored only on the phone.

## Install it with a Windows PC

GitHub builds the app after a push whose last commit message contains `[build]`, so you don't need a Mac. You need an iPhone with iOS 17 or later, a cable, and a free Apple ID (a separate one is safer, because the tool below is not made by Apple).

1. On GitHub, open **Actions**, then the newest **Build** with a green check mark. Under **Artifacts**, download **MTGScanner-iPhone** and unzip it to get `MTGScanner.ipa`. Files are only available for a limited time; if it has expired, use **Re-run all jobs**.
2. On the PC, install [Sideloadly](https://sideloadly.io) and the versions of iTunes and iCloud that its site links to.
3. Connect the iPhone, unlock it and tap **Trust**.
4. Drag `MTGScanner.ipa` into Sideloadly, enter the Apple ID and press **Start**.
5. On the iPhone, open **Settings > General > VPN & Device Management**, tap the Apple ID and choose **Trust**.
6. Turn on **Settings > Privacy & Security > Developer Mode** and let the iPhone restart.

Apps installed with a free Apple ID stop opening after 7 days. Install again over the top, with the same Apple ID, to renew. Don't delete the app first: that deletes your cards. Export a spreadsheet now and then as a backup.

## Install it with a Mac

You need a Mac with Xcode 16 or later, and an iPhone with iOS 17 or later.

1. Open `MTGScanner.xcodeproj`.
2. Select the MTGScanner target, then **Signing & Capabilities**. Choose your team (a free Apple ID works) and change the bundle identifier to something unique.
3. Connect the iPhone, select it at the top of the window, and press Run.

The simulator has no camera, so scanning only works on a real iPhone. Everything else works in the simulator.

## Code

- `MTGScanner/`: the app's screens and camera.
- `MTGScannerUITests/`: a test that taps through the main screens. It also runs on GitHub with every build, which keeps the screenshots for a week.
- `MTGCore/`: card reading, Scryfall access, sorting, filtering, binders and decks, import, export and storage. It has no iOS dependencies; test it with `swift test --package-path MTGCore`.

This is unofficial fan work, not affiliated with Wizards of the Coast or Scryfall.
