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

    /// Fit the exact iPad camera inside 16:9 without revealing page content
    /// beyond the camera. Any aspect-ratio difference is pure white padding.
    static func liveCameraFrame(pageSize: CGSize, viewport: CGRect, in stage: CGRect) -> CGRect {
        guard pageSize.width > 0, pageSize.height > 0, stage.width > 0, stage.height > 0 else { return stage }
        let v = validLiveViewport(viewport)
        let source = CGSize(width: pageSize.width * v.width, height: pageSize.height * v.height)
        let scale = min(stage.width/source.width, stage.height/source.height)
        let size = CGSize(width: source.width*scale, height: source.height*scale)
        return CGRect(x: stage.midX-size.width/2, y: stage.midY-size.height/2, width: size.width, height: size.height)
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
    private let trail = LaserTrailView()
    private var pageSize = CGSize.zero
    var viewport = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet { if viewport != oldValue { place() } }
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
        pageSize = page.size
        pageView.isHidden = true
        liveView.isHidden = false
        wetPoints.removeAll(keepingCapacity: true)
        wetLayer.path = nil
        draftStroke = nil
        vectorWet.path = nil
        liveView.draftMarker = nil
        liveView.content = .init(page: page, ink: ink, assets: assets, links: links, lifted: lifted)
        if liveLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(presentFrame))
            link.preferredFramesPerSecond = 60
            link.add(to: .main, forMode: .common)
            liveLink = link
        }
        place()
    }

    @objc private func presentFrame() {
        liveView.presentIfDirty()
        positionVectorWet()
    }

    func previewStroke(_ stroke: PKStroke) {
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
        let pieces = InkVectors.round(InkVectors.samples(of: stroke, at: p), tolerance: p.tolerance, dot: stroke.path.count == 1)
        let path = CGMutablePath()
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
        liveLink?.invalidate()
        liveLink = nil
    }

    func wetInk(_ points: [CGPoint], color: UIColor, width: CGFloat) {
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
            liveView.frame = PresentationStage.liveCameraFrame(pageSize: pageSize, viewport: viewport, in: stage)
            liveView.viewport = viewport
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
    struct Content {
        let page: NotebookPage
        let ink: PKDrawing
        let assets: URL
        let links: LinkTitles?
        let lifted: Set<UUID>
    }
    private var dirty = true
    var content: Content? { didSet { dirty = true } }
    var draftMarker: PKStroke? { didSet { dirty = true } }
    func presentIfDirty() { if dirty { dirty = false; setNeedsDisplay() } }
    var viewport = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet { if oldValue != viewport { dirty = true } }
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
        contentMode = .redraw
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.windowScene?.screen { contentScaleFactor = screen.scale }
    }
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(bounds)
        guard let content else { return }
        let frame = pageFrame, page = content.page
        guard frame.width > 0, frame.height > 0 else { return }
        let factor = frame.width / max(page.size.width, 1)
        let visible = frame.intersection(bounds)
        guard !visible.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: visible)
        ctx.translateBy(x: frame.minX, y: frame.minY)
        ctx.scaleBy(x: factor, y: factor)
        PageRenderer.drawBackground(page, assets: content.assets, in: ctx, size: page.size, links: content.links)
        let ir = page.inkRect
        let inkRect = CGRect(x: ir.minX + (visible.minX-frame.minX)*ir.width/frame.width,
                             y: ir.minY + (visible.minY-frame.minY)*ir.height/frame.height,
                             width: visible.width*ir.width/frame.width, height: visible.height*ir.height/frame.height)
        let strokes = content.ink.strokes + (draftMarker.map { [$0] } ?? [])
        let ink = PKDrawing(strokes: strokes.filter { $0.renderBounds.intersects(inkRect.insetBy(dx: -4, dy: -4)) })
        let style = InkVectors.Style(appearance: page.inkAppearance(night: false), multipliesHighlighter: !page.isDark(night: false),
                                     pictureScale: max(1, factor * contentScaleFactor), evenHighlights: EvenHighlights.isOn)
        ctx.saveGState()
        ctx.translateBy(x: (visible.minX-frame.minX)/factor, y: (visible.minY-frame.minY)/factor)
        InkVectors.draw(ink, from: inkRect, in: ctx, size: CGSize(width: visible.width/factor, height: visible.height/factor), style: style)
        ctx.restoreGState()
        PageRenderer.drawOverInk(page, assets: content.assets, in: ctx, size: page.size, lifted: content.lifted)
        ctx.restoreGState()
    }
}
