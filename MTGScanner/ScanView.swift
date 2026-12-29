import AVFoundation
import MTGCore
import SwiftUI

struct ScanView: View {
    @Environment(CollectionStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @AppStorage("currency") private var currency = Currency.usd
    @State private var model = ScanModel()
    @State private var cameraAllowed: Bool?
    @State private var isVisible = false
    @State private var isAddingByName = false
    @State private var isShowingLog = false
    @State private var isShowingBanner = false
    /// The number of added cards when the check mark was last shown.
    @State private var bannerCount = 0
    /// Fixed, because the camera's zoom and the frame would change with the space left over.
    @ScaledMetric private var statusHeight = 116

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Scan")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("\(model.log.items.count) scanned") { isShowingLog = true }.monospacedDigit()
                    }
                }
        }
        .sheet(isPresented: $isShowingLog) { ScanLogView(model: model) }
        .onAppear { isVisible = true }
        .onChange(of: store.scanDestination, initial: true) { _, destination in
            guard let destination else { return }
            model.location = destination
            store.scanDestination = nil
        }
        .onDisappear {
            isVisible = false
            isShowingBanner = false
            model.leave()
        }
        .task { if ScannerCamera.isSupported { cameraAllowed = await ScannerCamera.requestAccess() } }
        .sheet(isPresented: $isAddingByName) { AddCardView(location: model.location) }
        .sheet(item: $model.choice) { choice in
            NavigationStack {
                PrintingList(likely: choice.likely, printings: choice.others) { model.pick($0, for: choice, store: store) }
                    .navigationTitle("Which \(choice.name)?")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Skip") { model.choice = nil } } }
            }
        }
        .onChange(of: store.locations) {
            if store.library.location(model.location) == nil { model.location = nil }
        }
        .sensoryFeedback(.success, trigger: model.addedCount)
        .task(id: model.addedCount) {
            // This also runs each time the screen comes back, when there may be no new card.
            guard model.addedCount != bannerCount else { return }
            bannerCount = model.addedCount
            withAnimation(.spring(duration: 0.25)) { isShowingBanner = true }
            if case .added(let id) = model.status, let entry = store.entry(id) {
                AccessibilityNotification.Announcement("Added \(entry.name)").post()
            }
            // Another scan cancels this and starts again.
            guard (try? await Task.sleep(for: .seconds(Self.bannerSeconds))) != nil else { return }
            withAnimation { isShowingBanner = false }
        }
    }

    private static var bannerSeconds: Double {
        #if DEBUG
        // UI tests check the screen about once a second, so they could miss a short check mark.
        if ProcessInfo.processInfo.environment["SAMPLE_CARD"] != nil { return 10 }
        #endif
        return 1.5
    }

    @ViewBuilder private var content: some View {
        if !ScannerCamera.isSupported {
            unavailable("Scanning isn't supported on this device")
        } else if cameraAllowed == false {
            unavailable("Camera access is off", settings: true)
        } else if cameraAllowed == true {
            VStack(spacing: 0) {
                camera
                panel
            }
        }
    }

    private func unavailable(_ title: String, settings: Bool = false) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "camera")
        } description: {
            Text("You can still add cards by name or number.")
        } actions: {
            Button("Add by name or number") { isAddingByName = true }
            if settings {
                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            }
        }
    }

    private var camera: some View {
        GeometryReader { geometry in
            let frame = cardFrame(in: geometry.size)
            ScannerCamera(cardFrame: frame, isActive: isVisible && scenePhase == .active && model.choice == nil && !isAddingByName && !isShowingLog) {
                model.look($0, store: store)
            }
            .accessibilityElement()
            .accessibilityLabel("Camera") // only the picture, so that the check mark's text is still read out
            .overlay {
                RoundedRectangle(cornerRadius: frame.width * 0.05)
                    .stroke(frameColor, lineWidth: model.phase == .empty ? 3 : 8)
                    .shadow(radius: 3)
                    .overlay { if isShowingBanner { banner } else if model.suggestsMoreCopies { repeatHint } }
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .animation(.easeOut(duration: 0.15), value: model.phase)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
    }

    private var frameColor: Color {
        switch model.phase {
        case .empty: .white
        case .reading: .yellow
        case .done: .green
        case .failed: .red
        }
    }

    @ViewBuilder private var banner: some View {
        if case .added(let id) = model.status, let entry = store.entry(id) {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 72)).foregroundStyle(.white, .green)
                Text("Added").font(.title.bold())
                Text(entry.name).font(.headline)
                Text("\(entry.setName) #\(entry.collectorNumber)").font(.subheadline)
            }
            .multilineTextAlignment(.center)
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding()
            .transition(.scale(scale: 0.7).combined(with: .opacity))
        }
    }

    private var repeatHint: some View {
        VStack(spacing: 8) {
            Image(systemName: "plus.square.on.square").font(.system(size: 48)).foregroundStyle(.orange)
            Text("Same card?").font(.title.bold())
            Text("Tap + to add another").font(.headline)
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding()
        .transition(.opacity)
    }

    /// The largest card-shaped (63 by 88 mm) box that fits with a margin.
    private func cardFrame(in size: CGSize) -> CGRect {
        let width = max(0, min(size.width - 40, (size.height - 40) * 63 / 88))
        let height = width * 88 / 63
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private var panel: some View {
        VStack(spacing: 12) {
            status.frame(maxWidth: .infinity).frame(height: statusHeight)
            HStack {
                Toggle("Foil", isOn: $model.foil).fixedSize()
                Spacer()
                Picker("Condition", selection: $model.condition) {
                    ForEach(Condition.allCases, id: \.self) { Text($0.rawValue) }
                }
            }
            if !store.locations.isEmpty {
                LabeledContent("Put cards in") {
                    LocationPicker(title: "Put cards in", selection: $model.location)
                }
            }
        }
        .padding()
        .background(.background)
    }

    @ViewBuilder private var status: some View {
        switch model.status {
        case .looking:
            Text(model.phase == .reading ? "Reading, hold still…" : "Fit a card inside the frame").foregroundStyle(.secondary)
        case .lookingUp(let name):
            HStack(spacing: 8) {
                ProgressView()
                Text("Looking up \(name)…")
            }
        case .failed(let message):
            VStack {
                Text(message).multilineTextAlignment(.center)
                HStack(spacing: 24) {
                    Button("Try again") { model.retry() }
                    Button("Add by name or number") { isAddingByName = true }
                }
            }
        case .added(let id):
            if let entry = store.entry(id) {
                VStack(spacing: 8) {
                    CardRow(entry: entry, currency: currency)
                        .lineLimit(1)
                    HStack {
                        Text(model.isRepeat ? "Already added. You have \(entry.quantity)" : "You have \(entry.quantity)")
                        Spacer()
                        Button("Wrong printing?") { model.correct(entry, store: store) }
                        Stepper("Copies") {
                            model.changeCopies(of: entry, by: 1, store: store)
                        } onDecrement: {
                            model.changeCopies(of: entry, by: -1, store: store)
                        }
                        .labelsHidden()
                    }
                    .font(.subheadline)
                }
            } else {
                Text("Removed. Scan the next card.").foregroundStyle(.secondary)
            }
        }
    }
}
