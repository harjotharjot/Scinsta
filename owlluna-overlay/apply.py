from pathlib import Path
import sys

root = Path(sys.argv[1])
def edit(path, pairs):
    p = root / path
    s = p.read_text()
    for a,b in pairs:
        if s.count(a) != 1:
            raise RuntimeError(f"{path}: expected one match, got {s.count(a)}: {a[:100]}")
        s = s.replace(a,b,1)
    p.write_text(s)

edit("OwlLuna/Editor/EditorView.swift", [
('        PageStack(session: session)\n', '        PageStack(session: session, liveOutput: session.liveOutput)\n'),
('        let start = Button { enter(.presenting) } label: { Label("Start Presenting", systemImage: "play.rectangle") }',
'''        let start = Button { session.liveOutput = false; enter(.presenting) } label: { Label("Start Presenting", systemImage: "play.rectangle") }
        let live = Button { session.liveOutput.toggle() } label: {
            Label(session.liveOutput ? "Stop Live HDMI Output" : "Start Live HDMI Output", systemImage: "tv")
        }'''),
('                start\n                Button { editingNotes', '                live\n                start\n                Button { editingNotes'),
('        } else {\n            start\n        }\n    }\n\n    // MARK: Import','        } else {\n            live\n            start\n        }\n    }\n\n    // MARK: Import'),
('                pageStack\n                if side == .trailing',
'''                VStack(spacing: 0) {
                    if session.showsToolTray, !isCovered, !inStrip, isCompact {
                        ToolTray(session: session, room: paneWidth, atTop: true, use: use)
                            .padding(.vertical, 2)
                            .background(Color.surface)
                    }
                    pageStack
                }
                if side == .trailing'''),
('''                } else if session.showsToolTray, !isCovered, !inStrip {
                    // The tray keeps its place when a keyboard comes up; it is put away while a text box is typed in.
                    ToolTray(session: session, room: paneWidth, use: use)
                        .padding(.bottom, ToolTray.gap + session.zoomPanelLift)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .ignoresSafeArea(.keyboard, edges: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if session.isEditingText''','                } else if session.isEditingText')
])

edit("OwlLuna/Canvas/StrokeHold.swift", [
('    var onPencilDown: (() -> Void)?','    var onPencilDown: (() -> Void)?\n    var onPencilSamples: (([CGPoint], UITouch.Phase) -> Void)?'),
('            if isPencil { onPencilDown?() }','            if isPencil { onPencilDown?(); onPencilSamples?([touch.location(in: view)], .began) }'),
('        for touch in touches {\n            rests.moved','        for touch in touches {\n            if touch.type == .pencil { onPencilSamples?((event.coalescedTouches(for: touch) ?? [touch]).map { $0.location(in: view) }, .moved) }\n            rests.moved'),
('        for touch in touches { rests.ended','        if touches.contains(where: { $0.type == .pencil }) { onPencilSamples?([], .ended) }\n        for touch in touches { rests.ended'),
('        for touch in touches { rests.cancelled','        if touches.contains(where: { $0.type == .pencil }) { onPencilSamples?([], .cancelled) }\n        for touch in touches { rests.cancelled')
])

edit("OwlLuna/Canvas/PageStack.swift", [
('    let session: EditorSession\n\n    func makeUIViewController', '    let session: EditorSession\n    var liveOutput = false\n\n    func makeUIViewController'),
('    func updateUIViewController(_ controller: PageStackController, context: Context) {}',
'''    func updateUIViewController(_ controller: PageStackController, context: Context) {
        controller.setLiveOutput(liveOutput)
    }'''),
('    private var mirrored: String?', '    private var mirrored: String?\n    private var liveOutput = false\n    private var wetPoints: [CGPoint] = []\n    private var wetPage: UUID?'),
('        strokeHold.onTouchDown = { [weak self] in self?.session.onTouchDown?() }',
'''        strokeHold.onTouchDown = { [weak self] in
            guard let self else { return }
            session.pageTouchRevision &+= 1
            session.dish = nil
            session.onTouchDown?()
        }
        strokeHold.onPencilSamples = { [weak self] points, phase in self?.sendWetInk(points, phase: phase) }'''),
('            self?.updateEvenHighlights()', '            self?.updateEvenHighlights()\n            self?.updateScrollTouches()'),
('        scrollView.panGestureRecognizer.minimumNumberOfTouches = fingersDraw ? 2 : 1\n        heldScroll.minimumNumberOfTouches = fingersDraw ? 2 : 1',
'''        let needsTwo = fingersDraw || (!Device.isMac && UserDefaults.standard.bool(forKey: SettingsKey.twoFingerPanning))
        scrollView.panGestureRecognizer.minimumNumberOfTouches = needsTwo ? 2 : 1
        heldScroll.minimumNumberOfTouches = needsTwo ? 2 : 1'''),
('        guard session.showsToolTray, !session.toolsInRail else { return 0 }\n        return ToolTray.height + ToolTray.gap + max(view.safeAreaInsets.bottom, zoomPanel.map { view.bounds.maxY - $0.frame.minY } ?? 0)',
'        // The tools now occupy the top row rather than overlaying the bottom.\n        return 0'),
('        if presenting { ExternalDisplay.shared.begin(for: self) } else { ExternalDisplay.shared.end(for: self) }',
'        if presenting || liveOutput { ExternalDisplay.shared.begin(for: self) } else { ExternalDisplay.shared.end(for: self) }'),
('        IdleTimer.shared.hold(presenting, by: self)', '        IdleTimer.shared.hold(presenting || liveOutput, by: self)'),
('        toolTrayDidChange()\n    }\n\n    /// With a keyboard attached', '        toolTrayDidChange()\n        if liveOutput { ExternalDisplay.shared.begin(for: self); mirrored = nil; mirrorPresentation() }\n    }\n\n    /// With a keyboard attached'),
('''    private var presentedPage: Int? {
        let index = pendingPage ?? session.currentPage
        return isPresenting && pages.indices.contains(index) ? index : nil
    }''',
'''    func setLiveOutput(_ enabled: Bool) {
        guard enabled != liveOutput else { return }
        liveOutput = enabled
        mirrored = nil
        if enabled || isPresenting {
            IdleTimer.shared.hold(true, by: self)
            ExternalDisplay.shared.begin(for: self)
            mirrorPresentation()
        } else {
            IdleTimer.shared.hold(false, by: self)
            ExternalDisplay.shared.end(for: self)
        }
    }

    private var presentedPage: Int? {
        let index = pendingPage ?? session.currentPage
        return (isPresenting || liveOutput) && pages.indices.contains(index) ? index : nil
    }

    private func sendWetInk(_ points: [CGPoint], phase: UITouch.Phase) {
        guard liveOutput, !isPresenting, let index = presentedPage, let canvas = canvases[pages[index].id],
              let tool = canvas.tool as? PKInkingTool else { return }
        let page = pages[index]
        if phase == .began {
            wetPoints.removeAll(keepingCapacity: true)
            wetPage = page.id
        }
        guard wetPage == page.id else { return }
        if phase == .cancelled {
            wetPoints.removeAll(keepingCapacity: true)
            wetPage = nil
        } else if phase != .ended {
            let frame = presentedFrame(index)
            let mapped = points.map { p -> CGPoint in
                let local = contentView.convert(p, from: strokeHold.view)
                return CGPoint(x: (local.x / bakedScale - frame.minX) / frame.width,
                               y: (local.y / bakedScale - frame.minY) / frame.height)
            }
            wetPoints.append(contentsOf: mapped)
        }
        ExternalDisplay.shared.wetInk(wetPoints, color: tool.color, width: tool.width / max(1, page.size.width), by: self)
    }'''),
('        let lifted = session.liftedTapes\n        let liftedKey',
'''        let lifted = session.liftedTapes
        if liveOutput && !isPresenting {
            let liftedKey = lifted.map(\\.uuidString).sorted().joined()
            let key = "live-\(page.id)-\(page.thumbnailKey)-\(page.inkRect)-\(liftedKey)-\(EvenHighlights.isOn)"
            guard mirrored != key else { return }
            mirrored = key
            if let ink = document.loadedInk(page.id) {
                ExternalDisplay.shared.showLive(page, ink: ink, assets: document.package.assetsDirectory, links: linkTitles, lifted: lifted, by: self)
            } else {
                Task { [weak self] in
                    guard let self else { return }
                    let ink = await document.ink(page.id)
                    guard mirrored == key else { return }
                    ExternalDisplay.shared.showLive(page, ink: ink, assets: document.package.assetsDirectory, links: linkTitles, lifted: lifted, by: self)
                }
            }
            return
        }
        let liftedKey'''),
('        document.canvasDidChangeInk(id, to: canvas.ink)\n        BenchProbes',
'''        document.canvasDidChangeInk(id, to: canvas.ink)
        if liveOutput {
            mirrored = nil
            mirrorPresentation()
            wetPoints.removeAll(keepingCapacity: true)
            wetPage = nil
            ExternalDisplay.shared.wetInk([], color: .clear, width: 0, by: self)
        }
        BenchProbes'''),
('        guard let ink = document.loadedInk(pageID) else { return }\n        replayPages[pageID] = nil', '''        guard let ink = document.loadedInk(pageID) else { return }
        if liveOutput { mirrored = nil; mirrorPresentation() }
        replayPages[pageID] = nil'''),
('        pages = updated\n        refreshItems(all: renamed)\n        refreshZoomWindow()', '''        pages = updated
        refreshItems(all: renamed)
        refreshZoomWindow()
        if liveOutput { mirrorPresentation() }'''),
('        BenchProbes.touchDown()\n        let canvas','        BenchProbes.touchDown()\n        session.pageTouchRevision &+= 1\n        session.dish = nil\n        let canvas'),
('        case .zoomWindow:\n            if writing { session.setZoomWindow(!session.isZoomWindowOpen) }','        case .zoomWindow:\n            if writing { session.setZoomWindow(!session.isZoomWindowOpen) }\n        case .fitPage:\n            if writing { smoothFitPage() }'),
('    func fit(_ fit: PageFit) {',
'''    private var lastDoubleTapFit: (page: UUID, height: Bool, scale: CGFloat)?
    private func smoothFitPage() {
        catchUpWithWidth()
        guard !pages.isEmpty, layout.frames.indices.contains(currentPage), fitScale > 0 else { return }
        if isSolo { fit(.page); return }
        let index = currentPage, frame = layout.frames[index], area = readableArea
        let width = min(fitZoom(.width, page: index), maximumZoom)
        let height = min(area.height / ((frame.height + PageStackLayout.margin * 2) * fitScale), maximumZoom)
        let actual = effectiveScale / fitScale
        let tolerance = max(0.002, width * 0.015)
        let atWidth = abs(actual - width) <= tolerance
        let wasHeight = lastDoubleTapFit.map { $0.page == pages[index].id && $0.height && abs($0.scale - actual) <= max(0.002, actual * 0.015) } ?? false
        let toHeight = atWidth && !wasHeight
        if toHeight {
            minimumZoom = min(minimumZoom, height)
            pendingPage = nil
            bake(zoom: height)
            scrollView.contentOffset = clamped(CGPoint(x: frame.midX * bakedScale - area.midX, y: frame.midY * bakedScale - area.midY))
            if currentPage != index { pendingPage = index }
            updateWindow(force: true)
            session.pageDidChange(index)
        } else {
            fit(.width)
        }
        lastDoubleTapFit = (pages[index].id, toHeight, zoom)
    }

    func fit(_ fit: PageFit) {''')
])
print("Applied verified OwlLuna source transformations.")

edit("OwlLuna/Models/ToolPreset.swift", [["    var width: Double\n\n    init(id:","    var width: Double\n    var tipSharpness: Double? = nil\n    var tipFlatness: Double? = nil\n\n    init(id:"]])

# Stability build: preserve saved optional tip fields but use the original PencilKit tools
# and original stroke-finalization path. No experimental post-stroke reshaping.
edit("OwlLuna/Editor/EditorView.swift", [
('        if isNarrow {\n            ToolbarItem(placement: .topBarTrailing) {',
 '        if isCompact {\n            ToolbarItem(placement: .topBarTrailing) {'),
('''            if showsBoardMenu {
                ToolbarItem(placement: .topBarTrailing)''','''            if showsBoardMenu {
                ToolbarItem(placement: .topBarLeading)'''),
('''            ToolbarItem(placement: .topBarTrailing) {
                BarGroup { undoButtons }''','''            ToolbarItem(placement: .topBarLeading) {
                BarGroup { undoButtons }'''),
('''            ToolbarItem(placement: .topBarTrailing) {
                BarGroup {
                    AnyView(addMenu)''','''            ToolbarItem(placement: .topBarLeading) {
                BarGroup {
                    AnyView(addMenu)'''),
('''                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bar.buttons = $0 }
            }
            .boardBackground()
        }
    }

    @ViewBuilder
    private var undoButtons''','''                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bar.buttons = $0 }
            }
            .boardBackground()
            if session.showsToolTray, !isCovered, !inStrip {
                ToolbarItem(placement: .topBarTrailing) {
                    ToolTray(session: session, room: max(280, min(460, paneWidth * 0.42)), atTop: true, use: use)
                        .environment(\\.panelAnchorHeight, 44)
                }
            }
        }
    }

    @ViewBuilder
    private var undoButtons'''),
('        let isNarrow = isNarrow, boardMenu = showsBoardMenu, leaveBoard = showsLeaveBoard',
 '        let isNarrow = isCompact, boardMenu = showsBoardMenu, leaveBoard = showsLeaveBoard\n        let trayRoom: CGFloat = !isCompact && session.showsToolTray && !isCovered ? max(280, min(460, paneWidth * 0.42)) : 0'),
('            return max(paneWidth - buttons - 90 - (leaveBoard ? bar.leaveBoard + Space.x2 : 0), 44)',
 '            return max(paneWidth - buttons - trayRoom - 90 - (leaveBoard ? bar.leaveBoard + Space.x2 : 0), 44)')
])

edit("OwlLuna/Canvas/PageStack.swift", [
('''    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        pendingPage = nil''','''    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        session.pageTouchRevision &+= 1
        session.dish = nil
        pendingPage = nil'''),
('''    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        isPinching = true''','''    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard !isBaking else { return }
        session.pageTouchRevision &+= 1
        session.dish = nil
        isPinching = true'''),
('''    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        isPinching = false''','''    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard !isBaking else { return }
        isPinching = false''')
])

# Keep outer scrolling and PencilKit's inner UIScrollViews separate. At high zoom
# a canvas placement must not recursively trigger page-stack layout or re-baking.
edit("OwlLuna/Canvas/PageStack.swift", [
('    func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }',
 '    func viewForZooming(in scrollView: UIScrollView) -> UIView? { scrollView === self.scrollView ? contentView : nil }'),
('''    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isBaking else { return }''','''    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView, !isBaking else { return }'''),
('''    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        pendingPage = nil''','''    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView, !isBaking else { return }
        pendingPage = nil'''),
('''    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        session.pageTouchRevision''','''    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView, !isBaking else { return }
        session.pageTouchRevision'''),
('''    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        endPullLift''','''    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard scrollView === self.scrollView, !isBaking else { return }
        endPullLift'''),
('''    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if finishEndPull()''','''    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === self.scrollView, !isBaking else { return }
        if finishEndPull()'''),
('''    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard !isBaking else { return }''','''    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard scrollView === self.scrollView, !isBaking else { return }'''),
('''    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !isBaking else { return }''','''    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView, !isBaking else { return }'''),
('''    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard !isBaking else { return }''','''    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard scrollView === self.scrollView, !isBaking else { return }'''),
('        scrollView.bouncesZoom = true','        scrollView.bouncesZoom = false'),
('''        let width = area.width / ((frame.width + margin * 2) * fitScale)
        return fit == .width ? width : min(width, area.height / ((frame.height + margin * 2) * fitScale))''',
 '''        let width = area.width / (frame.width * fitScale)
        return fit == .width ? width : min(area.width / ((frame.width + margin * 2) * fitScale), area.height / ((frame.height + margin * 2) * fitScale))'''),
('let height = min(area.height / ((frame.height + PageStackLayout.margin * 2) * fitScale), maximumZoom)',
 'let height = min(area.height / (frame.height * fitScale), maximumZoom)'),
('canvas.place(frame: target, content: size, offset: target.origin, scale: s, pinch: isPinching ? scrollView.zoomScale : nil)',
 'canvas.place(frame: target, content: size, offset: target.origin, scale: s, pinch: nil)')
])

# Disable only the native handwriting long-press menu. OwlLuna's explicit lasso
# overlay remains intact, as do the normal Pencil drawing and eraser gestures.
edit("OwlLuna/Canvas/StrokeHold.swift", [
('            recognizer.require(toFail: self)\n            found += 1',
 '            recognizer.require(toFail: self)\n            recognizer.isEnabled = false\n            found += 1'),
('            recognizer.isEnabled = false\n            recognizer.isEnabled = true',
 '            recognizer.isEnabled = false'),
('        state = hold.isLoneFinger ? .failed : .began',
 '        state = .began')
])
