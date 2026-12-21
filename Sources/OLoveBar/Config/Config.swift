import Foundation
import TOMLKit
import MacroAPI

@LogFunctions(.Config)
public final class Config: ObservableObject {
    @MainActor public static let shared = Config()

    private var path: String
    private var data: TOMLTable?
    private let saveQueue = DispatchQueue(label: "OLoveBar.Config.save", qos: .utility)

    // MARK: - Window Configuration
    @Published public var barHeight: CGFloat = 35
    @Published public var barHorizontalCut: CGFloat = 10
    @Published public var barVerticalCut: CGFloat = 4.5
    @Published public var windowGlassVariant: Int = 14
    @Published public var windowCornerRadius: CGFloat = 16
    @Published public var notchMinimumWidth: CGFloat = 700
    @Published public var hideWindowOnFullScreen: Bool = true

    // MARK: - Notifications Configuration
    @Published public var notificationsEnabled: Bool = false
    /// Additional offset (in points) applied to the system banner position.
    @Published public var notificationsOffsetX: CGFloat = 0
    @Published public var notificationsOffsetY: CGFloat = 20

    // MARK: - Widget Configuration
    @Published public var appleLogoWidth: CGFloat = 45
    @Published public var aerospaceWidth: CGFloat = 4
    @Published public var aerospaceHighlightColor: String = "purple"
    @Published public var aerospaceHighlightEndColor: String = "blue"
    @Published public var aerospaceGradientOpacity1: Double = 0.1
    @Published public var aerospaceGradientOpacity2: Double = 0.3
    @Published public var aerospaceGradientOpacity3: Double = 0.3
    @Published public var activeAppWidth: CGFloat = 70
    @Published public var dateTimeWidth: CGFloat = 190
    @Published public var widgetHeight: CGFloat = 33
    @Published public var widgetCornerRadius: CGFloat = 16
    @Published public var wifiWidth: CGFloat = 90
    @Published public var batteryWidth: CGFloat = 70
    @Published public var languageWidth: CGFloat = 48
    @Published public var volumeWidth: CGFloat = 48
    @Published public var notesWidth: CGFloat = 48
    @Published public var systemMetricsWidth: CGFloat = 42
    @Published public var rightSpacing: CGFloat = 16
    @Published public var widgetGlassVariant: Int = 11
    @Published public var leftSpacing: CGFloat = 8
    @Published public var showBatteryPercentage: Bool = true
    /// Whether the Volume widget displays the current volume as a percentage.
    @Published public var showVolumePercentage: Bool = false
    @Published public var showWiFiName: Bool = true

    @Published public var showAppleLogoWidget: Bool = true
    @Published public var showAerospaceWidget: Bool = true
    @Published public var showActiveAppWidget: Bool = true
    @Published public var showCalendarWidget: Bool = true
    @Published public var showNotchPlayerWidget: Bool = true
    @Published public var showNotchControlsWidget: Bool = true
    @Published public var showNotchMenuWidget: Bool = true
    @Published public var showNotesWidget: Bool = true
    @Published public var showWiFiWidget: Bool = true
    @Published public var showBatteryWidget: Bool = true
    @Published public var showLanguageWidget: Bool = true
    @Published public var showVolumeWidget: Bool = true
    @Published public var showDateTimeWidget: Bool = true
    @Published public var showSystemMetricsWidget: Bool = true
    @Published var leftWidgetOrder = ["apple", "aerospace", "active_app"]
    @Published var rightWidgetOrder = ["notes", "system_metrics", "wifi", "battery", "language", "volume", "date_time"]

    @Published public var notionEnabled: Bool = false
    @Published public var notionDataSourceID: String = ""
    @Published var notionSources: [String: String] = [:]
    @Published var notionLocalSourceID: String = ""

    @discardableResult
    @MainActor
    func removeNotionSource(_ id: String) -> Bool {
        guard notionSources.removeValue(forKey: id) != nil else { return false }
        let wasActive = NotesModel.sameSource(id, notionDataSourceID)
        if wasActive { notionDataSourceID = notionSources.keys.sorted().first ?? "" }
        return wasActive
    }

    // MARK: - Init
    init(configURL: URL? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let configPath = (configURL ?? home.appendingPathComponent(".config/olovebar/olovebar.toml")).path
        self.path = configPath
        loadSync()
    }

    // MARK: - Load (synchronous, config file is tiny)
    private func loadSync() {
        let path = self.path
        let table: TOMLTable?
        if FileManager.default.fileExists(atPath: path) {
            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: path)
                if let fileSize = attrs[.size] as? NSNumber, fileSize.intValue > 1_000_000 {
                    Utilities.warn("❌ Config file too large at \(path), ignoring", module: .Config, file: #file, function: #function, line: #line)
                    table = nil
                } else {
                    let content = try String(contentsOfFile: path, encoding: .utf8)
                    table = try TOMLTable(string: content)
                }
            } catch {
                table = nil
            }
        } else {
            table = nil
        }
        applyLoaded(table: table)
    }

    private func applyLoaded(table: TOMLTable?) {
        if let table {
            self.data = table
            info("✅ Config loaded from \(path), \(String(describing: self.data))")
        } else if FileManager.default.fileExists(atPath: path) {
            warn("❌ Failed to parse config TOML at \(path)")
        } else {
            debug("⚠️ Config not found at \(path)")
        }
        load_window()
        load_widget()
        if let widget = section("widget") {
            aerospaceHighlightColor = widget["aerospace_highlight_color"]?.string ?? "purple"
            aerospaceHighlightEndColor = widget["aerospace_highlight_end_color"]?.string ?? "blue"
            let defaults = leftWidgetOrder + rightWidgetOrder
            var used = Set<String>()
            func parse(_ value: String?) -> [String] {
                (value ?? "").split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { defaults.contains($0) && used.insert($0).inserted }
            }
            if widget["left_order"]?.string != nil || widget["right_order"]?.string != nil {
                leftWidgetOrder = parse(widget["left_order"]?.string)
                rightWidgetOrder = parse(widget["right_order"]?.string)
                rightWidgetOrder += defaults.filter { !used.contains($0) }
            }
        }
        load_notifications()
        if let integration = section("notion") {
            notionEnabled = integration["enabled"]?.bool ?? false
            notionDataSourceID = integration["data_source_id"]?.string ?? ""
            if let json = integration["sources"]?.string, let data = json.data(using: .utf8),
               let sources = try? JSONDecoder().decode([String: String].self, from: data) {
                notionSources = sources
            }
            notionLocalSourceID = integration["local_source_id"]?.string ?? notionDataSourceID
            if !notionDataSourceID.isEmpty && notionSources[notionDataSourceID] == nil {
                notionSources[notionDataSourceID] = "Default"
            }
        }
    }


    private func section(_ name: String) -> TOMLTable? {
        guard let node = data?[name] else {
            debug("Section not found: \(name)")
            return nil
        }

        if let table = node.table {
            return table
        } else {
            warn("Section \(name) is not a TOMLTable, got \(type(of: node))")
            return nil
        }
    }

    private func doubleValue(_ table: TOMLTable, _ key: String) -> Double? {
        guard let node = table[key] else { return nil }
        return node.double ?? node.int.map(Double.init) ?? node.string.flatMap(Double.init)
    }

    private func intValue(_ table: TOMLTable, _ key: String) -> Int? {
        guard let node = table[key] else { return nil }
        return node.int ?? node.string.flatMap(Int.init)
    }


    private func load_window() {
        load_section(
            name: "window",
            doubles: [
                ("bar_height", { self.barHeight = CGFloat($0) }),
                ("bar_horizontal_cut", { self.barHorizontalCut = CGFloat($0) }),
                ("bar_vertical_cut", { self.barVerticalCut = CGFloat($0) }),
                ("corner_radius", { self.windowCornerRadius = CGFloat($0) }),
                ("notch_min_width", { self.notchMinimumWidth = CGFloat($0) })
            ],
            ints: [
                ("glass_variant", { self.windowGlassVariant = min(19, max(0, $0)) })
            ],
            bools: [
                ("hide_on_fullscreen", { self.hideWindowOnFullScreen = $0 })
            ]
        )
    }

    private func load_notifications() {
        load_section(
            name: "notifications",
            doubles: [
                ("offset_x", { self.notificationsOffsetX = CGFloat($0) }),
                ("offset_y", { self.notificationsOffsetY = CGFloat($0) })
            ],
            bools: [
                ("enabled", { self.notificationsEnabled = $0 })
            ]
        )
    }


    private func load_widget() {
        load_section(
            name: "widget",
            doubles: [
                ("apple_button_width", { self.appleLogoWidth = CGFloat($0) }),
                ("aerospace_width", { self.aerospaceWidth = CGFloat($0) }),
                ("aerospace_gradient_opacity_1", { self.aerospaceGradientOpacity1 = min(1, max(0, $0)) }),
                ("aerospace_gradient_opacity_2", { self.aerospaceGradientOpacity2 = min(1, max(0, $0)) }),
                ("aerospace_gradient_opacity_3", { self.aerospaceGradientOpacity3 = min(1, max(0, $0)) }),
                ("active_app_width", { self.activeAppWidth = CGFloat($0) }),
                ("time_button_width", { self.dateTimeWidth = CGFloat($0) }),
                ("widget_height", { self.widgetHeight = CGFloat($0) }),
                ("corner_radius", { self.widgetCornerRadius = CGFloat($0) }),
                ("wifi_width", { self.wifiWidth = CGFloat($0) }),
                ("battery_width", { self.batteryWidth = CGFloat($0) }),
                ("language_width", { self.languageWidth = CGFloat($0) }),
                ("volume_width", { self.volumeWidth = CGFloat($0) }),
                ("notes_width", { self.notesWidth = CGFloat($0) }),
                ("system_metrics_width", { self.systemMetricsWidth = CGFloat($0) }),
                ("right_spacing", { self.rightSpacing = CGFloat($0) }),
                ("left_spacing", { self.leftSpacing = CGFloat($0) })
            ],
            ints: [
                ("glass_variant", { self.widgetGlassVariant = min(19, max(0, $0)) })
            ],
            bools: [
                ("show_battery_percentage", { self.showBatteryPercentage = $0 }),
                ("show_volume_percentage", { self.showVolumePercentage = $0 }),
                ("show_wifi_name", { self.showWiFiName = $0 }),
                ("show_apple_logo_widget", { self.showAppleLogoWidget = $0 }),
                ("show_aerospace_widget", { self.showAerospaceWidget = $0 }),
                ("show_active_app_widget", { self.showActiveAppWidget = $0 }),
                ("show_calendar_widget", { self.showCalendarWidget = $0 }),
                ("show_notch_player_widget", { self.showNotchPlayerWidget = $0 }),
                ("show_notch_controls_widget", { self.showNotchControlsWidget = $0 }),
                ("show_notch_menu_widget", { self.showNotchMenuWidget = $0 }),
                ("show_notes_widget", { self.showNotesWidget = $0 }),
                ("show_wifi_widget", { self.showWiFiWidget = $0 }),
                ("show_battery_widget", { self.showBatteryWidget = $0 }),
                ("show_language_widget", { self.showLanguageWidget = $0 }),
                ("show_volume_widget", { self.showVolumeWidget = $0 }),
                ("show_date_time_widget", { self.showDateTimeWidget = $0 }),
                ("show_system_metrics_widget", { self.showSystemMetricsWidget = $0 })
            ]
        )
    }



    private func load_section(
        name: String,
        doubles: [(key: String, assign: (Double) -> Void)] = [],
        ints: [(key: String, assign: (Int) -> Void)] = [],
        bools: [(key: String, assign: (Bool) -> Void)] = []
    ) {
        guard let sectionTable = self.section(name) else { return }

        for (key, assign) in doubles {
            guard sectionTable[key] != nil else { continue }
            if let value = doubleValue(sectionTable, key) {
                assign(value)
                debug("Loaded \(name).\(key) = \(value)")
            } else {
                warn("NOT LOADED: \(name).\(key)")
            }
        }

        for (key, assign) in ints {
            guard sectionTable[key] != nil else { continue }
            if let value = intValue(sectionTable, key) {
                assign(value)
                debug("Loaded \(name).\(key) = \(value)")
            } else {
                warn("NOT LOADED: \(name).\(key)")
            }
        }

        for (key, assign) in bools {
            if let node = sectionTable[key], let boolValue = node.bool {
                assign(boolValue)
                debug("Loaded \(name).\(key) = \(boolValue)")
            }
        }
    }


    public func save() {
        let snapshot = (
            path: path,
            barHeight: barHeight,
            barHorizontalCut: barHorizontalCut,
            barVerticalCut: barVerticalCut,
            windowCornerRadius: windowCornerRadius,
            windowGlassVariant: windowGlassVariant,
            notchMinimumWidth: notchMinimumWidth,
            hideWindowOnFullScreen: hideWindowOnFullScreen,
            appleLogoWidth: appleLogoWidth,
            aerospaceWidth: aerospaceWidth,
            aerospaceHighlightColor: aerospaceHighlightColor,
            aerospaceHighlightEndColor: aerospaceHighlightEndColor,
            aerospaceGradientOpacity1: aerospaceGradientOpacity1,
            aerospaceGradientOpacity2: aerospaceGradientOpacity2,
            aerospaceGradientOpacity3: aerospaceGradientOpacity3,
            activeAppWidth: activeAppWidth,
            dateTimeWidth: dateTimeWidth,
            widgetHeight: widgetHeight,
            widgetCornerRadius: widgetCornerRadius,
            wifiWidth: wifiWidth,
            batteryWidth: batteryWidth,
            languageWidth: languageWidth,
            volumeWidth: volumeWidth,
            notesWidth: notesWidth,
            systemMetricsWidth: systemMetricsWidth,
            rightSpacing: rightSpacing,
            leftSpacing: leftSpacing,
            widgetGlassVariant: widgetGlassVariant,
            showBatteryPercentage: showBatteryPercentage,
            showVolumePercentage: showVolumePercentage,
            showWiFiName: showWiFiName,
            showAppleLogoWidget: showAppleLogoWidget,
            showAerospaceWidget: showAerospaceWidget,
            showActiveAppWidget: showActiveAppWidget,
            showCalendarWidget: showCalendarWidget,
            showNotchPlayerWidget: showNotchPlayerWidget,
            showNotchControlsWidget: showNotchControlsWidget,
            showNotchMenuWidget: showNotchMenuWidget,
            showNotesWidget: showNotesWidget,
            showWiFiWidget: showWiFiWidget,
            showBatteryWidget: showBatteryWidget,
            showLanguageWidget: showLanguageWidget,
            showVolumeWidget: showVolumeWidget,
            showDateTimeWidget: showDateTimeWidget,
            showSystemMetricsWidget: showSystemMetricsWidget,
            leftWidgetOrder: leftWidgetOrder.joined(separator: ","),
            rightWidgetOrder: rightWidgetOrder.joined(separator: ","),

            notionEnabled: notionEnabled,
            notionDataSourceID: notionDataSourceID,
            notionSources: notionSources,
            notionLocalSourceID: notionLocalSourceID,
            notificationsEnabled: notificationsEnabled,
            notificationsOffsetX: notificationsOffsetX,
            notificationsOffsetY: notificationsOffsetY
        )

        saveQueue.async {
            let root = TOMLTable()

            // MARK: - Window section
            let window: TOMLTable = [
                "bar_height": Double(snapshot.barHeight),
                "bar_horizontal_cut": Double(snapshot.barHorizontalCut),
                "bar_vertical_cut": Double(snapshot.barVerticalCut),
                "corner_radius": Double(snapshot.windowCornerRadius),
                "notch_min_width": Double(snapshot.notchMinimumWidth),
                "glass_variant": snapshot.windowGlassVariant,
                "hide_on_fullscreen": snapshot.hideWindowOnFullScreen
            ]
            root["window"] = window

            // MARK: - Widget section
            let widget: TOMLTable = [
                "apple_button_width": Double(snapshot.appleLogoWidth),
                "aerospace_width": Double(snapshot.aerospaceWidth),
                "aerospace_highlight_color": snapshot.aerospaceHighlightColor,
                "aerospace_highlight_end_color": snapshot.aerospaceHighlightEndColor,
                "aerospace_gradient_opacity_1": snapshot.aerospaceGradientOpacity1,
                "aerospace_gradient_opacity_2": snapshot.aerospaceGradientOpacity2,
                "aerospace_gradient_opacity_3": snapshot.aerospaceGradientOpacity3,
                "active_app_width": Double(snapshot.activeAppWidth),
                "time_button_width": Double(snapshot.dateTimeWidth),
                "widget_height": Double(snapshot.widgetHeight),
                "corner_radius": Double(snapshot.widgetCornerRadius),
                "wifi_width": Double(snapshot.wifiWidth),
                "battery_width": Double(snapshot.batteryWidth),
                "language_width": Double(snapshot.languageWidth),
                "volume_width": Double(snapshot.volumeWidth),
                "notes_width": Double(snapshot.notesWidth),
                "system_metrics_width": Double(snapshot.systemMetricsWidth),
                "right_spacing": Double(snapshot.rightSpacing),
                "left_spacing": Double(snapshot.leftSpacing),
                "glass_variant": snapshot.widgetGlassVariant,
                "show_battery_percentage": snapshot.showBatteryPercentage,
                "show_volume_percentage": snapshot.showVolumePercentage,
                "show_wifi_name": snapshot.showWiFiName,
                "show_apple_logo_widget": snapshot.showAppleLogoWidget,
                "show_aerospace_widget": snapshot.showAerospaceWidget,
                "show_active_app_widget": snapshot.showActiveAppWidget,
                "show_calendar_widget": snapshot.showCalendarWidget,
                "show_notch_player_widget": snapshot.showNotchPlayerWidget,
                "show_notch_controls_widget": snapshot.showNotchControlsWidget,
                "show_notch_menu_widget": snapshot.showNotchMenuWidget,
                "show_notes_widget": snapshot.showNotesWidget,
                "show_wifi_widget": snapshot.showWiFiWidget,
                "show_battery_widget": snapshot.showBatteryWidget,
                "show_language_widget": snapshot.showLanguageWidget,
                "show_volume_widget": snapshot.showVolumeWidget,
                "show_date_time_widget": snapshot.showDateTimeWidget,
                "show_system_metrics_widget": snapshot.showSystemMetricsWidget,
                "left_order": snapshot.leftWidgetOrder,
                "right_order": snapshot.rightWidgetOrder
            ]
            root["widget"] = widget

            let notion: TOMLTable = [
                "enabled": snapshot.notionEnabled,
                "data_source_id": snapshot.notionDataSourceID,
                "sources": (try? JSONEncoder().encode(snapshot.notionSources)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}",
                "local_source_id": snapshot.notionLocalSourceID
            ]
            root["notion"] = notion

            // MARK: - Notifications section
            let notifications: TOMLTable = [
                "enabled": snapshot.notificationsEnabled,
                "offset_x": Double(snapshot.notificationsOffsetX),
                "offset_y": Double(snapshot.notificationsOffsetY)
            ]
            root["notifications"] = notifications

            // Serialize
            let tomlString = root.convert()

            do {
                let dir = (snapshot.path as NSString).deletingLastPathComponent
                if !FileManager.default.fileExists(atPath: dir) {
                    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                }

                try tomlString.write(toFile: snapshot.path, atomically: true, encoding: .utf8)

                Utilities.info("💾 Config saved to \(snapshot.path)", module: .Config, file: #file, function: #function, line: #line)
            } catch {
                Utilities.warn("❌ Failed to save config: \(error)", module: .Config, file: #file, function: #function, line: #line)
            }
        }
    }
}
