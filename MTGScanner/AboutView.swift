import MTGCore
import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var hasCopied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Version", value: AppInfo.version)
                    LabeledContent("Build", value: AppInfo.build)
                    if let date = AppInfo.buildDate {
                        LabeledContent("Built", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let date = AppInfo.expiry {
                        LabeledContent("Stops opening", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button(hasCopied ? "Copied" : "Copy details for reporting a problem") {
                        UIPasteboard.general.string = AppInfo.details
                        hasCopied = true
                    }
                } footer: {
                    Text(AppInfo.expiry == nil ? "The build number goes up with every update."
                        : "The build number goes up with every update. Install the app again before the date it stops opening.")
                }

                Section("What's new in \(AppInfo.version)") {
                    Text("Group a deck's cards by color or binder, and check each one off as you get it out or put it back.")
                    Text("Cards you don't choose a binder for now go in a default binder. The ones that weren't in a binder have moved there.")
                    Text("Tap a suggested card to read it, and swipe to see the others.")
                }

                Section("How to") {
                    topic("Scan cards", "camera.viewfinder", """
                        Fit the card inside the frame and hold still. The frame turns yellow while reading and green when the card is added. Avoid glare on the bottom left corner, where the set and number are.

                        If the app can't tell which printing you have, pick it from the list. If it picks the wrong one, tap “Wrong printing?” right after scanning.

                        If a card won't scan, tap + in your collection and type the set code and number from its bottom left corner, such as HOB 247.

                        The same card isn't counted twice while it stays in view. For another copy, tap + or move the phone away for 2 seconds first.
                        """)
                    topic("Use the Foil switch", "sparkles", """
                        The camera can't see whether a card is foil. Turn Foil on before scanning foil cards so they get the foil price, and off again afterwards.

                        To fix a card later, open it and change Finish. If only some of your copies are foil, use “Change just some copies”.
                        """)
                    topic("Change several cards", "checkmark.circle", """
                        Press and hold a card and choose Select, then tap the others. You can move them, change their condition or delete them together.
                        """)
                    topic("Build a deck", "rectangle.stack", """
                        In Binders & Decks, tap New deck. Then use the links in the deck to choose a commander and add cards.

                        For help, tap Suggest cards. It looks at what the deck lacks and explains each pick. “Fill the deck from my cards” makes a whole deck you can then change. Check the balance shows what to improve.

                        To improve a deck, tap Suggest swaps. If you'd rather not lose a card, tap “Keep my card” and it won't be picked again. Tap a card to read it, and swipe to compare the two.

                        In a full deck, tapping + on a suggested card asks which card to take out for it.

                        To change several cards, press and hold one and choose Select. Remove takes them out of the deck, Move puts the copies the deck uses in a binder, and Keep stops Suggest swaps from picking them.

                        To get the cards out or put them back, set “Group cards by” to Binder or Color and tap the circle beside each card. Don't move the cards to another binder in the app, so it remembers where they belong.

                        To build the deck around a card, tap it in the deck and turn on “Build around this card”.

                        To include cards you don't own, turn off “Only cards I own”. They're marked “Need”, with a price.

                        The basic lands to use are worked out from your cards. To choose them yourself, turn off “Work out lands for me”.
                        """)
                    topic("Build a prerelease deck", "shippingbox", """
                        Make a new deck and choose Prerelease. The app adds a binder for it. In the deck, tap “Scan the cards you opened” and scan everything from your packs.

                        Then tap Suggest cards. Your best color pairs are at the top. Choose one and tap “Fill the deck from my cards”, or pick cards yourself. The event provides the basic lands.
                        """)
                    topic("Add a deck you already have", "square.stack.3d.up", """
                        Make a binder for it, tap “Scan cards into this binder”, and scan every card. Then tap “Make a deck from this binder”.

                        A binder is where cards are kept. A deck is a list of cards to play with, which can be checked, balanced and exported.
                        """)
                    topic("Use binders", "books.vertical", """
                        They record where each card is kept. To scan straight into one, open it and tap “Scan cards into this binder”.

                        Cards go in the default binder unless you choose another. Press and hold a binder to rename it or make it the default.

                        To build a deck from certain binders only, open the deck and choose them under “Use cards from”.

                        If you delete a binder, its cards go to the default one.
                        """)
                    topic("Back up your cards", "square.and.arrow.up", """
                        Your cards are stored only on this iPhone. Every now and then, choose Export from the ⋯ menu in your collection, pick Full backup, and save the file somewhere else.

                        To restore, choose Import from the same menu and pick the file.
                        """)
                    topic("Update the app", "arrow.down.app", """
                        Export a backup first. Then install the new file over the app with the same Apple ID.

                        Don't delete the app first, because that deletes your cards.
                        """)
                }

                Section {
                    Link("Scryfall", destination: URL(string: "https://scryfall.com")!)
                } header: {
                    Text("Credits")
                } footer: {
                    Text("Card data, pictures and prices come from Scryfall. This is unofficial fan work, not affiliated with Scryfall or Wizards of the Coast.")
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func topic(_ title: String, _ symbol: String, _ text: String) -> some View {
        DisclosureGroup {
            Text(text).font(.subheadline)
        } label: {
            Label(title, systemImage: symbol)
        }
    }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    /// Added by the GitHub build.
    static var buildDate: Date? { Bundle.main.object(forInfoDictionaryKey: "BuildDate") as? Date }

    static let expiry: Date? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap(ProvisioningProfile.expiry)

    @MainActor static var details: String {
        var system = utsname()
        uname(&system)
        // A model code such as "iPhone16,1".
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "MTG Scanner \(version) (build \(build)), \(model), iOS \(UIDevice.current.systemVersion)"
    }
}
