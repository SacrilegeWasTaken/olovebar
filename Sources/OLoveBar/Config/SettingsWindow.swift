import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum SettingsPane: String, CaseIterable {
    case bar = "Bar & Notch"
    case widgets = "Widgets"
    case notifications = "Notifications"
    case integrations = "Integrations"

    var toolbarIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier(rawValue)
    }

    var symbolName: String {
        switch self {
        case .bar: "macwindow"
        case .widgets: "square.grid.2x2"
        case .notifications: "bell"
        case .integrations: "link"
        }
    }

    var contentHeight: CGFloat {
        switch self {
        case .bar: 420
        case .widgets: 500
        case .notifications: 240
        case .integrations: 460
        }
    }
}

/// Presents the settings window and temporarily enables keyboard focus for the accessory app.
@MainActor
final class ConfigWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private let config: Config
    private var window: NSWindow?
    private var hasActivationLease = false

    init(config: Config) {
        self.config = config
    }

    func show() {
        let window: NSWindow
        if let existingWindow = self.window {
            window = existingWindow
        } else {
            window = makeWindow()
            self.window = window
        }

        if !hasActivationLease {
            AccessoryActivation.shared.acquire()
            hasActivationLease = true
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if hasActivationLease {
            AccessoryActivation.shared.release()
            hasActivationLease = false
        }
    }

    private func makeWindow() -> NSWindow {
        let contentSize = NSSize(width: 520, height: SettingsPane.bar.contentHeight)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "OLoveBar Settings"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: SettingsView(config: config, pane: .bar)
        )

        let toolbar = NSToolbar(identifier: "OLoveBarSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbarStyle = .preference
        window.toolbar = toolbar
        toolbar.selectedItemIdentifier = SettingsPane.bar.toolbarIdentifier
        window.setContentSize(contentSize)
        window.center()
        return window
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPane.allCases.map(\.toolbarIdentifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let pane = SettingsPane(rawValue: identifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = pane.rawValue
        item.image = NSImage(systemSymbolName: pane.symbolName, accessibilityDescription: pane.rawValue)
        item.target = self
        item.action = #selector(selectPane(_:))
        return item
    }

    @objc private func selectPane(_ sender: NSToolbarItem) {
        guard let pane = SettingsPane(rawValue: sender.itemIdentifier.rawValue),
              let window,
              let hosting = window.contentViewController as? NSHostingController<SettingsView>,
              hosting.rootView.pane != pane else { return }
        let paneConfig = (pane == .integrations || pane == .notifications) ? Config.shared : config
        hosting.rootView = SettingsView(config: paneConfig, pane: pane)
        window.toolbar?.selectedItemIdentifier = sender.itemIdentifier
        let currentFrame = window.frame
        let content = NSRect(x: 0, y: 0, width: currentFrame.width, height: pane.contentHeight)
        let height = window.frameRect(forContentRect: content).height
        let originY = max(window.screen?.visibleFrame.minY ?? currentFrame.minY, currentFrame.maxY - height)
        window.setFrame(
            NSRect(x: currentFrame.minX, y: originY, width: currentFrame.width, height: height),
            display: true,
            animate: window.isKeyWindow
        )
    }
}

private struct SettingsView: View {
    @ObservedObject var config: Config
    let pane: SettingsPane
    @ObservedObject private var notesModel = GlobalModels.shared.notesModel
    @State private var notionToken = ""
    @State private var notionDatabaseID = ""
    @State private var notionSourceInput = ""
    @State private var notionSourceName = ""
    @State private var notionSearch = ""
    @State private var showNotionConnectionForm = false
    @State private var renamingNotionSource: String?
    @State private var renamedNotionSource = ""
    @State private var removingNotionSource: String?
    @State private var confirmNotionSourceRemoval = false
    @State private var integrationError: String?
    @State private var confirmRemoteConflicts = false
    @State private var confirmLocalConflicts = false
    @State private var retryNotionCreate: PendingNotionCreate?
    @State private var confirmNotionCreateRetry = false
    @State private var draggedWidget: String?
    @State private var notificationPermissionGranted: Bool?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                switch pane {
                case .bar:
                    barSettings
                case .widgets:
                    widgetSettings
                case .notifications:
                    notificationSettings
                case .integrations:
                    integrationSettings
                }
            }
            .formStyle(.grouped)
            .id(pane)

            Divider()
            HStack {
                Text("Version \(AppVersion.current)")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Save", action: config.save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .onAppear {
            notionSourceInput = config.notionDataSourceID
            showNotionConnectionForm = config.notionSources.isEmpty
        }
    }

    @ViewBuilder private var barSettings: some View {
        Section("Menu Bar") {
            SettingsStepper("Height", value: $config.barHeight, range: 20...80, step: 0.5)
            SettingsStepper("Horizontal Padding", value: $config.barHorizontalCut, range: 0...50, step: 0.5)
            SettingsStepper("Vertical Padding", value: $config.barVerticalCut, range: 0...50, step: 0.5)
            SettingsStepper("Corner Radius", value: $config.windowCornerRadius, range: 0...40)
            SettingsStepper("Glass Variant", value: $config.windowGlassVariant, range: 0...19)
        }

        Section("Notch") {
            SettingsStepper("Minimum Width", value: $config.notchMinimumWidth, range: 350...1200)
        }

        Section("Behavior") {
            Toggle("Hide in Full Screen", isOn: $config.hideWindowOnFullScreen)
        }
    }

    @ViewBuilder private var widgetSettings: some View {
        Section("Preview") {
            HStack(spacing: 4) {
                widgetPreview(config.leftWidgetOrder)
                Spacer(minLength: 4)
                widgetPreview(config.rightWidgetOrder)
            }
            .padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text("Drag rows below to rearrange widgets. Open settings from a display to edit its layout.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Appearance") {
            SettingsStepper("Glass Variant", value: $config.widgetGlassVariant, range: 0...19)
            SettingsStepper("Height", value: $config.widgetHeight, range: 0...200, step: 0.5)
            SettingsStepper("Corner Radius", value: $config.widgetCornerRadius, range: 0...80)
        }

        Section("AeroSpace") {
            ColorPicker("Focused Workspace Start Color", selection: aerospaceColorBinding($config.aerospaceHighlightColor), supportsOpacity: false)
            ColorPicker("Focused Workspace End Color", selection: aerospaceColorBinding($config.aerospaceHighlightEndColor), supportsOpacity: false)
            SettingsStepper("Gradient Opacity 1", value: $config.aerospaceGradientOpacity1, range: 0...1, step: 0.05)
            SettingsStepper("Gradient Opacity 2", value: $config.aerospaceGradientOpacity2, range: 0...1, step: 0.05)
            SettingsStepper("Gradient Opacity 3", value: $config.aerospaceGradientOpacity3, range: 0...1, step: 0.05)
        }

        Section("Widths") {
            SettingsStepper("Apple Logo", value: $config.appleLogoWidth, range: 20...100)
            SettingsStepper("AeroSpace", value: $config.aerospaceWidth, range: 20...100)
            SettingsStepper("Active App", value: $config.activeAppWidth, range: 20...100)
            SettingsStepper("Date & Time", value: $config.dateTimeWidth, range: 50...250)
            SettingsStepper("Wi-Fi", value: $config.wifiWidth, range: 2...150)
            SettingsStepper("Battery", value: $config.batteryWidth, range: 20...150)
            SettingsStepper("Language", value: $config.languageWidth, range: 20...100)
            SettingsStepper("Volume", value: $config.volumeWidth, range: 20...100)
            SettingsStepper("System Metrics", value: $config.systemMetricsWidth, range: 20...100)
        }

        Section("Spacing") {
            SettingsStepper("Right", value: $config.rightSpacing, range: 0...50)
            SettingsStepper("Left", value: $config.leftSpacing, range: 0...50)
        }

        Section("Widgets on the Left") {
            widgetRows(config.leftWidgetOrder, left: true)
            widgetDropArea(left: true)
        }
        Section("Widgets on the Right") {
            widgetRows(config.rightWidgetOrder, left: false)
            widgetDropArea(left: false)
        }
        Section("Notch") {
            Toggle("Player", isOn: $config.showNotchPlayerWidget)
            Toggle("Controls", isOn: $config.showNotchControlsWidget)
            Toggle("App Menu", isOn: $config.showNotchMenuWidget)
            Toggle("Calendar in Notch", isOn: $config.showCalendarWidget)
            Text("Notes in the notch follow the Notes widget setting.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section("Options") {
            Toggle("Show Battery Percentage", isOn: $config.showBatteryPercentage)
            Toggle("Show Volume Percentage", isOn: $config.showVolumePercentage)
            Toggle("Show Wi-Fi Name", isOn: $config.showWiFiName)
        }
    }

    private func widgetDropArea(left: Bool) -> some View {
        Text("Drop here to move to the end")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 24)
            .contentShape(Rectangle())
            .onDrop(of: [UTType.text], isTargeted: nil) { _ in
                guard let widget = draggedWidget else { return false }
                config.leftWidgetOrder.removeAll { $0 == widget }
                config.rightWidgetOrder.removeAll { $0 == widget }
                if left { config.leftWidgetOrder.append(widget) }
                else { config.rightWidgetOrder.append(widget) }
                draggedWidget = nil
                return true
            }
    }

    @ViewBuilder
    private func widgetPreview(_ order: [String]) -> some View {
        ForEach(order.filter { widgetVisibility($0).wrappedValue }, id: \.self) { widget in
            Text(widgetName(widget))
                .font(.system(size: 9))
                .lineLimit(1)
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 4))
        }
    }

    @ViewBuilder
    private func widgetRows(_ order: [String], left: Bool) -> some View {
        ForEach(Array(order.enumerated()), id: \.element) { index, widget in
            HStack {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .help("Drag to rearrange widgets")
                Toggle(widgetName(widget), isOn: widgetVisibility(widget))
                Spacer()
                Button { moveWidget(widget, left: left, offset: -1) } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0).help("Move earlier")
                Button { moveWidget(widget, left: left, offset: 1) } label: { Image(systemName: "chevron.down") }
                    .disabled(index == order.count - 1).help("Move later")
                Button { moveWidgetAcross(widget, fromLeft: left) } label: {
                    Image(systemName: left ? "arrow.right" : "arrow.left")
                }.help(left ? "Move to right side" : "Move to left side")
            }
            .onDrag {
                draggedWidget = widget
                return NSItemProvider(object: widget as NSString)
            }
            .onDrop(of: [UTType.text], delegate: WidgetDropDelegate(
                target: widget, left: left, config: config, draggedWidget: $draggedWidget
            ))
        }
    }

    private func widgetName(_ widget: String) -> String {
        switch widget {
        case "apple": "Apple Logo"
        case "aerospace": "AeroSpace"
        case "active_app": "Active App"
        case "notes": "Notes"
        case "system_metrics": "System Metrics"
        case "wifi": "Wi-Fi"
        case "battery": "Battery"
        case "language": "Language"
        case "volume": "Volume"
        case "date_time": "Date & Time"
        default: widget
        }
    }

    private func widgetVisibility(_ widget: String) -> Binding<Bool> {
        switch widget {
        case "apple": $config.showAppleLogoWidget
        case "aerospace": $config.showAerospaceWidget
        case "active_app": $config.showActiveAppWidget
        case "notes": $config.showNotesWidget
        case "system_metrics": $config.showSystemMetricsWidget
        case "wifi": $config.showWiFiWidget
        case "battery": $config.showBatteryWidget
        case "language": $config.showLanguageWidget
        case "volume": $config.showVolumeWidget
        case "date_time": $config.showDateTimeWidget
        default: .constant(false)
        }
    }

    private func moveWidget(_ widget: String, left: Bool, offset: Int) {
        var order = left ? config.leftWidgetOrder : config.rightWidgetOrder
        guard let index = order.firstIndex(of: widget), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        if left { config.leftWidgetOrder = order } else { config.rightWidgetOrder = order }
    }

    private func moveWidgetAcross(_ widget: String, fromLeft: Bool) {
        if fromLeft {
            config.leftWidgetOrder.removeAll { $0 == widget }
            config.rightWidgetOrder.append(widget)
        } else {
            config.rightWidgetOrder.removeAll { $0 == widget }
            config.leftWidgetOrder.append(widget)
        }
    }

    private var integrationSettings: some View {
        Group {
            Section("Notion Tasks") {
                Text("Use a dedicated database with Name, Date, Done, Notes, and Local ID properties.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("For comments, enable Read comments and Insert comments for the Notion integration.")
                    .font(.caption).foregroundStyle(.secondary)
                Link("Notion setup guide", destination: URL(string: "https://developers.notion.com/guides/notion-api/quick-start")!)
                Toggle("Enable Notion Sync", isOn: $config.notionEnabled)
                    .onChange(of: config.notionEnabled) { _, enabled in
                        if enabled {
                            enableNotionSync()
                        } else {
                            notesModel.configureNotion(token: nil, dataSourceID: nil)
                            config.save()
                            integrationError = nil
                        }
                    }
                notionDatabaseList
                Button(showNotionConnectionForm ? "Hide Connection Fields" : "Add Database…") {
                    showNotionConnectionForm.toggle()
                    notionToken = ""
                    integrationError = nil
                    if showNotionConnectionForm {
                        notionSourceInput = ""
                        notionSourceName = ""
                        notionDatabaseID = ""
                    }
                }
                if !showNotionConnectionForm, !config.notionDataSourceID.isEmpty {
                    Button("Update Token…") {
                        notionSourceInput = config.notionDataSourceID
                        notionSourceName = config.notionSources.first {
                            NotesModel.sameSource($0.key, config.notionDataSourceID)
                        }?.value ?? ""
                        notionDatabaseID = ""
                        showNotionConnectionForm = true
                    }
                }
                if showNotionConnectionForm {
                    TextField("Database Name", text: $notionSourceName)
                    TextField("Data Source ID", text: $notionSourceInput)
                    SecureField("Integration Token", text: $notionToken)
                    Text("Leave the token empty to keep the saved credential. All databases use the same token.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("Database ID", text: $notionDatabaseID)
                    Button("Find Data Source", action: resolveNotionDatabase)
                    Button("Save Connection", action: connectNotion)
                }
                HStack {
                    Button("Sync Now") {
                        integrationError = nil
                        notesModel.syncNotion()
                    }
                    .disabled(!canSyncNotion)
                }
                Text(notionConnectionStatus)
                    .font(.caption).foregroundStyle(.secondary)
                if notesModel.loadFinished {
                    if localOnlyNotesCount > 0 {
                        Text("\(localOnlyNotesCount) local-only note(s) waiting for synchronization.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if preservedLocalNotesCount > 0 {
                        Text("\(preservedLocalNotesCount) preserved local copy/copies will stay on this Mac.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Loading local notes…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Existing local notes sync with the first connected database.")
                    .font(.caption).foregroundStyle(.secondary)
                if !pendingNotionCreates.isEmpty {
                    Text("Check these notes in Notion before retrying: a previous send may have succeeded.")
                        .font(.caption).foregroundStyle(.secondary)
                    if pendingNotionCreates.contains(where: { notesModel.notionCreateInFlight.contains($0.id) }) {
                        Text("A request may still be in progress. Sync again to check for its Local ID; if it remains absent, restart the app and inspect Notion before retrying.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(pendingNotionCreates) { note in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.title).lineLimit(1)
                                Text(note.dateKey).font(.caption).foregroundStyle(.secondary)
                                Text("Local ID: \(note.id.uuidString.lowercased())")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            Button("Retry…") {
                                retryNotionCreate = note
                                confirmNotionCreateRetry = true
                            }
                            .disabled(!canSyncNotion || notesModel.notionTask != nil ||
                                      notesModel.notionCreateInFlight.contains(note.id) || notesModel.notionStatus == "Syncing…")
                        }
                    }
                }
                if !possibleDuplicateNotionNotes.isEmpty {
                    Text("Possible duplicates: compare these notes with the original Notion database. If a task is the same, set its Local ID in Notion to the value below. If it is a different task, rename this note and sync again.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(possibleDuplicateNotionNotes) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title).lineLimit(1)
                            Text(note.dateKey).font(.caption).foregroundStyle(.secondary)
                            Text("Local ID: \(note.id.uuidString.lowercased())")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                HStack {
                    Button("Keep Notion Versions") { confirmRemoteConflicts = true }
                    Button("Keep Local Versions") { confirmLocalConflicts = true }
                }
                .disabled(!canSyncNotion)
                Text("Conflict resolution keeps a local copy of the other version.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Remove Saved Token") {
                    do {
                        try NotionCredentials.delete()
                        config.notionEnabled = false
                        notesModel.configureNotion(token: nil, dataSourceID: nil)
                        config.save()
                        integrationError = nil
                    } catch { integrationError = error.localizedDescription }
                }
            }
            Section("System Calendar") {
                Button("Open Calendar Access") { GlobalModels.shared.calendarModel.activate() }
            }
        }
        .alert("Keep Notion versions?", isPresented: $confirmRemoteConflicts) {
            Button("Keep Notion Versions") { notesModel.acceptRemoteConflicts() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Conflicting local changes will be preserved as separate local notes.")
        }
        .alert("Keep local versions?", isPresented: $confirmLocalConflicts) {
            Button("Keep Local Versions", role: .destructive) { notesModel.retryLocalConflicts() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Conflicting Notion versions will be saved as local notes before updating Notion.")
        }
        .alert("Retry creating this note?", isPresented: $confirmNotionCreateRetry, presenting: retryNotionCreate) { note in
            Button("Retry Creating", role: .destructive) {
                notesModel.retryUncertainNotionCreate(id: note.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { note in
            Text("First check the original Notion database for ‘\(note.title)’ on \(note.dateKey), including its Local ID. Retry only if the note is absent; otherwise a duplicate may be created.")
        }
        .alert("Remove this database?", isPresented: $confirmNotionSourceRemoval) {
            Button("Remove", role: .destructive) { removeNotionDatabase() }
            Button("Cancel", role: .cancel) { removingNotionSource = nil }
        } message: {
            Text("The connection will be removed. Notes and pending changes remain on this Mac and can sync again if the database is reconnected. Nothing is deleted from Notion.")
        }
    }

    private var filteredNotionSources: [String] {
        let query = notionSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return config.notionSources.keys.filter { id in
            query.isEmpty || id.localizedCaseInsensitiveContains(query) ||
                (config.notionSources[id] ?? "").localizedCaseInsensitiveContains(query)
        }.sorted {
            let first = config.notionSources[$0] ?? $0
            let second = config.notionSources[$1] ?? $1
            let order = first.localizedStandardCompare(second)
            return order == .orderedSame ? $0 < $1 : order == .orderedAscending
        }
    }

    private var notionDatabaseList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Databases").font(.headline)
                Spacer()
                Text("\(config.notionSources.count)").foregroundStyle(.secondary)
            }
            if config.notionSources.isEmpty {
                Text("No databases connected.").foregroundStyle(.secondary)
            } else {
                TextField("Search databases", text: $notionSearch)
                if filteredNotionSources.isEmpty {
                    Text("No matching databases.").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(filteredNotionSources, id: \.self) { id in
                                notionDatabaseRow(id)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180)
                }
            }
        }
    }

    private func notionDatabaseRow(_ id: String) -> some View {
        HStack {
            if renamingNotionSource == id {
                TextField("Database Name", text: $renamedNotionSource)
                Button("Save") { renameNotionDatabase(id) }
                    .disabled(renamedNotionSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { renamingNotionSource = nil }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(config.notionSources[id] ?? id).lineLimit(1)
                        if NotesModel.sameSource(id, config.notionDataSourceID) {
                            Text("Active").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text(id).font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1)
                }
                Spacer()
                if !NotesModel.sameSource(id, config.notionDataSourceID) {
                    Button("Select") { selectNotionDatabase(id) }
                }
                Button("Rename") {
                    renamedNotionSource = config.notionSources[id] ?? ""
                    renamingNotionSource = id
                }
                Button("Remove…") {
                    removingNotionSource = id
                    confirmNotionSourceRemoval = true
                }
            }
        }
        .buttonStyle(.borderless)
    }

    private func renameNotionDatabase(_ id: String) {
        let name = renamedNotionSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, config.notionSources[id] != nil else { return }
        config.notionSources[id] = name
        config.save()
        renamingNotionSource = nil
    }

    private func selectNotionDatabase(_ id: String) {
        guard config.notionSources[id] != nil else { return }
        config.notionDataSourceID = id
        config.save()
        if config.notionEnabled {
            enableNotionSync()
        } else {
            integrationError = nil
        }
    }

    private func removeNotionDatabase() {
        guard let id = removingNotionSource, config.notionSources[id] != nil else { return }
        let wasActive = config.removeNotionSource(id)
        removingNotionSource = nil
        if renamingNotionSource == id { renamingNotionSource = nil }
        if wasActive {
            if let next = config.notionSources.keys.first(where: { NotesModel.sameSource($0, config.notionDataSourceID) }) {
                selectNotionDatabase(next)
                return
            }
            config.notionEnabled = false
            notesModel.configureNotion(token: nil, dataSourceID: nil)
            integrationError = nil
        }
        config.save()
    }

    private func enableNotionSync() {
        do {
            guard !config.notionDataSourceID.isEmpty,
                  let token = try NotionCredentials.load(), !token.isEmpty else {
                showNotionConnectionForm = true
                integrationError = "Add a database and save an integration token to enable sync."
                config.save()
                return
            }
            notesModel.configureNotion(token: token, dataSourceID: config.notionDataSourceID)
            integrationError = nil
            config.save()
        } catch {
            integrationError = error.localizedDescription
        }
    }

    private func resolveNotionDatabase() {
        do {
            let entered = notionToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let token = entered.isEmpty ? try NotionCredentials.load() : entered,
                  !token.isEmpty else {
                integrationError = "Enter a Notion token first."
                return
            }
            let database = notionDatabaseID.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                do {
                    let sourceID = try await NotionClient(token: token, dataSourceID: "")
                        .resolveSingleDataSourceID(databaseID: database)
                    guard showNotionConnectionForm,
                          notionDatabaseID.trimmingCharacters(in: .whitespacesAndNewlines) == database else { return }
                    notionSourceInput = sourceID
                    integrationError = nil
                } catch {
                    guard showNotionConnectionForm,
                          notionDatabaseID.trimmingCharacters(in: .whitespacesAndNewlines) == database else { return }
                    integrationError = error.localizedDescription
                }
            }
        } catch {
            integrationError = error.localizedDescription
        }
    }

    private func connectNotion() {
        do {
            guard let sourceID = normalizedNotionID(notionSourceInput) else {
                integrationError = "Enter a valid Notion data source ID."
                return
            }
            let token = notionToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty { try NotionCredentials.save(token) }
            guard let savedToken = try NotionCredentials.load(), !savedToken.isEmpty else {
                integrationError = "Enter a Notion integration token."
                return
            }
            notionToken = ""
            let existingKey = config.notionSources.keys.first { NotesModel.sameSource($0, sourceID) }
            let existingName = existingKey.flatMap { config.notionSources[$0] }
            if let existingKey { config.notionSources.removeValue(forKey: existingKey) }
            let name = notionSourceName.trimmingCharacters(in: .whitespacesAndNewlines)
            config.notionSources[sourceID] = name.isEmpty ? (existingName ?? String(sourceID.prefix(8))) : name
            if config.notionLocalSourceID.isEmpty { config.notionLocalSourceID = sourceID }
            notionSourceName = ""
            config.notionDataSourceID = sourceID
            config.save()
            notesModel.configureNotion(token: config.notionEnabled ? savedToken : nil,
                                       dataSourceID: sourceID)
            notionSearch = ""
            showNotionConnectionForm = false
            integrationError = nil
        } catch {
            integrationError = error.localizedDescription
        }
    }

    private var localOnlyNotesCount: Int {
        notesModel.notes.values.reduce(0) { count, day in
            count + day.filter { $0.notionSourceID == nil && !$0.notionLocalOnly }.count
        }
    }

    private var preservedLocalNotesCount: Int {
        notesModel.notes.values.reduce(0) { count, day in
            count + day.filter(\.notionLocalOnly).count
        }
    }

    private struct PendingNotionCreate: Identifiable {
        let id: UUID
        let title: String
        let dateKey: String
    }

    private var pendingNotionCreates: [PendingNotionCreate] {
        guard let source = notesModel.notionSourceID else { return [] }
        var result: [PendingNotionCreate] = []
        for (dateKey, day) in notesModel.notes {
            for note in day where note.notionCreatePending && note.notionSourceID == source {
                result.append(PendingNotionCreate(id: note.id, title: note.title, dateKey: dateKey))
            }
        }
        return result.sorted { lhs, rhs in
            lhs.dateKey == rhs.dateKey ? lhs.title < rhs.title : lhs.dateKey < rhs.dateKey
        }
    }

    private var possibleDuplicateNotionNotes: [PendingNotionCreate] {
        guard let source = notesModel.notionSourceID else { return [] }
        var result: [PendingNotionCreate] = []
        for (dateKey, day) in notesModel.notes {
            for note in day where note.notionPossibleDuplicate && (note.notionSourceID == nil || note.notionSourceID == source) {
                result.append(PendingNotionCreate(id: note.id, title: note.title, dateKey: dateKey))
            }
        }
        return result.sorted { lhs, rhs in
            lhs.dateKey == rhs.dateKey ? lhs.title < rhs.title : lhs.dateKey < rhs.dateKey
        }
    }

    private var canSyncNotion: Bool {
        guard config.notionEnabled, notesModel.loadFinished, notesModel.notesWritable,
              notionToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              notesModel.notionToken != nil,
              let source = notesModel.notionSourceID,
              let enteredSource = normalizedNotionID(config.notionDataSourceID) else { return false }
        return source == enteredSource
    }

    private var notionConnectionStatus: String {
        if let integrationError { return integrationError }
        if !notionToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Save Connection to apply the new token."
        }
        return notesModel.notionStatus
    }

    private func normalizedNotionID(_ value: String) -> String? {
        let compact = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "")
        guard compact.utf8.count == 32, compact.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return nil }
        let chars = Array(compact)
        let formatted = "\(String(chars[0..<8]))-\(String(chars[8..<12]))-\(String(chars[12..<16]))-\(String(chars[16..<20]))-\(String(chars[20..<32]))"
        return UUID(uuidString: formatted)?.uuidString.lowercased()
    }

    private var notificationSettings: some View {
        Section("System Banners") {
            Toggle("Control System Notifications", isOn: $config.notificationsEnabled)
            if config.notificationsEnabled, notificationPermissionGranted == false {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Allow OLoveBar to control Notification Center in System Settings → Privacy & Security → \(MenuAccessPermission.current.rawValue).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open System Settings…") {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            SettingsStepper("Horizontal Offset", value: $config.notificationsOffsetX, range: -5000...5000)
            SettingsStepper("Vertical Offset", value: $config.notificationsOffsetY, range: -5000...5000)
        }
        .onChange(of: config.notificationsEnabled, initial: true) { _, _ in
            refreshNotificationPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshNotificationPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard let window = notification.object as? NSWindow,
                  let hosting = window.contentViewController as? NSHostingController<SettingsView>,
                  hosting.rootView.pane == .notifications else { return }
            refreshNotificationPermission()
        }
    }

    private func refreshNotificationPermission() {
        notificationPermissionGranted = config.notificationsEnabled
            ? MenuAccessPermission.isTrusted(targetBundleID: "com.apple.notificationcenterui")
            : nil
    }
}

private struct WidgetDropDelegate: DropDelegate {
    let target: String
    let left: Bool
    let config: Config
    @Binding var draggedWidget: String?

    func dropEntered(info: DropInfo) {
        guard let draggedWidget, draggedWidget != target else { return }
        var leftOrder = config.leftWidgetOrder.filter { $0 != draggedWidget }
        var rightOrder = config.rightWidgetOrder.filter { $0 != draggedWidget }
        if left, let index = leftOrder.firstIndex(of: target) {
            leftOrder.insert(draggedWidget, at: index)
        } else if !left, let index = rightOrder.firstIndex(of: target) {
            rightOrder.insert(draggedWidget, at: index)
        } else {
            return
        }
        config.leftWidgetOrder = leftOrder
        config.rightWidgetOrder = rightOrder
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard draggedWidget != nil else { return false }
        draggedWidget = nil
        return true
    }
}

private struct SettingsStepper<Value: Strideable>: View {
    let title: String
    @Binding var value: Value
    let range: ClosedRange<Value>
    let step: Value.Stride

    init(_ title: String, value: Binding<Value>, range: ClosedRange<Value>, step: Value.Stride = 1) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Text(formattedValue)
                    .monospacedDigit()
                    .accessibilityHidden(true)
                Stepper(title, onIncrement: { increment() }, onDecrement: { decrement() })
                    .labelsHidden()
                    .accessibilityLabel(title)
                    .accessibilityValue(formattedValue)
            }
        }
    }

    private var formattedValue: String {
        if let points = value as? CGFloat {
            return Double(points).formatted(.number.precision(.fractionLength(1)))
        }
        return String(describing: value)
    }

    private func increment() {
        value = min(value.advanced(by: step), range.upperBound)
    }

    private func decrement() {
        value = max(value.advanced(by: -step), range.lowerBound)
    }
}

private func aerospaceColorBinding(_ value: Binding<String>) -> Binding<Color> {
    Binding(get: { AerospaceColor.decode(value.wrappedValue) }, set: { color in
        if let encoded = AerospaceColor.encode(color) { value.wrappedValue = encoded }
    })
}
