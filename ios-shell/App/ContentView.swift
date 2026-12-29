import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var session: GameSession
    @StateObject private var controller = ControllerManager()
    @State private var showingImporter = false
    @State private var importerIsFolder = false
    @State private var gamePadMode: GamePadLayout.Mode = .strip
    @State private var lastTouch: GamePadTouch?

    var body: some View {
        ZStack {
            MetalPlaceholderView()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()
                if gamePadMode != .hidden {
                    gamePadSurface
                }
                statusCard
                    .padding()
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            // Separate folder vs file pickers: mixing .folder with file
            // types makes iOS grey out .wua files (reported on device
            // 2026-12-29). .item fallback lets any file be picked;
            // GameDump validation rejects non-.wua selections.
            allowedContentTypes: importerIsFolder
                ? [.folder]
                : [UTType(filenameExtension: "wua") ?? .data, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                session.importDump(from: url)
            }
        }
    }

    /// Touch GamePad surface (painting/cards/cutouts). Reports normalised
    /// coordinates via GamePadTouchModel; the runtime consumes them in
    /// Phase 3/4.
    private var gamePadSurface: some View {
        GeometryReader { geometry in
            RoundedRectangle(cornerRadius: 12)
                .fill(.ultraThinMaterial)
                .overlay(
                    Text(touchLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                )
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            lastTouch = GamePadLayout.normalisedTouch(
                                location: value.location, in: geometry.size, isDown: true)
                        }
                        .onEnded { value in
                            lastTouch = GamePadLayout.normalisedTouch(
                                location: value.location, in: geometry.size, isDown: false)
                        }
                )
        }
        .frame(height: 120)
        .padding(.horizontal)
    }

    private var touchLabel: String {
        guard let touch = lastTouch else {
            return "GamePad touch surface — tap/drag to test"
        }
        return "GamePad touch: \(Int(touch.pixelX)), \(Int(touch.pixelY))"
            + (touch.isDown ? " (down)" : " (up)")
    }

    private var statusCard: some View {
        VStack(spacing: 12) {
            Text("Color Splash — native iOS (Phase 1b shell)")
                .font(.headline)
            Text(statusText)
                .font(.subheadline)
                .multilineTextAlignment(.center)

            if let warnings = session.dumpInfo?.warnings, !warnings.isEmpty {
                ForEach(warnings, id: \.self) { warning in
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }

            InputPlaceholderView(controller: controller)

            HStack(spacing: 12) {
                Button("Import .wua") {
                    importerIsFolder = false
                    showingImporter = true
                }
                .buttonStyle(.bordered)

                Button("Import folder") {
                    importerIsFolder = true
                    showingImporter = true
                }
                .buttonStyle(.bordered)

                Button(session.state == .running ? "Pause" : "Launch") {
                    if session.state == .running {
                        session.pause()
                    } else {
                        session.launch()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.state == .noDumpImported)
            }

            Picker("GamePad layout", selection: $gamePadMode) {
                ForEach(GamePadLayout.Mode.allCases, id: \.self) { mode in
                    Text(mode.rawValue.capitalized).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var statusText: String {
        switch session.state {
        case .noDumpImported:
            return "No dump imported yet. Pick your own decrypted dump folder "
                + "(code/content/meta) or .wua — Europe v0 expected."
        case .importing(let progress):
            return "Importing… \(Int(progress * 100))%"
        case .readyToLaunch:
            return "Dump staged: \(session.dumpInfo?.summary ?? "in container"). "
                + "Runtime not linked yet (Phase 2–3)."
        case .running:
            return "Placeholder surface running. The real runtime links in Phase 3."
        case .paused:
            return "Paused."
        case .failed(let message):
            return "Failed: \(message)"
        }
    }
}
