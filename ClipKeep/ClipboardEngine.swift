import SwiftUI
import Carbon

// MARK: - App Entry Point

@main
struct ClipKeepApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover = NSPopover()
    private let engine = ClipboardEngine()
    private var eventMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBarIcon()
        setupPopover()
        setupGlobalHotKey()
        setupOutsideClickMonitor()
        setupPasteAndClose()
    }

    // MARK: Menu Bar

    private func setupMenuBarIcon() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "ClipKeep")
            button.action = #selector(togglePopover)
            button.target = self
        }
    }

    // MARK: Popover

    private func setupPopover() {
        popover.contentSize = NSSize(width: 320, height: 440)
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: ContentView(engine: engine)
        )
    }

    @objc func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func closePopover() {
        popover.performClose(nil)
        engine.searchText = ""
    }

    // MARK: Global Hotkey (⌘⇧V)

    private func setupGlobalHotKey() {
        var hotKeyRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x434C504B), id: 1) // 'CLPK'
        let modifiers: UInt32 = UInt32(cmdKey | shiftKey)
        let keyCode: UInt32 = 9  // 'V' key

        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            NotificationCenter.default.post(name: .clipKeepHotKeyPressed, object: nil)
            return noErr
        }, 1, &eventSpec, nil, nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(togglePopover),
            name: .clipKeepHotKeyPressed,
            object: nil
        )
    }

    // MARK: Paste and Close

    private func setupPasteAndClose() {
        NotificationCenter.default.addObserver(
            forName: .clipKeepPasteAndClose,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.closePopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let src = CGEventSource(stateID: .hidSystemState)
                let keyDown = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true)
                keyDown?.flags = .maskCommand
                keyDown?.post(tap: .cgAnnotatedSessionEventTap)
                let keyUp = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false)
                keyUp?.flags = .maskCommand
                keyUp?.post(tap: .cgAnnotatedSessionEventTap)
            }
        }
    }

    // MARK: Click-outside-to-dismiss

    private func setupOutsideClickMonitor() {
        eventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.closePopover()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

// MARK: - Helpers

extension Notification.Name {
    static let clipKeepHotKeyPressed = Notification.Name("clipKeepHotKeyPressed")
    static let clipKeepPasteAndClose = Notification.Name("clipKeepPasteAndClose")
}

// MARK: - ContentView

struct ContentView: View {
    @ObservedObject var engine: ClipboardEngine
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            headerView
            Divider()
            searchBar
            Divider()
            listView
        }
        .frame(width: 320, height: 440)
        .onAppear { searchFocused = true }
    }

    // MARK: Header

    private var headerView: some View {
        HStack {
            Text("ClipKeep")
                .font(.headline)
            Spacer()
            Text("\(engine.history.count)/100")
                .font(.caption)
                .foregroundColor(.secondary)
            Button(role: .destructive) {
                engine.clearAll()
            } label: {
                Image(systemName: "trash")
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Clear all history (keeps pinned)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.secondary)
            TextField("Search history…", text: $engine.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
            if !engine.searchText.isEmpty {
                Button { engine.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
    }

    // MARK: List

    @ViewBuilder
    private var listView: some View {
        if engine.filteredHistory.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                List(engine.filteredHistory) { item in
                    ClipRowView(item: item, engine: engine)
                        .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                }
                .listStyle(.plain)
                .onChange(of: engine.filteredHistory.first?.id) { newID in
                    guard let id = newID else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .top) }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 36))
                .foregroundColor(.secondary)
            Text(engine.searchText.isEmpty ? "Copy something to start" : "No results")
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Row View

struct ClipRowView: View {
    let item: ClipboardItem
    @ObservedObject var engine: ClipboardEngine
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            // Pin indicator
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundColor(.orange)
            }

            // Content
            if item.type == .image, let img = item.nsImage {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 80)
                    .cornerRadius(4)
            } else {
                Text(item.content
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ")
                )
                .font(.system(.body, design: .default))
                .lineLimit(2)
            }

            Spacer()

            // Action buttons on hover
            if isHovered {
                HStack(spacing: 6) {
                    Button {
                        engine.togglePin(item)
                    } label: {
                        Image(systemName: item.isPinned ? "pin.slash" : "pin")
                            .font(.caption)
                            .foregroundColor(item.isPinned ? .orange : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(item.isPinned ? "Unpin" : "Pin")

                    Button {
                        engine.delete(item)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Delete")
                }
                .transition(.opacity)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .background(
            item.isPinned
                ? Color.orange.opacity(isHovered ? 0.12 : 0.06)
                : Color.accentColor.opacity(isHovered ? 0.1 : 0)
        )
        .cornerRadius(6)
        .onHover { isHovered = $0 }
        .onTapGesture {
            engine.select(item)
            NotificationCenter.default.post(name: .clipKeepPasteAndClose, object: nil)
        }
        .animation(.easeInOut(duration: 0.1), value: isHovered)
    }
}
