import UIKit
import PencilKit

extension Notification.Name {
    static let owlLunaExternalDisplayChanged = Notification.Name("owlLunaExternalDisplayChanged")
}

enum LaserEvent {
    /// Where the laser is on the presented page, as a fraction of its width and height.
    case began(CGPoint), moved(CGPoint)
    case ended, cleared
}

/// Where a page sits on the second screen so that the part showing on the iPad fills it.
enum PresentationStage {
    /// `viewport` is the part of the page to show, as fractions of the page. The result is the whole page's frame.
    static func pageFrame(pageSize: CGSize, viewport: CGRect, in bounds: CGSize) -> CGRect {
        guard pageSize.width > 0, pageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let shown = viewport.width > 0.01 && viewport.height > 0.01 ? viewport : CGRect(x: 0, y: 0, width: 1, height: 1)
        let scale = min(bounds.width / (shown.width * pageSize.width), bounds.height / (shown.height * pageSize.height))
        let size = CGSize(width: pageSize.width * scale, height: pageSize.height * scale)
        return CGRect(x: bounds.width / 2 - shown.midX * size.width, y: bounds.height / 2 - shown.midY * size.height, width: size.width, height: size.height)
    }

    static func livePageFrame(pageSize: CGSize, viewport: CGRect, in bounds: CGSize) -> CGRect {
        guard pageSize.width > 0, pageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let v = validLiveViewport(viewport)
        // Fit the iPad's camera into the full HDMI field of view, rather than
        // fitting a separate subview. Any additional area shows the page
        // itself where it exists, and pure white outside the sheet.
        let scale = min(bounds.width / (pageSize.width * v.width), bounds.height / (pageSize.height * v.height))
        let size = CGSize(width: pageSize.width * scale, height: pageSize.height * scale)
        return CGRect(x: bounds.width/2 - v.midX * size.width,
                      y: bounds.height/2 - v.midY * size.height, width: size.width, height: size.height)
    }

    private static func validLiveViewport(_ viewport: CGRect) -> CGRect {
        guard !viewport.isNull, !viewport.isInfinite, viewport.width.isFinite, viewport.height.isFinite,
              viewport.minX.isFinite, viewport.minY.isFinite, viewport.width > 0, viewport.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        return viewport
    }

    /// How wide to render a page for a screen of `pixels`: twice what fits, for zooming in, within a sensible memory budget.
    static func renderWidth(pageSize: CGSize, pixels: CGSize) -> CGFloat {
        guard pageSize.width > 0, pageSize.height > 0 else { return 1 }
        let fit = min(pixels.width / pageSize.width, pixels.height / pageSize.height)
        let budget = (12_000_000 / (pageSize.width * pageSize.height)).squareRoot()
        return (pageSize.width * min(fit * 2, budget)).rounded()
    }
}

/// A screen the iPad is plugged into or sending to. OwlLuna only takes it over while a notebook is being presented:
/// then it shows the page and the laser, and nothing else. The rest of the time it is left to mirror the iPad.
@MainActor
@Observable
final class ExternalDisplay {
    static let shared = ExternalDisplay()

    private(set) var isConnected = false
    /// True while a presentation is on the second screen.
    private(set) var isShowing = false
    @ObservationIgnored private var scenes: [UIWindowScene] = []
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var stage: PresentationStageController?
    @ObservationIgnored private weak var presenter: AnyObject?
    @ObservationIgnored private var screenObservers: [NSObjectProtocol] = []
    @ObservationIgnored private let telemetry = HDMIPacingTelemetry()

    private init() {
        let center = NotificationCenter.default
        for name in [UIScreen.didConnectNotification, UIScreen.didDisconnectNotification] {
            screenObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshConnections() }
            })
        }
    }

    private func refreshConnections() {
        let available = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.filter {
            $0.session.role == .windowExternalDisplayNonInteractive ||
            $0.session.role.rawValue == "UIWindowSceneSessionRoleExternalDisplay"
        }
        for scene in available where !scenes.contains(scene) { scenes.append(scene) }
        scenes.removeAll { !available.contains($0) && $0.activationState == .unattached }
        let external = UIScreen.screens.filter { $0 !== UIScreen.main }
        isConnected = !scenes.isEmpty || !external.isEmpty
        if let window, window.windowScene == nil, !scenes.isEmpty { close() }
        if window != nil, !isConnected { close() }
        if presenter != nil { open() }
    }

    func connect(_ scene: UIWindowScene) {
        guard !scenes.contains(scene) else { return }
        scenes.append(scene)
        isConnected = true
        if window?.windowScene == nil, window != nil { close() }
        if presenter != nil { open() }
    }

    func disconnect(_ scene: UIScene) {
        scenes.removeAll { $0 === scene }
        isConnected = !scenes.isEmpty || UIScreen.screens.contains { $0 !== UIScreen.main }
        if window?.windowScene === scene || window?.windowScene == nil {
            close()
            if presenter != nil { open() }
        }
    }

    /// The pixels the page is rendered for, or nil when there is no second screen to show it on.
    func pixelSize(for presenter: AnyObject) -> CGSize? {
        guard presenter === self.presenter, let window, let stage else { return nil }
        let screen = window.windowScene?.screen ?? window.screen
        let size = stage.view.bounds.size
        guard size.width > 0, size.height > 0 else { return nil }
        return CGSize(width: size.width * screen.scale, height: size.height * screen.scale)
    }

    func begin(for presenter: AnyObject) {
        self.presenter = presenter
        refreshConnections()
    }

    func end(for presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        self.presenter = nil
        close()
    }

    func show(_ image: UIImage, pageSize: CGSize, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.show(image, pageSize: pageSize)
    }

    func showLive(_ page: NotebookPage, ink: PKDrawing, assets: URL, links: LinkTitles?, lifted: Set<UUID>, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.showLive(page, ink: ink, assets: assets, links: links, lifted: lifted)
    }

    func wetInk(_ points: [CGPoint], color: UIColor, width: CGFloat, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.wetInk(points, color: color, width: width)
    }

    func previewStroke(_ stroke: PKStroke, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.previewStroke(stroke)
    }

    func setViewport(_ viewport: CGRect, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.viewport = viewport
    }

    func laser(_ event: LaserEvent, color: UIColor, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.laser(event, color: color)
    }

    private func open() {
        guard window == nil else { return }
        let stage = PresentationStageController()
        stage.telemetry = telemetry
        let window: UIWindow
        if let scene = scenes.first {
            let screen = scene.screen
            configure(screen)
            window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
        } else if let screen = UIScreen.screens.first(where: { $0 !== UIScreen.main }) {
            configure(screen)
            window = UIWindow(frame: screen.bounds)
            window.screen = screen
        } else {
            #if DEBUG
            guard let inset = SecondScreenInset.window() else { return }
            window = inset
            #else
            return
            #endif
        }
        window.rootViewController = stage
        stage.loadViewIfNeeded()
        stage.view.frame = window.bounds
        self.window = window
        self.stage = stage
        window.isHidden = false
        window.layoutIfNeeded()
        stage.view.layoutIfNeeded()
        isShowing = true
        NotificationCenter.default.post(name: .owlLunaExternalDisplayChanged, object: nil)
    }

    private func configure(_ screen: UIScreen) {
        if let mode = screen.availableModes.first(where: { $0.size == CGSize(width: 1920, height: 1080) }), screen.currentMode != mode {
            screen.currentMode = mode
        }
        screen.overscanCompensation = .none
    }

    func shareDiagnostics() {
        telemetry.flush(now: ProcessInfo.processInfo.systemUptime)
        guard let url = telemetry.export() else { return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController { presenter = next }
        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = share.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(share, animated: true)
    }

    private func close() {
        stage?.stopLive()
        window?.isHidden = true
        window = nil
        stage = nil
        guard isShowing else { return }
        isShowing = false
        NotificationCenter.default.post(name: .owlLunaExternalDisplayChanged, object: nil)
    }
}

final class ExternalDisplaySceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        ExternalDisplay.shared.connect(scene)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        ExternalDisplay.shared.disconnect(scene)
    }
}

/// What the audience sees: the iPad page viewport on white, and the laser.
final class PresentationStageController: UIViewController {
    private let pageView = UIImageView()
    private let liveView = LivePageSurface(frame: .zero)
    private let wetLayer = CAShapeLayer()
    private var wetPoints: [CGPoint] = []
    private var wetWidth: CGFloat = 0
    private let wetClip = CAShapeLayer()
    private let vectorWet = CAShapeLayer()
    private var draftStroke: PKStroke?
    private var draftDirty = false
    private var live = false
    private var liveLink: CADisplayLink?
    var telemetry: HDMIPacingTelemetry? {
        didSet { liveView.telemetry = telemetry }
    }
    private let trail = LaserTrailView()
    private var pageSize = CGSize.zero
    var viewport = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet { if viewport != oldValue { telemetry?.viewportChange(); place() } }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        view.clipsToBounds = true
        view.accessibilityIdentifier = "presentation.stage"
        pageView.contentMode = .scaleToFill
        pageView.accessibilityIdentifier = "presentation.stage.page"
        view.addSubview(pageView)
        liveView.isHidden = true
        liveView.onCommittedFrame = { [weak self] in
            guard let self, self.draftStroke == nil else { return }
            CATransaction.withoutActions { self.vectorWet.path = nil }
        }
        view.addSubview(liveView)
        wetLayer.fillColor = nil
        wetLayer.lineCap = .round
        wetLayer.lineJoin = .round
        wetLayer.mask = wetClip
        view.layer.addSublayer(wetLayer)
        vectorWet.fillRule = .nonZero
        vectorWet.mask = CAShapeLayer()
        view.layer.addSublayer(vectorWet)
        trail.frame = view.bounds
        trail.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(trail)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // A dot sized for a tablet at arm's length is lost on a projector.
        trail.weight = max(1, min(view.bounds.width, view.bounds.height) / 480)
        place()
    }

    func show(_ image: UIImage, pageSize: CGSize) {
        loadViewIfNeeded()
        self.pageSize = pageSize
        stopLive()
        live = false
        liveView.isHidden = true
        pageView.isHidden = false
        wetLayer.path = nil
        pageView.image = image
        place()
    }

    func showLive(_ page: NotebookPage, ink: PKDrawing, assets: URL, links: LinkTitles?, lifted: Set<UUID>) {
        loadViewIfNeeded()
        live = true
        telemetry?.contentChange(strokes: ink.strokes.count)
        pageSize = page.size
        pageView.isHidden = true
        liveView.isHidden = false
        wetPoints.removeAll(keepingCapacity: true)
        wetLayer.path = nil
        // Keep the previous fountain preview until the corresponding
        // committed bitmap arrives; clear it immediately on page changes.
        if liveView.content?.page.id != page.id || liveView.content?.page.inkRect != page.inkRect {
            vectorWet.path = nil
        }
        draftStroke = nil
        draftDirty = false
        liveView.draftMarker = nil
        liveView.content = .init(page: page, ink: ink, assets: assets, links: links, lifted: lifted)
        if liveLink == nil {
            let screen = view.window?.windowScene?.screen ?? view.window?.screen
            telemetry?.start(now: ProcessInfo.processInfo.systemUptime, maximumFPS: screen?.maximumFramesPerSecond ?? 60, pixels: screen?.currentMode?.size ?? .zero)
            let link = screen?.displayLink(withTarget: self, selector: #selector(presentFrame(_:))) ?? CADisplayLink(target: self, selector: #selector(presentFrame(_:)))
            link.preferredFramesPerSecond = 60
            link.add(to: .main, forMode: .common)
            liveLink = link
        }
        place()
    }

    @objc private func presentFrame(_ link: CADisplayLink) {
        let started = ProcessInfo.processInfo.systemUptime
        let wasDirty = liveView.presentIfDirty()
        let hadVector = draftDirty && draftStroke?.ink.inkType != .marker && draftStroke != nil
        positionVectorWet()
        telemetry?.tick(timestamp: link.timestamp, target: link.targetTimestamp, now: started,
                        requestedDraw: wasDirty, vectorUpdate: hadVector,
                        work: ProcessInfo.processInfo.systemUptime - started)
    }

    func previewStroke(_ stroke: PKStroke) {
        telemetry?.preview(marker: stroke.ink.inkType == .marker)
        draftStroke = stroke
        draftDirty = true
        if stroke.ink.inkType == .marker {
            liveView.draftMarker = stroke
            vectorWet.path = nil
        }
    }

    private func positionVectorWet() {
        guard draftDirty, live, let stroke = draftStroke, stroke.ink.inkType != .marker,
              pageSize.width > 0 else { return }
        draftDirty = false
        let f = liveView.pageFrame.offsetBy(dx: liveView.frame.minX, dy: liveView.frame.minY)
        let factor = f.width / pageSize.width
        let t = CGAffineTransform(scaleX: factor, y: factor).concatenating(CGAffineTransform(translationX: f.minX, y: f.minY))
        let p = InkVectors.placement(of: stroke, toPage: t, appearance: .light)
        let path = CGMutablePath()
        let samples = InkVectors.samples(of: stroke, at: p)
        if stroke.randomSeed == 0x4F574C46 {
            path.addPath(InkVectors.smoothFountainOutline(samples))
        } else {
        let pieces = InkVectors.round(samples, tolerance: p.tolerance, dot: stroke.path.count == 1)
        for piece in pieces {
            switch piece {
            case .dot(let center, let radius):
                path.addEllipse(in: CGRect(x: center.x-radius, y: center.y-radius, width: 2*radius, height: 2*radius))
            case .line(let points, let width):
                let line = CGMutablePath()
                line.addLines(between: points)
                path.addPath(line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1))
            case .outline: break
            }
        }
        }
        CATransaction.withoutActions {
            vectorWet.frame = view.bounds
            if let mask = vectorWet.mask as? CAShapeLayer {
                mask.frame = vectorWet.bounds
                mask.path = CGPath(rect: f.intersection(liveView.frame).isNull ? .zero : f.intersection(liveView.frame), transform: nil)
            }
            vectorWet.fillColor = p.color.cgColor
            vectorWet.path = path
        }
    }

    func stopLive() {
        if liveLink != nil { telemetry?.stop(now: ProcessInfo.processInfo.systemUptime) }
        liveLink?.invalidate()
        liveLink = nil
    }

    func wetInk(_ points: [CGPoint], color: UIColor, width: CGFloat) {
        telemetry?.nativePreview()
        wetPoints = points
        wetWidth = width
        wetLayer.strokeColor = color.cgColor
        positionWet()
    }

    private func positionWet() {
        let frame = liveView.pageFrame.offsetBy(dx: liveView.frame.minX, dy: liveView.frame.minY)
        guard live, let first = wetPoints.first else { wetLayer.path = nil; return }
        let path = CGMutablePath()
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: frame.minX + p.x*frame.width, y: frame.minY + p.y*frame.height) }
        path.move(to: point(first))
        for p in wetPoints.dropFirst() { path.addLine(to: point(p)) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wetLayer.frame = view.bounds
        wetClip.frame = wetLayer.bounds
        let clipped = frame.intersection(liveView.frame)
        wetClip.path = CGPath(rect: clipped.isNull ? .zero : clipped, transform: nil)
        wetLayer.lineWidth = max(0.5, wetWidth*frame.width)
        wetLayer.path = path
        CATransaction.commit()
    }

    private func place() {
        guard isViewLoaded else { return }
        let b = view.bounds
        let w = min(b.width, b.height*16/9), h = w*9/16
        let stage = CGRect(x: b.midX-w/2, y: b.midY-h/2, width: w, height: h)
        if live {
            // Render across the entire 16:9 stage. Maintain the iPad's
            // camera center and uniform scale; expand the field of view on
            // the extra axis instead of drawing a narrower inset camera.
            if liveView.frame != stage { liveView.frame = stage }
            if liveView.viewport != viewport && draftStroke == nil { vectorWet.path = nil }
            liveView.viewport = viewport
            telemetry?.geometry(stage: stage.size, surface: liveView.bounds.size,
                scale: view.window?.windowScene?.screen.scale ?? view.window?.screen.scale ?? 1,
                viewport: viewport, pageFrame: liveView.pageFrame)
            draftDirty = true
            wetLayer.masksToBounds = true
            positionWet()
        } else {
            pageView.frame = PresentationStage.pageFrame(pageSize: pageSize, viewport: viewport, in: stage.size).offsetBy(dx: stage.minX, dy: stage.minY)
        }
    }

    func laser(_ event: LaserEvent, color: UIColor) {
        loadViewIfNeeded()
        trail.color = color
        let frame = live ? liveView.pageFrame.offsetBy(dx: liveView.frame.minX, dy: liveView.frame.minY) : pageView.frame
        func point(_ unit: CGPoint) -> CGPoint { CGPoint(x: frame.minX + unit.x * frame.width, y: frame.minY + unit.y * frame.height) }
        switch event {
        case .began(let unit): trail.begin(at: point(unit))
        case .moved(let unit): trail.move(to: point(unit))
        case .ended: trail.end()
        case .cleared: trail.clear()
        }
    }
}

@MainActor
private final class LivePageSurface: UIView {
    struct Content: @unchecked Sendable {
        let page: NotebookPage
        let ink: PKDrawing
        let assets: URL
        let links: LinkTitles?
        let lifted: Set<UUID>
    }

    // One render at a time. Snapshot inputs on the main actor; render only
    // the required page region on a worker. Never queue a backlog of frames.
    private struct Request: @unchecked Sendable {
        let id: UInt64
        let epoch: UInt64
        let revision: UInt64
        let content: Content
        let marker: PKStroke?
        let rect: CGRect
        let density: CGFloat
        let even: Bool
    }
    private final class Frame: @unchecked Sendable {
        let request: Request
        let image: CGImage
        let background: CGImage
        let duration: Double
        init(_ request: Request, image: CGImage, background: CGImage, duration: Double) {
            self.request = request
            self.image = image
            self.background = background
            self.duration = duration
        }
    }

    private let pixelsLayer = CALayer()
    private var dirty = true
    private var active = false
    private var pending: Request?
    private var lastFrame: Frame?
    private var nextID: UInt64 = 0
    private var epoch: UInt64 = 0
    private var revision: UInt64 = 0
    private var presentedID: UInt64 = 0
    private var lastBounds = CGRect.zero
    weak var telemetry: HDMIPacingTelemetry?
    var onCommittedFrame: (() -> Void)?

    var content: Content? {
        didSet {
            revision &+= 1
            if oldValue?.page.id != content?.page.id || oldValue?.page.inkRect != content?.page.inkRect {
                epoch &+= 1
                pending = nil
                lastFrame = nil
                CATransaction.withoutActions { pixelsLayer.contents = nil }
            }
            dirty = true
        }
    }
    var draftMarker: PKStroke? { didSet { dirty = true } }
    var viewport = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet {
            if oldValue != viewport {
                dirty = true
                placePixels()
            }
        }
    }
    var pageFrame: CGRect {
        guard let content else { return .zero }
        return PresentationStage.livePageFrame(pageSize: content.page.size, viewport: viewport, in: bounds.size)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        clipsToBounds = true
        backgroundColor = .white
        isUserInteractionEnabled = false
        pixelsLayer.contentsGravity = .resize
        pixelsLayer.minificationFilter = .linear
        pixelsLayer.magnificationFilter = .linear
        layer.addSublayer(pixelsLayer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.windowScene?.screen { contentScaleFactor = screen.scale }
        dirty = true
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastBounds {
            lastBounds = bounds
            dirty = true
            placePixels()
        }
    }

    private func placePixels() {
        guard let frame = lastFrame, let content, content.page.id == frame.request.content.page.id else { return }
        let page = pageFrame
        guard page.width > 0, content.page.size.width > 0 else { return }
        let scale = page.width / content.page.size.width
        let rect = frame.request.rect
        CATransaction.withoutActions {
            pixelsLayer.frame = CGRect(x: page.minX + rect.minX*scale, y: page.minY + rect.minY*scale,
                                       width: rect.width*scale, height: rect.height*scale)
        }
    }

    @discardableResult func presentIfDirty() -> Bool {
        guard dirty, let content, bounds.width > 0, bounds.height > 0 else { return false }
        dirty = false
        let page = pageFrame
        guard page.width > 0, page.height > 0, content.page.size.width > 0 else { return false }
        let visible = page.intersection(bounds)
        guard !visible.isNull, !visible.isEmpty else { pending = nil; return false }
        let factor = page.width / content.page.size.width
        let density = factor * max(1, contentScaleFactor)
        let rect = CGRect(x: (visible.minX-page.minX)/factor, y: (visible.minY-page.minY)/factor,
                          width: visible.width/factor, height: visible.height/factor)
        let even = EvenHighlights.isOn
        // No redraw during a pan inside an already sharp, unchanged frame.
        if draftMarker == nil, let frame = lastFrame, frame.request.marker == nil,
           frame.request.epoch == epoch, frame.request.revision == revision,
           frame.request.even == even, frame.request.rect.contains(rect), frame.request.density >= density {
            pending = nil
            return false
        }
        let work = rect.insetBy(dx: -rect.width*0.10, dy: -rect.height*0.10)
            .intersection(CGRect(origin: .zero, size: content.page.size))
        guard !work.isEmpty, density.isFinite, density > 0 else { return false }
        nextID &+= 1
        let request = Request(id: nextID, epoch: epoch, revision: revision, content: content,
                              marker: draftMarker, rect: work, density: density, even: even)
        if pending != nil { telemetry?.coalescedRender() }
        pending = request
        launch()
        return true
    }

    private func launch() {
        guard !active, let request = pending else { return }
        pending = nil
        active = true
        let cached = lastFrame
        Task { @MainActor [weak self] in
            let frame = await Task.detached(priority: .userInitiated) {
                Self.render(request, cached: cached)
            }.value
            guard let self else { return }
            self.active = false
            if let frame {
                self.telemetry?.drawCompleted(seconds: frame.duration)
                self.accept(frame)
            }
            self.launch()
        }
    }

    private func accept(_ frame: Frame) {
        let request = frame.request
        guard request.epoch == epoch, request.id > presentedID,
              request.content.page.id == content?.page.id else {
            telemetry?.discardedRender()
            return
        }
        // Do not replace a newer committed page with an earlier revision.
        if let current = lastFrame, current.request.revision > request.revision {
            telemetry?.discardedRender()
            return
        }
        presentedID = request.id
        lastFrame = frame
        CATransaction.withoutActions {
            pixelsLayer.contents = frame.image
            placePixels()
        }
        telemetry?.presentedRender()
        if request.revision == revision && request.marker == nil && draftMarker == nil {
            onCommittedFrame?()
        }
    }

    private nonisolated static func render(_ r: Request, cached: Frame?) -> Frame? {
        let started = ProcessInfo.processInfo.systemUptime
        let page = r.content.page
        let format = UIGraphicsImageRendererFormat(scale: r.density, opaque: true)
        let renderer = UIGraphicsImageRenderer(size: r.rect.size, format: format)
        let background: CGImage
        // The PDF, paper and under-ink objects are unchanged while the
        // marker moves. Cache only the exact page region and pixel density.
        if let cached, cached.request.epoch == r.epoch, cached.request.revision == r.revision,
           cached.request.rect == r.rect, cached.request.density == r.density {
            background = cached.background
        } else {
            guard let image = renderer.image(actions: { output in
                let ctx = output.cgContext
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fill(CGRect(origin: .zero, size: r.rect.size))
                ctx.translateBy(x: -r.rect.minX, y: -r.rect.minY)
                if page.isBoard {
                    let board = Whiteboard.piece(of: page, in: r.rect.offsetBy(dx: page.inkRect.minX, dy: page.inkRect.minY))
                    ctx.translateBy(x: r.rect.minX, y: r.rect.minY)
                    PageRenderer.drawBackground(board, assets: r.content.assets, in: ctx, size: board.size, links: r.content.links)
                } else {
                    PageRenderer.drawBackground(page, assets: r.content.assets, in: ctx, size: page.size, links: r.content.links)
                }
            }).cgImage else { return nil }
            background = image
        }

        let image = renderer.image { output in
            let ctx = output.cgContext
            UIImage(cgImage: background, scale: r.density, orientation: .up).draw(at: .zero)
            let inkRect = r.rect.offsetBy(dx: page.inkRect.minX, dy: page.inkRect.minY)
            let strokes = r.content.ink.strokes + (r.marker.map { [$0] } ?? [])
            let ink = PKDrawing(strokes: strokes.filter { $0.renderBounds.intersects(inkRect.insetBy(dx: -4, dy: -4)) })
            let style = InkVectors.Style(appearance: page.inkAppearance(night: false),
                multipliesHighlighter: !page.isDark(night: false), pictureScale: max(1, r.density), evenHighlights: r.even)
            InkVectors.draw(ink, from: inkRect, in: ctx, size: r.rect.size, style: style)
            ctx.translateBy(x: -r.rect.minX, y: -r.rect.minY)
            PageRenderer.drawOverInk(page, assets: r.content.assets, in: ctx, size: page.size, lifted: r.content.lifted)
        }.cgImage
        guard let image else { return nil }
        return Frame(r, image: image, background: background, duration: ProcessInfo.processInfo.systemUptime-started)
    }
}

/// In-app pacing measurements: display-link callbacks and CPU drawing, not
/// physical HDMI scanout. All recording is main-actor isolated and bounded.
@MainActor
final class HDMIPacingTelemetry {
    private struct Window {
        var callbacks = 0, missed = 0, requestedDraws = 0, completedDraws = 0, vectors = 0
        var viewportChanges = 0, markerSamples = 0, penSamples = 0, nativeSamples = 0, contentChanges = 0
        var callbackWork = 0.0, drawWork = 0.0, maxDraw = 0.0, maxGap = 0.0
        var coalesced = 0, discarded = 0, presented = 0
        var gaps: [Double] = []
    }
    private var rows: [String] = []
    private var window = Window()
    private var started: Double?
    private var lastTick: Double?
    private var session = 0
    private var maximumFPS = 60
    private var pixels = CGSize.zero
    private var strokeCount = 0
    private var stagePixels = CGSize.zero
    private var surfacePixels = CGSize.zero
    private var camera = CGRect.zero
    private var outputPage = CGRect.zero

    func geometry(stage: CGSize, surface: CGSize, scale: CGFloat, viewport: CGRect, pageFrame: CGRect) {
        stagePixels = CGSize(width: stage.width*scale, height: stage.height*scale)
        surfacePixels = CGSize(width: surface.width*scale, height: surface.height*scale)
        camera = viewport
        outputPage = CGRect(x: pageFrame.minX*scale, y: pageFrame.minY*scale,
                            width: pageFrame.width*scale, height: pageFrame.height*scale)
    }

    func start(now: Double, maximumFPS: Int, pixels: CGSize) {
        flush(now: now)
        session += 1
        self.maximumFPS = maximumFPS
        self.pixels = pixels
        started = now
        lastTick = nil
        window = Window()
    }
    func stop(now: Double) {
        flush(now: now)
        started = nil
        lastTick = nil
    }
    func viewportChange() { if started != nil { window.viewportChanges += 1 } }
    func preview(marker: Bool) {
        guard started != nil else { return }
        if marker { window.markerSamples += 1 } else { window.penSamples += 1 }
    }
    func nativePreview() { if started != nil { window.nativeSamples += 1 } }
    func contentChange(strokes: Int) {
        strokeCount = strokes
        if started != nil { window.contentChanges += 1 }
    }
    func coalescedRender() { if started != nil { window.coalesced += 1 } }
    func discardedRender() { if started != nil { window.discarded += 1 } }
    func presentedRender() { if started != nil { window.presented += 1 } }

    func drawCompleted(seconds: Double) {
        guard started != nil else { return }
        window.completedDraws += 1
        window.drawWork += seconds
        window.maxDraw = max(window.maxDraw, seconds)
    }

    func tick(timestamp: Double, target: Double, now: Double, requestedDraw: Bool, vectorUpdate: Bool, work: Double) {
        guard let begin = started else { return }
        if let previous = lastTick {
            let gap = timestamp - previous
            if gap > 0 && gap.isFinite {
                window.gaps.append(gap)
                window.maxGap = max(window.maxGap, gap)
                window.missed += max(0, Int((min(gap, 60) * 60).rounded()) - 1)
            }
        }
        lastTick = timestamp
        window.callbacks += 1
        if requestedDraw { window.requestedDraws += 1 }
        if vectorUpdate { window.vectors += 1 }
        window.callbackWork += work
        if now - begin >= 1 { flush(now: now) }
    }

    func flush(now: Double) {
        guard let begin = started, now - begin > 0.001 else { return }
        let elapsed = now - begin
        if window.callbacks > 0 || window.completedDraws > 0 {
            let sorted = window.gaps.sorted()
            func percentile(_ fraction: Double) -> Double {
                guard !sorted.isEmpty else { return 0 }
                return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded(.up)))] * 1000
            }
            let columns: [String] = [
                String(session), String(format: "%.3f", elapsed), String(maximumFPS),
                String(Int(pixels.width)), String(Int(pixels.height)), String(strokeCount),
                String(window.callbacks), String(format: "%.2f", Double(window.callbacks)/elapsed), String(window.missed),
                String(format: "%.3f", percentile(0.50)), String(format: "%.3f", percentile(0.95)),
                String(format: "%.3f", percentile(0.99)), String(format: "%.3f", window.maxGap*1000),
                String(window.requestedDraws), String(window.completedDraws), String(window.vectors),
                String(window.viewportChanges), String(window.markerSamples), String(window.penSamples), String(window.nativeSamples), String(window.contentChanges),
                String(format: "%.3f", window.callbackWork*1000), String(format: "%.3f", window.drawWork*1000), String(format: "%.3f", window.maxDraw*1000),
                String(format: "%.1f", stagePixels.width), String(format: "%.1f", stagePixels.height),
                String(format: "%.1f", surfacePixels.width), String(format: "%.1f", surfacePixels.height),
                String(format: "%.6f", camera.minX), String(format: "%.6f", camera.minY),
                String(format: "%.6f", camera.width), String(format: "%.6f", camera.height),
                String(format: "%.1f", outputPage.minX), String(format: "%.1f", outputPage.minY),
                String(format: "%.1f", outputPage.width), String(format: "%.1f", outputPage.height),
                String(window.coalesced), String(window.discarded), String(window.presented)
            ]
            rows.append(columns.joined(separator: ","))
            if rows.count > 3600 { rows.removeFirst(rows.count - 3600) }
        }
        window = Window()
        started = now
    }

    func export() -> URL? {
        let header = "session,seconds,screen_max_fps,width,height,stroke_count,display_callbacks,callback_fps,estimated_missed_60hz_intervals,p50_gap_ms,p95_gap_ms,p99_gap_ms,max_gap_ms,draw_requests,completed_draws,vector_updates,viewport_changes,marker_samples,pen_samples,native_samples,content_changes,callback_cpu_ms,draw_cpu_ms,max_draw_ms,stage_width_px,stage_height_px,surface_width_px,surface_height_px,ipad_viewport_x,ipad_viewport_y,ipad_viewport_width,ipad_viewport_height,output_page_x_px,output_page_y_px,output_page_width_px,output_page_height_px,coalesced_render_requests,discarded_render_results,presented_render_results"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("OwlLuna-HDMI-\(UUID().uuidString).csv")
        do {
            try ([header] + rows).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch { return nil }
    }
}
