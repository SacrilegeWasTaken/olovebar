import AppKit
import SwiftUI

private final class SystemMetricsAnchor {
    weak var view: NSView?
}

private struct SystemMetricsAnchorView: NSViewRepresentable {
    let anchor: SystemMetricsAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

struct SystemMetricsWidgetView: View {
    @ObservedObject var config: Config
    @State private var anchor = SystemMetricsAnchor()

    var body: some View {
        Button(action: showMenu) {
            Image(systemName: "cpu")
                .foregroundStyle(.white)
                .frame(width: config.systemMetricsWidth, height: config.widgetHeight)
                .background(
                    LiquidGlassBackground(variant: GlassVariant.safe(from: config.widgetGlassVariant),
                                          cornerRadius: config.widgetCornerRadius) {}
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("System Metrics")
        .help("System Metrics")
        .background(SystemMetricsAnchorView(anchor: anchor))
    }

    private func showMenu() {
        guard let anchorView = anchor.view, anchorView.window != nil else { return }
        let view = SystemMetricsMenuView()
        let menu = view.makeMenu()
        view.start()
        defer { view.stop() }
        menu.popUp(positioning: nil, at: NSPoint(x: anchorView.bounds.midX - view.frame.width / 2, y: -12), in: anchorView)
    }
}

private final class MetricsMailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlight = false
    private var latest: SystemMetricsSnapshot?

    func begin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !inFlight else { return false }
        inFlight = true
        return true
    }

    func finish(_ snapshot: SystemMetricsSnapshot) {
        lock.lock()
        latest = snapshot
        inFlight = false
        lock.unlock()
    }

    func take() -> SystemMetricsSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        let value = latest
        latest = nil
        return value
    }
}

private final class MetricsGraphView: NSView {
    var primary: [Double] = [] { didSet { needsDisplay = true } }
    var secondary: [Double] = [] { didSet { needsDisplay = true } }
    var fixedMaximum: Double?
    var primaryColor: NSColor = .systemBlue
    var secondaryColor: NSColor = .systemPurple

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.controlBackgroundColor.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let chart = bounds.insetBy(dx: 8, dy: 8)
        NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
        let grid = NSBezierPath()
        for fraction in [0.25, 0.5, 0.75] {
            let y = chart.minY + chart.height * fraction
            grid.move(to: NSPoint(x: chart.minX, y: y))
            grid.line(to: NSPoint(x: chart.maxX, y: y))
        }
        grid.lineWidth = 0.5
        grid.stroke()
        let maximum = fixedMaximum ?? max(1_024, (primary + secondary).max() ?? 0)
        drawLine(primary, in: chart, maximum: maximum, color: primaryColor)
        drawLine(secondary, in: chart, maximum: maximum, color: secondaryColor)
    }

    private func drawLine(_ values: [Double], in chart: NSRect, maximum: Double, color: NSColor) {
        guard !values.isEmpty, maximum > 0 else { return }
        if values.count == 1, let value = values.first {
            let y = chart.minY + chart.height * CGFloat(min(max(value / maximum, 0), 1))
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: chart.maxX - 2, y: y - 2, width: 4, height: 4)).fill()
            return
        }
        let path = NSBezierPath()
        let maxPoints = 48
        let start = maxPoints - min(maxPoints, values.count)
        for (index, value) in values.suffix(maxPoints).enumerated() {
            let x = chart.minX + chart.width * CGFloat(start + index) / CGFloat(maxPoints - 1)
            let y = chart.minY + chart.height * CGFloat(min(max(value / maximum, 0), 1))
            if index == 0 { path.move(to: NSPoint(x: x, y: y)) }
            else { path.line(to: NSPoint(x: x, y: y)) }
        }
        color.setStroke()
        path.lineWidth = 1.8
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.stroke()
    }
}

private final class MetricsMemoryBar: NSView {
    var portions: [Double] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let shape = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        NSColor.controlBackgroundColor.withAlphaComponent(0.6).setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        var x = bounds.minX
        let colors: [NSColor] = [.systemBlue, .systemPurple, .systemOrange]
        for (fraction, color) in zip(portions, colors) {
            let width = min(max(fraction, 0) * bounds.width, bounds.maxX - x)
            guard width > 0 else { continue }
            color.setFill()
            NSBezierPath(rect: NSRect(x: x, y: bounds.minY, width: width, height: bounds.height)).fill()
            x += width
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
final class SystemMetricsMenuView: NSView {
    private let sampler = SystemMetricsSampler()
    private let mailbox = MetricsMailbox()
    private let queue = DispatchQueue(label: "OLoveBar.SystemMetrics", qos: .utility)
    private var timer: Timer?
    private var nextSample: TimeInterval = 0
    private var sampleCount = 0
    private var cpuHistory: [Double] = []
    private var downHistory: [Double] = []
    private var upHistory: [Double] = []
    private let cpuGraph = MetricsGraphView(frame: NSRect(x: 14, y: 259, width: 332, height: 58))
    private let networkGraph = MetricsGraphView(frame: NSRect(x: 14, y: 51, width: 332, height: 65))
    private let memoryBar = MetricsMemoryBar(frame: NSRect(x: 14, y: 211, width: 332, height: 10))
    private var cpuValue: NSTextField!
    private var memoryValue: NSTextField!
    private var memoryDetails: NSTextField!
    private var memoryDetails2: NSTextField!
    private var networkDown: NSTextField!
    private var networkUp: NSTextField!
    private var diskValue: NSTextField!
    private var swapValue: NSTextField!
    private var uptimeValue: NSTextField!

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 386))
        addLabel("System Metrics", x: 14, y: 356, width: 180, size: 15, weight: .semibold)
        uptimeValue = addLabel("Uptime —", x: 190, y: 356, width: 156, size: 10, alignment: .right, secondary: true)
        addLabel("CPU Load", x: 14, y: 327, width: 180, size: 12, weight: .semibold)
        cpuValue = addLabel("Measuring…", x: 200, y: 327, width: 146, size: 12, alignment: .right)
        cpuGraph.fixedMaximum = 100
        cpuGraph.primaryColor = .systemBlue
        addSubview(cpuGraph)
        addLabel("Memory", x: 14, y: 232, width: 100, size: 12, weight: .semibold)
        memoryValue = addLabel("—", x: 120, y: 232, width: 226, size: 11, alignment: .right, secondary: true)
        addSubview(memoryBar)
        memoryDetails = addLabel("Active —    Wired —", x: 14, y: 189, width: 332, size: 11, secondary: true)
        memoryDetails2 = addLabel("Compressed —", x: 14, y: 171, width: 332, size: 11, secondary: true)
        addLabel("Network", x: 14, y: 143, width: 100, size: 12, weight: .semibold)
        networkDown = addLabel("Network down —", x: 14, y: 123, width: 160, size: 11, secondary: true)
        networkUp = addLabel("Network up —", x: 174, y: 123, width: 172, size: 11, alignment: .right, secondary: true)
        networkDown.textColor = .systemTeal
        networkUp.textColor = .systemPurple
        memoryDetails2.textColor = .systemOrange
        networkGraph.primaryColor = .systemTeal
        networkGraph.secondaryColor = .systemPurple
        addSubview(networkGraph)
        diskValue = addLabel("Disk available —", x: 14, y: 25, width: 332, size: 11, secondary: true)
        swapValue = addLabel("Swap used —", x: 14, y: 7, width: 332, size: 11, secondary: true)
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.showsStateColumn = false
        menu.minimumWidth = frame.width
        let metrics = NSMenuItem()
        metrics.view = self
        menu.addItem(metrics)
        menu.addItem(.separator())
        let monitor = NSMenuItem(title: "Open Activity Monitor", action: #selector(openActivityMonitor), keyEquivalent: "")
        monitor.target = self
        monitor.setCompatibleImageVisibility(.hidden)
        menu.addItem(monitor)
        return menu
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @discardableResult
    private func addLabel(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, size: CGFloat,
                          weight: NSFont.Weight = .regular, alignment: NSTextAlignment = .left,
                          secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.frame = NSRect(x: x, y: y, width: width, height: 18)
        label.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
        label.alignment = alignment
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        return label
    }

    func start() {
        tick()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    isolated deinit { timer?.invalidate() }

    private func tick() {
        if let snapshot = mailbox.take() { display(snapshot) }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextSample, mailbox.begin() else { return }
        nextSample = now + 1
        let sampler = sampler
        let mailbox = mailbox
        queue.async { mailbox.finish(sampler.sample()) }
    }

    private func append(_ value: Double?, to history: inout [Double]) {
        guard let value, value.isFinite, value >= 0 else { return }
        history.append(value)
        if history.count > 48 { history.removeFirst(history.count - 48) }
    }

    private func display(_ snapshot: SystemMetricsSnapshot) {
        sampleCount += 1
        func bytes(_ value: UInt64?) -> String {
            guard let value else { return "—" }
            return ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory)
        }
        func rate(_ value: Double?) -> String {
            guard let value, value.isFinite, value >= 0 else { return "—" }
            return bytes(UInt64(min(value, Double(Int64.max / 2)))) + "/s"
        }
        cpuValue.stringValue = snapshot.cpuPercent.map { String(format: "%.1f%%", $0) } ?? (sampleCount == 1 ? "Measuring…" : "—")
        append(snapshot.cpuPercent, to: &cpuHistory)
        cpuGraph.primary = cpuHistory
        memoryValue.stringValue = "Physical: \(bytes(snapshot.memoryTotal))"
        let memoryLegend = NSMutableAttributedString()
        let legendFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        memoryLegend.append(NSAttributedString(string: "Active \(bytes(snapshot.memoryActive))    ",
                                               attributes: [.font: legendFont, .foregroundColor: NSColor.systemBlue]))
        memoryLegend.append(NSAttributedString(string: "Wired \(bytes(snapshot.memoryWired))",
                                               attributes: [.font: legendFont, .foregroundColor: NSColor.systemPurple]))
        memoryDetails.attributedStringValue = memoryLegend
        memoryDetails2.stringValue = "Compressed \(bytes(snapshot.memoryCompressed))"
        if let active = snapshot.memoryActive, let wired = snapshot.memoryWired, let compressed = snapshot.memoryCompressed,
           snapshot.memoryTotal > 0 {
            memoryBar.portions = [active, wired, compressed].map { Double($0) / Double(snapshot.memoryTotal) }
        } else { memoryBar.portions = [] }
        networkDown.stringValue = "Network down \(rate(snapshot.networkReceivedPerSecond))"
        networkUp.stringValue = "Network up \(rate(snapshot.networkSentPerSecond))"
        append(snapshot.networkReceivedPerSecond, to: &downHistory)
        append(snapshot.networkSentPerSecond, to: &upHistory)
        networkGraph.primary = downHistory
        networkGraph.secondary = upHistory
        if let available = snapshot.diskAvailable, let total = snapshot.diskTotal {
            diskValue.stringValue = "Disk available \(bytes(available)) / \(bytes(total))"
        } else { diskValue.stringValue = "Disk available —" }
        swapValue.stringValue = "Swap used \(bytes(snapshot.swapUsed))"
        let minutes = Int(snapshot.uptime / 60)
        uptimeValue.stringValue = "Uptime \(minutes / 1440)d \((minutes / 60) % 24)h \(minutes % 60)m"
    }

    @objc private func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
}
