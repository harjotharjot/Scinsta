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

# Stable page-relative viewport: retain a padded canvas while the visible area
# remains inside it. Only the outer scroll view owns finger pan and pinch.
edit("OwlLuna/Canvas/PageStack.swift", [
('    private var canvasWindow: ClosedRange<Int>?',
 '    private var canvasWindow: ClosedRange<Int>?\n    private var updatingViewport = false\n    private var inkViewports: [UUID: (scale: CGFloat, frame: CGRect)] = [:]'),
('''        guard isViewLoaded, lastBounds != .zero, !isBaking, let visible = visibleRange() else { return }
        let count = pages.count
        let window = layout.alone.map { $0...$0 } ?? max(0, visible.lowerBound - 1)...min(count - 1, visible.upperBound + 1)''',
 '''        guard isViewLoaded, lastBounds != .zero, !isBaking, !updatingViewport, let visible = visibleRange() else { return }
        updatingViewport = true
        defer { updatingViewport = false }
        let count = pages.count
        let padding = effectiveScale / fitScale >= 3 ? 0 : 1
        let window = layout.alone.map { $0...$0 } ?? max(0, visible.lowerBound - padding)...min(count - 1, visible.upperBound + padding)'''),
('        guard let canvas = canvases.removeValue(forKey: id) else { return }',
 '        inkViewports[id] = nil\n        guard let canvas = canvases.removeValue(forKey: id) else { return }'),
('''        let width = min(full.width, (viewport.width / pixel).rounded(.up) * pixel)
        let height = min(full.height, (viewport.height / pixel).rounded(.up) * pixel)
        let x = min(max((viewport.minX / pixel).rounded(.down) * pixel, 0), full.width - width)
        let y = min(max((viewport.minY / pixel).rounded(.down) * pixel, 0), full.height - height)
        let target = CGRect(x: x, y: y, width: width, height: height)
        let size = CGSize(width: slot.page.size.width * s, height: slot.page.size.height * s)
        canvas.place(frame: target, content: size, offset: target.origin, scale: s, pinch: nil)''',
 '''        guard s.isFinite, s > 0, full.width > 0, full.height > 0 else { return }
        let size = CGSize(width: slot.page.size.width * s, height: slot.page.size.height * s)
        // The outer scroll view moves paper, items and ink together. Keep the
        // same page-space origin until the visible window approaches its edge.
        let visible = viewport.intersection(full)
        let pad: CGFloat = 96
        let width = min(full.width, max(pixel, ((viewport.width + pad * 2) / pixel).rounded(.up) * pixel))
        let height = min(full.height, max(pixel, ((viewport.height + pad * 2) / pixel).rounded(.up) * pixel))
        let x = min(max(((viewport.midX - width / 2) / pixel).rounded(.down) * pixel, 0), full.width - width)
        let y = min(max(((viewport.midY - height / 2) / pixel).rounded(.down) * pixel, 0), full.height - height)
        let proposed = CGRect(x: x, y: y, width: width, height: height)
        let target: CGRect
        if let kept = inkViewports[slot.page.id], kept.scale == s,
           full.contains(kept.frame), !visible.isNull, kept.frame.contains(visible),
           kept.frame.width <= width + 192, kept.frame.height <= height + 192 {
            target = kept.frame
        } else {
            target = proposed
            inkViewports[slot.page.id] = (s, target)
        }
        canvas.place(frame: target, content: size, offset: target.origin, scale: s, pinch: nil)'''),
('''            canvas.isScrollEnabled = false
            canvas.bounces = false''',
 '''            canvas.isScrollEnabled = false
            canvas.panGestureRecognizer.isEnabled = false
            canvas.pinchGestureRecognizer?.isEnabled = false
            canvas.bounces = false'''),
('''        let minX = -inset.left, minY = -inset.top
        let maxX = max(minX, scrollView.contentSize.width + inset.right - scrollView.bounds.width)''',
 '''        let minY = -inset.top
        let (minX, maxX) = pageHorizontalLimits()'''),
('''    private func clamped(_ offset: CGPoint) -> CGPoint {''',
 '''    // Margins belong to the desk, not the panning bounds of the current sheet.
    private func pageHorizontalLimits() -> (CGFloat, CGFloat) {
        let inset = scrollView.contentInset
        let lower = -inset.left
        let upper = max(lower, scrollView.contentSize.width + inset.right - scrollView.bounds.width)
        guard !isSolo, !isPresenting, !pages.isEmpty,
              layout.frames.indices.contains(currentPage), effectiveScale > 0 else { return (lower, upper) }
        let frame = layout.frames[currentPage], area = readableArea
        let left = frame.minX * effectiveScale - area.minX
        let right = frame.maxX * effectiveScale - area.maxX
        if right <= left {
            let middle = min(max((left + right) / 2, lower), upper)
            return (middle, middle)
        }
        let minimum = min(max(left, lower), upper)
        return (minimum, max(minimum, min(right, upper)))
    }

    private func settleHorizontalPageOffset() {
        guard !isPinching, !scrollView.isZooming, !isBaking else { return }
        let (left, right) = pageHorizontalLimits()
        let offset = scrollView.contentOffset
        let x = min(max(offset.x, left), right)
        if abs(x - offset.x) > 0.5 {
            scrollView.setContentOffset(CGPoint(x: x, y: offset.y), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    private func clamped(_ offset: CGPoint) -> CGPoint {'''),
('''        endPullLift = (layout.single == nil ? velocity.y : velocity.x) * 1000
    }''',
 '''        endPullLift = (layout.single == nil ? velocity.y : velocity.x) * 1000
        if !isPinching, !scrollView.isZooming, !isSolo, !isPresenting {
            let (left, right) = pageHorizontalLimits()
            targetContentOffset.pointee.x = min(max(targetContentOffset.pointee.x, left), right)
        }
    }'''),
('''        if let delta = swipedTurn() { turnPage(by: delta) }
    }

    func scrollViewWillBeginZooming''',
 '''        if let delta = swipedTurn() { turnPage(by: delta); return }
        if !decelerate { settleHorizontalPageOffset() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView else { return }
        settleHorizontalPageOffset()
    }

    func scrollViewWillBeginZooming'''),
('''        isPinching = false
        let before = effectiveScale''',
 '''        isPinching = false
        // A gesture that hits the zoom limit without changing scale must not
        // rebuild every live PencilKit canvas again.
        if abs(scrollView.zoomScale - 1) < 0.0001 {
            updateWindow()
            return
        }
        let before = effectiveScale''')
])

edit("OwlLuna/Canvas/PageStackViews.swift", [
('''        gestureRecognizer !== panGestureRecognizer && super.gestureRecognizerShouldBegin(gestureRecognizer)''',
 '''        gestureRecognizer !== panGestureRecognizer && gestureRecognizer !== pinchGestureRecognizer
            && super.gestureRecognizerShouldBegin(gestureRecognizer)'''),
('''            if canvas.frame != frame { canvas.frame = frame }
            if canvas.contentSize != content { canvas.contentSize = content }
            if canvas.contentOffset != offset { canvas.contentOffset = offset }''',
 '''            // Do not let PencilKit re-enable its private scrolling after a tool
            // change. A canvas's offset always equals its page-relative origin.
            canvas.isScrollEnabled = false
            if canvas.panGestureRecognizer.isEnabled { canvas.panGestureRecognizer.isEnabled = false }
            if canvas.pinchGestureRecognizer?.isEnabled == true { canvas.pinchGestureRecognizer?.isEnabled = false }
            UIView.performWithoutAnimation {
                let resized = canvas.frame.size != frame.size || canvas.contentSize != content
                if canvas.frame != frame { canvas.frame = frame }
                if canvas.contentSize != content { canvas.contentSize = content }
                if resized { canvas.layoutIfNeeded() }
                if canvas.contentOffset != offset { canvas.setContentOffset(offset, animated: false) }
            }''')
])

# Select an entire stroke when any sampled segment intersects the lasso.
edit("OwlLuna/Canvas/InkLasso.swift", [
('    /// The strokes with most of themselves inside the outline. `polygon` is in the page\'s own points.',
 '    /// Strokes whose paths intersect the outline or enter its interior.'),
('''            var total = 0, inside = 0
            for sample in stroke.path.interpolatedPoints(by: .distance(8)) {
                total += 1
                if contains(polygon, sample.location.applying(stroke.transform)) { inside += 1 }
            }
            return total > 0 && Double(inside) >= 0.6 * Double(total) ? index : nil''',
 '''            var previous: CGPoint?
            func crosses(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
                func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat {
                    (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
                }
                guard max(a.x, b.x) >= min(c.x, d.x), max(c.x, d.x) >= min(a.x, b.x),
                      max(a.y, b.y) >= min(c.y, d.y), max(c.y, d.y) >= min(a.y, b.y) else { return false }
                let abC = side(a, b, c), abD = side(a, b, d), cdA = side(c, d, a), cdB = side(c, d, b)
                return abC * abD <= 0 && cdA * cdB <= 0
            }
            for sample in stroke.path.interpolatedPoints(by: .distance(2)) {
                let point = sample.location.applying(stroke.transform)
                if contains(polygon, point) { return index }
                if let previous {
                    for i in polygon.indices where crosses(previous, point, polygon[i], polygon[(i + 1) % polygon.count]) {
                        return index
                    }
                }
                previous = point
            }
            return nil''')
])

edit("OwlLunaTests/InkLassoTests.swift", [
('XCTAssertEqual(InkLasso.strokes(in: drawing, inside: half), [], "a stroke only partly inside is left out")',
 'XCTAssertEqual(InkLasso.strokes(in: drawing, inside: half), [0, 1], "partially enclosed strokes are selected")')
])

# Anchor each ordinary sheet's PencilKit canvas at its native page origin.
# Do not move its internal viewport when the parent scrolls or zooms.
edit("OwlLuna/Canvas/PageStack.swift", [
('''        let s = bakedScale
        let full = slot.bounds''',
 '''        let s = bakedScale
        if !slot.page.isBoard, s.isFinite, s > 0 {
            canvas.placeFixedPage(size: slot.page.size, displayScale: s)
            return
        }
        let full = slot.bounds'''),
('''        let before = effectiveScale
        let offset = scrollView.contentOffset
        let inset = scrollView.contentInset
        catchUpWithWidth()
        bake(zoom: before / fitScale)
        let ratio = bakedScale / before
        scrollView.contentOffset = clamped(CGPoint(x: (offset.x + inset.left) * ratio - scrollView.contentInset.left,
                                                   y: (offset.y + inset.top) * ratio - scrollView.contentInset.top))
        updateWindow(force: true)
        trackInkDrag()''',
 '''        DispatchQueue.main.async { [weak self, weak scrollView] in
            guard let self, let scrollView, scrollView === self.scrollView,
                  !isPinching, !scrollView.isZooming, !isBaking,
                  abs(scrollView.zoomScale - 1) >= 0.0001 else { return }
            let before = effectiveScale
            let offset = scrollView.contentOffset
            let inset = scrollView.contentInset
            catchUpWithWidth()
            bake(zoom: before / fitScale)
            let ratio = bakedScale / before
            scrollView.contentOffset = clamped(CGPoint(x: (offset.x + inset.left) * ratio - scrollView.contentInset.left,
                                                       y: (offset.y + inset.top) * ratio - scrollView.contentInset.top))
            updateWindow(force: true)
            trackInkDrag()
        }''')
])

edit("OwlLuna/Canvas/PageStackViews.swift", [
('    private let holdGuard = LoneFingerHoldGuard()',
 '''    private let holdGuard = LoneFingerHoldGuard()
    private var fixedPage = false
    private var correctingPageOffset = false'''),
('''        if guardedHolds == 0 { guardedHolds = holdGuard.guardHolds(in: self) }''',
 '''        guardedHolds = holdGuard.guardHolds(in: self)
        disableNativeInkMenus(in: self)
        if fixedPage, contentOffset != .zero, !correctingPageOffset {
            correctingPageOffset = true
            setContentOffset(.zero, animated: false)
            correctingPageOffset = false
        }'''),
('''    /// The stack scrolls, never the canvas. PencilKit turns the canvas's own pan back on after it drags a selection.''',
 '''    private func disableNativeInkMenus(in view: UIView) {
        for interaction in view.interactions {
            if let menu = interaction as? UIEditMenuInteraction {
                menu.dismissMenu()
                view.removeInteraction(menu)
            }
        }
        for gesture in view.gestureRecognizers ?? [] {
            guard gesture !== drawingGestureRecognizer, let name = gesture.name?.lowercased(),
                  name.contains("pencilkit") else { continue }
            if name.contains("select") || name.contains("insertspace") || name.contains("knobbrush") {
                gesture.isEnabled = false
            }
        }
        for child in view.subviews { disableNativeInkMenus(in: child) }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let name = NSStringFromSelector(action).lowercased()
        if name.contains("selectall") || name.contains("insertspace") || name == "select:" { return false }
        return super.canPerformAction(action, withSender: sender)
    }

    func placeFixedPage(size: CGSize, displayScale: CGFloat) {
        let native = CGRect(origin: .zero, size: size)
        for canvas in both {
            if !canvas.fixedPage || canvas.bounds.size != size {
                canvas.fixedPage = true
                canvas.transform = .identity
                canvas.minimumZoomScale = min(canvas.minimumZoomScale, 1)
                canvas.maximumZoomScale = max(canvas.maximumZoomScale, 1)
                canvas.zoomScale = 1
                canvas.minimumZoomScale = 1
                canvas.maximumZoomScale = 1
                canvas.bounds = native
                canvas.contentSize = size
                canvas.setContentOffset(.zero, animated: false)
            }
            canvas.isScrollEnabled = false
            canvas.panGestureRecognizer.isEnabled = false
            canvas.pinchGestureRecognizer?.isEnabled = false
            let scale = CGAffineTransform(scaleX: displayScale, y: displayScale)
            let center = CGPoint(x: size.width * displayScale / 2, y: size.height * displayScale / 2)
            UIView.performWithoutAnimation {
                if canvas.transform != scale { canvas.transform = scale }
                if canvas.center != center { canvas.center = center }
                if canvas.contentOffset != .zero { canvas.setContentOffset(.zero, animated: false) }
            }
        }
        if let wash {
            let scale = CGAffineTransform(scaleX: displayScale, y: displayScale)
            if wash.bounds.size != size {
                wash.transform = .identity
                wash.place(frame: native, offset: .zero, scale: 1)
            }
            wash.transform = scale
            wash.center = CGPoint(x: size.width * displayScale / 2, y: size.height * displayScale / 2)
        }
    }

    /// The stack scrolls, never the canvas. PencilKit turns the canvas's own pan back on after it drags a selection.'''),
('''        for canvas in both {
            let (frame, offset) = canvas.window''',
 '''        for canvas in both {
            if canvas.fixedPage {
                canvas.fixedPage = false
                canvas.transform = .identity
            }
            let (frame, offset) = canvas.window'''),
('''        wash?.place(frame: frame, offset: offset, scale: scale)''',
 '''        wash?.transform = .identity
        wash?.place(frame: frame, offset: offset, scale: scale)'''),
('''        made.place(frame: ground.frame, offset: ground.contentOffset, scale: ground.zoomScale)''',
 '''        if ground.fixedPage {
            made.place(frame: CGRect(origin: .zero, size: ground.bounds.size), offset: .zero, scale: 1)
            made.transform = ground.transform
            made.center = ground.center
        } else {
            made.place(frame: ground.frame, offset: ground.contentOffset, scale: ground.zoomScale)
        }''')
])

edit("OwlLuna/Canvas/StrokeHold.swift", [
('''            recognizer.require(toFail: self)
            recognizer.isEnabled = false''',
 '''            recognizer.isEnabled = false''')
])

import plistlib
info = root / "Config/Info.plist"
with info.open("rb") as f:
    config = plistlib.load(f)
manifest = config.setdefault("UIApplicationSceneManifest", {})
manifest["UIApplicationSupportsMultipleScenes"] = True
roles = manifest.setdefault("UISceneConfigurations", {})
for role in ("UIWindowSceneSessionRoleExternalDisplayNonInteractive", "UIWindowSceneSessionRoleExternalDisplay"):
    roles[role] = [{
        "UISceneConfigurationName": "OwlLuna External Display",
        "UISceneClassName": "UIWindowScene",
        "UISceneDelegateClassName": "$(PRODUCT_MODULE_NAME).ExternalDisplaySceneDelegate"
    }]
with info.open("wb") as f:
    plistlib.dump(config, f, sort_keys=False)

edit("OwlLuna/App/OwlLunaApp.swift", [
('''        if connectingSceneSession.role == .windowExternalDisplayNonInteractive { configuration.delegateClass = ExternalDisplaySceneDelegate.self }''',
 '''        if connectingSceneSession.role == .windowExternalDisplayNonInteractive ||
            connectingSceneSession.role.rawValue == "UIWindowSceneSessionRoleExternalDisplay" {
            configuration.sceneClass = UIWindowScene.self
            configuration.delegateClass = ExternalDisplaySceneDelegate.self
        }''')
])

# Native-resolution viewport rendering for ordinary sheets. PencilKit continues
# to own editing and storage; the visible page is rendered from the same ink
# vectors used by the independently verified HDMI presenter.
edit("OwlLuna/Canvas/PageStackViews.swift", [
('    var paper: PagePaperView?',
 '    var paper: PagePaperView?\n    var sharpSurface: SharpEditorSurface?')
])

edit("OwlLuna/Canvas/PageStack.swift", [
('''            if slot.card == nil { updatePaper(in: slot, density: density) }
        }''',
 '''            if slot.card == nil { updatePaper(in: slot, density: density) }
            refreshSharpSurface(in: slot)
        }'''),
('''        strokeHold.onPencilSamples = { [weak self] points, phase in self?.sendWetInk(points, phase: phase) }''',
 '''        strokeHold.onPencilSamples = { [weak self] points, phase in
            self?.sendWetInk(points, phase: phase)
            self?.previewSharpInk(points, phase: phase)
        }'''),
('''        canvas.strokeCount = nil
        // Ink written in the zoom window''',
 '''        canvas.strokeCount = nil
        defer {
            if let slot = slots[id] {
                slot.sharpSurface?.clearPreview()
                refreshSharpSurface(in: slot, inkChanged: true)
            }
        }
        // Ink written in the zoom window'''),
('''        canvas.isLoaded = true
        for canvas in canvas.both { canvas.tileChecks = 2 }
        setDrawingEnabled(canDraw, canvas)
        if !firstInkReported''',
 '''        canvas.isLoaded = true
        if let id = canvas.pageID, let slot = slots[id] {
            refreshSharpSurface(in: slot, inkChanged: true)
        }
        for canvas in canvas.both { canvas.tileChecks = 2 }
        setDrawingEnabled(canDraw, canvas)
        if !firstInkReported'''),
('''        if drawn.tileChecks > 0 {''',
 '''        if let id = canvas.pageID, let slot = slots[id], slot.sharpSurface?.isHidden == false {
            drawn.tileChecks = 0
            drawn.awaitsRedraw = false
        }
        if drawn.tileChecks > 0 {'''),
('''    // MARK: PKCanvasViewDelegate''',
 '''    // The renderer is clipped to the visible page, never a full-page bitmap
    // at maximum zoom. UIKit's shared parent transform remains authoritative.
    private func refreshSharpSurface(in slot: PageSlotView, inkChanged: Bool = false) {
        guard !slot.page.isBoard, !slot.page.hasItems, let canvas = slot.canvas, canvas.isLoaded,
              !isPresenting, replay == nil, bakedScale > 0, scrollView.zoomScale > 0 else {
            slot.sharpSurface?.isHidden = true
            return
        }
        // At native or smaller scale the original canvas is already adequate.
        let magnification = effectiveScale
        guard magnification > 1.05 else {
            slot.sharpSurface?.isHidden = true
            return
        }
        let viewport = slot.convert(scrollView.bounds, from: scrollView).intersection(slot.bounds)
        guard !viewport.isNull, viewport.width > 0.5, viewport.height > 0.5 else {
            slot.sharpSurface?.isHidden = true
            return
        }
        let surface: SharpEditorSurface
        if let existing = slot.sharpSurface {
            surface = existing
        } else {
            surface = SharpEditorSurface(frame: .zero)
            slot.insertSubview(surface, aboveSubview: canvas)
            slot.sharpSurface = surface
            slot.raiseTape()
        }
        if inkChanged || surface.pageID != slot.page.id || surface.isHidden {
            surface.updateInk(canvas.ink, page: slot.page)
        }
        surface.isHidden = false
        surface.place(viewport: viewport, bakedScale: bakedScale, outerScale: scrollView.zoomScale,
                      deviceScale: max(traitCollection.displayScale, 1), assets: document.package.assetsDirectory,
                      night: slot.night)
    }

    private func previewSharpInk(_ points: [CGPoint], phase: UITouch.Phase) {
        if phase == .cancelled {
            for slot in slots.values { slot.sharpSurface?.clearPreview() }
            return
        }
        guard phase != .ended, let first = points.first else { return }
        let local = contentView.convert(first, from: strokeHold.view)
        guard let slot = slots.values.first(where: { $0.frame.contains(local) }),
              let surface = slot.sharpSurface, !surface.isHidden,
              let canvas = slot.canvas, let tool = canvas.tool as? PKInkingTool else { return }
        let mapped = points.map { point -> CGPoint in
            let p = slot.convert(point, from: strokeHold.view)
            return CGPoint(x: p.x / bakedScale, y: p.y / bakedScale)
        }
        surface.preview(mapped, color: tool.color, width: tool.width, starts: phase == .began)
    }

    // MARK: PKCanvasViewDelegate''')
])

# A standalone renderer living beside the canvas, not inside PencilKit.
p = root / "OwlLuna/Canvas/PageStackViews.swift"
with p.open("a") as f:
    f.write("""
/// A device-pixel-resolution image of the visible page, including committed ink.
/// The backing size is proportional to the viewport, not the document zoom.
/// Frame and image are committed together so no independently moving ink tiles
/// can be exposed. Touches pass directly through to the original editor.
@MainActor
final class SharpEditorSurface: UIView {
    private(set) var pageID: UUID?
    private var page: NotebookPage?
    private var ink = PKDrawing()
    private var inkRevision = 0
    private var renderedRevision = -1
    private var lastRect = CGRect.null
    private var lastDensity: CGFloat = 0
    private var lastNight = false
    private var lastEven = false
    private var previewPoints: [CGPoint] = []
    private var previewWidth: CGFloat = 0
    private var previewColor = UIColor.black
    private let previewLayer = CAShapeLayer()
    private var scale: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        isOpaque = true
        layer.contentsGravity = .resize
        previewLayer.fillColor = nil
        previewLayer.lineCap = .round
        previewLayer.lineJoin = .round
        layer.addSublayer(previewLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    func updateInk(_ drawing: PKDrawing, page: NotebookPage) {
        self.page = page
        pageID = page.id
        ink = drawing
        inkRevision &+= 1
    }

    func place(viewport: CGRect, bakedScale: CGFloat, outerScale: CGFloat, deviceScale: CGFloat,
               assets: URL, night: Bool) {
        guard let page, bakedScale > 0, outerScale > 0 else { return }
        let screenDensity = bakedScale * outerScale * deviceScale
        let pageRect = CGRect(x: viewport.minX / bakedScale, y: viewport.minY / bakedScale,
                              width: viewport.width / bakedScale, height: viewport.height / bakedScale)
        guard pageRect.width > 0, pageRect.height > 0, screenDensity.isFinite else { return }
        let even = EvenHighlights.isOn
        if pageRect == lastRect && screenDensity == lastDensity && inkRevision == renderedRevision &&
           night == lastNight && even == lastEven && frame == viewport { return }
        let format = UIGraphicsImageRendererFormat(scale: screenDensity, opaque: true)
        let renderer = UIGraphicsImageRenderer(size: pageRect.size, format: format)
        let image = renderer.image { context in
            let ctx = context.cgContext
            ctx.translateBy(x: -pageRect.minX, y: -pageRect.minY)
            PageRenderer.drawBackground(page, assets: assets, in: ctx, size: page.size, items: false, night: night)
            ctx.saveGState()
            ctx.translateBy(x: pageRect.minX, y: pageRect.minY)
            let style = InkVectors.Style(appearance: page.inkAppearance(night: night),
                                         multipliesHighlighter: !page.isDark(night: night),
                                         pictureScale: screenDensity, evenHighlights: even)
            InkVectors.draw(ink, from: pageRect, in: ctx, size: pageRect.size, style: style)
            ctx.restoreGState()
        }
        guard let cgImage = image.cgImage else { return }
        lastRect = pageRect
        lastDensity = screenDensity
        lastNight = night
        lastEven = even
        renderedRevision = inkRevision
        scale = bakedScale
        CATransaction.withoutActions {
            frame = viewport
            layer.contentsScale = outerScale * deviceScale
            layer.contents = cgImage
            positionPreview()
        }
    }

    func preview(_ points: [CGPoint], color: UIColor, width: CGFloat, starts: Bool) {
        if starts { previewPoints.removeAll(keepingCapacity: true) }
        previewPoints.append(contentsOf: points)
        previewColor = color
        previewWidth = width
        positionPreview()
    }

    func clearPreview() {
        previewPoints.removeAll(keepingCapacity: true)
        CATransaction.withoutActions { previewLayer.path = nil }
    }

    private func positionPreview() {
        guard let first = previewPoints.first, !lastRect.isNull else {
            previewLayer.path = nil
            return
        }
        let path = CGMutablePath()
        func local(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x - lastRect.minX) * scale, y: (point.y - lastRect.minY) * scale)
        }
        path.move(to: local(first))
        for point in previewPoints.dropFirst() { path.addLine(to: local(point)) }
        CATransaction.withoutActions {
            previewLayer.frame = bounds
            previewLayer.strokeColor = previewColor.cgColor
            previewLayer.lineWidth = max(0.1, previewWidth * scale)
            previewLayer.path = path
        }
    }
}
""")

# Apple Pencil is the only drawing input, irrespective of the former setting.
edit("OwlLuna/Canvas/PageStack.swift", [
('''    private var effectivePolicy: PKCanvasViewDrawingPolicy {
        switch drawingPolicy {
        case .anyInput, .pencilOnly: drawingPolicy
        default: session.showsToolTray && !UIPencilInteraction.prefersPencilOnlyDrawing ? .anyInput : .pencilOnly
        }
    }''',
 '''    private var effectivePolicy: PKCanvasViewDrawingPolicy { .pencilOnly }''')
])

# Optional, independently generated fountain pen. Ordinary PKStroke storage
# keeps existing document, lasso, undo, eraser, and export compatibility.
edit("OwlLuna/Models/ToolPreset.swift", [
('    var tipFlatness: Double? = nil',
 '''    var tipFlatness: Double? = nil
    var customFountain: Bool? = nil
    var pressureSensitivity: Double? = nil
    var strokeStabilization: Double? = nil

    var usesCustomFountain: Bool { inkType == .fountainPen && customFountain == true }'''),
('    var kindName: String { inkType.map(Self.name(of:)) ?? String(localized: "Pen") }',
 '    var kindName: String { usesCustomFountain ? "Custom Fountain Pen" : inkType.map(Self.name(of:)) ?? String(localized: "Pen") }'),
('''        new.opacity = like.opacity
        guard shelf.add(new)''',
 '''        new.opacity = like.opacity
        new.customFountain = like.customFountain
        new.tipSharpness = like.tipSharpness
        new.tipFlatness = like.tipFlatness
        new.pressureSensitivity = like.pressureSensitivity
        new.strokeStabilization = like.strokeStabilization
        guard shelf.add(new)''')
])

edit("OwlLuna/Editor/PenOptions.swift", [
('            if ink == .marker { evenColour }',
 '''            if ink == .fountainPen {
                Toggle("Custom Fountain Engine", isOn: Binding(get: { pen.usesCustomFountain }, set: { value in
                    toolbox.changePen(id) { $0.customFountain = value }
                }))
                if pen.usesCustomFountain {
                    fountainSlider("Tip Sharpness", value: pen.tipSharpness ?? 0.5) { value in toolbox.changePen(id) { $0.tipSharpness = value } }
                    fountainSlider("Pressure Sensitivity", value: pen.pressureSensitivity ?? 0.5) { value in toolbox.changePen(id) { $0.pressureSensitivity = value } }
                    fountainSlider("Tip Flatness", value: pen.tipFlatness ?? 0.3) { value in toolbox.changePen(id) { $0.tipFlatness = value } }
                    fountainSlider("Stroke Stabilization", value: pen.strokeStabilization ?? 0.2) { value in toolbox.changePen(id) { $0.strokeStabilization = value } }
                }
            }
            if ink == .marker { evenColour }'''),
('    /// One setting for every highlighter: where highlights cross they keep their strength.',
 '''    private func fountainSlider(_ title: String, value: Double, change: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(value.formatted(.percent.precision(.fractionLength(0)))).font(.caption.monospacedDigit())
            }
            Slider(value: Binding(get: { value }, set: change), in: 0...1)
                .accessibilityLabel(Text(title))
        }
    }

    /// One setting for every highlighter: where highlights cross they keep their strength.''')
])

edit("OwlLuna/Canvas/StrokeHold.swift", [
('    var onPencilSamples: (([CGPoint], UITouch.Phase) -> Void)?',
 '    var onPencilSamples: (([CGPoint], UITouch.Phase) -> Void)?\n    var onRawPencilTouches: ((Set<UITouch>, UIEvent, UITouch.Phase) -> Void)?'),
('''        onTouchDown?()
        let fingersDraw''',
 '''        onTouchDown?()
        onRawPencilTouches?(touches, event, .began)
        let fingersDraw'''),
('''        for touch in touches {
            if touch.type == .pencil { onPencilSamples?''',
 '''        onRawPencilTouches?(touches, event, .moved)
        for touch in touches {
            if touch.type == .pencil { onPencilSamples?'''),
('''        if touches.contains(where: { $0.type == .pencil }) { onPencilSamples?([], .ended) }''',
 '''        onRawPencilTouches?(touches, event, .ended)
        if touches.contains(where: { $0.type == .pencil }) { onPencilSamples?([], .ended) }'''),
('''        if touches.contains(where: { $0.type == .pencil }) { onPencilSamples?([], .cancelled) }''',
 '''        onRawPencilTouches?(touches, event, .cancelled)
        if touches.contains(where: { $0.type == .pencil }) { onPencilSamples?([], .cancelled) }''')
])

edit("OwlLuna/Canvas/PageStack.swift", [
('    private var wetPage: UUID?',
 '''    private var wetPage: UUID?
    private var customStroke: FountainStrokeBuilder?
    private var customStrokePage: UUID?
    private var customTouch: ObjectIdentifier?
    private var markerHoldTask: Task<Void, Never>?'''),
('''        strokeHold.onPencilSamples = { [weak self] points, phase in
            self?.sendWetInk(points, phase: phase)
            self?.previewSharpInk(points, phase: phase)
        }''',
 '''        strokeHold.onPencilSamples = { [weak self] points, phase in
            guard let self, customStroke == nil else { return }
            sendWetInk(points, phase: phase)
            previewSharpInk(points, phase: phase)
        }
        strokeHold.onRawPencilTouches = { [weak self] touches, event, phase in
            self?.customFountainTouches(touches, event: event, phase: phase)
        }'''),
('''        for canvas in canvas.both { canvas.drawingGestureRecognizer.isEnabled = enabled }''',
 '''        let custom = canvas !== zoomCanvas && canvas.pageID.flatMap { slots[$0] }.map { customPenAllowed(on: $0) } == true
        for layer in canvas.both {
            let wanted = enabled && !custom
            if layer.drawingGestureRecognizer.isEnabled != wanted { layer.drawingGestureRecognizer.isEnabled = wanted }
        }'''),
('''        for canvas in allCanvases + pool { syncTool(canvas) }
        updateShapeOverlay()''',
 '''        cancelCustomStroke()
        for canvas in allCanvases + pool { syncTool(canvas) }
        for canvas in canvases.values where canvas.isLoaded { setDrawingEnabled(canDraw, canvas) }
        updateShapeOverlay()
        updateWindow()'''),
('''        let magnification = effectiveScale
        guard magnification > 1.05 else {
            slot.sharpSurface?.isHidden = true
            return
        }''',
 '''        // All ordinary pages use one display renderer at every zoom so that
        // custom fountain geometry stays consistent when switching tools.'''),
('''        guard phase != .ended, let first = points.first else { return }''',
 '''        guard phase != .ended, let first = points.first, customStroke == nil else { return }'''),
('''              let canvas = slot.canvas, let tool = canvas.tool as? PKInkingTool else { return }''',
 '''              !customPenAllowed(on: slot),
              let canvas = slot.canvas, let tool = canvas.tool as? PKInkingTool else { return }'''),
('    // MARK: PKCanvasViewDelegate',
 '''    private func customPenAllowed(on slot: PageSlotView) -> Bool {
        toolbox.pen?.usesCustomFountain == true && !slot.page.isBoard && !slot.page.hasItems &&
        !toolbox.isRulerActive && !toolbox.typesHandwriting && toolbox.shape == nil &&
        !isSelectingInk && !isPresenting && replay == nil
    }

    private func cancelCustomStroke() {
        markerHoldTask?.cancel()
        markerHoldTask = nil
        if let id = customStrokePage { slots[id]?.sharpSurface?.setCustomPreview(nil) }
        customStroke = nil
        customStrokePage = nil
        customTouch = nil
    }

    private func customFountainTouches(_ touches: Set<UITouch>, event: UIEvent, phase: UITouch.Phase) {
        // Finger and palm touches are never drawing samples.
        guard let touch = touches.first(where: { $0.type == .pencil }) else { return }
        if phase == .began {
            guard customStroke == nil, canDraw, !isModalShowing, !isPinching, !scrollView.isZooming,
                  let pen = toolbox.pen, pen.usesCustomFountain else { return }
            let p = contentView.convert(touch.location(in: strokeHold.view), from: strokeHold.view)
            guard let slot = slots.values.first(where: { $0.frame.contains(p) }),
                  customPenAllowed(on: slot), slot.canvas?.isLoaded == true else { return }
            refreshSharpSurface(in: slot)
            guard slot.sharpSurface?.isHidden == false else { return }
            customStroke = FountainStrokeBuilder(preset: pen, began: touch.timestamp)
            customTouch = ObjectIdentifier(touch)
            customStrokePage = slot.page.id
        }
        guard let key = customTouch, ObjectIdentifier(touch) == key,
              let id = customStrokePage, let slot = slots[id], let builder = customStroke else { return }
        if phase == .cancelled { cancelCustomStroke(); if liveOutput { mirrored = nil; mirrorPresentation() }; return }
        if phase == .began, toolbox.pen?.inkType == .marker {
            markerHoldTask?.cancel()
            markerHoldTask = Task { @MainActor [weak self, weak builder] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    guard !Task.isCancelled, let self, let builder,
                          self.customStroke === builder, self.customStrokePage == id else { return }
                    if builder.snapMarkerIfHeld() {
                        self.slots[id]?.sharpSurface?.setCustomPreview(builder.stroke)
                        if self.liveOutput, let stroke = builder.stroke {
                            ExternalDisplay.shared.previewStroke(stroke, by: self)
                        }
                        return
                    }
                }
            }
        }
        for sample in event.coalescedTouches(for: touch) ?? [touch] {
            let p = slot.convert(sample.location(in: strokeHold.view), from: strokeHold.view)
            let point = CGPoint(x: p.x / bakedScale, y: p.y / bakedScale)
            let force = sample.maximumPossibleForce > 0 ? sample.force / sample.maximumPossibleForce : 0.45
            builder.append(point, force: force, timestamp: sample.timestamp, lifting: phase == .ended)
        }
        if phase == .ended {
            markerHoldTask?.cancel()
            markerHoldTask = nil
            guard let stroke = builder.stroke, let canvas = slot.canvas else { cancelCustomStroke(); return }
            let drawing = PKDrawing(strokes: canvas.ink.strokes + [stroke])
            customStroke = nil
            customStrokePage = nil
            customTouch = nil
            applyingDrawing { canvas.ink = drawing }
            canvas.strokeCount = nil
            document.canvasDidChangeInk(id, to: drawing)
            mirrorInk(from: canvas, pageID: id)
            refreshSharpSurface(in: slot, inkChanged: true)
            slot.sharpSurface?.setCustomPreview(nil)
            if liveOutput { mirrored = nil; mirrorPresentation() }
        } else {
            slot.sharpSurface?.setCustomPreview(builder.stroke)
            if liveOutput, let stroke = builder.stroke, let canvas = slot.canvas {
                let drawing = PKDrawing(strokes: canvas.ink.strokes + [stroke])
                ExternalDisplay.shared.showLive(slot.page, ink: drawing, assets: document.package.assetsDirectory,
                    links: linkTitles, lifted: session.liftedTapes, by: self)
            }
        }
    }

    // MARK: PKCanvasViewDelegate''')
])

# The live custom pen is a vector overlay, not a complete page redraw per touch.
edit("OwlLuna/Canvas/PageStackViews.swift", [
('    private var previewPoints: [CGPoint] = []',
 '''    private var previewPoints: [CGPoint] = []
    private var customPreview: PKStroke?
    private let customLayer = CAShapeLayer()
    private var customAppearance: UIUserInterfaceStyle = .light'''),
('        layer.addSublayer(previewLayer)',
 '''        layer.addSublayer(previewLayer)
        customLayer.fillRule = .nonZero
        layer.addSublayer(customLayer)'''),
('''    func updateInk(_ drawing: PKDrawing, page: NotebookPage) {''',
 '''    func setCustomPreview(_ stroke: PKStroke?) {
        customPreview = stroke
        positionCustomPreview()
    }

    private func positionCustomPreview() {
        guard let stroke = customPreview, !lastRect.isNull else {
            CATransaction.withoutActions { customLayer.path = nil }
            return
        }
        let transform = CGAffineTransform(translationX: -lastRect.minX, y: -lastRect.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        let placement = InkVectors.placement(of: stroke, toPage: transform, appearance: customAppearance)
        let samples = InkVectors.samples(of: stroke, at: placement)
        let pieces = InkVectors.round(samples, tolerance: placement.tolerance, dot: stroke.path.count == 1)
        let path = CGMutablePath()
        for piece in pieces {
            switch piece {
            case .dot(let center, let radius):
                path.addEllipse(in: CGRect(x: center.x-radius, y: center.y-radius, width: radius*2, height: radius*2))
            case .line(let points, let width):
                let line = CGMutablePath()
                line.addLines(between: points)
                path.addPath(line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1))
            case .outline: break
            }
        }
        CATransaction.withoutActions {
            customLayer.frame = bounds
            customLayer.fillColor = placement.color.cgColor
            customLayer.path = path
        }
    }

    func updateInk(_ drawing: PKDrawing, page: NotebookPage) {'''),
('''        scale = bakedScale
        CATransaction.withoutActions {''',
 '''        scale = bakedScale
        customAppearance = page.inkAppearance(night: night)
        CATransaction.withoutActions {'''),
('''            positionPreview()
        }
    }

    func preview(''',
 '''            positionPreview()
            positionCustomPreview()
        }
    }

    func preview(''')
])

p = root / "OwlLuna/Canvas/PageStackViews.swift"
with p.open("a") as f:
    f.write("""
/// Causal velocity-adaptive stabilizer and pressure-controlled virtual nib.
/// No existing sample is changed on lift; saved and preview geometry use the
/// same round-outline vector engine. The nib's width depends on stroke direction.
@MainActor
final class FountainStrokeBuilder {
    private let preset: ToolPreset
    private let began: TimeInterval
    private let creationDate = Date()
    private var points: [PKStrokePoint] = []
    private var previousRaw: CGPoint?
    private var previousTime: TimeInterval?
    private var filtered: CGPoint?
    private var pressure: CGFloat = 0.45
    private var travelled: CGFloat = 0
    private var previousDiameter: CGFloat?

    init(preset: ToolPreset, began: TimeInterval) {
        self.preset = preset
        self.began = began
    }

    private func unit(_ x: Double) -> CGFloat { CGFloat(min(max(x, 0), 1)) }

    func append(_ raw: CGPoint, force: CGFloat, timestamp: TimeInterval, lifting: Bool) {
        guard raw.x.isFinite, raw.y.isFinite, timestamp.isFinite else { return }
        if let previousTime, timestamp <= previousTime { return }
        let dt = min(max(timestamp - (previousTime ?? timestamp - 1.0/120), 1.0/240), 0.05)
        let last = previousRaw ?? raw
        let distance = hypot(raw.x - last.x, raw.y - last.y)
        if !points.isEmpty && distance < 0.015 { return }
        let speed = distance / dt
        let stability = unit(preset.strokeStabilization ?? 0.2)
        let alpha = 1 - stability * 0.82 / (1 + speed / 110)
        let old = filtered ?? raw
        let point = CGPoint(x: old.x + (raw.x - old.x) * alpha, y: old.y + (raw.y - old.y) * alpha)
        travelled += hypot(point.x - old.x, point.y - old.y)
        let force = min(max(force.isFinite ? force : 0.45, 0.02), 1)
        pressure = points.isEmpty ? force : pressure + (force - pressure) * 0.55
        let sensitivity = unit(preset.pressureSensitivity ?? 0.5)
        let sharpness = unit(preset.tipSharpness ?? 0.5)
        let flatness = unit(preset.tipFlatness ?? 0.3)
        let width = max(CGFloat(preset.width), 0.25)
        let angle = distance > 0.001 ? atan2(raw.y - last.y, raw.x - last.x) : .pi / 4
        let cross = abs(sin(angle - .pi / 4))
        let nibFactor = 1 - flatness * 0.75 * (1 - cross)
        let pressureFactor = 1 + sensitivity * (pow(pressure, 0.7) - 0.5) * 1.6
        let start = 1 - sharpness * 0.82 * max(0, 1 - travelled / max(width * 2.2, 0.3))
        // Preserve a causal taper: pressure release narrows the tip without
        // revising points already drawn. Ignore stationary lift samples.
        let end = lifting ? 1 - sharpness * 0.45 : 1
        let target = max(0.10, width * nibFactor * pressureFactor * start * end)
        let diameter = previousDiameter.map { $0 + (target - $0) * 0.65 } ?? target
        let stored = 2 + diameter / 2
        points.append(PKStrokePoint(location: point, timeOffset: max(0, timestamp-began),
            size: CGSize(width: stored, height: stored), opacity: 1, force: 1,
            azimuth: 0, altitude: .pi / 2))
        previousRaw = raw
        previousTime = timestamp
        filtered = point
        previousDiameter = diameter
    }

    var stroke: PKStroke? {
        guard !points.isEmpty else { return nil }
        return PKStroke(ink: PKInk(.pen, color: preset.uiColor),
            path: PKStrokePath(controlPoints: points, creationDate: creationDate))
    }
}
""")

# Retry the same build; no source behavior changes.

# Two-finger double-tap undo (not a single two-finger tap).
edit("OwlLuna/Canvas/PencilGestures.swift", [
('    var taps: Int { self == .doubleTap ? 2 : 1 }',
 '    var taps: Int { self == .doubleTap || self == .twoFingers ? 2 : 1 }'),
('    func action(_ defaults: UserDefaults = .standard) -> GestureAction { .setting(key, default: initial, defaults: defaults) }',
 '    func action(_ defaults: UserDefaults = .standard) -> GestureAction { self == .twoFingers ? .undo : .setting(key, default: initial, defaults: defaults) }')
])
edit("OwlLuna/Settings/OwlLunaSettingsView.swift", [
('''            SettingsChoiceRow(title: "Two-Finger Tap", value: twoFingerTap.fingerName, selection: $twoFingerTap) {
                ForEach(GestureAction.fingerChoices) { Text($0.fingerName).tag($0) }
            }
            .accessibilityIdentifier("settings.fingers.twoFingerTap")''',
 '''            HStack {
                Text("Two-Finger Double-Tap")
                Spacer()
                Text("Undo").foregroundStyle(Color.textSecondary)
            }
            .settingsRow()
            .accessibilityIdentifier("settings.fingers.twoFingerTap")''')
])

# The custom input path also makes constant-width round markers. Store a
# marker as a PKStroke so undo, erase, lasso, and persistence keep working.
edit("OwlLuna/Canvas/PageStack.swift", [
('''        toolbox.pen?.usesCustomFountain == true && !slot.page.isBoard && !slot.page.hasItems &&''',
 '''        (toolbox.pen?.usesCustomFountain == true || toolbox.pen?.inkType == .marker) &&
        !slot.page.isBoard && !slot.page.hasItems &&'''),
('''                  let pen = toolbox.pen, pen.usesCustomFountain else { return }''',
 '''                  let pen = toolbox.pen, pen.usesCustomFountain || pen.inkType == .marker else { return }'''),
('''            slot.sharpSurface?.setCustomPreview(builder.stroke)
            if liveOutput, let stroke = builder.stroke, let canvas = slot.canvas {
                let drawing = PKDrawing(strokes: canvas.ink.strokes + [stroke])
                ExternalDisplay.shared.showLive(slot.page, ink: drawing, assets: document.package.assetsDirectory,
                    links: linkTitles, lifted: session.liftedTapes, by: self)
            }''',
 '''            slot.sharpSurface?.setCustomPreview(builder.stroke)
            if liveOutput, let stroke = builder.stroke {
                ExternalDisplay.shared.previewStroke(stroke, by: self)
            }'''),
])
edit("OwlLuna/Canvas/PageStackViews.swift", [
('''    private var previousDiameter: CGFloat?''',
 '''    private var previousDiameter: CGFloat?
    private var markerPoints: [PKStrokePoint] = []
    private var markerLastMove: TimeInterval = 0
    private var markerStraight = false
    private var markerLast: CGPoint?
    private var markerLastTime: TimeInterval?
    private var markerLastMovementClock: TimeInterval = 0

    func snapMarkerIfHeld() -> Bool {
        guard preset.inkType == .marker, !markerStraight, markerPoints.count >= 2,
              ProcessInfo.processInfo.systemUptime - markerLastMovementClock >= 0.35 else { return false }
        markerStraight = true
        return true
    }'''),
('''        guard raw.x.isFinite, raw.y.isFinite, timestamp.isFinite else { return }
        if let previousTime''',
 '''        guard raw.x.isFinite, raw.y.isFinite, timestamp.isFinite else { return }
        if preset.inkType == .marker {
            let diameter = max(0.25, CGFloat(preset.width))
            let distance = markerLast.map { hypot(raw.x-$0.x, raw.y-$0.y) } ?? .infinity
            if let lastTime = markerLastTime, timestamp <= lastTime { return }
            markerLastTime = timestamp
            if distance > 0.1 {
                markerLastMove = timestamp
                markerLastMovementClock = ProcessInfo.processInfo.systemUptime
                markerLast = raw
                markerPoints.append(PKStrokePoint(location: raw, timeOffset: max(0, timestamp-began),
                    size: CGSize(width: diameter, height: diameter), opacity: 1, force: 1,
                    azimuth: 0, altitude: .pi/2))
            } else if lifting, timestamp-markerLastMove >= 0.35, markerPoints.count >= 2 {
                markerStraight = true
            }
            return
        }
        if let previousTime'''),
('''        guard !points.isEmpty else { return nil }
        return PKStroke(ink: PKInk(.pen, color: preset.uiColor),''',
 '''        if preset.inkType == .marker {
            guard let first = markerPoints.first, let last = markerPoints.last else { return nil }
            let control = markerStraight && markerPoints.count > 1 ? [first, last] : markerPoints
            // The constant randomSeed distinguishes our circular marker from legacy chisel ink.
            return PKStroke(ink: PKInk(.marker, color: preset.uiColor), path: PKStrokePath(controlPoints: control, creationDate: creationDate),
                transform: .identity, mask: nil, randomSeed: 0x4F574C4D)
        }
        guard !points.isEmpty else { return nil }
        return PKStroke(ink: PKInk(.pen, color: preset.uiColor),'''),
('''        customPreview = stroke
        positionCustomPreview()''',
 '''        let wasMarker = customPreview?.ink.inkType == .marker
        let isMarker = stroke?.ink.inkType == .marker
        if wasMarker != isMarker { markerEpoch &+= 1 }
        customPreview = stroke
        if wasMarker || stroke?.ink.inkType == .marker {
            // Markers must be rendered together with all other markers. An
            // independent translucent preview would darken existing marks.
            renderedRevision = -1
            customLayer.path = nil
            redrawLastViewport()
        } else {
            positionCustomPreview()
        }'''),
('''    private func positionCustomPreview() {
        guard let stroke = customPreview, !lastRect.isNull else {''',
 '''    private func positionCustomPreview() {
        guard let stroke = customPreview, stroke.ink.inkType != .marker, !lastRect.isNull else {''')
])

# Force even-colour blending. Draw round marker strokes as a swept disk, not
# as the Apple Pencil's rotating chisel; preserve legacy ink outlines.
edit("OwlLuna/Canvas/EvenHighlights.swift", [
('    static var isOn: Bool { UserDefaults.standard.bool(forKey: SettingsKey.evenHighlights) }',
 '    static var isOn: Bool { true }'),
('''        return strength(alpha: alpha, breadth: breadth(of: stroke))''',
 '''        if stroke.randomSeed == 0x4F574C4D { return min(max(alpha * 0.35, 0), 1) }
        return strength(alpha: alpha, breadth: breadth(of: stroke))'''),
('''            let strength = strength(alpha: alpha, breadth: found.breadth)''',
 '''            let strength = stroke.randomSeed == 0x4F574C4D ? min(max(alpha * 0.35, 0), 1) : strength(alpha: alpha, breadth: found.breadth)'''),
('''        let placed = placement.placed, scale = placement.scale, turn = placement.turn, single = stroke.path.count == 1''',
 '''        if stroke.randomSeed == 0x4F574C4D {
            let points = Array(stroke.path)
            guard let first = points.first else { return nil }
            let diameter = max(first.size.width, 0.25)
            let centerline = CGMutablePath()
            centerline.move(to: first.location)
            for point in points.dropFirst() { centerline.addLine(to: point.location) }
            let swept: CGPath
            if points.count == 1 || points.allSatisfy({ $0.location == first.location }) {
                swept = CGPath(ellipseIn: CGRect(x: first.location.x-diameter/2, y: first.location.y-diameter/2,
                    width: diameter, height: diameter), transform: nil)
            } else {
                swept = centerline.copy(strokingWithWidth: diameter, lineCap: .round, lineJoin: .round, miterLimit: 1)
            }
            let clipped = stroke.mask.map { swept.intersection($0.cgPath) } ?? swept
            var transform = placement.whole
            return clipped.copy(using: &transform)
        }
        let placed = placement.placed, scale = placement.scale, turn = placement.turn, single = stroke.path.count == 1'''),
('''        for layer in layers(of: marks) {
            ctx.saveGState()
            ctx.setAlpha(layer.opacity)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setBlendMode(.normal)
            ctx.setAlpha(1)
            var index = 0
            while index < layer.marks.count {
                let color = marks[layer.marks[index]].color
                ctx.setFillColor(color)
                while index < layer.marks.count, marks[layer.marks[index]].color == color {
                    ctx.addPath(marks[layer.marks[index]].outline)
                    index += 1
                }
                ctx.fillPath(using: .winding)
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }''',
 '''        // Build one highlight plane. Each mark replaces the previous mark in
        // the plane instead of accumulating alpha. Composite the plane once.
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setBlendMode(.copy)
        for mark in marks {
            ctx.setAlpha(mark.opacity)
            ctx.setFillColor(mark.color)
            ctx.addPath(mark.outline)
            ctx.fillPath(using: .winding)
        }
        ctx.setAlpha(1)
        ctx.endTransparencyLayer()''')
])
edit("OwlLuna/Editor/PenOptions.swift", [
('            if ink == .marker { evenColour }',
 '            if ink == .marker { Text("Round tip · constant width · non-additive opacity").font(.footnote).foregroundStyle(Color.textSecondary) }')
])

# Render work is coalesced on a single serial worker per page. The previous
# image keeps its original page-relative geometry until a new frame completes.
# No background task may overwrite a more recent committed image.
edit("OwlLuna/Canvas/PageStackViews.swift", [
('''    private var lastEven = false
    private var previewPoints''',
 '''    private var lastEven = false
    private var pendingFrame: SharpFrameRequest?
    private var activeRender = false
    private var requestID = 0
    private var committedID = -1
    private var lastRequest: SharpFrameRequest?
    private var markerEpoch = 0
    private var renderedMarkerEpoch = -1
    private var reusedFrames = 0
    private var coalescedFrames = 0
    private var staleCompletions = 0
    private var acceptedFrames = 0
    private var undersampledRequests = 0
    private var renderSeconds: Double = 0
    private var peakRenderSeconds: Double = 0
    private var previewPoints'''),
('''    func place(viewport: CGRect, bakedScale: CGFloat, outerScale: CGFloat, deviceScale: CGFloat,
               assets: URL, night: Bool) {''',
 '''    private struct SharpFrameRequest: @unchecked Sendable {
        var id: Int
        var page: NotebookPage
        var ink: PKDrawing
        var viewport: CGRect
        var pageRect: CGRect
        var bakedScale: CGFloat
        var outerScale: CGFloat
        var deviceScale: CGFloat
        var density: CGFloat
        var assets: URL
        var night: Bool
        var even: Bool
        var revision: Int
        var markerEpoch: Int
    }

    private func redrawLastViewport() {
        guard let r = lastRequest else { return }
        place(viewport: r.viewport, bakedScale: r.bakedScale, outerScale: r.outerScale,
              deviceScale: r.deviceScale, assets: r.assets, night: r.night)
    }

    func place(viewport: CGRect, bakedScale: CGFloat, outerScale: CGFloat, deviceScale: CGFloat,
               assets: URL, night: Bool) {'''),
('''        if pageRect == lastRect && screenDensity == lastDensity && inkRevision == renderedRevision &&
           night == lastNight && even == lastEven && frame == viewport { return }
        let format = UIGraphicsImageRendererFormat(scale: screenDensity, opaque: true)
        let renderer = UIGraphicsImageRenderer(size: pageRect.size, format: format)
        let image = renderer.image { context in
            let ctx = context.cgContext
            ctx.translateBy(x: -pageRect.minX, y: -pageRect.minY)
            PageRenderer.drawBackground(page, assets: assets, in: ctx, size: page.size, items: false, night: night)
            ctx.saveGState()
            ctx.translateBy(x: pageRect.minX, y: pageRect.minY)
            let style = InkVectors.Style(appearance: page.inkAppearance(night: night),
                                         multipliesHighlighter: !page.isDark(night: night),
                                         pictureScale: screenDensity, evenHighlights: even)
            InkVectors.draw(ink, from: pageRect, in: ctx, size: pageRect.size, style: style)
            ctx.restoreGState()
        }
        guard let cgImage = image.cgImage else { return }
        lastRect = pageRect
        lastDensity = screenDensity
        lastNight = night
        lastEven = even
        renderedRevision = inkRevision
        scale = bakedScale
        customAppearance = page.inkAppearance(night: night)
        CATransaction.withoutActions {
            frame = viewport
            layer.contentsScale = outerScale * deviceScale
            layer.contents = cgImage
            positionPreview()
            positionCustomPreview()
        }''',
 '''        let marker = customPreview?.ink.inkType == .marker ? customPreview : nil
        // A retained bitmap is valid only if it covers the requested viewport
        // at or above the actual current device-pixel density.
        if !lastRect.isNull, scale != bakedScale {
            scale = bakedScale
            CATransaction.withoutActions {
                frame = CGRect(x: lastRect.minX*scale, y: lastRect.minY*scale,
                               width: lastRect.width*scale, height: lastRect.height*scale)
                positionPreview()
                positionCustomPreview()
            }
        }
        if !lastRect.isNull, lastDensity < screenDensity { undersampledRequests += 1 }
        if marker == nil, lastRect.contains(pageRect), lastDensity >= screenDensity,
           renderedRevision == inkRevision, renderedMarkerEpoch == markerEpoch,
           lastNight == night, lastEven == even {
            reusedFrames += 1
            // Record the current viewport for subsequent edits, not the old
            // padded bitmap's origin.
            lastRequest = SharpFrameRequest(id: requestID, page: page, ink: ink,
                viewport: viewport, pageRect: pageRect, bakedScale: bakedScale,
                outerScale: outerScale, deviceScale: deviceScale, density: screenDensity,
                assets: assets, night: night, even: even, revision: inkRevision, markerEpoch: markerEpoch)
            pendingFrame = nil
            return
        }
        if marker == nil, let last = lastRequest, last.pageRect == pageRect,
           last.density == screenDensity, last.revision == inkRevision,
           last.markerEpoch == markerEpoch, last.bakedScale == bakedScale,
           last.night == night, last.even == even, (activeRender || pendingFrame != nil) { return }

        requestID &+= 1
        // Give the frame modest extra coverage, bounded by the actual page.
        let padded = pageRect.insetBy(dx: -pageRect.width*0.12, dy: -pageRect.height*0.12)
            .intersection(CGRect(origin: .zero, size: page.size))
        guard !padded.isEmpty else { return }
        let drawing = marker.map { PKDrawing(strokes: ink.strokes + [$0]) } ?? ink
        let r = SharpFrameRequest(id: requestID, page: page, ink: drawing, viewport: viewport,
            pageRect: pageRect, bakedScale: bakedScale, outerScale: outerScale,
            deviceScale: deviceScale, density: screenDensity, assets: assets, night: night, even: even, revision: inkRevision, markerEpoch: markerEpoch)
        lastRequest = r
        var work = r
        work.pageRect = padded
        work.viewport = CGRect(x: padded.minX*bakedScale, y: padded.minY*bakedScale,
                               width: padded.width*bakedScale, height: padded.height*bakedScale)
        if pendingFrame != nil { coalescedFrames += 1 }
        pendingFrame = work
        // The initial frame is synchronous to avoid a blank page.
        if layer.contents == nil {
            pendingFrame = nil
            if let image = Self.render(work) { accept(image, request: work) }
            return
        }
        startRender()
    }

    private final class RenderedFrame: @unchecked Sendable {
        let image: CGImage
        let duration: Double
        init(_ image: CGImage, duration: Double) { self.image = image; self.duration = duration }
    }

    private nonisolated static func render(_ r: SharpFrameRequest) -> RenderedFrame? {
        let started = ProcessInfo.processInfo.systemUptime
        let format = UIGraphicsImageRendererFormat(scale: r.density, opaque: true)
        let renderer = UIGraphicsImageRenderer(size: r.pageRect.size, format: format)
        let image = renderer.image { context in
            let ctx = context.cgContext
            ctx.translateBy(x: -r.pageRect.minX, y: -r.pageRect.minY)
            PageRenderer.drawBackground(r.page, assets: r.assets, in: ctx, size: r.page.size, items: false, night: r.night)
            ctx.saveGState()
            ctx.translateBy(x: r.pageRect.minX, y: r.pageRect.minY)
            let style = InkVectors.Style(appearance: r.page.inkAppearance(night: r.night),
                multipliesHighlighter: !r.page.isDark(night: r.night), pictureScale: r.density, evenHighlights: r.even)
            InkVectors.draw(r.ink, from: r.pageRect, in: ctx, size: r.pageRect.size, style: style)
            ctx.restoreGState()
        }
        return image.cgImage.map { RenderedFrame($0, duration: ProcessInfo.processInfo.systemUptime - started) }
    }

    private func startRender() {
        guard !activeRender, let r = pendingFrame else { return }
        activeRender = true
        pendingFrame = nil
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Self.render(r) }.value
            guard let self else { return }
            activeRender = false
            if let result { accept(result, request: r) }
            startRender()
        }
    }

    private func accept(_ result: RenderedFrame, request r: SharpFrameRequest) {
        guard r.id > committedID, pageID == r.page.id else { return }
        // Never flash an obsolete ink revision back after an erase or undo.
        guard r.revision == inkRevision, r.markerEpoch == markerEpoch else {
            staleCompletions += 1
            return
        }
        // Never replace a sufficient current frame with a lower-quality or
        // off-viewport completion produced for an earlier gesture position.
        if let desired = lastRequest, lastRect.contains(desired.pageRect),
           lastDensity >= desired.density, renderedRevision == inkRevision,
           renderedMarkerEpoch == markerEpoch, lastNight == desired.night, lastEven == desired.even,
           customPreview?.ink.inkType != .marker,
           (!r.pageRect.contains(desired.pageRect) || r.density < desired.density) {
            staleCompletions += 1
            return
        }
        acceptedFrames += 1
        renderSeconds += result.duration
        peakRenderSeconds = max(peakRenderSeconds, result.duration)
        if acceptedFrames % 60 == 0 {
            NSLog("OwlLuna viewport: accepted=%d reused=%d coalesced=%d rejected=%d undersampledRequests=%d meanRenderMs=%.2f maxRenderMs=%.2f strokes=%d", acceptedFrames, reusedFrames, coalescedFrames, staleCompletions, undersampledRequests, renderSeconds * 1000 / Double(acceptedFrames), peakRenderSeconds * 1000, r.ink.strokes.count)
        }
        committedID = r.id
        renderedMarkerEpoch = r.markerEpoch
        lastRect = r.pageRect
        lastDensity = r.density
        lastNight = r.night
        lastEven = r.even
        renderedRevision = r.revision
        scale = lastRequest?.bakedScale ?? r.bakedScale
        customAppearance = r.page.inkAppearance(night: r.night)
        CATransaction.withoutActions {
            frame = CGRect(x: lastRect.minX*scale, y: lastRect.minY*scale,
                width: lastRect.width*scale, height: lastRect.height*scale)
            layer.contentsScale = r.density / max(scale, 0.01)
            layer.contents = result.image
            positionPreview()
            positionCustomPreview()
        }''')
])

# Do not expose a misleading Even Colour off switch in marker options. A
# settings value from older builds is ignored by the renderer.

# Device feedback: startup, share registration, live handoff, and marker cache.

edit("OwlLuna/App/LaunchOverlay.swift", [
    ("        let first = !claimed\n        claimed = true\n        #if DEBUG\n        return isEnabled(arguments: LaunchOptions.arguments, underTest: NSClassFromString(\"XCTestCase\") != nil, firstScene: first)\n        #else\n        return first\n        #endif", "        false"),
])

with info.open("rb") as f:
    config = plistlib.load(f)
pdf_types = [d for d in config["CFBundleDocumentTypes"] if "com.adobe.pdf" in d.get("LSItemContentTypes", [])]
assert len(pdf_types) == 1
pdf_types[0].update(CFBundleTypeRole="Editor", LSHandlerRank="Default", CFBundleTypeExtensions=["pdf"])
config["LSSupportsOpeningDocumentsInPlace"] = False
with info.open("wb") as f:
    plistlib.dump(config, f, sort_keys=False)

edit("OwlLuna/Library/LibraryRootView.swift", [
    ("            heldPDFs.append(url)\n            if !deliverPDFs() { curtain?.hurry() }", "            // Retain the shared file even if the sender grants only temporary access.\n            let source = url.startAccessingSecurityScopedResource()\n            defer { if source { url.stopAccessingSecurityScopedResource() } }\n            if IncomingPDFs.isCopy(url) {\n                heldPDFs.append(url)\n            } else {\n                let folder = IncomingPDFs.holding.appending(path: UUID().uuidString, directoryHint: .isDirectory)\n                let destination = folder.appending(path: url.lastPathComponent)\n                do {\n                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)\n                    try FileManager.default.copyItem(at: url, to: destination)\n                    heldPDFs.append(destination)\n                } catch {\n                    try? FileManager.default.removeItem(at: folder)\n                    NSLog(\"OwlLuna PDF import copy failed: %@\", String(describing: error))\n                    return\n                }\n            }\n            if !deliverPDFs() { curtain?.hurry() }"),
])

edit("OwlLuna/Canvas/PageStack.swift", [
    ("        if phase == .began, toolbox.pen?.inkType == .marker {", "        if phase == .began {"),
    ("                    if builder.snapMarkerIfHeld() {", "                    if builder.snapIfHeld() {"),
    ("            let drawing = PKDrawing(strokes: canvas.ink.strokes + [stroke])\n            customStroke = nil", "            let drawing = PKDrawing(strokes: canvas.ink.strokes + [stroke])\n            if stroke.ink.inkType != .marker { slot.sharpSurface?.retainCommittedPreview(stroke) }\n            customStroke = nil"),
])

edit("OwlLuna/Canvas/PageStackViews.swift", [
    ("    private var markerLastMovementClock: TimeInterval = 0\n\n    func snapMarkerIfHeld() -> Bool {\n        guard preset.inkType == .marker, !markerStraight, markerPoints.count >= 2,\n              ProcessInfo.processInfo.systemUptime - markerLastMovementClock >= 0.35 else { return false }\n        markerStraight = true\n        return true\n    }", "    private var markerLastMovementClock: TimeInterval = 0\n    private var fountainLastMovementClock: TimeInterval = 0\n    private var lastShapeAttemptClock: TimeInterval = -1\n    private var snappedFountain: PKStroke?\n\n    func snapIfHeld() -> Bool {\n        let now = ProcessInfo.processInfo.systemUptime\n        if preset.inkType == .marker {\n            guard !markerStraight, markerPoints.count >= 2, now - markerLastMovementClock >= 0.35 else { return false }\n            markerStraight = true\n            return true\n        }\n        guard ShapeSnap.isEnabled, snappedFountain == nil, points.count >= 4,\n              now - fountainLastMovementClock >= ShapeSnap.holdDuration,\n              lastShapeAttemptClock != fountainLastMovementClock else { return false }\n        lastShapeAttemptClock = fountainLastMovementClock\n        guard let original = stroke, let result = ShapeSnap.snapped(original) else { return false }\n        snappedFountain = result.stroke\n        return true\n    }"),
    ("        if let previousTime, timestamp <= previousTime { return }\n        let dt", "        if snappedFountain != nil { return }\n        if let previousTime, timestamp <= previousTime { return }\n        let dt"),
    ("        if !points.isEmpty && distance < 0.015 { return }\n        let speed", "        if !points.isEmpty && distance < 0.015 { return }\n        if previousRaw == nil || distance > 0.1 { fountainLastMovementClock = ProcessInfo.processInfo.systemUptime }\n        let speed"),
    ("        guard !points.isEmpty else { return nil }\n        return PKStroke(ink: PKInk(.pen, color: preset.uiColor),", "        if let snappedFountain { return snappedFountain }\n        guard !points.isEmpty else { return nil }\n        return PKStroke(ink: PKInk(.pen, color: preset.uiColor),"),
    ("    private let customLayer = CAShapeLayer()\n    private var customAppearance", "    private let customLayer = CAShapeLayer()\n    private struct RetainedInk {\n        let stroke: PKStroke\n        let revision: Int\n        let layer: CAShapeLayer\n    }\n    private var retainedInk: [RetainedInk] = []\n    private var customAppearance"),
    ("    private func positionCustomPreview() {\n        guard let stroke = customPreview, stroke.ink.inkType != .marker, !lastRect.isNull else {\n            CATransaction.withoutActions { customLayer.path = nil }\n            return\n        }", "    func retainCommittedPreview(_ stroke: PKStroke) {\n        let overlay = CAShapeLayer()\n        overlay.fillRule = .nonZero\n        layer.insertSublayer(overlay, below: customLayer)\n        retainedInk.append(RetainedInk(stroke: stroke, revision: inkRevision + 1, layer: overlay))\n        customPreview = nil\n        positionCustomPreview()\n    }\n\n    private func positionCustomPreview() {\n        for retained in retainedInk { positionVector(retained.stroke, on: retained.layer) }\n        guard let stroke = customPreview, stroke.ink.inkType != .marker else {\n            CATransaction.withoutActions { customLayer.path = nil }\n            return\n        }\n        positionVector(stroke, on: customLayer)\n    }\n\n    private func positionVector(_ stroke: PKStroke, on overlay: CAShapeLayer) {\n        guard !lastRect.isNull else { return }"),
    ("        let samples = InkVectors.samples(of: stroke, at: placement)\n        let pieces = InkVectors.round(samples, tolerance: placement.tolerance, dot: stroke.path.count == 1)", "        let pixels = max(1, (lastRequest?.outerScale ?? 1) * (lastRequest?.deviceScale ?? 1))\n        let samples = InkVectors.samples(of: stroke, at: placement, pixelScale: pixels)\n        let pieces = InkVectors.round(samples, tolerance: min(placement.tolerance, 0.12 / pixels), dot: stroke.path.count == 1)"),
    ("            customLayer.frame = bounds\n            customLayer.fillColor = placement.color.cgColor\n            customLayer.path = path", "            overlay.frame = bounds\n            overlay.contentsScale = pixels\n            overlay.fillColor = placement.color.cgColor\n            overlay.path = path"),
    ("        self.page = page\n        pageID = page.id\n        ink = drawing\n        inkRevision &+= 1", "        let oldPage = pageID\n        self.page = page\n        pageID = page.id\n        ink = drawing\n        inkRevision &+= 1\n        // Undo or a page change can invalidate unpresented commits.\n        let dates = Set(drawing.strokes.map { $0.path.creationDate })\n        retainedInk.removeAll { entry in\n            if oldPage != page.id || !dates.contains(entry.stroke.path.creationDate) {\n                entry.layer.removeFromSuperlayer()\n                return true\n            }\n            return false\n        }"),
    ("        var markerEpoch: Int\n    }", "        var markerEpoch: Int\n        var hasDraftMarker = false\n        var markerLayers: MarkerLayers? = nil\n    }"),
    ("        let r = SharpFrameRequest(id: requestID, page: page, ink: drawing, viewport: viewport,", "        var r = SharpFrameRequest(id: requestID, page: page, ink: drawing, viewport: viewport,"),
    ("        lastRequest = r\n        var work = r", "        r.hasDraftMarker = marker != nil\n        lastRequest = r\n        var work = r"),
    ("    private final class RenderedFrame: @unchecked Sendable {\n        let image: CGImage\n        let duration: Double\n        init(_ image: CGImage, duration: Double) { self.image = image; self.duration = duration }\n    }", "    private final class MarkerLayers: @unchecked Sendable {\n        let background: CGImage\n        let foreground: CGImage\n        let rect: CGRect\n        let density: CGFloat\n        let revision: Int\n        let pageID: UUID\n        let night: Bool\n        init(background: CGImage, foreground: CGImage, request: SharpFrameRequest) {\n            self.background = background; self.foreground = foreground\n            rect = request.pageRect; density = request.density; revision = request.revision\n            pageID = request.page.id; night = request.night\n        }\n        func matches(_ r: SharpFrameRequest) -> Bool {\n            rect == r.pageRect && density == r.density && revision == r.revision && pageID == r.page.id && night == r.night\n        }\n    }\n    private var cachedMarkerLayers: MarkerLayers?\n    private final class RenderedFrame: @unchecked Sendable {\n        let image: CGImage\n        let duration: Double\n        let markerLayers: MarkerLayers?\n        init(_ image: CGImage, duration: Double, markerLayers: MarkerLayers? = nil) {\n            self.image = image; self.duration = duration; self.markerLayers = markerLayers\n        }\n    }"),
    ("        let started = ProcessInfo.processInfo.systemUptime\n        let format = UIGraphicsImageRendererFormat(scale: r.density, opaque: true)", "        let started = ProcessInfo.processInfo.systemUptime\n        if r.hasDraftMarker {\n            // Cache the expensive PDF/paper and all non-marker ink while the\n            // marker is moving. Only the shared non-additive highlight plane\n            // needs a fresh render on each request.\n            func raster(opaque: Bool, _ draw: (CGContext) -> Void) -> CGImage? {\n                let format = UIGraphicsImageRendererFormat(scale: r.density, opaque: opaque)\n                return UIGraphicsImageRenderer(size: r.pageRect.size, format: format).image { draw($0.cgContext) }.cgImage\n            }\n            let style = InkVectors.Style(appearance: r.page.inkAppearance(night: r.night),\n                multipliesHighlighter: !r.page.isDark(night: r.night), pictureScale: r.density, evenHighlights: r.even, vectorPixelScale: r.density)\n            let strokes = r.ink.strokes\n            let layers: MarkerLayers\n            if let saved = r.markerLayers, saved.matches(r) {\n                layers = saved\n            } else {\n                guard let background = raster(opaque: true, { ctx in\n                    ctx.translateBy(x: -r.pageRect.minX, y: -r.pageRect.minY)\n                    PageRenderer.drawBackground(r.page, assets: r.assets, in: ctx, size: r.page.size, items: false, night: r.night)\n                }), let foreground = raster(opaque: false, { ctx in\n                    InkVectors.draw(PKDrawing(strokes: strokes.filter { $0.ink.inkType != .marker }), from: r.pageRect, in: ctx, size: r.pageRect.size, style: style)\n                }) else { return nil }\n                layers = MarkerLayers(background: background, foreground: foreground, request: r)\n            }\n            let image = raster(opaque: true) { ctx in\n                UIImage(cgImage: layers.background, scale: r.density, orientation: .up).draw(at: .zero)\n                InkVectors.draw(PKDrawing(strokes: strokes.filter { $0.ink.inkType == .marker }), from: r.pageRect, in: ctx, size: r.pageRect.size, style: style)\n                UIImage(cgImage: layers.foreground, scale: r.density, orientation: .up).draw(at: .zero)\n            }\n            return image.map { RenderedFrame($0, duration: ProcessInfo.processInfo.systemUptime - started, markerLayers: layers) }\n        }\n        let format = UIGraphicsImageRendererFormat(scale: r.density, opaque: true)"),
    ("                multipliesHighlighter: !r.page.isDark(night: r.night), pictureScale: r.density, evenHighlights: r.even)\n            InkVectors.draw", "                multipliesHighlighter: !r.page.isDark(night: r.night), pictureScale: r.density, evenHighlights: r.even, vectorPixelScale: r.density)\n            InkVectors.draw"),
    ("        guard !activeRender, let r = pendingFrame else { return }\n        activeRender = true\n        pendingFrame = nil\n        Task", "        guard !activeRender, var r = pendingFrame else { return }\n        activeRender = true\n        pendingFrame = nil\n        if r.hasDraftMarker, let cached = cachedMarkerLayers, cached.matches(r) { r.markerLayers = cached }\n        let request = r\n        Task"),
    ("            let result = await Task.detached(priority: .userInitiated) { Self.render(r) }.value", "            let result = await Task.detached(priority: .userInitiated) { Self.render(request) }.value"),
    ("            if let result { accept(result, request: r) }\n            startRender()", "            if let result { accept(result, request: request) }\n            startRender()"),
    ("        committedID = r.id\n        renderedMarkerEpoch = r.markerEpoch", "        committedID = r.id\n        cachedMarkerLayers = result.markerLayers\n        renderedMarkerEpoch = r.markerEpoch"),
    ("            layer.contents = result.image\n            positionPreview()\n            positionCustomPreview()", "            layer.contents = result.image\n            retainedInk.removeAll { entry in\n                guard entry.revision <= r.revision else { return false }\n                entry.layer.removeFromSuperlayer()\n                return true\n            }\n            positionPreview()\n            positionCustomPreview()"),
])

edit("OwlLuna/Canvas/InkVectors.swift", [
    ("        var evenHighlights = EvenHighlights.isOn", "        var evenHighlights = EvenHighlights.isOn\n        var vectorPixelScale: CGFloat = 1"),
    ("                fill(stroke, nib: nib, toPage: toPage, in: ctx, appearance: style.appearance)", "                fill(stroke, nib: nib, toPage: toPage, in: ctx, appearance: style.appearance, pixelScale: style.vectorPixelScale)"),
    ("    static func points(of stroke: PKStroke) -> [PKStrokePoint] {\n        let interpolated = Array(stroke.path.interpolatedPoints(by: .distance(0.5)))", "    static func points(of stroke: PKStroke, step: CGFloat = 0.5) -> [PKStrokePoint] {\n        let interpolated = Array(stroke.path.interpolatedPoints(by: .distance(step)))"),
    ("    static func samples(of stroke: PKStroke, at placement: Placement) -> [Sample] {\n        let placed = placement.placed\n        return points(of: stroke).map { point in", "    static func samples(of stroke: PKStroke, at placement: Placement, pixelScale: CGFloat = 1) -> [Sample] {\n        let placed = placement.placed\n        let density = max(1, placement.scale * pixelScale)\n        let step: CGFloat = pixelScale > 1 ? max(0.04, min(0.5, 0.5 / density)) : 0.5\n        return points(of: stroke, step: step).map { point in"),
    ("    private static func fill(_ stroke: PKStroke, nib: Nib, toPage: CGAffineTransform, in ctx: CGContext, appearance: UIUserInterfaceStyle) {\n        let placement = Self.placement(of: stroke, toPage: toPage, appearance: appearance)\n        let samples = Self.samples(of: stroke, at: placement)", "    private static func fill(_ stroke: PKStroke, nib: Nib, toPage: CGAffineTransform, in ctx: CGContext, appearance: UIUserInterfaceStyle, pixelScale: CGFloat) {\n        let placement = Self.placement(of: stroke, toPage: toPage, appearance: appearance)\n        let samples = Self.samples(of: stroke, at: placement, pixelScale: pixelScale)"),
    ("case .round: drawLines(round(samples, tolerance: placement.tolerance, dot: stroke.path.count == 1), color: color.cgColor, in: ctx)", "case .round: drawLines(round(samples, tolerance: min(placement.tolerance, 0.12 / max(1, pixelScale)), dot: stroke.path.count == 1), color: color.cgColor, in: ctx)"),
])

# HDMI: retain the iPad camera rectangle, including its off-page margins.
edit("OwlLuna/Canvas/PageStack.swift", [
    ("        let visible = CGRect(x: (scrollView.contentOffset.x + area.minX) / effectiveScale, y: (scrollView.contentOffset.y + area.minY) / effectiveScale,\n                             width: area.width / effectiveScale, height: area.height / effectiveScale).intersection(frame)\n        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)", "        // Live HDMI follows the complete readable iPad viewport, including\n        // space outside the sheet. Convert through the actual scroll hierarchy\n        // so pinch transforms, baked zoom and panning share one coordinate space.\n        let visible: CGRect\n        if liveOutput && !isPresenting && layout.solo != index {\n            let local = contentView.convert(area, from: view)\n            visible = CGRect(x: local.minX / bakedScale, y: local.minY / bakedScale,\n                             width: local.width / bakedScale, height: local.height / bakedScale)\n        } else {\n            let raw = CGRect(x: (scrollView.contentOffset.x + area.minX) / effectiveScale,\n                             y: (scrollView.contentOffset.y + area.minY) / effectiveScale,\n                             width: area.width / effectiveScale, height: area.height / effectiveScale)\n            visible = liveOutput && !isPresenting ? raw : raw.intersection(frame)\n        }\n        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)"),
])

# HDMI telemetry export from the presenter menu, not on the output screen.
edit("OwlLuna/Editor/EditorView.swift", [
    ("            Label(session.liveOutput ? \"Stop Live HDMI Output\" : \"Start Live HDMI Output\", systemImage: \"tv\")\n        }", "            Label(session.liveOutput ? \"Stop Live HDMI Output\" : \"Start Live HDMI Output\", systemImage: \"tv\")\n        }\n        let diagnostics = Button { ExternalDisplay.shared.shareDiagnostics() } label: {\n            Label(\"Share HDMI Diagnostics\", systemImage: \"waveform.path\")\n        }"),
    ("                live\n                start", "                live\n                diagnostics\n                start"),
    ("            live\n            start", "            live\n            diagnostics\n            start"),
])

# Custom engines are the fountain pen and marker, not optional alternate presets.

edit("OwlLuna/Models/ToolPreset.swift", [
    ("var usesCustomFountain: Bool { inkType == .fountainPen && customFountain == true }", "var usesCustomFountain: Bool { inkType == .fountainPen }"),
    ("var kindName: String { usesCustomFountain ? \"Custom Fountain Pen\" : inkType.map(Self.name(of:)) ?? String(localized: \"Pen\") }", "var kindName: String { inkType.map(Self.name(of:)) ?? String(localized: \"Pen\") }"),
])

edit("OwlLuna/Editor/PenOptions.swift", [
    ("                Toggle(\"Custom Fountain Engine\", isOn: Binding(get: { pen.usesCustomFountain }, set: { value in\n                    toolbox.changePen(id) { $0.customFountain = value }\n                }))\n                if pen.usesCustomFountain {", "                if pen.usesCustomFountain {"),
])

edit("OwlLuna/Canvas/PageStack.swift", [
    ("        surface.isHidden = false\n        surface.place(viewport: viewport,", "        surface.isHidden = false\n        surface.setMarkerToolActive(toolbox.pen?.inkType == .marker)\n        surface.place(viewport: viewport,"),
])

edit("OwlLuna/Canvas/PageStackViews.swift", [
    ("    private var snappedFountain: PKStroke?\n\n    func snapIfHeld()", "    private var snappedFountain: PKStroke?\n    private var recognizedShape: SnappedShape?\n    private var shapeReference: PKStroke?\n    private var holdLocation: CGPoint?\n    private var markerEndpoint: CGPoint?\n\n    func snapIfHeld()"),
    ("            markerStraight = true\n            return true\n        }\n        guard ShapeSnap.isEnabled", "            markerStraight = true\n            markerEndpoint = markerLast\n            return true\n        }\n        guard ShapeSnap.isEnabled"),
    ("        snappedFountain = result.stroke\n        return true\n    }", "        recognizedShape = result.shape\n        shapeReference = result.stroke\n        holdLocation = previousRaw\n        snappedFountain = shapeStroke(result.shape, using: result.stroke)\n        return true\n    }\n\n    private func shapeStroke(_ shape: SnappedShape, using reference: PKStroke) -> PKStroke {\n        let source = Array(reference.path)\n        guard let first = source.first else { return reference }\n        let locations = shape.controlPoints(startingNear: first.location)\n        guard !locations.isEmpty else { return reference }\n        let points = locations.enumerated().map { index, location in\n            PKStrokePoint(location: location, timeOffset: (source.last?.timeOffset ?? 0) * Double(index) / Double(max(1, locations.count-1)),\n                size: first.size, opacity: first.opacity, force: first.force,\n                azimuth: first.azimuth, altitude: first.altitude)\n        }\n        return PKStroke(ink: reference.ink, path: PKStrokePath(controlPoints: points, creationDate: reference.path.creationDate),\n            transform: .identity, mask: nil, randomSeed: 0x4F574C53)\n    }\n\n    private func adjustSnappedShape(to raw: CGPoint) {\n        guard let shape = recognizedShape, let reference = shapeReference, let held = holdLocation else { return }\n        let dx = raw.x-held.x, dy = raw.y-held.y\n        guard hypot(dx, dy) > 0.4 else {\n            snappedFountain = shapeStroke(shape, using: reference)\n            return\n        }\n        func shifted(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x+dx, y: p.y+dy) }\n        let adjusted: SnappedShape\n        switch shape {\n        case .line(let a, let b):\n            adjusted = .line(a, ShapeRecognizer.squared(end: shifted(b), keepingStart: a))\n        case .arrow(let a, let b, let head):\n            let end = ShapeRecognizer.squared(end: shifted(b), keepingStart: a)\n            adjusted = .arrow(a, end, head: min(head, ShapeRecognizer.distance(a,end)*0.4))\n        case .polyline(let corners):\n            guard let last = corners.last, corners.count >= 2 else { return }\n            var moved = corners\n            moved[moved.count-1] = ShapeRecognizer.squared(end: shifted(last), keepingStart: moved[moved.count-2])\n            adjusted = .polyline(moved)\n        case .polygon(let corners):\n            let box = ShapeRecognizer.bounds(of: corners)\n            let handle = CGPoint(x: held.x < box.midX ? box.minX : box.maxX, y: held.y < box.midY ? box.minY : box.maxY)\n            let anchor = CGPoint(x: handle.x == box.minX ? box.maxX : box.minX, y: handle.y == box.minY ? box.maxY : box.minY)\n            let sx = max(0.08, min(20, 1 + dx / (handle.x-anchor.x == 0 ? 1 : handle.x-anchor.x)))\n            let sy = max(0.08, min(20, 1 + dy / (handle.y-anchor.y == 0 ? 1 : handle.y-anchor.y)))\n            adjusted = .polygon(corners.map { CGPoint(x: anchor.x+($0.x-anchor.x)*sx, y: anchor.y+($0.y-anchor.y)*sy) })\n        case .ellipse(let center, let radii, let rotation):\n            let initial = ShapeRecognizer.rotate(held, about: center, by: -rotation)\n            let current = ShapeRecognizer.rotate(raw, about: center, by: -rotation)\n            let rx = max(1, radii.width + (initial.x < center.x ? initial.x-current.x : current.x-initial.x))\n            let ry = max(1, radii.height + (initial.y < center.y ? initial.y-current.y : current.y-initial.y))\n            adjusted = .ellipse(center: center, radii: CGSize(width: rx, height: ry), rotation: rotation)\n        }\n        snappedFountain = shapeStroke(adjusted, using: reference)\n    }"),
    ("        if snappedFountain != nil { return }", "        if snappedFountain != nil { adjustSnappedShape(to: raw); return }"),
    ("            let diameter = max(0.25, CGFloat(preset.width))\n            let distance = markerLast.map", "            if markerStraight, let first = markerPoints.first {\n                markerEndpoint = ShapeRecognizer.squared(end: raw, keepingStart: first.location)\n                return\n            }\n            let diameter = max(0.25, CGFloat(preset.width))\n            let distance = markerLast.map"),
    ("            let control = markerStraight && markerPoints.count > 1 ? [first, last] : markerPoints", "            let endpoint = markerEndpoint ?? last.location\n            let snapped = ShapeRecognizer.squared(end: endpoint, keepingStart: first.location)\n            let end = PKStrokePoint(location: snapped, timeOffset: last.timeOffset, size: last.size, opacity: 1, force: 1, azimuth: 0, altitude: .pi/2)\n            let control = markerStraight && markerPoints.count > 1 ? [first, end] : markerPoints"),
    ("        return PKStroke(ink: PKInk(.pen, color: preset.uiColor),\n            path: PKStrokePath(controlPoints: points, creationDate: creationDate))", "        return PKStroke(ink: PKInk(.pen, color: preset.uiColor),\n            path: PKStrokePath(controlPoints: points, creationDate: creationDate),\n            transform: .identity, mask: nil, randomSeed: 0x4F574C46)"),
    ("    private var cachedMarkerLayers: MarkerLayers?", "    private var cachedMarkerLayers: MarkerLayers?\n    private var markerToolActive = false\n\n    func setMarkerToolActive(_ enabled: Bool) {\n        guard markerToolActive != enabled else { return }\n        markerToolActive = enabled\n        if enabled { renderedRevision = -1 }\n        else { cachedMarkerLayers = nil }\n    }"),
    ("        r.hasDraftMarker = marker != nil", "        r.hasDraftMarker = marker != nil || markerToolActive"),
    ("        if marker == nil, lastRect.contains(pageRect), lastDensity >= screenDensity,\n           renderedRevision == inkRevision, renderedMarkerEpoch == markerEpoch,", "        if marker == nil, lastRect.contains(pageRect), lastDensity >= screenDensity,\n           (!markerToolActive || cachedMarkerLayers?.revision == inkRevision),\n           renderedRevision == inkRevision, renderedMarkerEpoch == markerEpoch,"),
    ("        let pieces = InkVectors.round(samples, tolerance: min(placement.tolerance, 0.12 / pixels), dot: stroke.path.count == 1)\n        let path = CGMutablePath()\n        for piece in pieces {", "        let path = CGMutablePath()\n        if stroke.randomSeed == 0x4F574C46 {\n            path.addPath(InkVectors.smoothFountainOutline(samples))\n        } else {\n        let pieces = InkVectors.round(samples, tolerance: min(placement.tolerance, 0.12 / pixels), dot: stroke.path.count == 1)\n        for piece in pieces {"),
    ("            case .outline: break\n            }\n        }\n        CATransaction.withoutActions {\n            overlay.frame", "            case .outline: break\n            }\n        }\n        }\n        CATransaction.withoutActions {\n            overlay.frame"),
])

edit("OwlLuna/Canvas/ShapeSnap.swift", [
    ("            return arrow(corners) ?? .polyline(corners)", "            return arrow(corners) ?? .polyline(axisAligned(corners, closed: false))"),
    ("            return .polygon(corners.count == 4 ? rectangle(from: corners) ?? corners : corners)", "            return .polygon(axisAligned(corners.count == 4 ? rectangle(from: corners) ?? corners : corners, closed: true))"),
    ("return .polygon(corners) }", "return .polygon(axisAligned(corners, closed: true)) }"),
    ("    // MARK: Geometry", "    /// Snap nearly horizontal/vertical edges as connected constraints, so a\n    /// shared vertex cannot be moved independently by its two neighboring edges.\n    private static func axisAligned(_ points: [CGPoint], closed: Bool) -> [CGPoint] {\n        guard points.count > 1 else { return points }\n        var xs = Array(points.indices), ys = Array(points.indices)\n        func root(_ groups: [Int], _ index: Int) -> Int {\n            var i = index\n            while groups[i] != i { i = groups[i] }\n            return i\n        }\n        let limit = 7 * CGFloat.pi / 180\n        for i in 0..<(closed ? points.count : points.count-1) {\n            let j = (i+1) % points.count\n            let dx = abs(points[j].x-points[i].x), dy = abs(points[j].y-points[i].y)\n            guard hypot(dx,dy) > 0.01 else { continue }\n            if atan2(dy,dx) <= limit {\n                let a = root(ys,i), b = root(ys,j)\n                ys[a] = b\n            } else if atan2(dx,dy) <= limit {\n                let a = root(xs,i), b = root(xs,j)\n                xs[a] = b\n            }\n        }\n        var xSum: [Int: CGFloat] = [:], ySum: [Int: CGFloat] = [:]\n        var xCount: [Int: Int] = [:], yCount: [Int: Int] = [:]\n        for i in points.indices {\n            let x = root(xs,i), y = root(ys,i)\n            xSum[x, default: 0] += points[i].x; xCount[x, default: 0] += 1\n            ySum[y, default: 0] += points[i].y; yCount[y, default: 0] += 1\n        }\n        return points.indices.map { i in\n            let x = root(xs,i), y = root(ys,i)\n            return CGPoint(x: xSum[x, default: points[i].x]/CGFloat(xCount[x, default: 1]),\n                           y: ySum[y, default: points[i].y]/CGFloat(yCount[y, default: 1]))\n        }\n    }\n\n    // MARK: Geometry"),
])

edit("OwlLuna/Canvas/InkVectors.swift", [
    ("case .round: drawLines(round(samples, tolerance: min(placement.tolerance, 0.12 / max(1, pixelScale)), dot: stroke.path.count == 1), color: color.cgColor, in: ctx)", "case .round:\n            if stroke.randomSeed == 0x4F574C46 {\n                ctx.setFillColor(color.cgColor)\n                ctx.addPath(smoothFountainOutline(samples))\n                ctx.fillPath(using: .winding)\n            } else {\n                drawLines(round(samples, tolerance: min(placement.tolerance, 0.12 / max(1, pixelScale)), dot: stroke.path.count == 1), color: color.cgColor, in: ctx)\n            }"),
    ("    private static func drawLines(_ pieces: [Piece], color: CGColor, in ctx: CGContext) {", "    /// Swept variable-radius nib with additive winding and curved caps.\n    /// Self-crossings and sharp reversals cannot punch holes in the stroke.\n    /// The same path is consumed by editor preview, saved ink and HDMI.\n    static func smoothFountainOutline(_ input: [Sample]) -> CGPath {\n        // A single left/right ribbon folds through itself when the nib turns\n        // more sharply than its radius. Its winding can cancel inside loops.\n        // Instead sweep the round nib along the sampled spline. Every closed\n        // component has positive winding, so intersections ADD coverage and\n        // never subtract it, including an exact 180-degree reversal.\n        let path = CGMutablePath()\n        var samples: [Sample] = []\n        for sample in input {\n            guard sample.location.x.isFinite, sample.location.y.isFinite,\n                  sample.radius.isFinite else { continue }\n            if let last = samples.last,\n               hypot(sample.location.x-last.location.x,sample.location.y-last.location.y) < 0.0001 {\n                // Preserve the largest footprint if the Pencil pauses.\n                if sample.radius > last.radius { samples[samples.count-1] = sample }\n            } else {\n                samples.append(sample)\n            }\n        }\n        guard !samples.isEmpty else { return path }\n        let k: CGFloat = 0.5522847498307936\n        // Construct circles explicitly to keep their winding consistent with\n        // the tangent bridges, regardless of context or ellipse conventions.\n        func disc(_ c: CGPoint, _ r: CGFloat) {\n            path.move(to: CGPoint(x:c.x+r,y:c.y))\n            path.addCurve(to: CGPoint(x:c.x,y:c.y+r),\n                control1: CGPoint(x:c.x+r,y:c.y+k*r), control2: CGPoint(x:c.x+k*r,y:c.y+r))\n            path.addCurve(to: CGPoint(x:c.x-r,y:c.y),\n                control1: CGPoint(x:c.x-k*r,y:c.y+r), control2: CGPoint(x:c.x-r,y:c.y+k*r))\n            path.addCurve(to: CGPoint(x:c.x,y:c.y-r),\n                control1: CGPoint(x:c.x-r,y:c.y-k*r), control2: CGPoint(x:c.x-k*r,y:c.y-r))\n            path.addCurve(to: CGPoint(x:c.x+r,y:c.y),\n                control1: CGPoint(x:c.x+k*r,y:c.y-r), control2: CGPoint(x:c.x+r,y:c.y-k*r))\n            path.closeSubpath()\n        }\n        for i in samples.indices {\n            let a = samples[i].location, ra = max(0.001,samples[i].radius)\n            disc(a,ra)\n            guard i+1 < samples.count else { continue }\n            let b = samples[i+1].location, rb = max(0.001,samples[i+1].radius)\n            let dx = b.x-a.x, dy = b.y-a.y, length = hypot(dx,dy)\n            // If the larger disk contains the smaller one, no bridge is needed.\n            guard length > abs(rb-ra)+0.000001 else { continue }\n            let ux = dx/length, uy = dy/length\n            let along = (ra-rb)/length, across = sqrt(max(0,1-along*along))\n            let plus = CGPoint(x:ux*along-uy*across,y:uy*along+ux*across)\n            let minus = CGPoint(x:ux*along+uy*across,y:uy*along-ux*across)\n            func tangent(_ c: CGPoint,_ r: CGFloat,_ n: CGPoint) -> CGPoint {\n                CGPoint(x:c.x+r*n.x,y:c.y+r*n.y)\n            }\n            path.move(to:tangent(a,ra,plus))\n            path.addLine(to:tangent(a,ra,minus))\n            path.addLine(to:tangent(b,rb,minus))\n            path.addLine(to:tangent(b,rb,plus))\n            path.closeSubpath()\n        }\n        return path\n    }\n\n    private static func drawLines(_ pieces: [Piece], color: CGColor, in ctx: CGContext) {"),
])

# Permanent custom pen routing; a per-canvas fallback is never persisted as a tool preference.

edit("OwlLuna/Canvas/PageStack.swift", [
    ("        guard !slot.page.isBoard, !slot.page.hasItems, let canvas = slot.canvas, canvas.isLoaded,\n              !isPresenting, replay == nil, bakedScale > 0, scrollView.zoomScale > 0 else {", "        guard slot.card == nil, let canvas = slot.canvas, canvas.isLoaded,\n              !isPresenting, replay == nil, bakedScale > 0, scrollView.zoomScale > 0 else {"),
    ("        if inkChanged || surface.pageID != slot.page.id || surface.isHidden {\n            surface.updateInk(canvas.ink, page: slot.page)\n        }", "        if inkChanged || surface.pageID != slot.page.id || surface.isHidden || surface.pageContentChanged(slot.page) {\n            surface.updateInk(canvas.ink, page: slot.page)\n        }"),
    ("        surface.setMarkerToolActive(toolbox.pen?.inkType == .marker)\n        surface.place(viewport: viewport, bakedScale: bakedScale, outerScale: scrollView.zoomScale,\n                      deviceScale: max(traitCollection.displayScale, 1), assets: document.package.assetsDirectory,\n                      night: slot.night)", "        surface.setMarkerToolActive(toolbox.pen?.inkType == .marker)\n        surface.links = linkTitles\n        surface.place(viewport: viewport, bakedScale: bakedScale, outerScale: scrollView.zoomScale,\n                      deviceScale: max(traitCollection.displayScale, 1), assets: document.package.assetsDirectory,\n                      night: slot.night)\n        if !surface.hasRenderableFrame {\n            surface.isHidden = true\n        }\n        setDrawingEnabled(canDraw, canvas)"),
    ("    private func customPenAllowed(on slot: PageSlotView) -> Bool {\n        (toolbox.pen?.usesCustomFountain == true || toolbox.pen?.inkType == .marker) &&\n        !slot.page.isBoard && !slot.page.hasItems &&\n        !toolbox.isRulerActive && !toolbox.typesHandwriting && toolbox.shape == nil &&\n        !isSelectingInk && !isPresenting && replay == nil\n    }", "    private func wantsCustomPen(on slot: PageSlotView) -> Bool {\n        (toolbox.pen?.usesCustomFountain == true || toolbox.pen?.inkType == .marker) &&\n        slot.card == nil && !toolbox.isRulerActive && !toolbox.typesHandwriting && toolbox.shape == nil &&\n        !isSelectingInk && !isPresenting && replay == nil\n    }\n\n    private func customPenAllowed(on slot: PageSlotView) -> Bool {\n        wantsCustomPen(on: slot) && slot.sharpSurface?.isHidden == false &&\n        slot.sharpSurface?.hasRenderableFrame == true\n    }"),
    ("            guard let slot = slots.values.first(where: { $0.frame.contains(p) }),\n                  customPenAllowed(on: slot), slot.canvas?.isLoaded == true else { return }\n            refreshSharpSurface(in: slot)\n            guard slot.sharpSurface?.isHidden == false else { return }", "            guard let slot = slots.values.first(where: { $0.frame.contains(p) }),\n                  wantsCustomPen(on: slot), slot.canvas?.isLoaded == true else { return }\n            // Do not change engines midway through a Pencil gesture. A missing\n            // frame is a transient fallback for this stroke only; no preset is changed.\n            guard customPenAllowed(on: slot) else {\n                NSLog(\"OwlLuna custom ink fallback: render surface not ready\")\n                return\n            }"),
    ("            } else if changed || (all && page.hasItems) {\n                syncItems(in: slot)\n            }", "            } else if changed || (all && page.hasItems) {\n                syncItems(in: slot)\n                refreshSharpSurface(in: slot, inkChanged: true)\n            }"),
])

edit("OwlLuna/Canvas/PageStackViews.swift", [
    ("            if let canvas, canvas.superview === self { insertSubview(view, aboveSubview: canvas) } else { addSubview(view) }", "            if let surface = sharpSurface, surface.superview === self {\n                insertSubview(view, aboveSubview: surface)\n            } else if let canvas, canvas.superview === self {\n                insertSubview(view, aboveSubview: canvas)\n            } else { addSubview(view) }"),
    ("    private var ink = PKDrawing()\n    private var inkRevision = 0", "    private var ink = PKDrawing()\n    var links: LinkTitles?\n    var hasRenderableFrame: Bool { layer.contents != nil }\n    func pageContentChanged(_ incoming: NotebookPage) -> Bool {\n        guard let page else { return true }\n        return page.id != incoming.id || page.size != incoming.size ||\n            page.extra[\"items\"] != incoming.extra[\"items\"] ||\n            page.thumbnailKey != incoming.thumbnailKey\n    }\n    private var inkRevision = 0"),
    ("        var markerLayers: MarkerLayers? = nil\n    }", "        var markerLayers: MarkerLayers? = nil\n        var links: LinkTitles? = nil\n    }"),
    ("        r.hasDraftMarker = marker != nil || markerToolActive\n        lastRequest = r", "        r.hasDraftMarker = marker != nil || markerToolActive\n        r.links = links\n        lastRequest = r"),
    ("                    ctx.translateBy(x: -r.pageRect.minX, y: -r.pageRect.minY)\n                    PageRenderer.drawBackground(r.page, assets: r.assets, in: ctx, size: r.page.size, items: false, night: r.night)", "                    Self.drawViewportBackground(r, in: ctx)"),
    ("            ctx.translateBy(x: -r.pageRect.minX, y: -r.pageRect.minY)\n            PageRenderer.drawBackground(r.page, assets: r.assets, in: ctx, size: r.page.size, items: false, night: r.night)\n            ctx.saveGState()\n            ctx.translateBy(x: r.pageRect.minX, y: r.pageRect.minY)", "            Self.drawViewportBackground(r, in: ctx)\n            ctx.saveGState()"),
    ("    private nonisolated static func render(_ r: SharpFrameRequest) -> RenderedFrame? {", "    private nonisolated static func drawViewportBackground(_ r: SharpFrameRequest, in ctx: CGContext) {\n        ctx.saveGState()\n        defer { ctx.restoreGState() }\n        if r.page.isBoard {\n            // A whiteboard is 40,000 points square. Only draw its visible\n            // piece and keep the original board-space coordinates for ink.\n            let piece = Whiteboard.piece(of: r.page, in: r.pageRect)\n            PageRenderer.drawBackground(piece, assets: r.assets, in: ctx, size: piece.size,\n                items: true, links: r.links, night: r.night)\n        } else {\n            ctx.translateBy(x: -r.pageRect.minX, y: -r.pageRect.minY)\n            PageRenderer.drawBackground(r.page, assets: r.assets, in: ctx, size: r.page.size,\n                items: true, links: r.links, night: r.night)\n        }\n    }\n\n    private nonisolated static func render(_ r: SharpFrameRequest) -> RenderedFrame? {"),
])

# Disable handwriting recognition and remove its toolbar affordances; keep legacy enum decoding compatible.

edit("OwlLuna/Models/ToolPreset.swift", [
    ("    static let helpers: [ToolExtra] = [.ruler, .shapes, .typing, .zoomWindow]", "    static let helpers: [ToolExtra] = [.ruler, .shapes, .zoomWindow]\n    static let allCases: [ToolExtra] = [.picture, .text, .sticker, .link, .tape, .ruler, .zoomWindow, .shapes]"),
    ("    var typesHandwriting = false {\n        didSet { if typesHandwriting != oldValue { post() } }\n    }", "    var typesHandwriting: Bool {\n        get { false }\n        set { /* Handwriting recognition is disabled. */ }\n    }"),
    ("        extras = saved?.extras.map { Set($0.compactMap(ToolExtra.init(rawValue:))) } ?? Set(ToolExtra.starters)", "        extras = saved?.extras.map { Set($0.compactMap(ToolExtra.init(rawValue:)).filter { $0 != .typing }) } ?? Set(ToolExtra.starters)"),
    ("    func setExtra(_ extra: ToolExtra, shown: Bool) {\n        guard extras.contains(extra) != shown else { return }", "    func setExtra(_ extra: ToolExtra, shown: Bool) {\n        guard extra != .typing, extras.contains(extra) != shown else { return }"),
])

edit("OwlLuna/Canvas/PageStack.swift", [
    ("        slot.card == nil && !toolbox.isRulerActive && !toolbox.typesHandwriting && toolbox.shape == nil &&", "        slot.card == nil && !toolbox.isRulerActive && toolbox.shape == nil &&"),
])

edit("OwlLuna/Models/ToolPreset.swift", [
    ("    var width = Double(PKEraserTool.EraserType.fixedWidthBitmap.defaultWidth)\n    var highlighterOnly = false", "    var width = Double(PKEraserTool.EraserType.fixedWidthBitmap.defaultWidth)\n    var strokeWidth = 24.0\n    var highlighterOnly = false\n\n    static let strokeWidths: ClosedRange<Double> = 4...100\n    var hitWidth: CGFloat {\n        if kind == .strokes { return CGFloat(min(max(strokeWidth, Self.strokeWidths.lowerBound), Self.strokeWidths.upperBound)) }\n        return CGFloat(min(max(width, Self.widths.lowerBound), Self.widths.upperBound))\n    }"),
    ("        if let width = try values.decodeIfPresent(Double.self, forKey: .width) { self.width = width }", "        if let width = try values.decodeIfPresent(Double.self, forKey: .width) { self.width = width }\n        if let strokeWidth = try values.decodeIfPresent(Double.self, forKey: .strokeWidth) { self.strokeWidth = strokeWidth }"),
])

edit("OwlLuna/Editor/PenOptions.swift", [
    ("        let width = eraser.width.formatted(.number.precision(.fractionLength(0)))", "        let width = Double(eraser.hitWidth).formatted(.number.precision(.fractionLength(0)))"),
    ("            if eraser.kind == .part {\n                let widths = Eraser.widths, span = widths.upperBound - widths.lowerBound\n                WidthBar(travel: Binding(get: { (eraser.width - widths.lowerBound) / span }, set: { travel in\n                    var changed = eraser\n                    changed.width = widths.lowerBound + span * travel\n                    toolbox.setEraser(changed)\n                }),", "            Group {\n                let widths = eraser.kind == .strokes ? Eraser.strokeWidths : Eraser.widths\n                let span = widths.upperBound - widths.lowerBound\n                WidthBar(travel: Binding(get: { (Double(eraser.hitWidth) - widths.lowerBound) / span }, set: { travel in\n                    var changed = eraser\n                    let value = widths.lowerBound + span * travel\n                    if changed.kind == .strokes { changed.strokeWidth = value } else { changed.width = value }\n                    toolbox.setEraser(changed)\n                }),"),
])

edit("OwlLuna/Canvas/PageStack.swift", [
    ("    private var markerHoldTask: Task<Void, Never>?", "    private var markerHoldTask: Task<Void, Never>?\n    private let eraserCursor = CAShapeLayer()\n    private let eraserCursorRim = CAShapeLayer()\n    private struct EraseGesture {\n        let touch: ObjectIdentifier\n        let pageID: UUID\n        let original: PKDrawing\n        let radius: CGFloat\n        let onlyMarkers: Bool\n        var previous: CGPoint?\n        var removed: Set<Int> = []\n        var outlines: [Int: CGPath] = [:]\n        var appliedCount = 0\n        var lastPreviewTime: CFTimeInterval = 0\n    }\n    private var erasing: EraseGesture?\n    private var eraserPreviewTask: Task<Void, Never>?"),
    ("            self?.customFountainTouches(touches, event: event, phase: phase)", "            self?.eraserTouches(touches, event: event, phase: phase)\n            self?.customFountainTouches(touches, event: event, phase: phase)"),
    ("        let custom = canvas !== zoomCanvas && canvas.pageID.flatMap { slots[$0] }.map { customPenAllowed(on: $0) } == true", "        let custom = canvas !== zoomCanvas && canvas.pageID.flatMap { slots[$0] }.map {\n            customPenAllowed(on: $0) || customEraserAllowed(on: $0)\n        } == true"),
    ("        cancelCustomStroke()\n        for canvas in allCanvases + pool { syncTool(canvas) }", "        cancelCustomStroke()\n        finishEraser(commit: true)\n        for canvas in allCanvases + pool { syncTool(canvas) }"),
    ("    private func wantsCustomPen(on slot: PageSlotView) -> Bool {", "    private func customEraserAllowed(on slot: PageSlotView) -> Bool {\n        toolbox.choice == .eraser && toolbox.eraser.kind == .strokes &&\n        slot.card == nil && !isPresenting && replay == nil && !isSelectingInk\n    }\n\n    private func drawEraserCursor(at point: CGPoint, diameter: CGFloat) {\n        if eraserCursor.superlayer == nil {\n            eraserCursor.fillColor = UIColor.clear.cgColor\n            eraserCursor.strokeColor = UIColor.black.withAlphaComponent(0.8).cgColor\n            eraserCursor.lineWidth = 1\n            eraserCursor.zPosition = 1000\n            eraserCursorRim.fillColor = UIColor.clear.cgColor\n            eraserCursorRim.strokeColor = UIColor.white.cgColor\n            eraserCursorRim.lineWidth = 3\n            eraserCursorRim.zPosition = 999\n            view.layer.addSublayer(eraserCursorRim)\n            view.layer.addSublayer(eraserCursor)\n        }\n        let circle = CGPath(ellipseIn: CGRect(x: point.x-diameter/2, y: point.y-diameter/2,\n                                             width: diameter, height: diameter), transform: nil)\n        CATransaction.withoutActions {\n            eraserCursor.frame = view.bounds\n            eraserCursorRim.frame = view.bounds\n            eraserCursor.path = circle\n            eraserCursorRim.path = circle\n        }\n    }\n\n    private func finishEraser(commit: Bool) {\n        CATransaction.withoutActions { eraserCursor.path = nil; eraserCursorRim.path = nil }\n        eraserPreviewTask?.cancel()\n        eraserPreviewTask = nil\n        if commit { applyEraserPreview() }\n        guard let gesture = erasing else { return }\n        erasing = nil\n        guard let slot = slots[gesture.pageID], let canvas = slot.canvas else { return }\n        if gesture.removed.isEmpty { return }\n        if !commit {\n            applyingDrawing { canvas.ink = gesture.original }\n        } else if !gesture.removed.isEmpty {\n            document.canvasDidChangeInk(gesture.pageID, to: canvas.ink)\n            document.undoManager.setActionName(String(localized: \"Erase Strokes\"))\n        }\n        canvas.strokeCount = nil\n        mirrorInk(from: canvas, pageID: gesture.pageID)\n        refreshSharpSurface(in: slot, inkChanged: true)\n        if liveOutput { mirrored = nil; mirrorPresentation() }\n    }\n\n    private func eraserTouches(_ touches: Set<UITouch>, event: UIEvent, phase: UITouch.Phase) {\n        guard toolbox.choice == .eraser, let touch = touches.first(where: { $0.type == .pencil }) else { return }\n        if phase == .cancelled { finishEraser(commit: false); return }\n        guard canDraw, !isModalShowing, !isPinching, !scrollView.isZooming, !isPresenting, replay == nil else {\n            finishEraser(commit: true); return\n        }\n        let diameter = toolbox.eraser.hitWidth\n        let location = touch.location(in: view)\n        drawEraserCursor(at: location, diameter: diameter * effectiveScale)\n        if toolbox.eraser.kind != .strokes {\n            if phase == .ended { finishEraser(commit: true) }\n            return\n        }\n        if phase == .began {\n            let local = contentView.convert(touch.location(in: strokeHold.view), from: strokeHold.view)\n            guard let slot = slots.values.first(where: { $0.frame.contains(local) }),\n                  customEraserAllowed(on: slot), let canvas = slot.canvas, canvas.isLoaded else {\n                finishEraser(commit: false); return\n            }\n            erasing = EraseGesture(touch: ObjectIdentifier(touch), pageID: slot.page.id,\n                                   original: canvas.ink, radius: diameter/2, onlyMarkers: toolbox.eraser.highlighterOnly)\n        }\n        guard var gesture = erasing, gesture.touch == ObjectIdentifier(touch),\n              let slot = slots[gesture.pageID], let canvas = slot.canvas, bakedScale > 0 else {\n            if phase == .ended { finishEraser(commit: true) }\n            return\n        }\n        let before = gesture.removed.count\n        for sample in event.coalescedTouches(for: touch) ?? [touch] {\n            let local = slot.convert(sample.location(in: strokeHold.view), from: strokeHold.view)\n            let point = CGPoint(x: local.x/bakedScale, y: local.y/bakedScale)\n            let previous = gesture.previous ?? point\n            gesture.previous = point\n            let sweep = CGMutablePath()\n            if hypot(point.x-previous.x, point.y-previous.y) < 0.0001 {\n                sweep.addEllipse(in: CGRect(x:point.x-gesture.radius,y:point.y-gesture.radius,width:2*gesture.radius,height:2*gesture.radius))\n            } else {\n                let line = CGMutablePath()\n                line.move(to: previous); line.addLine(to: point)\n                sweep.addPath(line.copy(strokingWithWidth: 2*gesture.radius, lineCap: .round, lineJoin: .round, miterLimit: 1))\n            }\n            let box = sweep.boundingBoxOfPath\n            for (index, stroke) in gesture.original.strokes.enumerated() where !gesture.removed.contains(index) &&\n                (!gesture.onlyMarkers || stroke.ink.inkType == .marker) && stroke.renderBounds.intersects(box) {\n                let outline: CGPath\n                if let cached = gesture.outlines[index] { outline = cached }\n                else {\n                    outline = InkVectors.eraserOutline(stroke)\n                    gesture.outlines[index] = outline\n                }\n                if !outline.intersection(sweep).isEmpty { gesture.removed.insert(index) }\n            }\n        }\n        erasing = gesture\n        if phase == .ended { finishEraser(commit: true); return }\n        if gesture.removed.count != before { scheduleEraserPreview() }\n    }\n\n    // Process all Pencil samples, but coalesce expensive full-drawing previews at display cadence.\n    private func scheduleEraserPreview() {\n        guard let gesture = erasing, gesture.removed.count != gesture.appliedCount else { return }\n        let remaining = 1.0/60.0 - (CACurrentMediaTime() - gesture.lastPreviewTime)\n        if remaining <= 0 {\n            eraserPreviewTask?.cancel()\n            eraserPreviewTask = nil\n            applyEraserPreview()\n        } else if eraserPreviewTask == nil {\n            eraserPreviewTask = Task { @MainActor [weak self] in\n                try? await Task.sleep(for: .seconds(remaining))\n                guard !Task.isCancelled, let self else { return }\n                self.eraserPreviewTask = nil\n                self.applyEraserPreview()\n            }\n        }\n    }\n\n    private func applyEraserPreview() {\n        guard var gesture = erasing, gesture.removed.count != gesture.appliedCount,\n              let slot = slots[gesture.pageID], let canvas = slot.canvas else { return }\n        let drawing = PKDrawing(strokes: gesture.original.strokes.enumerated().compactMap { gesture.removed.contains($0.offset) ? nil : $0.element })\n        gesture.appliedCount = gesture.removed.count\n        gesture.lastPreviewTime = CACurrentMediaTime()\n        erasing = gesture\n        applyingDrawing { canvas.ink = drawing }\n        canvas.strokeCount = nil\n        refreshSharpSurface(in: slot, inkChanged: true)\n        if liveOutput { mirrored = nil; mirrorPresentation() }\n    }\n\n    private func wantsCustomPen(on slot: PageSlotView) -> Bool {"),
    ("            if let ink = document.loadedInk(page.id) {\n                ExternalDisplay.shared.showLive(page, ink: ink, assets: document.package.assetsDirectory, links: linkTitles, lifted: lifted, by: self)", "            if let erasing, erasing.pageID == page.id, let preview = slots[page.id]?.canvas?.ink {\n                ExternalDisplay.shared.showLive(page, ink: preview, assets: document.package.assetsDirectory, links: linkTitles, lifted: lifted, by: self)\n            } else if let ink = document.loadedInk(page.id) {\n                ExternalDisplay.shared.showLive(page, ink: ink, assets: document.package.assetsDirectory, links: linkTitles, lifted: lifted, by: self)"),
])

edit("OwlLuna/Canvas/InkVectors.swift", [
    ("    /// The stroke's path half a point at a time, or the points it was given where it has no length.", "    /// The same vector outlines used for the visible circular eraser hit test.\n    /// Textured legacy ink uses a conservative nib footprint approximation.\n    static func eraserOutline(_ stroke: PKStroke) -> CGPath {\n        let placement = Self.placement(of: stroke, toPage: .identity, appearance: .light)\n        if stroke.ink.inkType == .marker,\n           let marker = EvenHighlights.outline(of: stroke, at: placement) { return marker }\n        let samples = Self.samples(of: stroke, at: placement)\n        let local = CGMutablePath()\n        if stroke.randomSeed == 0x4F574C46 {\n            local.addPath(smoothFountainOutline(samples))\n        } else {\n            let pieces: [Piece]\n            if stroke.ink.inkType == .fountainPen { pieces = oval(samples, tolerance: placement.tolerance) }\n            else { pieces = round(samples, tolerance: placement.tolerance, dot: stroke.path.count == 1) }\n            for piece in pieces {\n                switch piece {\n                case .dot(let center, let radius):\n                    local.addEllipse(in: CGRect(x:center.x-radius,y:center.y-radius,width:2*radius,height:2*radius))\n                case .line(let points, let width):\n                    let line = CGMutablePath(); line.addLines(between: points)\n                    local.addPath(line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1))\n                case .outline(let points, let closed):\n                    let p = CGMutablePath(); p.addLines(between: points)\n                    if closed { p.closeSubpath() }\n                    local.addPath(p)\n                }\n            }\n        }\n        var transform = placement.even ? CGAffineTransform.identity : placement.whole\n        let placed = local.copy(using: &transform) ?? local\n        if let mask = stroke.mask {\n            var t = placement.whole\n            if let clip = mask.cgPath.copy(using: &t) { return placed.intersection(clip) }\n        }\n        return placed\n    }\n\n    /// The stroke's path half a point at a time, or the points it was given where it has no length."),
])

edit("OwlLuna/Editor/EditorView.swift", [
    ("    private var inkBar: some View {\n        let count = session.inkSelectionCount\n        // With ink caught, the buttons need the room in a narrow pane and at the largest text sizes.\n        let says = count == 0 || !(isCompact || dynamicTypeSize.isAccessibilitySize)\n        return HStack(spacing: 0) {\n            if says {\n                Text(count == 0 ? String(localized: \"Draw round ink on any page\")\n                                : String(localized: \"\\(count) strokes. Drag to move, tap for more.\"))\n                    .font(.subheadline.weight(.semibold))\n                    .foregroundStyle(Color.ink)\n                    .lineLimit(1)\n                    // It carries the bar's actions for assistive technologies, so it is as tall as anything else that acts.\n                    .frame(minHeight: 44)\n                    .contentShape(.accessibility, Rectangle())\n                    .padding(.trailing, Space.x2)\n                    .accessibilityIdentifier(\"editor.ink.status\")\n            }\n            if count > 0, session.canKeepHeldLoop {\n                Button(\"Keep Circle\") { session.canvas?.keepHeldLoop() }\n                    .buttonStyle(.owlLuna(.secondary, compact: true))\n                    .fixedSize()\n                    .padding(.trailing, Space.x1)\n                    .accessibilityIdentifier(\"editor.ink.keep\")\n            }\n            if count > 0 {\n                arrangeButton(\"Turn into Text\", \"text.viewfinder\") {\n                    if let ink = session.canvas?.selectedInk(), !ink.isEmpty { readingInk = InkToRead(ink: ink) }\n                }\n                .accessibilityIdentifier(\"editor.ink.text\")\n                if flashcards.canChange(document.id) {\n                    arrangeButton(\"Make Flashcard\", \"rectangle.on.rectangle.angled\", action: makeCardFromInk)\n                        .accessibilityIdentifier(\"editor.ink.card\")\n                }\n            }\n            arrangeButton(\"Undo\", \"arrow.uturn.backward\") { document.undoManager.undo() }\n                .disabled(!session.canUndo)\n                .accessibilityIdentifier(\"editor.ink.undo\")\n            barRule\n            barDone { if session.mode == .selecting { enter(.writing) } else { session.canvas?.clearInkSelection() } }\n                .accessibilityIdentifier(\"editor.ink.done\")\n        }\n        .floatingBar(leading: says ? Space.x5 : Space.x1)\n        .padding(.top, Space.x2)\n        .transition(.move(edge: .top).combined(with: .opacity))\n        .accessibilityElement(children: .contain)\n        .accessibilityLabel(Text(\"Select Ink\"))\n        .accessibilityIdentifier(\"editor.ink.bar\")\n        // What the card on the caught ink holds, for those who can't tap the ink itself.\n        .accessibilityActions {\n            if count > 0 {\n                if !document.isReadOnly { Button(\"Colour and Width\") { session.canvas?.showInkMenu() } }\n                Button(\"Cut\") { session.canvas?.cutInkSelection() }\n                Button(\"Copy\") { session.canvas?.copyInkSelection() }\n                Button(\"Duplicate\") { session.canvas?.duplicateInkSelection() }\n                Button(\"Delete\") { session.canvas?.deleteInkSelection() }\n            }\n        }\n    }\n\n", "    private var inkBar: some View {\n        let count = session.inkSelectionCount\n        return HStack(spacing: 0) {\n            if count > 0 {\n                if !document.isReadOnly, let look = session.inkLook {\n                    OwlLunaMenu(Text(\"Colour\")) {\n                        InkColourDrawer(session: session)\n                    } label: {\n                        Label(\"Colour\", systemImage: \"paintpalette\")\n                    }\n                    .accessibilityValue(Text(InkStyle.colourName(look.tints, light: InkStyle.inkIsLight(session))))\n                    .accessibilityIdentifier(\"editor.ink.bar.colour\")\n                    OwlLunaMenu(Text(\"Width\")) {\n                        InkWidthDrawer(session: session)\n                    } label: {\n                        Label(\"Width\", systemImage: \"lineweight\")\n                    }\n                    .accessibilityValue(Text(InkStyle.widthName(look.widths)))\n                    .accessibilityIdentifier(\"editor.ink.bar.width\")\n                    barRule\n                    arrangeButton(\"Cut\", \"scissors\") { session.canvas?.cutInkSelection() }\n                        .accessibilityIdentifier(\"editor.ink.bar.cut\")\n                }\n                arrangeButton(\"Copy\", \"doc.on.doc\") { session.canvas?.copyInkSelection() }\n                    .accessibilityIdentifier(\"editor.ink.bar.copy\")\n                if !document.isReadOnly {\n                    arrangeButton(\"Duplicate\", \"plus.square.on.square\") { session.canvas?.duplicateInkSelection() }\n                        .accessibilityIdentifier(\"editor.ink.bar.duplicate\")\n                    arrangeButton(\"Delete\", \"trash\") { session.canvas?.deleteInkSelection() }\n                        .accessibilityIdentifier(\"editor.ink.bar.delete\")\n                }\n            }\n            if count > 0, session.canKeepHeldLoop {\n                arrangeButton(\"Keep Circle\", \"circle\") { session.canvas?.keepHeldLoop() }\n            }\n            arrangeButton(\"Undo\", \"arrow.uturn.backward\") { document.undoManager.undo() }\n                .disabled(!session.canUndo)\n                .accessibilityIdentifier(\"editor.ink.undo\")\n            barRule\n            barDone { if session.mode == .selecting { enter(.writing) } else { session.canvas?.clearInkSelection() } }\n                .accessibilityIdentifier(\"editor.ink.done\")\n        }\n        .floatingBar(leading: Space.x1)\n        .padding(.top, Space.x2)\n        .transition(.move(edge: .top).combined(with: .opacity))\n        .accessibilityElement(children: .contain)\n        .accessibilityLabel(Text(\"Select Ink\"))\n        .accessibilityIdentifier(\"editor.ink.bar\")\n    }\n\n"),
])


# Unified object lasso, document-space vector clipping, original moving-media imports, and zoom.
edit("OwlLuna/Canvas/PageStack.swift", [["    let maximumZoom: CGFloat = 5","    let maximumZoom: CGFloat = 7"],["import PencilKit\nimport os","import PencilKit\nimport os\nimport UniformTypeIdentifiers\nimport AVFoundation\nimport ImageIO"],["    private var inkSelection: InkSelection = [:]","    private var inkSelection: InkSelection = [:]\n    private var caughtItems: [UUID: Set<UUID>] = [:]\n    private var lassoOutline: [CGPoint] = []"],["        if selection != nil, !inkSelection.isEmpty {","        if selection != nil, !inkSelection.isEmpty || !caughtItems.isEmpty {"],["    private func setInkSelection(_ selection: InkSelection, turn: CGFloat = 0, sameLook: Bool = false) {\n        dropInkTrial()\n        heldLoop = nil\n        inkSelection = selection.filter { !$0.value.isEmpty }\n        inkTurn = inkSelection.isEmpty || abs(turn) < 1e-6 ? 0 : turn\n        inkLasso?.showSelection(InkLasso.box(of: inkSelection, turn: inkTurn, drawings: liveInk, frames: stackFrames))\n        let count = inkSelection.values.reduce(0) { $0 + $1.count }","    private func setInkSelection(_ selection: InkSelection, turn: CGFloat = 0, sameLook: Bool = false, items: [UUID: Set<UUID>]? = nil) {\n        dropInkTrial()\n        heldLoop = nil\n        inkSelection = selection.filter { !$0.value.isEmpty }\n        if let items { caughtItems = items.filter { !$0.value.isEmpty } }\n        else if selection.isEmpty { caughtItems = [:] }\n        inkTurn = (inkSelection.isEmpty && caughtItems.isEmpty) || abs(turn) < 1e-6 ? 0 : turn\n        inkLasso?.showSelection(combinedLassoBox())\n        let count = inkSelection.values.reduce(0) { $0 + $1.count } + caughtItems.values.reduce(0) { $0 + $1.count }"],["        if !inkSelection.isEmpty { setInkSelection(inkSelection.filter { index(of: $0.key) != nil }, turn: inkTurn) }","        if !isMovingInk, !inkSelection.isEmpty || !caughtItems.isEmpty {\n            let surviving = caughtItems.compactMapValues { ids in\n                ids.intersection(Set(document.pages.flatMap(\\.items).map(\\.id)))\n            }\n            setInkSelection(inkSelection.filter { index(of: $0.key) != nil }, turn: inkTurn, items: surviving)\n        }"],["        guard inkLasso != nil, outline.count >= 3 else { return }\n        settleInkTrial()\n        var caught: InkSelection = [:]","        guard inkLasso != nil, outline.count >= 3 else { return }\n        settleInkTrial()\n        lassoOutline = outline\n        if session.lassoScreenshotMode {\n            session.lassoScreenshotMode = false\n            copyLassoScreenshot()\n            return\n        }\n        var caught: InkSelection = [:]\n        var objects: [UUID: Set<UUID>] = [:]"],["        for (id, frame) in stackFrames where frame.intersects(box) {\n            guard let ink = document.loadedInk(id), !ink.strokes.isEmpty else { continue }\n            let local = outline.map { CGPoint(x: $0.x - frame.minX, y: $0.y - frame.minY) }\n            caught[id] = InkLasso.strokes(in: ink, inside: local)\n        }\n        setInkSelection(caught)","        for (id, frame) in stackFrames where frame.intersects(box) {\n            let local = outline.map { CGPoint(x: $0.x - frame.minX, y: $0.y - frame.minY) }\n            if let ink = document.loadedInk(id), !ink.strokes.isEmpty {\n                caught[id] = InkLasso.strokes(in: ink, inside: local)\n            }\n            let region = CGMutablePath()\n            region.addLines(between: local); region.closeSubpath()\n            if let page = pages.first(where: { $0.id == id }) {\n                for item in page.items where item.content != .unknown {\n                    let shape = CGMutablePath()\n                    shape.addLines(between: Self.objectCorners(item))\n                    shape.closeSubpath()\n                    if !region.intersection(shape, using: .evenOdd).isEmpty {\n                        objects[id, default: []].insert(item.id)\n                    }\n                }\n            }\n        }\n        setInkSelection(caught, items: objects)"],["        if inkSelection.isEmpty {\n            guard lassoTapDraws, pasteTarget(at: point) != nil, InkClipboard.hasInk else { return }\n            session.inkMenu = InkMenu(rect: spot, pastePoint: point)","        if inkSelection.isEmpty && caughtItems.isEmpty {\n            guard lassoTapDraws, pasteTarget(at: point) != nil,\n                  InkClipboard.hasInk || InkClipboard.pasteboard.hasImages else { return }\n            session.inkMenu = InkMenu(rect: spot, pastePoint: point, picture: !InkClipboard.hasInk)"],["        guard !inkSelection.isEmpty, !holdsInk, let box = inkMenuRect() else { return }","        guard (!inkSelection.isEmpty || !caughtItems.isEmpty), !holdsInk, let box = inkMenuRect() else { return }"],["        guard !inkSelection.isEmpty else { return restoreLiftedInk() }\n        let changed = InkLasso.changed(inkSelection, by: change, copying: copying, drawings: liveInk, frames: stackFrames)\n        let turn = InkBox(center: .zero, size: CGSize(width: 1, height: 1), turn: inkTurn).applying(change).turn\n        isMovingInk = true\n        let done = document.updateInk(changed.drawings, actionName: actionName)\n        isMovingInk = false\n        inkLasso?.drop()\n        // Ink that was only moved, or copied as it is, looks as it did.\n        let moved = change.a == 1 && change.b == 0 && change.c == 0 && change.d == 1\n        if done { setInkSelection(changed.selection, turn: turn, sameLook: moved) } else { restoreLiftedInk() }","        guard !inkSelection.isEmpty || !caughtItems.isEmpty else { return restoreLiftedInk() }\n        let changed = InkLasso.changed(inkSelection, by: change, copying: copying, drawings: liveInk, frames: stackFrames)\n        let turn = InkBox(center: .zero, size: CGSize(width: 1, height: 1), turn: inkTurn).applying(change).turn\n        isMovingInk = true\n        document.undoManager.beginUndoGrouping()\n        let objects = changeCaughtObjects(by: change, copying: copying, actionName: actionName)\n        let done = !changed.drawings.isEmpty ? document.updateInk(changed.drawings, actionName: actionName) : !objects.isEmpty\n        document.undoManager.endUndoGrouping()\n        document.undoManager.setActionName(actionName)\n        isMovingInk = false\n        inkLasso?.drop()\n        let moved = change.a == 1 && change.b == 0 && change.c == 0 && change.d == 1\n        if done || !objects.isEmpty {\n            lassoOutline = lassoOutline.map { $0.applying(change) }\n            setInkSelection(changed.selection, turn: turn, sameLook: moved, items: objects)\n        } else { restoreLiftedInk() }"],["    private func removeInkSelection(actionName: String) {\n        guard !inkSelection.isEmpty else { return }\n        let removed = InkLasso.removing(inkSelection, from: liveInk)\n        isMovingInk = true\n        document.updateInk(removed, actionName: actionName)\n        isMovingInk = false\n        setInkSelection([:])\n    }","    private func removeInkSelection(actionName: String) {\n        guard !inkSelection.isEmpty || !caughtItems.isEmpty else { return }\n        let removed = InkLasso.removing(inkSelection, from: liveInk)\n        let objects = caughtItems\n        isMovingInk = true\n        document.undoManager.beginUndoGrouping()\n        if !removed.isEmpty { document.updateInk(removed, actionName: actionName) }\n        for (id, ids) in objects {\n            document.updatePage(id, actionName: actionName) { page in\n                page.items.removeAll { ids.contains($0.id) }\n            }\n        }\n        document.undoManager.endUndoGrouping()\n        document.undoManager.setActionName(actionName)\n        isMovingInk = false\n        setInkSelection([:])\n    }"],["        inkLasso?.showSelection(InkLasso.box(of: inkSelection, turn: inkTurn, drawings: inkUnderSelection(), frames: stackFrames))","        inkLasso?.showSelection(combinedLassoBox())"],["        if action == #selector(copy(_:)) { return (textSelection != nil || !inkSelection.isEmpty) && !isModalShowing }\n        if action == #selector(cut(_:)) { return !inkSelection.isEmpty && !document.isReadOnly && !isModalShowing }","        if action == #selector(copy(_:)) { return (textSelection != nil || !inkSelection.isEmpty || !caughtItems.isEmpty) && !isModalShowing }\n        if action == #selector(cut(_:)) { return (!inkSelection.isEmpty || !caughtItems.isEmpty) && !document.isReadOnly && !isModalShowing }"],["        if !inkSelection.isEmpty { return copyInkSelection() }","        if !inkSelection.isEmpty || !caughtItems.isEmpty { return copyInkSelection() }"],["        guard let ink = caughtInk() else { return }\n        InkClipboard.copy(ink)","        if !caughtItems.isEmpty { copyCaughtObjects(); return }\n        guard let ink = caughtInk() else { return }\n        InkClipboard.copy(ink)"],["        guard !document.isReadOnly, let ink = caughtInk() else { return }\n        InkClipboard.copy(ink)\n        removeInkSelection(actionName: String(localized: \"Cut Ink\"))","        guard !document.isReadOnly else { return }\n        if !caughtItems.isEmpty {\n            guard copyCaughtObjects() else { return }\n        } else {\n            guard let ink = caughtInk() else { return }\n            InkClipboard.copy(ink)\n        }\n        removeInkSelection(actionName: String(localized: \"Cut Selection\"))"],["        if pasteInk() { return }\n        guard canDraw, let images = UIPasteboard.general.images, !images.isEmpty else { return }","        if pasteDocumentClipping(at: nil) { return }\n        if pasteInk() { return }\n        guard canDraw, let images = UIPasteboard.general.images, !images.isEmpty else { return }"],["    func pastePicture(at point: CGPoint, placing: PicturePlacing = .here) -> Bool {\n        guard canDraw, let index","    func pastePicture(at point: CGPoint, placing: PicturePlacing = .here) -> Bool {\n        if placing == .here, pasteDocumentClipping(at: point) { return true }\n        guard canDraw, let index"],["    // MARK: The look of caught ink","    // MARK: Mixed lasso and document-space clipping\n\n    private static func objectCorners(_ item: PageItem) -> [CGPoint] {\n        let box = InkBox(center: item.center, size: item.size, turn: item.rotation)\n        return [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)].map { box.point($0) }\n    }\n\n    private func combinedLassoBox() -> InkBox? {\n        let inkBox = InkLasso.box(of: inkSelection, turn: inkTurn, drawings: liveInk, frames: stackFrames)\n        guard !caughtItems.isEmpty else { return inkBox }\n        let upright = CGAffineTransform(rotationAngle: -inkTurn)\n        let frames = stackFrames\n        var corners: [CGPoint] = []\n        if let inkBox {\n            corners += [CGPoint.zero, CGPoint(x: 1,y: 0), CGPoint(x: 1,y: 1), CGPoint(x: 0,y: 1)].map { inkBox.point($0).applying(upright) }\n        }\n        for page in pages {\n            guard let ids = caughtItems[page.id], let frame = frames[page.id] else { continue }\n            for item in page.items where ids.contains(item.id) {\n                corners += Self.objectCorners(item).map { CGPoint(x: $0.x+frame.minX,y: $0.y+frame.minY).applying(upright) }\n            }\n        }\n        guard !corners.isEmpty else { return inkBox }\n        let bounds = ShapeRecognizer.bounds(of: corners)\n        return InkBox(center: CGPoint(x: bounds.midX,y: bounds.midY).applying(CGAffineTransform(rotationAngle: inkTurn)),\n                      size: bounds.size, turn: inkTurn)\n    }\n\n    private func changeCaughtObjects(by change: CGAffineTransform, copying: Bool, actionName: String) -> [UUID: Set<UUID>] {\n        let frames = stackFrames, snapshot = document.pages, selected = caughtItems\n        var next: [UUID: [PageItem]] = [:], result: [UUID: Set<UUID>] = [:]\n        for page in snapshot {\n            if let ids = selected[page.id], !copying { next[page.id] = page.items.filter { !ids.contains($0.id) } }\n        }\n        for page in snapshot {\n            guard let ids = selected[page.id], let frame = frames[page.id] else { continue }\n            for item in page.items where ids.contains(item.id) {\n                var changed = item\n                let box = InkBox(center: CGPoint(x:item.center.x+frame.minX,y:item.center.y+frame.minY), size: item.size, turn: item.rotation).applying(change)\n                let target = InkLasso.page(at: box.center, frames: frames) ?? page.id\n                let origin = frames[target]?.origin ?? frame.origin\n                if copying { changed.id = UUID() }\n                changed.center = CGPoint(x:box.center.x-origin.x,y:box.center.y-origin.y)\n                changed.size = box.size\n                changed.rotation = box.turn\n                if case .text(var text) = changed.content {\n                    text.fontSize = min(max(text.fontSize * box.size.height/max(item.size.height,1), TextBox.fontSizes.lowerBound), TextBox.fontSizes.upperBound)\n                    changed.content = .text(text)\n                }\n                if next[target] == nil { next[target] = snapshot.first(where: { $0.id == target })?.items ?? [] }\n                next[target]?.append(changed)\n                result[target, default: []].insert(changed.id)\n            }\n        }\n        for (id, items) in next {\n            document.updatePage(id, actionName: actionName) { $0.items = items }\n        }\n        return result\n    }\n\n    private static let clippingType = \"com.scinsta.owlluna.document-clipping\"\n    private static let objectsType = \"com.scinsta.owlluna.object-selection\"\n    private struct ObjectClipboard {\n        let token: String\n        let origin: CGPoint\n        let assets: URL\n        let items: [PageItem]\n        let ink: PKDrawing?\n    }\n    private static var objectClipboard: ObjectClipboard?\n\n    // A capture is a new PDF in document points, not a screenshot of UIKit.\n    // PDF pages, paper, pen paths and text remain vector when pasted and enlarged.\n    private func clippingPDF(outline: [CGPoint]) -> Data? {\n        guard outline.count >= 3 else { return nil }\n        let requested = ShapeRecognizer.bounds(of: outline)\n        let frames = stackFrames\n        let pieces = pages.compactMap { page -> (NotebookPage, CGRect, PKDrawing)? in\n            guard let frame = frames[page.id], frame.intersects(requested),\n                  let ink = document.loadedInk(page.id) else { return nil }\n            return (page, frame, ink)\n        }\n        guard !pieces.isEmpty else { return nil }\n        let available = pieces.reduce(CGRect.null) { $0.union($1.1) }\n        let box = requested.intersection(available)\n        guard box.width >= 1, box.height >= 1 else { return nil }\n        let bounds = CGRect(origin: .zero, size: box.size)\n        let assets = document.package.assetsDirectory\n        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { output in\n            output.beginPage()\n            let ctx = output.cgContext\n            let shape = CGMutablePath()\n            shape.addLines(between: outline.map { CGPoint(x:$0.x-box.minX,y:$0.y-box.minY) })\n            shape.closeSubpath()\n            ctx.addPath(shape); ctx.clip(using: .evenOdd)\n            for (page, frame, ink) in pieces {\n                ctx.saveGState()\n                ctx.translateBy(x: frame.minX-box.minX, y: frame.minY-box.minY)\n                ctx.clip(to: CGRect(origin: .zero, size: page.size))\n                PageRenderer.drawBackground(page, assets: assets, in: ctx, size: page.size, links: linkTitles, night: night)\n                let style = InkVectors.Style(appearance: page.inkAppearance(night: night),\n                    multipliesHighlighter: !page.isDark(night: night), pictureScale: 4, evenHighlights: EvenHighlights.isOn)\n                InkVectors.draw(ink, from: page.inkRect, in: ctx, size: page.size, style: style)\n                PageRenderer.drawOverInk(page, assets: assets, in: ctx, size: page.size, lifted: session.liftedTapes)\n                ctx.restoreGState()\n            }\n        }\n    }\n\n    private func clippingClipboard(_ data: Data, extra: [String: Any] = [:]) {\n        var value = extra\n        value[Self.clippingType] = data\n        value[UTType.pdf.identifier] = data\n        if let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider), let page = pdf.page(at: 1) {\n            let size = PageRenderer.displaySize(of: page)\n            let density = min(3, (6_000_000/max(size.width*size.height,1)).squareRoot(), 4096/max(size.width,size.height,1))\n            let format = UIGraphicsImageRendererFormat(scale: density, opaque: false)\n            value[UTType.png.identifier] = UIGraphicsImageRenderer(size: size, format: format).pngData { ctx in\n                PageRenderer.drawPDFPage(page, in: ctx.cgContext, size: size)\n            }\n        }\n        InkClipboard.pasteboard.setItems([value])\n    }\n\n    func copyLassoScreenshot() {\n        let outline: [CGPoint]\n        if session.inkSelectionCount > 0, let box = combinedLassoBox() {\n            outline = [CGPoint.zero, CGPoint(x:1,y:0), CGPoint(x:1,y:1), CGPoint(x:0,y:1)].map { box.point($0) }\n        } else { outline = lassoOutline }\n        guard let pdf = clippingPDF(outline: outline) else { return }\n        clippingClipboard(pdf)\n        AccessibilityNotification.Announcement(String(localized: \"Document screenshot copied\")).post()\n    }\n\n    @discardableResult private func copyCaughtObjects() -> Bool {\n        guard let box = combinedLassoBox() else { return false }\n        let frames = stackFrames\n        let items = pages.flatMap { page -> [PageItem] in\n            guard let ids = caughtItems[page.id], let frame = frames[page.id] else { return [] }\n            return page.items.filter { ids.contains($0.id) }.map { item in\n                var object = item\n                object.center = CGPoint(x: item.center.x+frame.minX, y: item.center.y+frame.minY)\n                return object\n            }\n        }\n        guard !items.isEmpty else { return false }\n        let token = UUID().uuidString\n        Self.objectClipboard = ObjectClipboard(token: token, origin: box.center, assets: document.package.assetsDirectory, items: items, ink: caughtInk())\n        let outline = [CGPoint.zero, CGPoint(x:1,y:0), CGPoint(x:1,y:1), CGPoint(x:0,y:1)].map { box.point($0) }\n        if let data = clippingPDF(outline: outline) {\n            clippingClipboard(data, extra: [Self.objectsType: token])\n        } else { InkClipboard.pasteboard.setItems([[Self.objectsType: token]]) }\n        AccessibilityNotification.Announcement(String(localized: \"Selection copied\")).post()\n        return true\n    }\n\n    private func pasteDocumentClipping(at point: CGPoint?) -> Bool {\n        guard canDraw, let target = pasteTarget(at: point) else { return false }\n        let frame = layout.frames[target.index]\n        let center = point.map { CGPoint(x: $0.x-frame.minX,y:$0.y-frame.minY) } ?? visibleCenter(ofPage: target.index) ?? CGPoint(x:frame.width/2,y:frame.height/2)\n        if let group = Self.objectClipboard,\n           (InkClipboard.pasteboard.value(forPasteboardType: Self.objectsType) as? String) == group.token {\n            let document = document, pageID = target.pageID\n            let shift = CGAffineTransform(translationX: center.x-group.origin.x,y:center.y-group.origin.y)\n            document.perform {\n                var objects: [PageItem] = []\n                for original in group.items {\n                    var item = original\n                    item.id = UUID(); item.center = original.center.applying(shift)\n                    if let file = original.assetFile, group.assets != document.package.assetsDirectory {\n                        guard let data = try? Data(contentsOf: group.assets.appending(path: file)),\n                              let new = try? await document.package.writeAsset(data, ext: URL(fileURLWithPath:file).pathExtension) else { continue }\n                        item.content = .image(file:new)\n                    }\n                    objects.append(item)\n                }\n                guard !objects.isEmpty, document.index(of: pageID) != nil else { return }\n                document.undoManager.beginUndoGrouping()\n                let additions = objects\n                document.updatePage(pageID, actionName: \"Paste Selection\") { $0.items += additions }\n                if let drawing = group.ink, let existing = document.loadedInk(pageID) {\n                    let strokes = drawing.strokes.map { stroke -> PKStroke in\n                        PKStroke(ink:stroke.ink,path:stroke.path,transform:stroke.transform.concatenating(shift),mask:stroke.mask,randomSeed:stroke.randomSeed)\n                    }\n                    document.updateInk([pageID:PKDrawing(strokes:existing.strokes+strokes)], actionName:\"Paste Selection\")\n                }\n                document.undoManager.endUndoGrouping()\n                document.undoManager.setActionName(\"Paste Selection\")\n            }\n            return true\n        }\n        guard let data = InkClipboard.pasteboard.data(forPasteboardType: Self.clippingType),\n              let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider),\n              let page = pdf.page(at: 1) else { return false }\n        let size = PageRenderer.displaySize(of: page), editor = session, document = document, id = target.pageID\n        document.perform {\n            guard let file = try? await document.package.writeAsset(data, ext: \"pdf\"),\n                  let index = document.index(of: id) else { return }\n            editor.addItem(.image(file:file), size:size, onPage:index, at:center, actionName:\"Paste Document Screenshot\")\n        }\n        return true\n    }\n\n    // MARK: The look of caught ink"],["        canDraw && session.canLoadObjects(ofClass: UIImage.self)","        canDraw && (session.canLoadObjects(ofClass: UIImage.self) ||\n            session.hasItemsConforming(toTypeIdentifiers: [UTType.gif.identifier, UTType.movie.identifier]))"],["        session.loadObjects(ofClass: UIImage.self) { [weak self] objects in\n            self?.place(objects.compactMap { $0 as? UIImage }, onPage: index, at: point)\n        }","        let editor = self.session, document = self.document, id = pages[index].id\n        for item in session.items {\n            let provider = item.itemProvider\n            if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {\n                provider.loadDataRepresentation(forTypeIdentifier: UTType.gif.identifier) { data, _ in\n                    guard let data else { return }\n                    Task { @MainActor in\n                        guard let current = document.index(of:id) else { return }\n                        try? await editor.addMovingMedia(data, ext:\"gif\", onPage:current, at:point)\n                    }\n                }\n            } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {\n                provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in\n                    guard let url, let data = try? Data(contentsOf:url) else { return }\n                    let ext = OwlMovingMedia.isVideo(url.pathExtension) ? url.pathExtension.lowercased() : \"mov\"\n                    Task { @MainActor in\n                        guard let current = document.index(of:id) else { return }\n                        try? await editor.addMovingMedia(data, ext:ext, onPage:current, at:point)\n                    }\n                }\n            } else if provider.canLoadObject(ofClass: UIImage.self) {\n                _ = provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in\n                    guard let image = object as? UIImage else { return }\n                    Task { @MainActor in self?.place([image], onPage:document.index(of:id), at:point) }\n                }\n            }\n        }"]])
edit("OwlLuna/Editor/EditorSession.swift", [["    func catchInk(inside outline: [CGPoint])","    func catchInk(inside outline: [CGPoint])\n    func copyLassoScreenshot()"],["    var inkSelectionCount = 0","    var inkSelectionCount = 0\n    var lassoScreenshotMode = false"],["    func addPicture(_ data: Data) async throws {\n        guard let image = UIImage(data: data) else { throw ImportError.unreadable }\n        try await addPicture(image)\n    }","    func addPicture(_ data: Data) async throws {\n        if let source = CGImageSourceCreateWithData(data as CFData,nil),\n           CGImageSourceGetType(source) as String? == \"com.compuserve.gif\" {\n            try await addMovingMedia(data, ext:\"gif\", onPage:currentPage, at:nil)\n            return\n        }\n        guard let image = UIImage(data: data) else { throw ImportError.unreadable }\n        try await addPicture(image)\n    }\n\n    func addMovingMedia(_ data: Data, ext: String, onPage index: Int, at point: CGPoint?) async throws {\n        guard document.pages.indices.contains(index) else { return }\n        let id = document.pages[index].id\n        let file = try await document.package.writeAsset(data, ext:ext)\n        let url = document.package.assetsDirectory.appending(path:file)\n        let size = try await OwlMovingMedia.nativeSize(url)\n        guard let index = document.index(of:id) else { return }\n        addItem(.image(file:file), size:size, onPage:index, at:point, actionName:\"Insert Moving Media\")\n    }"],["import SwiftUI\nimport PencilKit","import SwiftUI\nimport PencilKit\nimport ImageIO"]])
edit("OwlLuna/Editor/EditorView.swift", [["                if session.mode == .selecting || session.inkSelectionCount > 0 {","                if session.mode == .selecting || session.inkSelectionCount > 0 || Toolbox.shared.choice == .lasso {"],["            if count > 0, session.canKeepHeldLoop {\n                arrangeButton(\"Keep Circle\", \"circle\") { session.canvas?.keepHeldLoop() }\n            }","            if count > 0 {\n                arrangeButton(\"Screenshot\", \"camera.viewfinder\") { session.canvas?.copyLassoScreenshot() }\n                    .accessibilityIdentifier(\"editor.ink.bar.screenshot\")\n            } else {\n                arrangeButton(session.lassoScreenshotMode ? \"Screenshot On\" : \"Screenshot\", \"camera.viewfinder\") {\n                    session.lassoScreenshotMode.toggle()\n                }\n                .accessibilityAddTraits(session.lassoScreenshotMode ? .isSelected : [])\n                .accessibilityIdentifier(\"editor.ink.bar.screenshotMode\")\n            }\n            if count > 0, session.canKeepHeldLoop {\n                arrangeButton(\"Keep Circle\", \"circle\") { session.canvas?.keepHeldLoop() }\n            }"]])
edit("OwlLuna/Canvas/PageItemRenderer.swift", [["import UIKit\n","import UIKit\nimport AVFoundation\nimport ImageIO\n"],["            case .image(let file):\n                if let image = image(file, assets: assets, crop: item.crop) {","            case .image(let file):\n                if URL(fileURLWithPath: file).pathExtension.lowercased() == \"pdf\",\n                   let pdf = PageRenderer.pdfs.value(assets.appending(path:file).path(percentEncoded:false), create: {\n                       CGPDFDocument(assets.appending(path:file) as CFURL).map(SharedPDF.init)\n                   }), let page = pdf.document.page(at:1) {\n                    let crop = item.crop ?? PageItem.wholePicture\n                    ctx.clip(to:rect)\n                    let full = CGSize(width:rect.width/crop.width,height:rect.height/crop.height)\n                    ctx.translateBy(x:rect.minX-crop.minX*full.width,y:rect.minY-crop.minY*full.height)\n                    PageRenderer.drawPDFPage(page,in:ctx,size:full)\n                } else if let image = image(file, assets: assets, crop: item.crop) {"],["        let whole = cached ? PageRenderer.images.value(path) { UIImage(contentsOfFile: path)?.cgImage.map(SharedImage.init) }?.image\n            : UIImage(contentsOfFile: path)?.cgImage","        let whole = cached ? PageRenderer.images.value(path) { Self.poster(URL(fileURLWithPath:path)).map(SharedImage.init) }?.image\n            : Self.poster(URL(fileURLWithPath:path))"],["    /// A crop in whole pixels of a picture","    private static func poster(_ url: URL) -> CGImage? {\n        if url.pathExtension.lowercased() == \"pdf\", let pdf = CGPDFDocument(url as CFURL), let page = pdf.page(at:1) {\n            let size = PageRenderer.displaySize(of:page)\n            let density = min(3, 4096/max(size.width,size.height,1), (8_000_000/max(size.width*size.height,1)).squareRoot())\n            return UIGraphicsImageRenderer(size:size,format:UIGraphicsImageRendererFormat(scale:density,opaque:false)).image { out in\n                PageRenderer.drawPDFPage(page,in:out.cgContext,size:size)\n            }.cgImage\n        }\n        if OwlMovingMedia.isVideo(url.pathExtension) {\n            let generator = AVAssetImageGenerator(asset: AVURLAsset(url:url))\n            generator.appliesPreferredTrackTransform = true\n            generator.maximumSize = CGSize(width:1920,height:1920)\n            return try? generator.copyCGImage(at:.zero,actualTime:nil)\n        }\n        if let source = CGImageSourceCreateWithURL(url as CFURL,nil) {\n            return CGImageSourceCreateImageAtIndex(source,0,nil)\n        }\n        return UIImage(contentsOfFile:url.path(percentEncoded:false))?.cgImage\n    }\n\n    /// A crop in whole pixels of a picture"]])
edit("OwlLuna/Canvas/PageItemViews.swift", [["import UIKit\n","import UIKit\nimport AVFoundation\nimport ImageIO\n"],["    private let picture = CALayer()","    private let picture = CALayer()\n    private var moving: OwlMovingMediaView?"],["        art?.frame = bounds\n        art?.fitScale()","        art?.frame = bounds\n        art?.fitScale()\n        moving?.frame = bounds"],["            picture.contents = nil\n            loadedFile = nil","            picture.contents = nil\n            moving?.removeFromSuperview(); moving = nil\n            picture.isHidden = false\n            loadedFile = nil"],["            loadedFile = file\n            let assets = assets","            loadedFile = file\n            moving?.removeFromSuperview(); moving = nil\n            picture.isHidden = false\n            if OwlMovingMedia.isMoving(file) {\n                let media = OwlMovingMediaView(url: assets.appending(path:file))\n                media.frame = bounds\n                media.autoresizingMask = [.flexibleWidth,.flexibleHeight]\n                addSubview(media)\n                moving = media\n                picture.isHidden = true\n            }\n            let assets = assets"]])
edit("OwlLuna/Canvas/PageStackViews.swift", [["            if item.isOverInk {\n                continue\n            } else if let canvas, canvas.superview === self {","            if item.isOverInk || item.assetFile.map(OwlMovingMedia.isMoving) == true {\n                continue\n            } else if let canvas, canvas.superview === self {"],["        for item in page.items.reversed() where item.isOverInk {","        for item in page.items.reversed() where item.isOverInk || item.assetFile.map(OwlMovingMedia.isMoving) == true {"]])

with (root / "OwlLuna/Canvas/PageItemViews.swift").open("a") as f:
    f.write("\nenum OwlMovingMedia {\n    nonisolated static func isVideo(_ ext: String) -> Bool {\n        [\"mov\",\"mp4\",\"m4v\"].contains(ext.lowercased())\n    }\n    nonisolated static func isMoving(_ file: String) -> Bool {\n        let ext = URL(fileURLWithPath:file).pathExtension.lowercased()\n        return ext == \"gif\" || isVideo(ext)\n    }\n    nonisolated static func nativeSize(_ url: URL) async throws -> CGSize {\n        if isVideo(url.pathExtension) {\n            let asset = AVURLAsset(url:url)\n            guard let track = try await asset.loadTracks(withMediaType:.video).first else { throw ImportError.unreadable }\n            let size = try await track.load(.naturalSize)\n            let transform = try await track.load(.preferredTransform)\n            let bounds = CGRect(origin:.zero,size:size).applying(transform)\n            return CGSize(width:abs(bounds.width),height:abs(bounds.height))\n        }\n        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),\n              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],\n              let w = props[kCGImagePropertyPixelWidth] as? NSNumber,\n              let h = props[kCGImagePropertyPixelHeight] as? NSNumber,\n              w.doubleValue > 0, h.doubleValue > 0 else { throw ImportError.unreadable }\n        return CGSize(width:w.doubleValue,height:h.doubleValue)\n    }\n}\n\n@MainActor\nfinal class OwlMovingMediaView: UIView {\n    private let url: URL\n    private let imageLayer = CALayer()\n    private let playerLayer = AVPlayerLayer()\n    private var player: AVQueuePlayer?\n    private var looper: AVPlayerLooper?\n    private var gifTask: Task<Void,Never>?\n    private var gifAnimation: CAKeyframeAnimation?\n\n    init(url: URL) {\n        self.url = url\n        super.init(frame:.zero)\n        isUserInteractionEnabled = false\n        clipsToBounds = true\n        imageLayer.contentsGravity = .resize\n        layer.addSublayer(imageLayer)\n        playerLayer.videoGravity = .resize\n        layer.addSublayer(playerLayer)\n        if OwlMovingMedia.isVideo(url.pathExtension) {\n            let queue = AVQueuePlayer()\n            queue.isMuted = true\n            looper = AVPlayerLooper(player:queue,templateItem:AVPlayerItem(url:url))\n            playerLayer.player = queue\n            player = queue\n        } else {\n            gifTask = Task { @MainActor [weak self] in\n                let decoded = await Task.detached(priority:.utility) { Self.decodeGIF(url) }.value\n                guard let self, let decoded, !Task.isCancelled else { return }\n                self.imageLayer.contents = decoded.frames.first\n                let animation = CAKeyframeAnimation(keyPath:\"contents\")\n                animation.values = decoded.frames.map { $0 as Any }\n                animation.keyTimes = decoded.times.map { NSNumber(value:$0) }\n                animation.duration = decoded.duration\n                animation.calculationMode = .discrete\n                animation.repeatCount = .infinity\n                self.gifAnimation = animation\n                if self.window != nil { self.imageLayer.add(animation,forKey:\"gif\") }\n            }\n        }\n    }\n    required init?(coder:NSCoder) { fatalError() }\n    override func layoutSubviews() {\n        super.layoutSubviews()\n        CATransaction.withoutActions { imageLayer.frame = bounds; playerLayer.frame = bounds }\n    }\n    override func didMoveToWindow() {\n        super.didMoveToWindow()\n        if window != nil {\n            player?.play()\n            if let gifAnimation, imageLayer.animation(forKey:\"gif\") == nil { imageLayer.add(gifAnimation,forKey:\"gif\") }\n        } else {\n            player?.pause()\n            imageLayer.removeAnimation(forKey:\"gif\")\n        }\n    }\n    private struct Decoded: @unchecked Sendable {\n        let frames:[CGImage]\n        let times:[Double]\n        let duration:Double\n    }\n    private nonisolated static func decodeGIF(_ url:URL) -> Decoded? {\n        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil) else { return nil }\n        let count = CGImageSourceGetCount(source)\n        guard count > 0 else { return nil }\n        var frames:[CGImage] = [], seconds:[Double] = [], total = 0.0\n        let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any]\n        let w = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 1\n        let h = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 1\n        // Keep original file intact; bound only decoded playback memory.\n        let stride = max(1, Int(ceil(Double(count)/240)))\n        let maxSide = max(64, Int(min(max(w,h), sqrt(32_000_000/max(Double(count/stride),1)/(w*h))*max(w,h))))\n        var elapsed = 0.0\n        for index in 0..<count {\n            let properties = CGImageSourceCopyPropertiesAtIndex(source,index,nil) as? [CFString:Any]\n            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString:Any]\n            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue ??\n                        (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.1\n            if index % stride == 0,\n               let frame = CGImageSourceCreateThumbnailAtIndex(source,index,[\n                    kCGImageSourceCreateThumbnailFromImageAlways:true,\n                    kCGImageSourceThumbnailMaxPixelSize:maxSide,\n                    kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) {\n                frames.append(frame); seconds.append(elapsed)\n            }\n            elapsed += max(delay,0.02)\n        }\n        total = elapsed\n        guard !frames.isEmpty,total > 0 else { return nil }\n        frames.append(frames[0]); seconds.append(total)\n        return Decoded(frames:frames,times:seconds.map{$0/total},duration:total)\n    }\n}\n")


# Fix clipboard API and add the editable, ephemeral line laser.
edit("OwlLuna/Models/ToolPreset.swift", [["    case pen(UUID), eraser, lasso","    case pen(UUID), eraser, lasso, laser"],["        case .lasso?: choice = .lasso","        case .lasso?: choice = .lasso\n        case .laser?: choice = .laser"],["        case .lasso: PKLassoTool()","        case .lasso, .laser: PKLassoTool()"],["        if new == .eraser || new == .lasso { shape = nil }","        if new == .eraser || new == .lasso || new == .laser { shape = nil }"]])
edit("OwlLuna/Editor/ToolTray.swift", [["    @State private var editingEraser = false","    @State private var editingEraser = false\n    @State private var editingLaser = false\n    @AppStorage(\"owlluna.laser.width\") private var laserWidth = 6.0"],["        let fixed: CGFloat = button * 3 + rule * 2 + inset * 2","        let fixed: CGFloat = button * 4 + rule * 2 + inset * 2"],["    private var lassoButton: some View {","    private var laserButton: some View {\n        let inHand = toolbox.choice == .laser\n        return Button {\n            if inHand { editingLaser = true }\n            else { take(.laser, named: String(localized: \"Laser Pointer\")) }\n        } label: { Label(\"Laser Pointer\", systemImage: \"wand.and.rays\") }\n        .buttonStyle(TrayIconStyle(isOn: inHand))\n        .panel(\"Laser Pointer\", isPresented: $editingLaser) {\n            VStack(alignment: .leading, spacing: 12) {\n                HStack {\n                    Text(\"Trail width\")\n                    Spacer()\n                    Text(\"\\(Int(laserWidth)) pt\").monospacedDigit()\n                }\n                Slider(value: $laserWidth, in: 2...18, step: 1)\n                Capsule().fill(Color(red:1,green:0.10,blue:0.14))\n                    .frame(height:CGFloat(laserWidth))\n                    .overlay { Capsule().fill(Color(red:1,green:0.65,blue:0.65)).frame(height:CGFloat(laserWidth)*0.42).padding(.horizontal,CGFloat(laserWidth)*0.29) }\n                    .frame(height:24)\n            }\n            .padding(16)\n            .frame(width:300)\n        }\n        .accessibilityAddTraits(inHand ? .isSelected : [])\n        .accessibilityIdentifier(\"editor.tools.laser\")\n    }\n\n    private var lassoButton: some View {"]])
edit("OwlLuna/Canvas/PageStack.swift", [["    private let laser = LaserTrailView()","    private let laser = LaserTrailView()\n    private var laserPageID: UUID?"],["        laserGesture.isEnabled = false\n        view.addGestureRecognizer(laserGesture)","        laserGesture.isEnabled = toolbox.choice == .laser\n        view.addGestureRecognizer(laserGesture)"],["            let wanted = enabled && !custom","            let wanted = enabled && !custom && toolbox.choice != .laser"],["        finishEraser(commit: true)\n        for canvas in allCanvases + pool { syncTool(canvas) }","        finishEraser(commit: true)\n        let pointing = isPresenting || (toolbox.choice == .laser && replay == nil)\n        if laserGesture.isEnabled != pointing { laserGesture.isEnabled = pointing }\n        if !pointing { laser.clear(); mirrorLaser(.cleared); laserPageID = nil }\n        for canvas in allCanvases + pool { syncTool(canvas) }"],["    func toolTrayDidChange() {\n        setDrawingPolicy(drawingPolicy)","    func toolTrayDidChange() {\n        let pointing = isPresenting || (toolbox.choice == .laser && replay == nil)\n        if laserGesture.isEnabled != pointing { laserGesture.isEnabled = pointing }\n        if !pointing { laser.clear(); mirrorLaser(.cleared); laserPageID = nil }\n        setDrawingPolicy(drawingPolicy)"],["        laserGesture.isEnabled = presenting","        laserGesture.isEnabled = presenting || toolbox.choice == .laser"],["        laserGesture.allowedTouchTypes = fingersPoint ? Self.scrollTouchTypes + [pencil] : [pencil]","        laserGesture.allowedTouchTypes = isPresenting && fingersPoint ? Self.scrollTouchTypes + [pencil] : [pencil]"],["        if gestureRecognizer === shapePan { return !isLocked && !document.isReadOnly && toolbox.pen != nil }","        if gestureRecognizer === laserGesture { return (isPresenting || toolbox.choice == .laser) && !isModalShowing && !isPinching && replay == nil }\n        if gestureRecognizer === shapePan { return !isLocked && !document.isReadOnly && toolbox.pen != nil }"],["    @objc private func pointLaser(_ gesture: UILongPressGestureRecognizer) {\n        let point = gesture.location(in: laser)\n        switch gesture.state {\n        case .began:\n            laser.begin(at: point)\n            mirrorLaser(.began(onPresentedPage(point)))\n        case .changed:\n            laser.move(to: point)\n            mirrorLaser(.moved(onPresentedPage(point)))\n        default:\n            laser.end()\n            mirrorLaser(.ended)\n        }\n    }","    private func updateLaserProjection() {\n        guard isViewLoaded, bakedScale > 0, !pages.isEmpty else { return }\n        let index = presentedPage ?? pendingPage ?? currentPage\n        guard pages.indices.contains(index) else { return }\n        let id = pages[index].id\n        if laserPageID != nil && laserPageID != id {\n            laser.clear()\n            mirrorLaser(.cleared)\n            laserPageID = nil\n        }\n        let frame = presentedFrame(index)\n        laser.projection = laser.convert(frame.scaled(by: bakedScale), from: contentView)\n    }\n\n    @objc private func pointLaser(_ gesture: UILongPressGestureRecognizer) {\n        updateLaserProjection()\n        let point = gesture.location(in: laser), frame = laser.projection\n        guard frame.width > 0, frame.height > 0 else { return }\n        let unit = CGPoint(x:(point.x-frame.minX)/frame.width, y:(point.y-frame.minY)/frame.height)\n        switch gesture.state {\n        case .began:\n            guard frame.contains(point), !isPinching else { return }\n            let index = presentedPage ?? pendingPage ?? currentPage\n            guard pages.indices.contains(index) else { return }\n            laserPageID = pages[index].id\n            // Width is a page-relative quantity, identical on both outputs.\n            let saved = UserDefaults.standard.double(forKey:\"owlluna.laser.width\")\n            let width = CGFloat(saved > 0 ? min(max(saved,2),18) : 6) / max(frame.width,1)\n            laser.begin(at: unit, width: width)\n            mirrorLaser(.began(unit, width:width))\n        case .changed:\n            guard laser.isTracking else { return }\n            laser.move(to: unit)\n            mirrorLaser(.moved(unit))\n        case .ended:\n            laser.end()\n            mirrorLaser(.ended)\n        default:\n            laser.end()\n            mirrorLaser(.ended)\n        }\n    }"],["        guard isPresenting, laser.isTracking else { return }","        guard (isPresenting || toolbox.choice == .laser), laser.isTracking else { return }"],["        trackInkDrag()\n        trackEndPull()","        trackInkDrag()\n        trackEndPull()\n        updateLaserProjection()"],["        updateInsets()\n        updateWindow()\n        trackInkDrag()\n    }\n\n    func scrollViewDidEndZooming","        updateInsets()\n        updateWindow()\n        trackInkDrag()\n        updateLaserProjection()\n    }\n\n    func scrollViewDidEndZooming"]])
edit("OwlLuna/Editor/ExternalDisplay.swift", [["    case began(CGPoint), moved(CGPoint)\n    case ended, cleared","    case began(CGPoint, width: CGFloat), moved(CGPoint)\n    case ended, cleared"],["        trail.weight = max(1, min(view.bounds.width, view.bounds.height) / 480)","        // The laser's normalized width follows the same page transform as ink."],["    private func place() {\n        guard isViewLoaded else { return }","    private func place() {\n        guard isViewLoaded else { return }\n        defer { trail.projection = live ? liveView.pageFrame.offsetBy(dx: liveView.frame.minX, dy: liveView.frame.minY) : pageView.frame }"],["        func point(_ unit: CGPoint) -> CGPoint { CGPoint(x: frame.minX + unit.x * frame.width, y: frame.minY + unit.y * frame.height) }\n        switch event {\n        case .began(let unit): trail.begin(at: point(unit))\n        case .moved(let unit): trail.move(to: point(unit))","        trail.projection = frame\n        switch event {\n        case .began(let unit, let width): trail.begin(at: unit, width: width)\n        case .moved(let unit): trail.move(to: unit)"],["        pageSize = page.size\n        pageView.isHidden = true","        if liveView.content?.page.id != page.id { trail.clear() }\n        pageSize = page.size\n        pageView.isHidden = true"]])

p = root / "OwlLuna/Editor/ToolTray.swift"
t = p.read_text()
assert t.count("            lassoButton\n") == 3
t = t.replace("            lassoButton\n", "            lassoButton\n            laserButton\n")
p.write_text(t)
p = root / "OwlLuna/Canvas/LaserPointer.swift"
t = p.read_text()
assert t.count("/// The presentation laser:") == 1
p.write_text(t[:t.index("/// The presentation laser:")] + "/// Temporary line-only laser. Geometry is shared with the fountain pen.\nfinal class LaserTrailView: UIView {\n    var color = LaserColor.red.uiColor\n    var weight: CGFloat = 1\n    var projection = CGRect.zero {\n        didSet { if projection != oldValue, !strokes.isEmpty { rebuild() } }\n    }\n    private struct Stroke {\n        var points: [CGPoint]\n        let width: CGFloat\n    }\n    private var strokes: [Stroke] = []\n    private var tracking = false\n    private var releaseTime: CFTimeInterval?\n    private var link: CADisplayLink?\n    private let outer = CAShapeLayer()\n    private let inner = CAShapeLayer()\n    private static let hold: CFTimeInterval = 1\n    private static let fade: CFTimeInterval = 0.8\n\n    override init(frame: CGRect) {\n        super.init(frame: frame)\n        isOpaque = false\n        backgroundColor = .clear\n        isUserInteractionEnabled = false\n        isAccessibilityElement = false\n        isHidden = true\n        clipsToBounds = true\n        outer.fillRule = .nonZero\n        inner.fillRule = .nonZero\n        outer.fillColor = UIColor(red:1,green:0.08,blue:0.13,alpha:1).cgColor\n        inner.fillColor = UIColor(red:1,green:0.65,blue:0.65,alpha:1).cgColor\n        layer.addSublayer(outer)\n        layer.addSublayer(inner)\n    }\n    required init?(coder: NSCoder) { fatalError() }\n    var isTracking: Bool { tracking }\n\n    func begin(at point: CGPoint, width: CGFloat) {\n        let now = CACurrentMediaTime()\n        if let released = releaseTime, now-released >= Self.hold+Self.fade { clear() }\n        releaseTime = nil\n        link?.invalidate()\n        link = nil\n        tracking = true\n        strokes.append(Stroke(points:[point],width:max(width,0.000001)))\n        isHidden = false\n        CATransaction.withoutActions { layer.opacity = 1 }\n        rebuild()\n    }\n\n    func move(to point: CGPoint) {\n        guard tracking, let last = strokes.indices.last else { return }\n        if let p = strokes[last].points.last,\n           hypot((p.x-point.x)*projection.width,(p.y-point.y)*projection.height) < 0.35 { return }\n        strokes[last].points.append(point)\n        rebuild()\n    }\n\n    func end() {\n        guard tracking else { return }\n        tracking = false\n        releaseTime = CACurrentMediaTime()\n        guard link == nil else { return }\n        let next = CADisplayLink(target:self,selector:#selector(tick))\n        next.preferredFramesPerSecond = 60\n        next.add(to:.main,forMode:.common)\n        link = next\n    }\n\n    func clear() {\n        tracking = false\n        releaseTime = nil\n        strokes.removeAll(keepingCapacity:true)\n        link?.invalidate()\n        link = nil\n        CATransaction.withoutActions {\n            outer.path = nil; inner.path = nil; layer.opacity = 1\n        }\n        isHidden = true\n    }\n\n    override func willMove(toWindow newWindow: UIWindow?) {\n        super.willMove(toWindow:newWindow)\n        if newWindow == nil { clear() }\n    }\n\n    override func layoutSubviews() {\n        super.layoutSubviews()\n        CATransaction.withoutActions { outer.frame = bounds; inner.frame = bounds }\n        rebuild()\n    }\n\n    @objc private func tick() {\n        guard let released = releaseTime, !tracking else { return }\n        let elapsed = CACurrentMediaTime()-released\n        if elapsed >= Self.hold+Self.fade { clear(); return }\n        let strength = max(0,min(1,1-(elapsed-Self.hold)/Self.fade))\n        CATransaction.withoutActions { layer.opacity = Float(strength) }\n    }\n\n    private func rebuild() {\n        guard projection.width > 0, projection.height > 0 else { return }\n        let rim = CGMutablePath(), core = CGMutablePath()\n        for stroke in strokes {\n            // A trail begins only when movement exists; no separate dot mode.\n            guard stroke.points.count > 1 else { continue }\n            let radius = max(0.25,stroke.width*projection.width/2)\n            let points = stroke.points.map { CGPoint(x:projection.minX+$0.x*projection.width,y:projection.minY+$0.y*projection.height) }\n            // Quadratic midpoint smoothing, sampled at a consistent geometric\n            // distance, then swept by the same overlap-safe fountain nib.\n            var smooth: [CGPoint] = [points[0]]\n            for i in 1..<points.count {\n                let a = smooth.last!, b = points[i-1]\n                let c = i == points.count-1 ? points[i] : CGPoint(x:(b.x+points[i].x)/2,y:(b.y+points[i].y)/2)\n                let length = hypot(b.x-a.x,b.y-a.y)+hypot(c.x-b.x,c.y-b.y)\n                let steps = max(1,min(120,Int(ceil(length/max(0.45,radius*0.35)))))\n                for n in 1...steps {\n                    let t = CGFloat(n)/CGFloat(steps), u = 1-t\n                    smooth.append(CGPoint(x:u*u*a.x+2*u*t*b.x+t*t*c.x,y:u*u*a.y+2*u*t*b.y+t*t*c.y))\n                }\n            }\n            let samples = smooth.map { InkVectors.Sample(location:$0,radius:radius,azimuth:0) }\n            rim.addPath(InkVectors.smoothFountainOutline(samples))\n            core.addPath(InkVectors.smoothFountainOutline(samples.map { InkVectors.Sample(location:$0.location,radius:$0.radius*0.42,azimuth:0) }))\n        }\n        CATransaction.withoutActions {\n            outer.path = rim\n            inner.path = core\n        }\n    }\n}\n")


# Contextual toolbar, persistent per-tool presets, exact hex input and tab-anchored notebook actions.
edit("OwlLuna/Models/ToolPreset.swift", [["    nonisolated static let limit = 8","    nonisolated static let limit = 24"]])
edit("OwlLuna/Editor/ToolTray.swift", [["    @State private var customising = false","    @State private var customising = false\n    @AppStorage(\"owlluna.contextToolbar.v1\") private var contextData = Data()\n    @State private var editingWidth: Int?\n    @State private var editingColour: UInt32?\n    @State private var addingColour = false\n    @State private var widthDraft = 1.0\n    @State private var colourDraft: UInt32 = 0x1B2230FF\n    @State private var optionTool: String?"],["            editingEraser = false\n            customising = false","            editingEraser = false\n            editingLaser = false\n            editingWidth = nil\n            editingColour = nil\n            addingColour = false\n            optionTool = nil\n            customising = false"],["            if vertical { column } else if inBand { row } else { tray }","            if vertical { column } else { contextualTray }"],["    /// The pens scroll when the column is too short for them all.","\n    // Contextual toolbar: preserve the actual ToolPreset records, including\n    // pressure, stabilization and opacity; independently store three widths\n    // and an ordered palette for each ink kind (rather than one pen per colour).\n    private struct ContextConfiguration: Codable {\n        var order: [String]? = nil\n        var widths: [String:[Double]] = [:]\n        var colours: [String:[UInt32]] = [:]\n        var chosenPen: [String:UUID] = [:]\n    }\n\n    private var context: ContextConfiguration {\n        (try? JSONDecoder().decode(ContextConfiguration.self, from: contextData)) ?? ContextConfiguration()\n    }\n    private func changeContext(_ change: (inout ContextConfiguration) -> Void) {\n        var value = context\n        change(&value)\n        if let data = try? JSONEncoder().encode(value) { contextData = data }\n    }\n\n    private func inkKey(_ ink: PKInkingTool.InkType) -> String { \"ink:\" + ink.rawValue }\n    private func extraKey(_ extra: ToolExtra) -> String { \"extra:\" + extra.rawValue }\n    private func kind(for key: String) -> PKInkingTool.InkType? {\n        guard key.hasPrefix(\"ink:\") else { return nil }\n        return PKInkingTool.InkType(rawValue: String(key.dropFirst(4)))\n    }\n    private func shortcut(for key: String) -> ToolExtra? {\n        guard key.hasPrefix(\"extra:\") else { return nil }\n        return ToolExtra(rawValue: String(key.dropFirst(6)))\n    }\n    private var currentKey: String {\n        switch toolbox.choice {\n        case .pen: return toolbox.pen?.inkType.map(inkKey) ?? inkKey(.fountainPen)\n        case .eraser: return \"eraser\"\n        case .lasso: return \"lasso\"\n        case .laser: return \"laser\"\n        }\n    }\n    private var availableKeys: [String] {\n        ToolPreset.kinds.map(inkKey) + [\"eraser\",\"lasso\",\"laser\"] + ToolExtra.allCases.map(extraKey)\n    }\n    private var defaultOrder: [String] {\n        var keys = [inkKey(.fountainPen),inkKey(.marker)]\n        for pen in toolbox.shelf.usable {\n            if let kind = pen.inkType, !keys.contains(inkKey(kind)) { keys.append(inkKey(kind)) }\n        }\n        return keys + [\"eraser\",\"lasso\",\"laser\"] + ToolExtra.allCases.filter(toolbox.extras.contains).map(extraKey)\n    }\n    private var visibleKeys: [String] {\n        var seen = Set<String>()\n        return (context.order ?? defaultOrder).filter { availableKeys.contains($0) && seen.insert($0).inserted }\n    }\n    private func toolName(_ key:String) -> String {\n        if let kind = kind(for:key) { return ToolPreset.name(of:kind) }\n        if let extra = shortcut(for:key) { return extra.title }\n        switch key {\n        case \"eraser\": return \"Eraser\"\n        case \"lasso\": return \"Lasso\"\n        case \"laser\": return \"Laser Pointer\"\n        default: return key\n        }\n    }\n\n    private var contextWidthKey: String {\n        currentKey == \"eraser\" ? (toolbox.eraser.kind == .strokes ? \"eraser-strokes\" : \"eraser-part\") : currentKey\n    }\n    private var widthRange: ClosedRange<Double>? {\n        if let pen = toolbox.pen, let ink = pen.inkType { return ToolPreset.widths(of: ink) }\n        if currentKey == \"eraser\" { return toolbox.eraser.kind == .strokes ? Eraser.strokeWidths : Eraser.widths }\n        if currentKey == \"laser\" { return 2...18 }\n        return nil\n    }\n    private var activeWidth: Double {\n        if let pen = toolbox.pen { return pen.width }\n        if currentKey == \"eraser\" { return Double(toolbox.eraser.hitWidth) }\n        return laserWidth\n    }\n    private var widths: [Double] {\n        guard let range = widthRange else { return [] }\n        func clamp(_ x:Double) -> Double { min(max(x,range.lowerBound),range.upperBound) }\n        if let saved = context.widths[contextWidthKey], saved.count == 3 { return saved.map(clamp) }\n        let center = clamp(activeWidth)\n        let step = max(0.1,center*0.45)\n        return [clamp(center-step),center,clamp(center+step)]\n    }\n    private func takeWidth(_ width:Double) {\n        if let pen = toolbox.pen { toolbox.changePen(pen.id) { $0.width = width } }\n        else if currentKey == \"laser\" { laserWidth = width }\n        else if currentKey == \"eraser\" {\n            var eraser = toolbox.eraser\n            if eraser.kind == .strokes { eraser.strokeWidth = width } else { eraser.width = width }\n            toolbox.setEraser(eraser)\n        }\n    }\n    private func setWidth(_ width:Double, slot:Int, key:String) {\n        guard key == contextWidthKey, widths.indices.contains(slot) else { return }\n        var values = widths\n        values[slot] = width\n        changeContext { $0.widths[key] = values }\n        takeWidth(width)\n    }\n    private func widthButton(_ index:Int, value:Double) -> some View {\n        let key = contextWidthKey, selected = abs(activeWidth-value) < 0.005\n        return Button {\n            if context.widths[key] == nil {\n                let values = widths\n                changeContext { $0.widths[key] = values }\n            }\n            if selected { widthDraft = value; optionTool = key; editingWidth = index }\n            else { takeWidth(value) }\n        } label: {\n            VStack(spacing:3) {\n                Capsule().fill(Color.ink)\n                    .frame(width:24,height:min(9,max(1,CGFloat(value)*0.8)))\n                Text(value.formatted(.number.precision(.fractionLength(0...1))))\n                    .font(.system(size:9).monospacedDigit()).lineLimit(1)\n            }\n            .frame(width:35,height:40)\n            .background { if selected { RoundedRectangle(cornerRadius:8).fill(Color.hairline) } }\n        }\n        .buttonStyle(.plain)\n        .panel(\"Preset Width\", isPresented: Binding(get:{editingWidth == index && optionTool == key},set:{ if !$0 { editingWidth = nil } })) {\n            if let range = widthRange {\n                VStack(spacing:12) {\n                    HStack {\n                        Text(\"Width \\(index+1)\")\n                        Spacer()\n                        Text(widthDraft.formatted(.number.precision(.fractionLength(0...2))))\n                    }\n                    Slider(value:$widthDraft,in:range)\n                    Button(\"Save Preset\") { setWidth(widthDraft,slot:index,key:key); editingWidth = nil }\n                        .buttonStyle(.borderedProminent)\n                }.padding(16).frame(width:300)\n            }\n        }\n        .simultaneousGesture(LongPressGesture(minimumDuration:0.45).onEnded { _ in\n            widthDraft = value; optionTool = key; editingWidth = index\n        })\n        .accessibilityLabel(Text(\"Width preset \\(index+1), \\(value)\"))\n        .accessibilityAddTraits(selected ? .isSelected : [])\n        .accessibilityIdentifier(\"editor.tools.widthPreset.\\(index)\")\n    }\n    private func palette(_ ink:PKInkingTool.InkType) -> [UInt32] {\n        let key = inkKey(ink)\n        if let saved = context.colours[key] { return saved }\n        var seen = Set<UInt32>()\n        let old = toolbox.shelf.usable.filter { $0.inkType == ink }.map(\\.tint)\n        let defaults: [UInt32] = ink == .marker ? ToolPreset.tints :\n            [0x1B2230FF,0x7A3E9DFF,0x2747B8FF,0xC9452FFF,0x2F8F4EFF,0xD9578CFF,0xE8B023FF,0x6E737CFF]\n        return (old+defaults).filter { seen.insert($0).inserted }\n    }\n    private func changeColour(_ tint:UInt32, replacing previous:UInt32?, ink:PKInkingTool.InkType) {\n        let key = inkKey(ink)\n        var values = palette(ink)\n        if let previous, let index = values.firstIndex(of:previous) { values[index] = tint }\n        else if !values.contains(tint) { values.append(tint) }\n        var seen = Set<UInt32>()\n        values = values.filter { seen.insert($0).inserted }\n        changeContext { $0.colours[key] = values }\n        if let pen = toolbox.pen, pen.inkType == ink { toolbox.changePen(pen.id) { $0.setTint(tint) } }\n    }\n    private func moveColour(_ tint:UInt32, by:Int, ink:PKInkingTool.InkType) {\n        var values = palette(ink)\n        guard let index = values.firstIndex(of:tint),values.indices.contains(index+by) else { return }\n        values.swapAt(index,index+by)\n        changeContext { $0.colours[inkKey(ink)] = values }\n    }\n    private func removeColour(_ tint:UInt32, ink:PKInkingTool.InkType) {\n        var values = palette(ink)\n        guard values.count > 1 else { return }\n        values.removeAll { $0 == tint }\n        changeContext { $0.colours[inkKey(ink)] = values }\n        if let pen = toolbox.pen, pen.tint == tint, let next = values.first { toolbox.changePen(pen.id) { $0.setTint(next) } }\n    }\n    private func colourEditor(ink:PKInkingTool.InkType, previous:UInt32?) -> some View {\n        VStack(spacing:8) {\n            InkMixer(color:ToolPreset.uiColor(colourDraft)) { colour in colourDraft = ToolPreset.bytes(of:colour) | 0xFF }\n            Button(previous == nil ? \"Add Color\" : \"Save Color\") {\n                changeColour(colourDraft,replacing:previous,ink:ink)\n                editingColour = nil; addingColour = false\n            }.buttonStyle(.borderedProminent).padding(.bottom,12)\n        }\n    }\n    private func colourButton(_ tint:UInt32, pen:ToolPreset, ink:PKInkingTool.InkType) -> some View {\n        let selected = pen.tint == tint, key = inkKey(ink)\n        return Button {\n            if selected { colourDraft = tint; optionTool = key; editingColour = tint }\n            else {\n                if context.colours[key] == nil { let values = palette(ink); changeContext { $0.colours[key] = values } }\n                toolbox.changePen(pen.id) { $0.setTint(tint) }\n            }\n        } label: {\n            Circle().fill(InkStyle.shown(tint,light:InkStyle.inkIsLight(session)))\n                .frame(width:25,height:25)\n                .padding(4)\n                .overlay { if selected { Circle().strokeBorder(Color.accentColor,lineWidth:2) } }\n                .frame(width:36,height:42)\n                .contentShape(Rectangle())\n        }\n        .buttonStyle(.plain)\n        .panel(\"Preset Color\",isPresented:Binding(get:{editingColour == tint && optionTool == key},set:{if !$0 { editingColour = nil }})) {\n            colourEditor(ink:ink,previous:tint)\n        }\n        .contextMenu {\n            Button(\"Edit Color\") { colourDraft = tint; optionTool = key; editingColour = tint }\n            Button(\"Move Left\") { moveColour(tint,by:-1,ink:ink) }\n            Button(\"Move Right\") { moveColour(tint,by:1,ink:ink) }\n            Button(\"Remove Color\",role:.destructive) { removeColour(tint,ink:ink) }\n                .disabled(palette(ink).count <= 1)\n        }\n        .accessibilityLabel(Text(ToolPreset.colorName(tint,light:InkStyle.inkIsLight(session))))\n        .accessibilityAddTraits(selected ? .isSelected : [])\n        .accessibilityIdentifier(\"editor.tools.colorPreset.\\(String(tint,radix:16))\")\n    }\n    private func addColourButton(_ pen:ToolPreset, ink:PKInkingTool.InkType) -> some View {\n        Button { colourDraft = pen.tint; optionTool = inkKey(ink); addingColour = true } label: {\n            Image(systemName:\"plus.circle\").font(.system(size:20)).frame(width:36,height:42)\n        }\n        .buttonStyle(.plain)\n        .panel(\"Add Preset Color\",isPresented:$addingColour) { colourEditor(ink:ink,previous:nil) }\n        .accessibilityLabel(\"Add preset color\")\n    }\n    private func selectInk(_ ink:PKInkingTool.InkType) {\n        let key = inkKey(ink)\n        if let pen = toolbox.pen,pen.inkType == ink { editing = pen.id; return }\n        let existing = toolbox.shelf.usable.filter { $0.inkType == ink }\n        let preferred = existing.first { $0.id == context.chosenPen[key] } ?? existing.first\n        if let pen = preferred {\n            take(.pen(pen.id),named:pen.kindName)\n        } else {\n            let pen = ToolPreset(ink:ink,color:ToolPreset.palette(for:ink).first ?? 0x1B2230FF,width:Double(ink.defaultWidth))\n            guard toolbox.shelf.add(pen) else { return }\n            take(.pen(pen.id),named:pen.kindName)\n        }\n        if let pen = toolbox.pen {\n            changeContext { $0.chosenPen[key] = pen.id }\n        }\n    }\n    @ViewBuilder private func contextualTool(_ key:String) -> some View {\n        if let ink = kind(for:key) {\n            let pen = toolbox.pen, selected = pen?.inkType == ink\n            let id = selected ? pen?.id : nil\n            Button { selectInk(ink) } label: {\n                Label(ToolPreset.name(of:ink),systemImage:ToolPreset.symbol(of:ink))\n            }\n            .buttonStyle(TrayIconStyle(isOn:selected))\n            .panel(\"Pen Options\",isPresented:Binding(get:{id != nil && editing == id},set:{if !$0 { editing = nil }})) {\n                if let id { ScrollView { PenOptions(id:id,toolbox:toolbox,onDark:session.inkIsLight,turned:session.paperIsNight) {\n                    if let pen = toolbox.shelf.usable.first(where:{$0.id == id}) { remove(pen) }\n                } }.scrollBounceBehavior(.basedOnSize) }\n            }\n            .accessibilityAddTraits(selected ? .isSelected : [])\n            .accessibilityIdentifier(\"editor.tools.kind.\\(ink.rawValue)\")\n        } else if let extra = shortcut(for:key) { extraButton(extra) }\n        else if key == \"eraser\" { eraserButton }\n        else if key == \"lasso\" { lassoButton }\n        else if key == \"laser\" { laserButton }\n    }\n    private func reorderTool(_ key:String, by offset:Int) {\n        var order = visibleKeys\n        guard let index = order.firstIndex(of:key), order.indices.contains(index+offset) else { return }\n        order.swapAt(index,index+offset)\n        changeContext { $0.order = order }\n    }\n    private func toggleTool(_ key:String) {\n        var order = visibleKeys\n        if order.contains(key) {\n            guard key != currentKey else { return }\n            order.removeAll { $0 == key }\n        } else {\n            order.append(key)\n        }\n        changeContext { $0.order = order }\n    }\n    private var contextualCustomization: some View {\n        VStack(alignment:.leading,spacing:6) {\n            Text(\"Toolbar tools\").font(.headline)\n            Text(\"Select which tools appear and arrange their order.\").font(.footnote).foregroundStyle(.secondary)\n            ForEach(visibleKeys,id:\\.self) { key in\n                HStack {\n                    Button { toggleTool(key) } label: {\n                        Label(toolName(key),systemImage:\"checkmark.circle.fill\").frame(maxWidth:.infinity,alignment:.leading)\n                    }.disabled(key == currentKey)\n                    Button { reorderTool(key,by:-1) } label: { Image(systemName:\"chevron.up\") }\n                        .disabled(visibleKeys.first == key)\n                    Button { reorderTool(key,by:1) } label: { Image(systemName:\"chevron.down\") }\n                        .disabled(visibleKeys.last == key)\n                }.buttonStyle(.borderless)\n            }\n            Divider()\n            ForEach(availableKeys.filter{!visibleKeys.contains($0)},id:\\.self) { key in\n                Button { toggleTool(key) } label: { Label(toolName(key),systemImage:\"plus.circle\") }.buttonStyle(.borderless)\n            }\n            Button(\"Reset Toolbar\") { changeContext { $0.order = nil } }.buttonStyle(.bordered)\n        }.padding(14).frame(width:330)\n    }\n    private var contextualTray: some View {\n        HStack(spacing:0) {\n            ScrollView(.horizontal) {\n                HStack(spacing:0) {\n                    ForEach(visibleKeys,id:\\.self) { key in contextualTool(key) }\n                    if !widths.isEmpty {\n                        rule\n                        ForEach(Array(widths.enumerated()),id:\\.offset) { index,value in widthButton(index,value:value) }\n                    }\n                    if let pen = toolbox.pen,let ink = pen.inkType {\n                        rule\n                        ForEach(palette(ink),id:\\.self) { tint in colourButton(tint,pen:pen,ink:ink) }\n                        addColourButton(pen,ink:ink)\n                    }\n                }\n                .frame(minHeight:44,alignment:.leading)\n            }\n            .scrollIndicators(.hidden)\n            .scrollBounceBehavior(.basedOnSize,axes:.horizontal)\n            Button { customising = true } label: { Label(\"Customise Toolbar\",systemImage:\"slider.horizontal.3\") }\n                .buttonStyle(TrayIconStyle(isOn:customising))\n                .panel(\"Customise Toolbar\",isPresented:$customising) {\n                    ScrollView { contextualCustomization }.scrollBounceBehavior(.basedOnSize)\n                }\n        }\n        .frame(maxWidth:room > 0 ? room : .infinity,alignment:.leading)\n        .frame(height:Self.height)\n        .overlay(alignment:atTop ? .bottom : .top) {\n            if toolbox.shape != nil {\n                ShapeStrip(session:session,toolbox:toolbox,button:Self.shapeButton(room:room))\n                    .alignmentGuide(.bottom) { $0[.top] - Space.x2 }\n                    .alignmentGuide(.top) { $0[.bottom] + Space.x2 }\n            }\n        }\n        .accessibilityElement(children:.contain)\n        .accessibilityLabel(\"Tools\")\n        .accessibilityIdentifier(\"editor.tools.tray\")\n    }\n\n    /// The pens scroll when the column is too short for them all."]])
edit("OwlLuna/Editor/EditorPanes.swift", [["private var showsTabs: Bool { window.tabs.count > 1 && !window.hidesChrome }","private var showsTabs: Bool { !window.tabs.isEmpty && !window.hidesChrome }"],["        guard window.tabs.count > 1, !window.isLeaving else { return }","        guard !window.tabs.isEmpty, !window.isLeaving else { return }"]])
edit("OwlLuna/Editor/EditorView.swift", [["        ToolbarItem(placement: .principal) { AnyView(titleMenu.environment(\\.panelAnchorHeight, 44)) }","        if window == nil || pane == .secondary {\n            ToolbarItem(placement: .principal) { AnyView(titleMenu.environment(\\.panelAnchorHeight, 44)) }\n        }"],["                    ToolTray(session: session, room: max(280, min(460, paneWidth * 0.42)), atTop: true, use: use)","                    ToolTray(session: session, room: max(180, paneWidth - bar.buttons - bar.undo - 100 - (showsLeaveBoard ? bar.leaveBoard : 0) - (showsBoardMenu ? 60 : 0)), atTop: true, use: use)"],["            AnyView(titleMenu.environment(\\.panelAnchorHeight, Self.headHeight))\n                .padding(.horizontal, Space.x2)\n                .frame(height: Self.headHeight)\n                .plate(in: RoundedRectangle.plate, fill: Color.surface)","            if window == nil || pane == .secondary {\n                AnyView(titleMenu.environment(\\.panelAnchorHeight, Self.headHeight))\n                    .padding(.horizontal, Space.x2)\n                    .frame(height: Self.headHeight)\n                    .plate(in: RoundedRectangle.plate, fill: Color.surface)\n            }"],["        .onReceive(NotificationCenter.default.publisher(for: .owlLunaShowPage)) { note in","        .onReceive(NotificationCenter.default.publisher(for: .owlLunaTabOption)) { note in\n            guard note.object as? UUID == document.id,\n                  let action = note.userInfo?[\"action\"] as? String else { return }\n            switch action {\n            case \"rename\": if !document.isReadOnly { titleText = document.title; renaming = true }\n            case \"cover\": if !document.isReadOnly { editingCover = store.record(document.id) }\n            case \"lock\": if !document.isReadOnly { toggleLock() }\n            case \"tags\": if !document.isReadOnly { tagging = .notebook }\n            case \"shelf\": if !document.isReadOnly { moveToShelf(note.userInfo?[\"folder\"] as? FolderRecord) }\n            case \"beside\": pickingBeside = true\n            case \"closeBeside\":\n                if let beside = window?.beside { NotificationCenter.default.post(name:.owlLunaCloseEditor,object:beside.id) }\n            default: break\n            }\n        }\n        .onReceive(NotificationCenter.default.publisher(for: .owlLunaShowPage)) { note in"],["                    barRule\n                    arrangeButton(\"Cut\", \"scissors\") { session.canvas?.cutInkSelection() }\n                        .accessibilityIdentifier(\"editor.ink.bar.cut\")\n                }\n                arrangeButton(\"Copy\", \"doc.on.doc\")","                    barRule\n                }\n                if !document.isReadOnly {\n                    arrangeButton(\"Cut\", \"scissors\") { session.canvas?.cutInkSelection() }\n                        .accessibilityIdentifier(\"editor.ink.bar.cut\")\n                }\n                arrangeButton(\"Copy\", \"doc.on.doc\")"]])
edit("OwlLuna/Editor/NotebookTabs.swift", [["    static let owlLunaSelectTab = Notification.Name(\"OwlLunaSelectTab\")","    static let owlLunaSelectTab = Notification.Name(\"OwlLunaSelectTab\")\n    static let owlLunaTabOption = Notification.Name(\"OwlLunaTabOption\")"],["            Button { select(id) } label: {\n                HStack(spacing: Space.x2) {\n                    SpineChip(cloth: record?.cloth ?? .slate)\n                    Text(title)\n                        .font(.subheadline.weight(selected ? .semibold : .medium))\n                        .foregroundStyle(selected ? Color.ink : Color.textSecondary)\n                        .lineLimit(1)\n                }\n                .padding(.leading, Space.x4)\n                .frame(minWidth: 72, maxWidth: 220, minHeight: 44, alignment: .leading)\n                .fixedSize(horizontal: true, vertical: false)\n                .contentShape(Rectangle())\n            }","            Group {\n                if selected {\n                    OwlLunaMenu(Text(title)) {\n                        activeNotebookRows(id,record:record)\n                    } label: {\n                        tabLabel(title,record:record,selected:true)\n                    }\n                } else {\n                    Button { select(id) } label: { tabLabel(title,record:record,selected:false) }\n                }\n            }"],["    /// A tab off the bar, while it is held or dragged:","    private func tabLabel(_ title:String, record:NotebookRecord?, selected:Bool) -> some View {\n        HStack(spacing:Space.x2) {\n            SpineChip(cloth:record?.cloth ?? .slate)\n            Text(title).font(.subheadline.weight(selected ? .semibold : .medium))\n                .foregroundStyle(selected ? Color.ink : Color.textSecondary).lineLimit(1)\n            if selected { Image(systemName:\"chevron.down\").font(.caption.weight(.semibold)).foregroundStyle(Color.textSecondary) }\n        }\n        .padding(.leading,Space.x4)\n        .frame(minWidth:72,maxWidth:220,minHeight:44,alignment:.leading)\n        .fixedSize(horizontal:true,vertical:false)\n        .contentShape(Rectangle())\n    }\n\n    private func notebookOption(_ id:UUID,_ action:String,folder:FolderRecord? = nil) {\n        var info:[String:Any] = [\"action\":action]\n        if let folder { info[\"folder\"] = folder }\n        NotificationCenter.default.post(name:.owlLunaTabOption,object:id,userInfo:info)\n    }\n\n    @ViewBuilder private func activeNotebookRows(_ id:UUID,record:NotebookRecord?) -> some View {\n        let writable = record?.isReadOnly == false\n        Button { notebookOption(id,\"rename\") } label: { Label(\"Rename…\",systemImage:\"pencil\") }.disabled(!writable)\n        if writable {\n            Button { notebookOption(id,\"cover\") } label: { Label(\"Change Cover…\",systemImage:\"book.closed\") }\n            let locked = window.documents[id]?.manifest.library.isLocked == true\n            Button { notebookOption(id,\"lock\") } label: { Label(locked ? \"Remove Lock…\" : \"Lock…\",systemImage:locked ? \"lock.open\" : \"lock\") }\n            Button { notebookOption(id,\"tags\") } label: { Label(\"Tags…\",systemImage:\"tag\") }\n            MoveToShelfMenu(current:record?.folder?.id) { folder in notebookOption(id,\"shelf\",folder:folder) }\n        }\n        MenuBreak()\n        Button { window.pickingTab = true } label: { Label(\"Open Another Notebook in a Tab…\",systemImage:\"plus.rectangle.on.rectangle\") }\n            .disabled(window.tabs.count >= EditorWindow.tabLimit)\n        if let openBeside, window.tabs.count > 1 {\n            Button { openBeside(id) } label: { Label(\"Move Notebook Beside\",systemImage:\"rectangle.split.2x1\") }\n        }\n        if window.beside != nil {\n            Button { notebookOption(id,\"closeBeside\") } label: { Label(\"Close the Other Notebook\",systemImage:\"rectangle\") }\n        } else if openBeside != nil {\n            Button { notebookOption(id,\"beside\") } label: { Label(\"Open Another Notebook Beside…\",systemImage:\"rectangle.split.2x1\") }\n        }\n    }\n\n    /// A tab off the bar, while it is held or dragged:"]])
edit("OwlLuna/Editor/PenOptions.swift", [["    @State private var shade: Double\n","    @State private var shade: Double\n    @State private var exactColour: UIColor?\n    @State private var hexText: String\n    @State private var invalidHex = false\n"],["        _hue = State(initialValue: h)\n        _shade = State(initialValue: b < 0.99 ? 0.5 + (1 - b) / 2 : s / 2)","        _hue = State(initialValue: h)\n        _shade = State(initialValue: b < 0.99 ? 0.5 + (1 - b) / 2 : s / 2)\n        _exactColour = State(initialValue:color)\n        _hexText = State(initialValue:String(format:\"#%06X\",ToolPreset.bytes(of:color)>>8))"],["    var body: some View {\n        let color = Self.color(hue: hue, shade: shade)\n        HStack(spacing: Space.x4) {","    var body: some View {\n        let color = exactColour ?? Self.color(hue: hue, shade: shade)\n        VStack(alignment:.leading,spacing:Space.x2) {\n        HStack(spacing: Space.x4) {"],["                MixStrip(title: \"Hue\", value: $hue, colors: Self.hues)\n                MixStrip(title: \"Shade\", value: $shade, colors: [.white, Color(uiColor: Self.color(hue: hue, shade: 0.5)), .black])","                MixStrip(title:\"Hue\",value:Binding(get:{hue},set:{hue = $0; sliderChanged()}),colors:Self.hues)\n                MixStrip(title:\"Shade\",value:Binding(get:{shade},set:{shade = $0; sliderChanged()}),colors:[.white,Color(uiColor:Self.color(hue:hue,shade:0.5)),.black])"],["        .padding(Space.x4)\n        .frame(width: 304 + Space.x4 * 2)\n        .onChange(of: hue) { _, _ in mix(Self.color(hue: hue, shade: shade)) }\n        .onChange(of: shade) { _, _ in mix(Self.color(hue: hue, shade: shade)) }\n    }\n}","        HStack(spacing:8) {\n            TextField(\"#RRGGBB\",text:$hexText)\n                .font(.system(.body,design:.monospaced))\n                .textInputAutocapitalization(.characters)\n                .autocorrectionDisabled()\n                .textFieldStyle(.roundedBorder)\n                .onSubmit(applyHex)\n                .accessibilityIdentifier(\"editor.color.hex\")\n            Button(\"Apply\",action:applyHex).buttonStyle(.bordered)\n            Button { UIPasteboard.general.string = String(format:\"#%06X\",ToolPreset.bytes(of:color)>>8) } label: {\n                Image(systemName:\"doc.on.doc\")\n            }.buttonStyle(.borderless).accessibilityLabel(\"Copy hex code\")\n        }\n        if invalidHex { Text(\"Enter six hexadecimal digits.\").font(.caption).foregroundStyle(.red) }\n        }\n        .padding(Space.x4)\n        .frame(width:304+Space.x4*2)\n    }\n\n    private func sliderChanged() {\n        let color = Self.color(hue:hue,shade:shade)\n        exactColour = nil\n        invalidHex = false\n        hexText = String(format:\"#%06X\",ToolPreset.bytes(of:color)>>8)\n        mix(color)\n    }\n    private func applyHex() {\n        let raw = hexText.trimmingCharacters(in:.whitespacesAndNewlines)\n        let digits = raw.hasPrefix(\"#\") ? String(raw.dropFirst()) : raw\n        guard digits.count == 6,digits.allSatisfy({ \"0123456789ABCDEFabcdef\".contains($0) }),\n              let rgb = UInt32(digits,radix:16) else { invalidHex = true; return }\n        let colour = ToolPreset.uiColor((rgb<<8)|0xFF)\n        var h:CGFloat = 0,s:CGFloat = 0,b:CGFloat = 0,a:CGFloat = 0\n        colour.getHue(&h,saturation:&s,brightness:&b,alpha:&a)\n        hue = h; shade = b < 0.99 ? 0.5+(1-b)/2 : s/2\n        exactColour = colour\n        invalidHex = false\n        hexText = String(format:\"#%06X\",rgb)\n        mix(colour)\n    }\n}"]])


# Corrective pass: bounded additive fountain geometry, retained preview reuse,
# explicit lasso modes, transient laser chunks and parked tabs.
edit("OwlLuna/Canvas/InkVectors.swift", [["        guard !samples.isEmpty else { return path }\n        let k: CGFloat = 0.5522847498307936","        guard !samples.isEmpty else { return path }\n        // Keep the additive winding sweep; only discard samples whose center\n        // and nib radius both agree with the interpolated segment. The fixed\n        // window bounds the simplifier's work even on very long strokes.\n        samples = compactFountainSamples(samples)\n        let k: CGFloat = 0.5522847498307936"],["    static func smoothFountainOutline(_ input: [Sample]) -> CGPath {","    static func compactFountainSamples(_ input: [Sample]) -> [Sample] {\n        guard input.count > 2 else { return input }\n        let epsilon: CGFloat = 0.012\n        let window = 24\n        var result: [Sample] = [input[0]]\n        var start = 0\n        while start < input.count - 1 {\n            let a = input[start]\n            var best = start + 1\n            let limit = min(input.count - 1, start + window)\n            if best < limit {\n                for end in (best + 1)...limit {\n                    let b = input[end]\n                    let dx = b.location.x-a.location.x, dy = b.location.y-a.location.y\n                    let squared = dx*dx+dy*dy\n                    if squared < 0.00000001 { break }\n                    var previous: CGFloat = 0\n                    var valid = true\n                    for k in (start+1)..<end {\n                        let p = input[k]\n                        let x = p.location.x-a.location.x, y = p.location.y-a.location.y\n                        let t = (x*dx+y*dy)/squared\n                        // A reversal is never collapsed, including a retrace.\n                        if t < previous || t > 1 { valid = false; break }\n                        let centerError = hypot(x-t*dx,y-t*dy)\n                        let radiusError = abs(p.radius-(a.radius+t*(b.radius-a.radius)))\n                        if centerError+radiusError > epsilon { valid = false; break }\n                        previous = t\n                    }\n                    if !valid { break }\n                    best = end\n                }\n            }\n            result.append(input[best])\n            start = best\n        }\n        return result\n    }\n\n    static func smoothFountainOutline(_ input: [Sample]) -> CGPath {"]])
edit("OwlLuna/Canvas/PageStackViews.swift", [["        retainedInk.append(RetainedInk(stroke: stroke, revision: inkRevision + 1, layer: overlay))\n        customPreview = nil","        retainedInk.append(RetainedInk(stroke: stroke, revision: inkRevision + 1, layer: overlay))\n        positionVector(stroke, on: overlay)\n        customPreview = nil"],["    private func positionCustomPreview() {\n        for retained in retainedInk { positionVector(retained.stroke, on: retained.layer) }\n        guard let stroke","    private func positionRetainedPreviews() {\n        for retained in retainedInk { positionVector(retained.stroke, on: retained.layer) }\n    }\n\n    private func positionCustomPreview() {\n        guard let stroke"],["                positionPreview()\n                positionCustomPreview()\n            }\n        }\n        if !lastRect.isNull, lastDensity","                positionPreview()\n                positionRetainedPreviews()\n                positionCustomPreview()\n            }\n        }\n        if !lastRect.isNull, lastDensity"],["                entry.layer.removeFromSuperlayer()\n                return true\n            }\n            positionPreview()\n            positionCustomPreview()","                entry.layer.removeFromSuperlayer()\n                return true\n            }\n            positionPreview()\n            positionRetainedPreviews()\n            positionCustomPreview()"]])
edit("OwlLuna/Editor/EditorWindow.swift", [["        if tabs.count < 2 {\n            tabs = []\n            selected = nil\n            places = [:]\n        }\n        placeOfShown = nil","        // Returning to the library parks every tab, including a lone tab.\n        if tabs.isEmpty { selected = nil; places = [:] }\n        placeOfShown = nil"],["guard tabs.isEmpty, notebooks.count > 1 else { return }","guard tabs.isEmpty, !notebooks.isEmpty else { return }"]])
edit("OwlLuna/Editor/EditorPanes.swift", [["            window.closing = window.tabs.count > 1 ? .tab : .library\n            NotificationCenter.default.post(name: .owlLunaCloseEditor, object: id)","            window.closing = window.tabs.count > 1 ? .tab : .library\n            if window.tabs.count == 1 { window.removeTab(id) }\n            NotificationCenter.default.post(name: .owlLunaCloseEditor, object: id)"]])
edit("OwlLuna/Library/LibraryRootView.swift", [["tabs: window.tabs.count > 1 ? window.tabs.map(\\.id) : []","tabs: window.tabs.map(\\.id)"]])
edit("OwlLuna/Editor/PenOptions.swift", [["            WidthBar(travel: Binding(get: { pen.widthTravel }, set: { travel in\n                toolbox.changePen(id) { $0.width = ToolPreset.width(at: travel, of: ink) }\n            }), ink: solid, paper: paper, night: night, value: width, identifier: \"editor.tools.pen.width\")\n",""]])
edit("OwlLuna/Editor/EditorSession.swift", [["    var lassoScreenshotMode = false","    var lassoScreenshotMode = false\n    var rectangularLasso = false"]])
edit("OwlLuna/Canvas/InkLasso.swift", [["    private var path: [CGPoint] = []","    private var path: [CGPoint] = []\n    var rectangularLasso = false"],["        path.append(point)\n        redraw()\n    }\n\n    /// The outline drawn","        if rectangularLasso, let first = path.first {\n            path = [first, CGPoint(x: point.x, y: first.y), point, CGPoint(x: first.x, y: point.y)]\n        } else {\n            path.append(point)\n        }\n        redraw()\n    }\n\n    /// The outline drawn"],["        if let last = path.last, hypot(point.x - last.x, point.y - last.y) * scale < 2 { return }","        if !rectangularLasso, let last = path.last, hypot(point.x - last.x, point.y - last.y) * scale < 2 { return }"],["            lasso.path = path.isEmpty ? nil : line.cgPath","            if rectangularLasso, path.count >= 4 { line.close() }\n            lasso.path = path.isEmpty ? nil : line.cgPath"]])
edit("OwlLuna/Canvas/PageStack.swift", [["        if !holdsInk, inkHandle(under: touch) != nil { return false }\n        if recognizer === lassoPan","        if session.lassoScreenshotMode { return recognizer === lassoPan && (touch.type == .pencil || fingersDraw) }\n        if !holdsInk, inkHandle(under: touch) != nil { return false }\n        if recognizer === lassoPan"],["            if lassoMoveOrigin == nil, isOnInkSelection(start) {","            if !session.lassoScreenshotMode, lassoMoveOrigin == nil, isOnInkSelection(start) {"],["                overlay.begin(at: start)\n                overlay.add(point)","                overlay.rectangularLasso = session.rectangularLasso\n                overlay.begin(at: start)\n                overlay.add(point)"],["                catchInk(inside: InkLasso.outline(from: overlay.end()))","                overlay.add(point)\n                catchInk(inside: overlay.end())"]])
edit("OwlLuna/Editor/EditorView.swift", [["            if count > 0 {\n                arrangeButton(\"Screenshot\", \"camera.viewfinder\") { session.canvas?.copyLassoScreenshot() }\n                    .accessibilityIdentifier(\"editor.ink.bar.screenshot\")\n            } else {\n                arrangeButton(session.lassoScreenshotMode ? \"Screenshot On\" : \"Screenshot\", \"camera.viewfinder\") {\n                    session.lassoScreenshotMode.toggle()\n                }\n                .accessibilityAddTraits(session.lassoScreenshotMode ? .isSelected : [])\n                .accessibilityIdentifier(\"editor.ink.bar.screenshotMode\")\n            }","            arrangeButton(\"Freehand Lasso\", \"lasso\") { session.rectangularLasso = false }\n                .accessibilityAddTraits(!session.rectangularLasso ? .isSelected : [])\n            arrangeButton(\"Rectangular Lasso\", \"rectangle.dashed\") { session.rectangularLasso = true }\n                .accessibilityAddTraits(session.rectangularLasso ? .isSelected : [])\n            arrangeButton(session.lassoScreenshotMode ? \"Screenshot On\" : \"Capture Region\", \"camera.viewfinder\") {\n                session.lassoScreenshotMode.toggle()\n            }\n            .accessibilityAddTraits(session.lassoScreenshotMode ? .isSelected : [])\n            .accessibilityIdentifier(\"editor.ink.bar.screenshotMode\")\n            if count > 0 {\n                arrangeButton(\"Copy Selected Region\", \"doc.on.doc\") { session.canvas?.copyLassoScreenshot() }\n                    .accessibilityIdentifier(\"editor.ink.bar.screenshot\")\n            }"]])
p = root / "OwlLuna/Canvas/LaserPointer.swift"
s = p.read_text()
start = s.index("/// Temporary line-only laser.")
p.write_text(s[:start] + "/// Temporary line-only laser. Only the current bounded chunk is rebuilt.\nfinal class LaserTrailView: UIView {\n    var color = LaserColor.red.uiColor\n    var weight: CGFloat = 1\n    var projection = CGRect.zero {\n        didSet { if projection != oldValue, !strokes.isEmpty { rebuildAll() } }\n    }\n    private struct Stroke {\n        var points: [CGPoint]\n        let width: CGFloat\n        var rims: [CAShapeLayer] = []\n        var cores: [CAShapeLayer] = []\n    }\n    private var strokes: [Stroke] = []\n    private var tracking = false\n    private var releaseTime: CFTimeInterval?\n    private var link: CADisplayLink?\n    private let outer = CALayer()\n    private let inner = CALayer()\n    private static let hold: CFTimeInterval = 0.5\n    private static let fade: CFTimeInterval = 0.8\n    private static let chunk = 48\n\n    override init(frame: CGRect) {\n        super.init(frame: frame)\n        isOpaque = false\n        backgroundColor = .clear\n        isUserInteractionEnabled = false\n        isAccessibilityElement = false\n        isHidden = true\n        clipsToBounds = true\n        layer.addSublayer(outer)\n        layer.addSublayer(inner)\n    }\n    required init?(coder: NSCoder) { fatalError() }\n    var isTracking: Bool { tracking }\n\n    func begin(at point: CGPoint, width: CGFloat) {\n        let now = CACurrentMediaTime()\n        if let released = releaseTime, now-released >= Self.hold+Self.fade { clear() }\n        releaseTime = nil\n        link?.invalidate()\n        link = nil\n        tracking = true\n        strokes.append(Stroke(points:[point],width:max(width,0.000001)))\n        isHidden = false\n        CATransaction.withoutActions { layer.opacity = 1 }\n    }\n\n    func move(to point: CGPoint) {\n        guard tracking, let index = strokes.indices.last else { return }\n        if let p = strokes[index].points.last,\n           hypot((p.x-point.x)*projection.width,(p.y-point.y)*projection.height) < 0.35 { return }\n        strokes[index].points.append(point)\n        let last = (strokes[index].points.count-2)/Self.chunk\n        CATransaction.withoutActions {\n            if last > 0 && (strokes[index].points.count-2)%Self.chunk == 0 {\n                update(index, chunk:last-1)\n            }\n            update(index, chunk:last)\n        }\n    }\n\n    func end() {\n        guard tracking else { return }\n        tracking = false\n        releaseTime = CACurrentMediaTime()\n        guard link == nil else { return }\n        let next = CADisplayLink(target:self,selector:#selector(tick))\n        next.preferredFramesPerSecond = 60\n        next.add(to:.main,forMode:.common)\n        link = next\n    }\n\n    func clear() {\n        tracking = false\n        releaseTime = nil\n        strokes.removeAll(keepingCapacity:true)\n        link?.invalidate()\n        link = nil\n        CATransaction.withoutActions {\n            outer.sublayers?.forEach { $0.removeFromSuperlayer() }\n            inner.sublayers?.forEach { $0.removeFromSuperlayer() }\n            layer.opacity = 1\n        }\n        isHidden = true\n    }\n\n    override func willMove(toWindow newWindow: UIWindow?) {\n        super.willMove(toWindow:newWindow)\n        if newWindow == nil { clear() }\n    }\n\n    override func layoutSubviews() {\n        super.layoutSubviews()\n        CATransaction.withoutActions { outer.frame = bounds; inner.frame = bounds }\n    }\n\n    @objc private func tick() {\n        guard let released = releaseTime, !tracking else { return }\n        let elapsed = CACurrentMediaTime()-released\n        if elapsed >= Self.hold+Self.fade { clear(); return }\n        let strength = max(0,min(1,1-(elapsed-Self.hold)/Self.fade))\n        CATransaction.withoutActions { layer.opacity = Float(strength) }\n    }\n\n    private func rebuildAll() {\n        CATransaction.withoutActions {\n            for i in strokes.indices where strokes[i].points.count > 1 {\n                for chunk in 0...((strokes[i].points.count-2)/Self.chunk) {\n                    update(i,chunk:chunk)\n                }\n            }\n        }\n    }\n\n    private func makeLayer(_ parent: CALayer, color: UIColor) -> CAShapeLayer {\n        let line = CAShapeLayer()\n        line.fillColor = nil\n        line.strokeColor = color.cgColor\n        line.lineCap = .round\n        line.lineJoin = .round\n        parent.addSublayer(line)\n        return line\n    }\n\n    private func update(_ i: Int, chunk: Int) {\n        guard projection.width > 0, projection.height > 0 else { return }\n        let count = strokes[i].points.count\n        let first = chunk*Self.chunk\n        let end = min(first+Self.chunk,count-1)\n        guard first < end else { return }\n        while strokes[i].rims.count <= chunk {\n            let rim = makeLayer(outer,color:UIColor(red:1,green:0.08,blue:0.13,alpha:1))\n            let core = makeLayer(inner,color:UIColor(red:1,green:0.65,blue:0.65,alpha:1))\n            strokes[i].rims.append(rim)\n            strokes[i].cores.append(core)\n        }\n        func point(_ j: Int) -> CGPoint {\n            let p = strokes[i].points[j]\n            return CGPoint(x:projection.minX+p.x*projection.width,y:projection.minY+p.y*projection.height)\n        }\n        func midpoint(_ a: CGPoint,_ b: CGPoint) -> CGPoint {\n            CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)\n        }\n        let path = CGMutablePath()\n        path.move(to:first == 0 ? point(0) : midpoint(point(first-1),point(first)))\n        for j in first..<end {\n            let a = point(j), b = midpoint(a,point(j+1))\n            if j == 0 { path.addLine(to:b) }\n            else { path.addQuadCurve(to:b,control:a) }\n        }\n        if end == count-1 { path.addLine(to:point(end)) }\n        let width = max(0.5,strokes[i].width*projection.width)\n        let rim = strokes[i].rims[chunk], core = strokes[i].cores[chunk]\n        rim.lineWidth = width; core.lineWidth = width*0.42\n        rim.path = path; core.path = path\n    }\n}\n")


# Follow-up: append-safe viewport handoffs, real item overlays and explicit close semantics.
edit("OwlLuna/Editor/EditorPanes.swift", [["            window.closing = window.tabs.count > 1 ? .tab : .library\n            if window.tabs.count == 1 { window.removeTab(id) }","            window.closing = .tab"],["        guard window.closing == .library else { return true }","        guard window.closing == .library || window.tabs.count == 1 else { return true }"],["        if closing == .tab, window.tabs.count > 1 { return window.removeTab(id) }","        if closing == .tab {\n            if window.tabs.count > 1 { return window.removeTab(id) }\n            window.removeTab(id)\n        }"]])
edit("OwlLuna/Editor/ToolTray.swift", [["let inHand = toolbox.choice == .lasso\n        return Button { take(.lasso, named: String(localized: \"Lasso\")) }","let inHand = toolbox.choice == .lasso && !session.lassoScreenshotMode\n        return Button { session.lassoScreenshotMode = false; take(.lasso, named: String(localized: \"Lasso\")) }"],["                    ForEach(visibleKeys,id:\\.self) { key in contextualTool(key) }","                    ForEach(visibleKeys,id:\\.self) { key in contextualTool(key) }\n                    Button {\n                        session.lassoScreenshotMode = true\n                        take(.lasso, named: String(localized: \"Capture Region\"))\n                    } label: { Label(\"Capture Region\",systemImage:\"camera.viewfinder\") }\n                        .buttonStyle(TrayIconStyle(isOn:toolbox.choice == .lasso && session.lassoScreenshotMode))\n                        .accessibilityIdentifier(\"editor.tools.captureRegion\")"]])
edit("OwlLuna/Canvas/PageStackViews.swift", [["        isAccessibilityElement = false\n        clipsToBounds = true\n        isOpaque = true\n        layer.contentsGravity = .resize","        isAccessibilityElement = false\n        // The retained bitmap covers its own rectangle, not necessarily the\n        // current viewport. Live vector ink may extend beyond that rectangle.\n        // The enclosing PageSlotView still clips to the document page.\n        clipsToBounds = false\n        isOpaque = true\n        layer.contentsGravity = .resize"],["    private var renderedRevision = -1\n    private var lastRect","    private var renderedRevision = -1\n    private var minimumSafeRevision = 0\n    private var lastRect"],["    func updateInk(_ drawing: PKDrawing, page: NotebookPage) {\n        let oldPage = pageID\n        self.page = page\n        pageID = page.id\n        ink = drawing\n        inkRevision &+= 1","    func updateInk(_ drawing: PKDrawing, page: NotebookPage, appendOnly: Bool = false) {\n        let oldPage = pageID\n        let safeAppend = appendOnly && oldPage == page.id && !pageContentChanged(page) &&\n            drawing.strokes.count == ink.strokes.count + 1 &&\n            retainedInk.last?.revision == inkRevision + 1 &&\n            retainedInk.last?.stroke.path.creationDate == drawing.strokes.last?.path.creationDate\n        self.page = page\n        pageID = page.id\n        ink = drawing\n        inkRevision &+= 1\n        if !safeAppend { minimumSafeRevision = inkRevision }"],["        guard r.revision == inkRevision, r.markerEpoch == markerEpoch else {","        guard r.revision >= minimumSafeRevision, r.revision <= inkRevision,\n              r.markerEpoch == markerEpoch else {"],["    func place(viewport: CGRect, bakedScale: CGFloat, outerScale: CGFloat, deviceScale: CGFloat,\n               assets: URL, night: Bool) {","    func place(viewport: CGRect, bakedScale: CGFloat, outerScale: CGFloat, deviceScale: CGFloat,\n               assets: URL, night: Bool, immediate: Bool = false) {"],["        if marker == nil, let last = lastRequest, last.pageRect == pageRect,","        if !immediate, marker == nil, let last = lastRequest, last.pageRect == pageRect,"],["        if layer.contents == nil {\n            pendingFrame = nil","        if immediate || layer.contents == nil {\n            pendingFrame = nil"],["        for view in itemViews.values { view.layout(scale: scale) }","        for view in itemViews.values where view.superview === self { view.layout(scale: scale) }"],["func syncItems(assets: URL, scale: CGFloat, links: LinkTitles, lifted: Set<UUID>, onActivate:","func syncItems(assets: URL, scale: CGFloat, links: LinkTitles, lifted: Set<UUID>, floating: Set<UUID> = [], onActivate:"],["        for item in items {\n            let view = itemViews[item.id] ?? PageItemView(item: item, assets: assets)","        for item in items {\n            if floating.contains(item.id) { continue }\n            let view = itemViews[item.id] ?? PageItemView(item: item, assets: assets)"]])
edit("OwlLuna/Canvas/PageStack.swift", [["private func refreshSharpSurface(in slot: PageSlotView, inkChanged: Bool = false) {","private func refreshSharpSurface(in slot: PageSlotView, inkChanged: Bool = false, appendOnly: Bool = false, immediate: Bool = false) {"],["        if inkChanged || surface.pageID != slot.page.id || surface.isHidden || surface.pageContentChanged(slot.page) {\n            surface.updateInk(canvas.ink, page: slot.page)\n        }","        var renderPage = slot.page\n        if holdsInk, let ids = caughtItems[slot.page.id] {\n            renderPage.items.removeAll { ids.contains($0.id) }\n        }\n        if inkChanged || surface.pageID != renderPage.id || surface.isHidden || surface.pageContentChanged(renderPage) {\n            surface.updateInk(canvas.ink, page: renderPage, appendOnly: appendOnly)\n        }"],["deviceScale: max(traitCollection.displayScale, 1), assets: document.package.assetsDirectory,\n                      night: slot.night)","deviceScale: max(traitCollection.displayScale, 1), assets: document.package.assetsDirectory,\n                      night: slot.night, immediate: immediate)"],["            mirrorInk(from: canvas, pageID: id)\n            refreshSharpSurface(in: slot, inkChanged: true)\n            slot.sharpSurface?.setCustomPreview(nil)","            mirrorInk(from: canvas, pageID: id)\n            refreshSharpSurface(in: slot, inkChanged: true, appendOnly: stroke.ink.inkType != .marker)\n            slot.sharpSurface?.setCustomPreview(nil)"],["        overlay.lift(images)\n    }\n\n    /// The picture of ink the lasso has lifted.","        overlay.lift(images)\n        var objects: [(view: PageItemView, center: CGPoint)] = []\n        for (id, ids) in caughtItems {\n            guard let slot = slots[id], let frame = frames[id] else { continue }\n            for item in slot.page.items where ids.contains(item.id) {\n                if let view = slot.itemViews[item.id] {\n                    objects.append((view, CGPoint(x:item.center.x+frame.minX,y:item.center.y+frame.minY)))\n                }\n            }\n        }\n        overlay.liftObjects(objects)\n        // The old opaque viewport cannot remain above a lifted selection.\n        // Replace it once with the base excluding selected ink and objects.\n        for id in Set(inkSelection.keys).union(caughtItems.keys) {\n            if let slot = slots[id] { refreshSharpSurface(in: slot, inkChanged: true, immediate: true) }\n        }\n    }\n\n    /// The picture of ink the lasso has lifted."],["    private func restoreLiftedInk() {\n        inkLasso?.drop()\n        for id in inkSelection.keys {\n            if let canvas = canvases[id], let ink = document.loadedInk(id) { show(ink, in: canvas) }\n        }\n    }","    private func restoreLiftedInk() {\n        inkLasso?.drop()\n        for id in Set(inkSelection.keys).union(caughtItems.keys) {\n            if let canvas = canvases[id], let ink = document.loadedInk(id) { show(ink, in: canvas) }\n            if let slot = slots[id] {\n                syncItems(in: slot)\n                refreshSharpSurface(in: slot, inkChanged: true, immediate: true)\n            }\n        }\n    }"],["        let objects = changeCaughtObjects(by: change, copying: copying, actionName: actionName)","        let originalPages = Set(inkSelection.keys).union(caughtItems.keys)\n        let objects = changeCaughtObjects(by: change, copying: copying, actionName: actionName)"],["        isMovingInk = false\n        inkLasso?.drop()\n        let moved = change.a == 1 && change.b == 0 && change.c == 0 && change.d == 1\n        if done || !objects.isEmpty {","        isMovingInk = false\n        inkLasso?.drop()\n        for id in originalPages.union(changed.drawings.keys).union(objects.keys) {\n            if let slot = slots[id] {\n                syncItems(in: slot)\n                refreshSharpSurface(in: slot, inkChanged: true, immediate: true)\n            }\n        }\n        if liveOutput { mirrored = nil; mirrorPresentation() }\n        let moved = change.a == 1 && change.b == 0 && change.c == 0 && change.d == 1\n        if done || !objects.isEmpty {"],["scale: bakedScale, links: linkTitles, lifted: session.liftedTapes) { [weak self, weak slot] itemID in","scale: bakedScale, links: linkTitles, lifted: session.liftedTapes,\n                       floating: holdsInk ? (caughtItems[slot.page.id] ?? []) : []) { [weak self, weak slot] itemID in"]])
edit("OwlLuna/Canvas/InkLasso.swift", [["    private var lifted: [(view: UIImageView, rect: CGRect)] = []","    private var lifted: [(view: UIImageView, rect: CGRect)] = []\n    private var liftedObjects: [(view: PageItemView, center: CGPoint)] = []"],["        for item in lifted { item.view.frame = item.rect.scaled(by: scale) }\n        floating.transform","        for item in lifted { item.view.frame = item.rect.scaled(by: scale) }\n        for item in liftedObjects {\n            if item.view.superview === floating {\n                item.view.layout(scale: scale)\n                item.view.center = onScreen(item.center)\n            }\n        }\n        floating.transform"],["    /// Shows the lifted ink and its box as a drag has changed them so far, in stack points.","    /// Reparent the actual item views, including playing media. No flattened\n    /// placeholder is used, and the same transform moves ink and objects.\n    func liftObjects(_ objects: [(view: PageItemView, center: CGPoint)]) {\n        liftedObjects = objects\n        for item in objects { floating.addSubview(item.view) }\n        redraw()\n    }\n\n    /// Shows the lifted ink and its box as a drag has changed them so far, in stack points."],["        lifted = []\n        change = .identity","        lifted = []\n        for item in liftedObjects where item.view.superview === floating {\n            item.view.removeFromSuperview()\n        }\n        liftedObjects = []\n        change = .identity"]])
edit("OwlLuna/Canvas/LaserPointer.swift", [["        line.lineJoin = .round\n        parent.addSublayer(line)","        line.lineJoin = .round\n        line.frame = bounds\n        parent.addSublayer(line)"],["        CATransaction.withoutActions { outer.frame = bounds; inner.frame = bounds }","        CATransaction.withoutActions {\n            outer.frame = bounds; inner.frame = bounds\n            for stroke in strokes {\n                for line in stroke.rims + stroke.cores { line.frame = bounds }\n            }\n        }"]])
# Exercise actual generated geometry, not a separate approximation.
if sys.platform == "darwin":
    import subprocess, tempfile
    source = (root / "OwlLuna/Canvas/InkVectors.swift").read_text()
    start = source.index("    static func compactFountainSamples(")
    end = source.index("    private static func drawLines(", start)
    with tempfile.TemporaryDirectory() as folder:
        test = Path(folder) / "FountainRegression.swift"
        test.write_text("import Foundation\nimport CoreGraphics\nstruct GeometryHarness {\n    struct Sample { var location: CGPoint; var radius: CGFloat; var azimuth: CGFloat }\n" + source[start:end] + "\n}\ntypealias G = GeometryHarness\nfunc s(_ x: CGFloat,_ y: CGFloat,_ r: CGFloat = 1) -> G.Sample {\n    G.Sample(location: CGPoint(x:x,y:y), radius:r, azimuth:0)\n}\nlet dense = (0...24000).map { s(CGFloat($0)*0.04, 0) }\nlet compact = G.compactFountainSamples(dense)\nprecondition(compact.count <= 1100, \"Dense line path complexity was not reduced\")\nprecondition(compact.first!.location == dense.first!.location && compact.last!.location == dense.last!.location)\nlet reversal = [s(0,0),s(5,0),s(10,0),s(5,0),s(0,0)]\nprecondition(G.compactFountainSamples(reversal).contains { $0.location.x == 10 })\nlet outline = G.smoothFountainOutline(reversal)\nfor x in 0...10 { precondition(outline.contains(CGPoint(x:CGFloat(x),y:0),using:.winding)) }\nlet cross = [s(0,0),s(10,10),s(0,10),s(10,0)]\nlet crossing = G.smoothFountainOutline(cross)\nprecondition(crossing.contains(CGPoint(x:5,y:5),using:.winding))\nlet pressure = [s(0,0),s(1,0,4),s(2,0)]\nprecondition(G.compactFountainSamples(pressure).count == 3)\nprecondition(G.smoothFountainOutline(pressure).contains(CGPoint(x:1,y:3),using:.winding))\nprint(\"Fountain regression tests passed: dense samples \\\\(dense.count), retained samples \\\\(compact.count), reversal, crossing, pressure.\")\n")
        subprocess.run(["swift", str(test)], check=True)

# Device feedback round 2: retained full-page coverage and live item transforms.
edit("OwlLuna/Canvas/PageStack.swift", [["        slot.itemViews[item.id]?.layout(scale: bakedScale)\n        selectionView?.show(item)\n        guard final else { return }","        slot.itemViews[item.id]?.layout(scale: bakedScale)\n        selectionView?.show(item)\n        if liveOutput { ExternalDisplay.shared.previewItem(item, pageID: slot.page.id, by: self) }\n        guard final else { return }"],["        var renderPage = slot.page\n        if holdsInk, let ids = caughtItems[slot.page.id] {","        var renderPage = slot.page\n        if let selected = session.selection, selected.pageID == slot.page.id,\n           let moving = slot.itemViews[selected.itemID], moving.superview === slot {\n            renderPage.items.removeAll { $0.id == selected.itemID }\n            slot.bringSubviewToFront(moving)\n            if let selectionView, selectionView.superview === slot { slot.bringSubviewToFront(selectionView) }\n        }\n        if holdsInk, let ids = caughtItems[slot.page.id] {"],["        surface.setMarkerToolActive(toolbox.pen?.inkType == .marker)","        surface.prefersHDMI = liveOutput\n        surface.setMarkerToolActive(toolbox.pen?.inkType == .marker)"],["        if session.selection != selection { session.selection = selection }\n        showSelection()","        let previous = session.selection\n        if previous != selection { session.selection = selection }\n        showSelection()\n        if previous != selection {\n            for id in Set([previous?.pageID, selection?.pageID].compactMap { $0 }) {\n                if let slot = slots[id] { refreshSharpSurface(in: slot, inkChanged: true, immediate: true) }\n            }\n            if liveOutput, let selection, let slot = slots[selection.pageID], let item = item(selection) {\n                ExternalDisplay.shared.previewItem(item, pageID: slot.page.id, by: self)\n            } else if liveOutput { ExternalDisplay.shared.endItemPreview(by: self) }\n        }"],["        guard gesture.state == .began, !isLocked, !document.isReadOnly, !isOnSelection(gesture), !isOnCaughtInk(gesture), cropView == nil else { return }","        guard toolbox.choice != .laser, gesture.state == .began, !isLocked, !document.isReadOnly, !isOnSelection(gesture), !isOnCaughtInk(gesture), cropView == nil else { return }"],["        guard !isOnSelection(gesture), !isFinding, cropView == nil else { return }","        guard toolbox.choice != .laser, !isOnSelection(gesture), !isFinding, cropView == nil else { return }"],["        let original: PKDrawing\n        let radius: CGFloat","        let original: PKDrawing\n        let strokes: [PKStroke]\n        let bounds: [CGRect]\n        let radius: CGFloat"],["original: canvas.ink, radius: diameter/2, onlyMarkers: toolbox.eraser.highlighterOnly)","original: canvas.ink, strokes: canvas.ink.strokes,\n                                   bounds: canvas.ink.strokes.map { $0.renderBounds }, radius: diameter/2, onlyMarkers: toolbox.eraser.highlighterOnly)"],["for (index, stroke) in gesture.original.strokes.enumerated() where !gesture.removed.contains(index) &&\n                (!gesture.onlyMarkers || stroke.ink.inkType == .marker) && stroke.renderBounds.intersects(box)","for (index, stroke) in gesture.strokes.enumerated() where !gesture.removed.contains(index) &&\n                (!gesture.onlyMarkers || stroke.ink.inkType == .marker) && gesture.bounds[index].intersects(box)"],["gesture.original.strokes.enumerated().compactMap","gesture.strokes.enumerated().compactMap"],["        let toHeight = atWidth && !wasHeight\n        if toHeight {\n            minimumZoom = min(minimumZoom, height)\n            pendingPage = nil\n            bake(zoom: height)\n            scrollView.contentOffset = clamped(CGPoint(x: frame.midX * bakedScale - area.midX, y: frame.midY * bakedScale - area.midY))\n            if currentPage != index { pendingPage = index }\n            updateWindow(force: true)\n            session.pageDidChange(index)\n        } else {\n            fit(.width)\n        }\n        lastDoubleTapFit = (pages[index].id, toHeight, zoom)","        let toHeight = atWidth && !wasHeight\n        let target = toHeight ? height : width\n        minimumZoom = min(minimumZoom, target)\n        let relative = target * fitScale / bakedScale\n        scrollView.minimumZoomScale = min(scrollView.minimumZoomScale, relative)\n        let targetSize = CGSize(width: scrollView.bounds.width / relative, height: scrollView.bounds.height / relative)\n        let centerY: CGFloat = toHeight ? frame.midY : (scrollView.contentOffset.y + area.midY) / effectiveScale\n        let center = CGPoint(x: frame.midX * bakedScale, y: centerY * bakedScale)\n        let targetRect = CGRect(x: center.x - targetSize.width/2, y: center.y - targetSize.height/2, width: targetSize.width, height: targetSize.height)\n        pendingPage = index\n        lastDoubleTapFit = (pages[index].id, toHeight, target)\n        scrollView.zoom(to: targetRect, animated: true)"]])
edit("OwlLuna/Canvas/PageStackViews.swift", [["    private var lastRequest: SharpFrameRequest?","    private var lastRequest: SharpFrameRequest?\n    var prefersHDMI = false\n    private let coveragePixels = CALayer()\n    private let sharpPixels = CALayer()\n    private var coveragePage: UUID?\n    private var coverageRevision = -1\n    private var coverageNight = false\n    private var coverageEven = false"],["        layer.addSublayer(previewLayer)\n        customLayer.fillRule","        layer.addSublayer(coveragePixels)\n        layer.addSublayer(sharpPixels)\n        layer.addSublayer(previewLayer)\n        customLayer.fillRule"],["    private nonisolated static func render(_ r: SharpFrameRequest) -> RenderedFrame? {","    private nonisolated static func renderCoverage(_ r: SharpFrameRequest) -> CGImage? {\n        guard !r.page.isBoard, r.page.size.width > 0, r.page.size.height > 0 else { return nil }\n        var full = r\n        full.pageRect = CGRect(origin: .zero, size: r.page.size)\n        full.density = min(r.density, 2048 / max(r.page.size.width, r.page.size.height))\n        full.markerLayers = nil\n        full.hasDraftMarker = false\n        return render(full)?.image\n    }\n\n    private func placeCoverage() {\n        guard let page else { return }\n        sharpPixels.frame = bounds\n        coveragePixels.frame = CGRect(x: -lastRect.minX*scale, y: -lastRect.minY*scale,\n                                      width: page.size.width*scale, height: page.size.height*scale)\n    }\n\n    private func needsCoverage(_ r: SharpFrameRequest) -> Bool {\n        !r.page.isBoard && (coveragePage != r.page.id || coverageRevision != r.revision || coverageNight != r.night || coverageEven != r.even)\n    }\n\n    private func acceptCoverage(_ image: CGImage?, _ r: SharpFrameRequest) {\n        guard let image, pageID == r.page.id, renderedRevision == r.revision else { return }\n        coveragePage = r.page.id; coverageRevision = r.revision; coverageNight = r.night; coverageEven = r.even\n        CATransaction.withoutActions { coveragePixels.contents = image; placeCoverage() }\n    }\n\n    private nonisolated static func render(_ r: SharpFrameRequest) -> RenderedFrame? {"],["            if let image = Self.render(work) { accept(image, request: work) }\n            return","            if let image = Self.render(work) {\n                let whole = CGRect(origin: .zero, size: work.page.size)\n                let coverage = needsCoverage(work) ? (work.pageRect == whole ? image.image : Self.renderCoverage(work)) : nil\n                accept(image, request: work)\n                acceptCoverage(coverage, work)\n            }\n            return"],["        let request = r\n        Task { [weak self] in\n            let result = await Task.detached(priority: .userInitiated) { Self.render(request) }.value","        let request = r\n        let wantsCoverage = needsCoverage(request)\n        let priority: TaskPriority = prefersHDMI ? .utility : .userInitiated\n        Task { [weak self] in\n            let (result, coverage) = await Task.detached(priority: priority) {\n                let result = Self.render(request)\n                let whole = CGRect(origin: .zero, size: request.page.size)\n                let coverage = wantsCoverage ? (request.pageRect == whole ? result?.image : Self.renderCoverage(request)) : nil\n                return (result, coverage)\n            }.value"],["            if let result { accept(result, request: request) }\n            startRender()","            if let result { accept(result, request: request); acceptCoverage(coverage, request) }\n            startRender()"],["        let oldPage = pageID\n        let safeAppend","        let oldPage = pageID\n        if oldPage != page.id { coveragePixels.contents = nil; sharpPixels.contents = nil; coveragePage = nil }\n        let safeAppend"],["                positionPreview()\n                positionRetainedPreviews()\n                positionCustomPreview()","                placeCoverage()\n                positionPreview()\n                positionRetainedPreviews()\n                positionCustomPreview()"],["            layer.contents = result.image","            sharpPixels.contents = result.image\n            placeCoverage()"],["var hasRenderableFrame: Bool { layer.contents != nil }","var hasRenderableFrame: Bool { sharpPixels.contents != nil }"],["        if immediate || layer.contents == nil {","        if immediate || sharpPixels.contents == nil {"]])
edit("OwlLuna/Editor/ExternalDisplay.swift", [["    func previewStroke(_ stroke: PKStroke, by presenter: AnyObject) {","    func previewItem(_ item: PageItem, pageID: UUID, by presenter: AnyObject) {\n        guard presenter === self.presenter else { return }\n        stage?.previewItem(item, pageID: pageID)\n    }\n    func endItemPreview(by presenter: AnyObject) {\n        guard presenter === self.presenter else { return }\n        stage?.endItemPreview()\n    }\n    func previewStroke(_ stroke: PKStroke, by presenter: AnyObject) {"],["    private var draftStroke: PKStroke?","    private var draftStroke: PKStroke?\n    private var sourceContent: LivePageSurface.Content?\n    private var previewObject: PageItemView?\n    private var previewPage: UUID?\n    private var waitingForObjectBase = false\n    private var retiringObject = false"],["            guard let self, self.draftStroke == nil else { return }\n            CATransaction.withoutActions { self.vectorWet.path = nil }","            guard let self else { return }\n            if self.retiringObject {\n                self.previewObject?.removeFromSuperview(); self.previewObject = nil; self.retiringObject = false\n            } else if self.waitingForObjectBase {\n                self.waitingForObjectBase = false; self.previewObject?.isHidden = false\n            }\n            if self.draftStroke == nil { CATransaction.withoutActions { self.vectorWet.path = nil } }"],["        liveView.content = .init(page: page, ink: ink, assets: assets, links: links, lifted: lifted)","        if previewPage != nil, previewPage != page.id {\n            previewObject?.removeFromSuperview(); previewObject = nil; previewPage = nil\n            waitingForObjectBase = false; retiringObject = false\n        }\n        sourceContent = .init(page: page, ink: ink, assets: assets, links: links, lifted: lifted)\n        applyObjectBase()"],["    @objc private func presentFrame(_ link: CADisplayLink) {","    private func applyObjectBase() {\n        guard let source = sourceContent else { return }\n        var page = source.page\n        if !retiringObject, previewPage == page.id, let item = previewObject?.item { page.items.removeAll { $0.id == item.id } }\n        liveView.content = .init(page: page, ink: source.ink, assets: source.assets, links: source.links, lifted: source.lifted)\n    }\n\n    func previewItem(_ item: PageItem, pageID: UUID) {\n        guard live, let source = sourceContent, source.page.id == pageID else { return }\n        if previewObject?.item.id != item.id || retiringObject {\n            previewObject?.removeFromSuperview()\n            let object = PageItemView(item: item, assets: source.assets)\n            liveView.addSubview(object)\n            previewObject = object; previewPage = pageID; retiringObject = false; waitingForObjectBase = true\n            object.isHidden = true\n            applyObjectBase()\n            _ = liveView.presentIfDirty()\n        }\n        previewObject?.update(item, onDark: source.page.isDark(night: false), links: source.links ?? LinkTitles(), lifted: source.lifted.contains(item.id))\n        previewObject?.isUserInteractionEnabled = false\n        positionObjectPreview()\n        telemetry?.objectTransform()\n    }\n\n    func endItemPreview() {\n        guard previewObject != nil else { return }\n        retiringObject = true; previewPage = nil; waitingForObjectBase = false\n        applyObjectBase()\n        _ = liveView.presentIfDirty()\n    }\n\n    private func positionObjectPreview() {\n        guard let object = previewObject, pageSize.width > 0 else { return }\n        let f = liveView.pageFrame\n        let factor = f.width / pageSize.width\n        guard factor > 0 else { return }\n        object.layout(scale: factor)\n        object.center = CGPoint(x: f.minX + object.item.center.x*factor, y: f.minY + object.item.center.y*factor)\n    }\n\n    @objc private func presentFrame(_ link: CADisplayLink) {"],["            liveView.viewport = viewport\n            telemetry?.geometry","            liveView.viewport = viewport\n            positionObjectPreview()\n            telemetry?.geometry"],["            link.preferredFramesPerSecond = 60","            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)"],["        let duration: Double\n        init(_ request: Request, image: CGImage, background: CGImage, duration: Double) {","        let duration: Double\n        let coverage: CGImage?\n        init(_ request: Request, image: CGImage, background: CGImage, duration: Double, coverage: CGImage? = nil) {"],["            self.duration = duration\n        }\n    }\n\n    private let pixelsLayer","            self.duration = duration\n            self.coverage = coverage\n        }\n    }\n\n    private let coverageLayer = CALayer()\n    private let pixelsLayer"],["                CATransaction.withoutActions { pixelsLayer.contents = nil }","                CATransaction.withoutActions { pixelsLayer.contents = nil; coverageLayer.contents = nil }"],["        layer.addSublayer(pixelsLayer)","        coverageLayer.contentsGravity = .resize\n        coverageLayer.magnificationFilter = .linear\n        layer.addSublayer(coverageLayer)\n        layer.addSublayer(pixelsLayer)"],["            pixelsLayer.frame = CGRect(x: page.minX","            coverageLayer.frame = page\n            pixelsLayer.frame = CGRect(x: page.minX"],["        let even = EvenHighlights.isOn\n        // No redraw","        let even = EvenHighlights.isOn\n        if lastFrame?.request.rect.contains(rect) != true { telemetry?.coverageUse(available: coverageLayer.contents != nil) }\n        // No redraw"],["            pixelsLayer.contents = frame.image\n            placePixels()","            pixelsLayer.contents = frame.image\n            if let coverage = frame.coverage { coverageLayer.contents = coverage }\n            placePixels()"],["    private nonisolated static func render(_ r: Request, cached: Frame?) -> Frame? {","    private nonisolated static func render(_ r: Request, cached: Frame?, includeCoverage: Bool = true) -> Frame? {"],["        return Frame(r, image: image, background: background, duration: ProcessInfo.processInfo.systemUptime-started)","        var coverage: CGImage?\n        if includeCoverage, !page.isBoard {\n            let whole = CGRect(origin: .zero, size: page.size)\n            if r.rect == whole { coverage = image }\n            else if let cached, cached.request.revision == r.revision, cached.request.epoch == r.epoch, cached.request.even == r.even, let retained = cached.coverage { coverage = retained }\n            else {\n                let density = min(r.density, 3072 / max(page.size.width, page.size.height))\n                let full = Request(id: r.id, epoch: r.epoch, revision: r.revision, content: r.content, marker: nil, rect: whole, density: density, even: r.even)\n                coverage = render(full, cached: nil, includeCoverage: false)?.image\n            }\n        }\n        return Frame(r, image: image, background: background, duration: ProcessInfo.processInfo.systemUptime-started, coverage: coverage)"],["        var coalesced = 0, discarded = 0, presented = 0","        var coalesced = 0, discarded = 0, presented = 0\n        var coverageUses = 0, uncoveredRequests = 0, objectTransforms = 0"],["    func coalescedRender() {","    func coverageUse(available: Bool) { if started != nil { window.coverageUses += 1; if !available { window.uncoveredRequests += 1 } } }\n    func objectTransform() { if started != nil { window.objectTransforms += 1 } }\n    func coalescedRender() {"],["String(window.coalesced), String(window.discarded), String(window.presented)","String(window.coalesced), String(window.discarded), String(window.presented),\n                String(window.coverageUses), String(window.uncoveredRequests), String(window.objectTransforms)"],["coalesced_render_requests,discarded_render_results,presented_render_results\"","coalesced_render_requests,discarded_render_results,presented_render_results,full_page_fallback_uses,uncovered_viewport_requests,object_transforms\""]])

# Bounded live fountain geometry: frozen prefix chunks and a mutable tail.
with (root / "OwlLuna/Canvas/InkVectors.swift").open("a") as f:
    f.write("\n@MainActor\nfinal class FountainPreviewChunks {\n    private static let stride = 64\n    private static let overlap = 4\n    private var layers: [CAShapeLayer] = []\n    private var count = 0\n    private var date: Date?\n    private var endpoint: CGPoint?\n    private var midpoint: CGPoint?\n    private var transform = CGAffineTransform.identity\n    private var pixels: CGFloat = 0\n    private var appearance = UIUserInterfaceStyle.light\n\n    func clear() {\n        for layer in layers { layer.removeFromSuperlayer() }\n        layers.removeAll(keepingCapacity: true)\n        count = 0\n        date = nil\n        endpoint = nil\n        midpoint = nil\n    }\n\n    // A completed chunk includes control points on both sides of its join.\n    // The overlap prevents gaps from independent interpolator endpoints.\n    // Only its successor's changing tail is reconstructed on subsequent input.\n    func update(_ stroke: PKStroke, parent: CAShapeLayer, transform: CGAffineTransform,\n                appearance: UIUserInterfaceStyle, pixels: CGFloat) {\n        let path = stroke.path\n        let n = path.count\n        guard n > 0 else { clear(); return }\n        let samePrefix = date == path.creationDate && count > 0 && n > count &&\n            endpoint == path[count-1].location && midpoint == path[count/2].location &&\n            self.transform == transform && self.pixels == pixels && self.appearance == appearance\n        let startChunk = samePrefix ? max(0, (count - Self.overlap - 1) / Self.stride) : 0\n        if !samePrefix { clear() }\n        let wanted = (n + Self.stride - 1) / Self.stride\n        let placement = InkVectors.placement(of: stroke, toPage: transform, appearance: appearance)\n        CATransaction.withoutActions {\n            parent.path = nil\n            parent.allowsGroupOpacity = true\n            parent.opacity = Float(placement.color.cgColor.alpha)\n            while layers.count > wanted { layers.removeLast().removeFromSuperlayer() }\n            while layers.count < wanted {\n                let layer = CAShapeLayer()\n                layer.fillRule = .nonZero\n                parent.addSublayer(layer)\n                layers.append(layer)\n            }\n            if startChunk < wanted {\n                for index in startChunk..<wanted {\n                    let first = max(0, index * Self.stride - Self.overlap)\n                    let last = min(n, (index + 1) * Self.stride + Self.overlap)\n                    let points = (first..<last).map { path[$0] }\n                    let piece = PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: points, creationDate: path.creationDate),\n                                         transform: stroke.transform, mask: nil, randomSeed: stroke.randomSeed)\n                    let p = InkVectors.placement(of: piece, toPage: transform, appearance: appearance)\n                    let outline = InkVectors.smoothFountainOutline(InkVectors.samples(of: piece, at: p, pixelScale: pixels))\n                    let layer = layers[index]\n                    layer.frame = parent.bounds\n                    layer.contentsScale = pixels\n                    layer.fillColor = placement.color.withAlphaComponent(1).cgColor\n                    layer.path = outline\n                }\n            }\n        }\n        count = n\n        date = path.creationDate\n        endpoint = path[n-1].location\n        midpoint = path[n/2].location\n        self.transform = transform\n        self.pixels = pixels\n        self.appearance = appearance\n    }\n}\n")
edit("OwlLuna/Canvas/PageStackViews.swift", [["    private let customLayer = CAShapeLayer()","    private let customLayer = CAShapeLayer()\n    private let previewChunks = FountainPreviewChunks()"],["            CATransaction.withoutActions { customLayer.path = nil }\n            return\n        }\n        positionVector(stroke, on: customLayer)","            previewChunks.clear()\n            CATransaction.withoutActions { customLayer.path = nil; customLayer.opacity = 1 }\n            return\n        }\n        positionVector(stroke, on: customLayer)"],["        let pixels = max(1, (lastRequest?.outerScale ?? 1) * (lastRequest?.deviceScale ?? 1))\n        let samples = InkVectors.samples(of: stroke, at: placement, pixelScale: pixels)","        let pixels = max(1, (lastRequest?.outerScale ?? 1) * (lastRequest?.deviceScale ?? 1))\n        if overlay === customLayer, stroke.randomSeed == 0x4F574C46 {\n            CATransaction.withoutActions { overlay.frame = bounds; overlay.contentsScale = pixels }\n            previewChunks.update(stroke, parent: overlay, transform: transform, appearance: customAppearance, pixels: pixels)\n            return\n        }\n        if overlay === customLayer { previewChunks.clear(); overlay.opacity = 1 }\n        let samples = InkVectors.samples(of: stroke, at: placement, pixelScale: pixels)"]])
edit("OwlLuna/Editor/ExternalDisplay.swift", [["    private let vectorWet = CAShapeLayer()","    private let vectorWet = CAShapeLayer()\n    private let wetChunks = FountainPreviewChunks()"],["        let p = InkVectors.placement(of: stroke, toPage: t, appearance: .light)\n        let path = CGMutablePath()","        let p = InkVectors.placement(of: stroke, toPage: t, appearance: .light)\n        if stroke.randomSeed == 0x4F574C46 {\n            CATransaction.withoutActions {\n                vectorWet.frame = view.bounds\n                if let mask = vectorWet.mask as? CAShapeLayer {\n                    mask.frame = vectorWet.bounds\n                    let clipped = f.intersection(liveView.frame)\n                    mask.path = CGPath(rect: clipped.isNull ? .zero : clipped, transform: nil)\n                }\n            }\n            let pixels = max(1, view.window?.windowScene?.screen.scale ?? 1)\n            wetChunks.update(stroke, parent: vectorWet, transform: t, appearance: .light, pixels: pixels)\n            return\n        }\n        wetChunks.clear(); vectorWet.opacity = 1\n        let path = CGMutablePath()"],["        telemetry?.preview(marker: stroke.ink.inkType == .marker)","        telemetry?.preview(marker: stroke.ink.inkType == .marker, points: stroke.path.count)"],["        var coverageUses = 0, uncoveredRequests = 0, objectTransforms = 0","        var coverageUses = 0, uncoveredRequests = 0, objectTransforms = 0, maxPreviewPoints = 0"],["    func preview(marker: Bool) {","    func preview(marker: Bool, points: Int) {"],["        if marker { window.markerSamples += 1 } else { window.penSamples += 1 }","        if marker { window.markerSamples += 1 } else { window.penSamples += 1 }\n        window.maxPreviewPoints = max(window.maxPreviewPoints, points)"],["String(window.coverageUses), String(window.uncoveredRequests), String(window.objectTransforms)","String(window.coverageUses), String(window.uncoveredRequests), String(window.objectTransforms), String(window.maxPreviewPoints)"],["full_page_fallback_uses,uncovered_viewport_requests,object_transforms\"","full_page_fallback_uses,uncovered_viewport_requests,object_transforms,max_preview_control_points\""]])
p = root / "OwlLuna/Editor/ExternalDisplay.swift"
s = p.read_text()
# Clearing a draft must also remove the retained chunk sublayers.
import re
s = s.replace("self.vectorWet.path = nil", "self.wetChunks.clear(); self.vectorWet.opacity = 1; self.vectorWet.path = nil")
s = re.sub(r"(?<!self\.)vectorWet\.path = nil", "wetChunks.clear(); vectorWet.opacity = 1; vectorWet.path = nil", s)
p.write_text(s)

# Prefer the external recording surface during contention; reduce repeated eraser work.
edit("OwlLuna/Canvas/PageStack.swift", [["    private var customStroke: FountainStrokeBuilder?","    private var customStroke: FountainStrokeBuilder?\n    private var lastLocalPreviewTime: CFTimeInterval = 0"],["            customStroke = FountainStrokeBuilder(preset: pen, began: touch.timestamp)","            lastLocalPreviewTime = 0\n            customStroke = FountainStrokeBuilder(preset: pen, began: touch.timestamp)"],["            slot.sharpSurface?.setCustomPreview(builder.stroke)\n            if liveOutput, let stroke = builder.stroke {\n                ExternalDisplay.shared.previewStroke(stroke, by: self)\n            }","            guard let stroke = builder.stroke else { return }\n            let recording = liveOutput && ExternalDisplay.shared.isShowing\n            if recording { ExternalDisplay.shared.previewStroke(stroke, by: self) }\n            let now = CACurrentMediaTime()\n            // Preserve all stored samples, but defer local heavy preview work when recording.\n            if recording && stroke.path.count >= 192 && now - lastLocalPreviewTime < 1.0/30.0 {\n                ExternalDisplay.shared.deferredLocalPreview(by: self)\n            } else {\n                lastLocalPreviewTime = now\n                slot.sharpSurface?.setCustomPreview(stroke)\n            }"],["        surface.prefersHDMI = liveOutput","        surface.prefersHDMI = liveOutput && ExternalDisplay.shared.isShowing"],["        slot.itemViews[item.id]?.layout(scale: bakedScale)\n        selectionView?.show(item)","        if let itemView = slot.itemViews[item.id] {\n            itemView.layout(scale: bakedScale)\n            if itemView.superview === slot { slot.bringSubviewToFront(itemView) }\n        }\n        if let selectionView, selectionView.superview === slot { slot.bringSubviewToFront(selectionView) }\n        selectionView?.show(item)"],["        let center = CGPoint(x: frame.midX * bakedScale, y: centerY * bakedScale)","        let center = CGPoint(x: frame.midX * bakedScale + (scrollView.bounds.width/2 - area.midX)/relative,\n                             y: centerY * bakedScale + (scrollView.bounds.height/2 - area.midY)/relative)"],["    private struct EraseGesture {","    private struct EraserGrid {\n        private struct Cell: Hashable { let x: Int; let y: Int }\n        private var cells: [Cell: [Int]] = [:]\n        private var broad: [Int] = []\n        private let count: Int\n        init(_ bounds: [CGRect]) {\n            count = bounds.count\n            for (index, box) in bounds.enumerated() {\n                guard let (xs, ys) = Self.cellRanges(box) else { broad.append(index); continue }\n                for x in xs { for y in ys { cells[Cell(x: x, y: y), default: []].append(index) } }\n            }\n        }\n        private static func cellRanges(_ box: CGRect) -> (ClosedRange<Int>, ClosedRange<Int>)? {\n            guard !box.isNull, !box.isInfinite, !box.isEmpty,\n                  [box.minX,box.maxX,box.minY,box.maxY].allSatisfy({ $0.isFinite && abs($0) < 1e7 }) else { return nil }\n            let x0 = Int(floor(box.minX/64)), x1 = Int(floor(box.maxX/64))\n            let y0 = Int(floor(box.minY/64)), y1 = Int(floor(box.maxY/64))\n            guard (x1-x0+1)*(y1-y0+1) <= 256 else { return nil }\n            return (x0...x1, y0...y1)\n        }\n        func candidates(_ box: CGRect) -> Set<Int> {\n            guard let (xs, ys) = Self.cellRanges(box) else { return Set(0..<count) }\n            var result = Set(broad)\n            for x in xs { for y in ys { if let bucket = cells[Cell(x: x, y: y)] { result.formUnion(bucket) } } }\n            return result\n        }\n    }\n    private struct EraseGesture {"],["        let bounds: [CGRect]\n        let radius: CGFloat","        let bounds: [CGRect]\n        let grid: EraserGrid\n        let radius: CGFloat"],["            erasing = EraseGesture(touch: ObjectIdentifier(touch), pageID: slot.page.id,\n                                   original: canvas.ink, strokes: canvas.ink.strokes,\n                                   bounds: canvas.ink.strokes.map { $0.renderBounds }, radius: diameter/2, onlyMarkers: toolbox.eraser.highlighterOnly)","            let original = canvas.ink\n            let strokes = original.strokes\n            let bounds = strokes.map { $0.renderBounds }\n            erasing = EraseGesture(touch: ObjectIdentifier(touch), pageID: slot.page.id,\n                                   original: original, strokes: strokes, bounds: bounds,\n                                   grid: EraserGrid(bounds), radius: diameter/2, onlyMarkers: toolbox.eraser.highlighterOnly)"],["            for (index, stroke) in gesture.strokes.enumerated() where !gesture.removed.contains(index) &&\n                (!gesture.onlyMarkers || stroke.ink.inkType == .marker) && gesture.bounds[index].intersects(box) {","            for index in gesture.grid.candidates(box) where !gesture.removed.contains(index) && gesture.bounds[index].intersects(box) {\n                let stroke = gesture.strokes[index]\n                guard !gesture.onlyMarkers || stroke.ink.inkType == .marker else { continue }"]])
edit("OwlLuna/Canvas/PageStackViews.swift", [["        let priority: TaskPriority = prefersHDMI ? .utility : .userInitiated\n        Task { [weak self] in","        let priority: TaskPriority = prefersHDMI ? .utility : .userInitiated\n        Task(priority: priority) { [weak self] in"]])
edit("OwlLuna/Editor/ExternalDisplay.swift", [["    func endItemPreview(by presenter: AnyObject) {","    func deferredLocalPreview(by presenter: AnyObject) {\n        guard presenter === self.presenter else { return }\n        telemetry.deferredLocalPreview()\n    }\n    func endItemPreview(by presenter: AnyObject) {"],["        let wasDirty = liveView.presentIfDirty()","        liveView.measureVisibleCoverage()\n        let wasDirty = liveView.presentIfDirty()"],["    @discardableResult func presentIfDirty() -> Bool {","    func measureVisibleCoverage() {\n        guard let content, content.page.size.width > 0 else { return }\n        let page = pageFrame, visible = page.intersection(bounds)\n        guard !visible.isNull, !visible.isEmpty, page.width > 0 else { return }\n        let factor = page.width/content.page.size.width\n        let rect = CGRect(x: (visible.minX-page.minX)/factor, y: (visible.minY-page.minY)/factor,\n                          width: visible.width/factor, height: visible.height/factor)\n        let sharp = lastFrame?.request.rect.contains(rect) == true && (lastFrame?.request.density ?? 0) >= factor*max(1,contentScaleFactor)\n        telemetry?.visibleCoverage(sharp: sharp, covered: lastFrame?.request.rect.contains(rect) == true || coverageLayer.contents != nil,\n                                  current: lastFrame?.request.revision == revision)\n    }\n\n    @discardableResult func presentIfDirty() -> Bool {"],["        var coverageUses = 0, uncoveredRequests = 0, objectTransforms = 0, maxPreviewPoints = 0","        var coverageUses = 0, uncoveredRequests = 0, objectTransforms = 0, maxPreviewPoints = 0\n        var undersampledFrames = 0, uncoveredFrames = 0, staleFrames = 0, deferredLocalPreviews = 0"],["    func coverageUse(available: Bool) {","    func deferredLocalPreview() { if started != nil { window.deferredLocalPreviews += 1 } }\n    func visibleCoverage(sharp: Bool, covered: Bool, current: Bool) {\n        guard started != nil else { return }\n        if !sharp { window.undersampledFrames += 1 }\n        if !covered { window.uncoveredFrames += 1 }\n        if !current { window.staleFrames += 1 }\n    }\n    func coverageUse(available: Bool) {"],["String(window.coverageUses), String(window.uncoveredRequests), String(window.objectTransforms), String(window.maxPreviewPoints)","String(window.coverageUses), String(window.uncoveredRequests), String(window.objectTransforms), String(window.maxPreviewPoints),\n                String(window.undersampledFrames), String(window.uncoveredFrames), String(window.staleFrames), String(window.deferredLocalPreviews)"],["full_page_fallback_uses,uncovered_viewport_requests,object_transforms,max_preview_control_points\"","full_page_fallback_uses,uncovered_viewport_requests,object_transforms,max_preview_control_points,undersampled_display_callbacks,uncovered_display_callbacks,stale_revision_callbacks,deferred_ipad_previews\""]])

# Stamp diagnostics with the CI revision so each physical test is attributable.
import os
p = root / "OwlLuna/Editor/ExternalDisplay.swift"
s = p.read_text()
build_revision = os.environ.get("GITHUB_SHA", "local")
s = s.replace('let header = "session,seconds,', 'let header = "build_revision,session,seconds,')
s = s.replace('String(session), String(format: "%.3f", elapsed)', '"' + build_revision + '", String(session), String(format: "%.3f", elapsed)')
p.write_text(s)

# Immediate laser touch-down, with original contact point and coalesced pencil input.
edit("OwlLuna/Canvas/PageStack.swift", [["private lazy var laserGesture = UILongPressGestureRecognizer(target: self, action: #selector(pointLaser))","private lazy var laserGesture = ImmediateLaserGesture(target: self, action: #selector(pointLaser))"],["        laserGesture.minimumPressDuration = 0\n        laserGesture.allowableMovement = .greatestFiniteMagnitude","        laserGesture.delaysTouchesBegan = false\n        laserGesture.delaysTouchesEnded = false\n        laserGesture.requiresExclusiveTouchType = true"],["    @objc private func pointLaser(_ gesture: UILongPressGestureRecognizer) {\n        updateLaserProjection()\n        let point = gesture.location(in: laser), frame = laser.projection","    @objc private func pointLaser(_ gesture: ImmediateLaserGesture) {\n        updateLaserProjection()\n        let points = gesture.sampleLocations(in: laser)\n        let point = points.first ?? gesture.location(in: laser), frame = laser.projection"],["            laser.begin(at: unit, width: width)\n            mirrorLaser(.began(unit, width:width))\n        case .changed:\n            guard laser.isTracking else { return }\n            laser.move(to: unit)\n            mirrorLaser(.moved(unit))\n        case .ended:\n            laser.end()","            laser.begin(at: unit, width: width)\n            mirrorLaser(.began(unit, width:width))\n            for sample in points.dropFirst() {\n                let next = CGPoint(x:(sample.x-frame.minX)/frame.width, y:(sample.y-frame.minY)/frame.height)\n                laser.move(to: next); mirrorLaser(.moved(next))\n            }\n        case .changed, .ended:\n            if laser.isTracking {\n                for sample in points {\n                    let next = CGPoint(x:(sample.x-frame.minX)/frame.width, y:(sample.y-frame.minY)/frame.height)\n                    laser.move(to: next); mirrorLaser(.moved(next))\n                }\n            }\n            guard gesture.state == .ended else { return }\n            laser.end()"],["let recording = liveOutput && ExternalDisplay.shared.isShowing\n            if recording {","let hdmiActive = ExternalDisplay.shared.isShowing\n            if hdmiActive {"],["if recording && stroke.path.count >= 192","if hdmiActive && stroke.path.count >= 192"],["surface.prefersHDMI = liveOutput && ExternalDisplay.shared.isShowing","surface.prefersHDMI = ExternalDisplay.shared.isShowing"]])
with (root / "OwlLuna/Canvas/LaserPointer.swift").open("a") as f:
    f.write("\nimport UIKit.UIGestureRecognizerSubclass\n\n/// Recognize the first eligible touch immediately, without a press timer or\n/// movement threshold. Retain its exact first location and coalesced samples.\nfinal class ImmediateLaserGesture: UIGestureRecognizer {\n    private var tracked: UITouch?\n    private var samples: [CGPoint] = []\n\n    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {\n        guard tracked == nil, touches.count == 1, let touch = touches.first, let view else {\n            if tracked != nil { state = .cancelled } else { state = .failed }\n            return\n        }\n        tracked = touch\n        samples = [touch.location(in: view)]\n        state = .began\n    }\n\n    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {\n        guard let touch = tracked, touches.contains(touch), let view else { return }\n        samples = (event.coalescedTouches(for: touch) ?? [touch]).map { $0.location(in: view) }\n        state = .changed\n    }\n\n    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {\n        guard let touch = tracked, touches.contains(touch), let view else { return }\n        samples = (event.coalescedTouches(for: touch) ?? [touch]).map { $0.location(in: view) }\n        state = .ended\n    }\n\n    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {\n        samples.removeAll(keepingCapacity: true)\n        state = .cancelled\n    }\n\n    override func reset() {\n        super.reset()\n        tracked = nil\n        samples.removeAll(keepingCapacity: true)\n    }\n\n    func sampleLocations(in destination: UIView) -> [CGPoint] {\n        guard let view else { return [] }\n        return samples.map { destination.convert($0, from: view) }\n    }\n}\n")

# Selection and drawing are mutually exclusive editor modes.
edit("OwlLuna/Canvas/PageStack.swift", [["        let previous = session.selection\n        if previous != selection { session.selection = selection }","        if selection != nil {\n            session.lassoScreenshotMode = false\n            if toolbox.choice != .lasso { toolbox.take(.lasso) }\n        }\n        let previous = session.selection\n        if previous != selection { session.selection = selection }"],["    @objc private func toolChanged() {\n        cancelCustomStroke()","    @objc private func toolChanged() {\n        reconcileSelectionTool()\n        cancelCustomStroke()"],["    func toolTrayDidChange() {\n        let pointing","    private func reconcileSelectionTool() {\n        guard toolbox.choice != .lasso else { return }\n        session.lassoScreenshotMode = false\n        if session.selection != nil { select(nil) }\n        if !inkSelection.isEmpty || !caughtItems.isEmpty { clearInkSelection() }\n    }\n\n    func toolTrayDidChange() {\n        reconcileSelectionTool()\n        let pointing"],["            let wanted = enabled && !custom && toolbox.choice != .laser","            let wanted = enabled && !custom && toolbox.choice != .laser && toolbox.choice != .lasso"],["        if gestureRecognizer === itemHold { itemHoldIsFinger = touch.type == .direct }","        if gestureRecognizer === itemHold {\n            guard toolbox.choice != .laser, !session.lassoScreenshotMode,\n                  touch.type != .pencil || toolbox.choice == .lasso else { return false }\n            itemHoldIsFinger = touch.type == .direct\n        }\n        if gestureRecognizer === itemTap, session.lassoScreenshotMode || toolbox.choice == .laser { return false }"],["        guard toolbox.choice != .laser, !isOnSelection(gesture), !isFinding, cropView == nil else { return }","        guard toolbox.choice != .laser, !session.lassoScreenshotMode, !isOnSelection(gesture), !isFinding, cropView == nil else { return }"]])
edit("OwlLuna/Editor/ToolTray.swift", [["                        session.lassoScreenshotMode = true\n                        take(.lasso, named: String(localized: \"Capture Region\"))","                        session.canvas?.select(nil)\n                        session.canvas?.clearInkSelection()\n                        session.lassoScreenshotMode = true\n                        take(.lasso, named: String(localized: \"Capture Region\"))"]])

# Device round 3: isolate laser from native PencilKit selection and drive a shared fit camera.
edit("OwlLuna/Models/ToolPreset.swift", [["        case .lasso, .laser: PKLassoTool()","        case .lasso: PKLassoTool()\n        case .laser: PKInkingTool(.pen, color: .clear, width: 1)"]])
edit("OwlLuna/Canvas/PageStack.swift", [["        laserGesture.cancelsTouchesInView = false","        laserGesture.cancelsTouchesInView = true"],["    private func reconcileSelectionTool() {\n        guard toolbox.choice != .lasso else { return }","    private var laserOnly: Bool { toolbox.choice == .laser }\n\n    private func reconcileSelectionTool() {\n        guard toolbox.choice != .lasso else {\n            contentView.isUserInteractionEnabled = true\n            return\n        }\n        if laserOnly && isSelectingInk { session.enter(.writing) }\n        contentView.isUserInteractionEnabled = !laserOnly"],["        let wanted = isSelectingInk || toolbox.choice == .lasso && !isLocked && !document.isReadOnly","        let wanted = !laserOnly && (isSelectingInk || toolbox.choice == .lasso && !isLocked && !document.isReadOnly)"],["        if gestureRecognizer === lassoPan || gestureRecognizer === lassoDrag { return lassoTakes(touch, for: gestureRecognizer) }","        if laserOnly {\n            if gestureRecognizer === laserGesture { return true }\n            if gestureRecognizer === itemTap || gestureRecognizer === itemHold || gestureRecognizer === tapeTap ||\n                gestureRecognizer === lassoPan || gestureRecognizer === lassoDrag || gestureRecognizer === lassoTap ||\n                gestureRecognizer === inkGrip || gestureRecognizer === heldScroll || gestureRecognizer === shapePan ||\n                gestureRecognizer === checkTap || gestureRecognizer === strokeHold { return false }\n        }\n        if gestureRecognizer === lassoPan || gestureRecognizer === lassoDrag { return lassoTakes(touch, for: gestureRecognizer) }"],["        if gestureRecognizer === laserGesture { return (isPresenting || toolbox.choice == .laser) && !isModalShowing && !isPinching && replay == nil }","        if gestureRecognizer === laserGesture { return (isPresenting || laserOnly) && !isModalShowing && !isPinching && replay == nil }\n        if laserOnly && [lassoPan, lassoDrag, lassoTap, inkGrip, itemHold, itemTap, tapeTap, shapePan, heldScroll].contains(where: { $0 === gestureRecognizer }) { return false }"],["        let pair = [gestureRecognizer, other]\n        if lassoMoveOrigin != nil","        let pair = [gestureRecognizer, other]\n        if laserOnly && pair.contains(where: { $0 === laserGesture }) {\n            return pair.contains(where: { $0 === scrollView.panGestureRecognizer || $0 === scrollView.pinchGestureRecognizer })\n        }\n        if lassoMoveOrigin != nil"],["    private func pencilGesture(on canvas: PageCanvasView, pageID: UUID, before: PKDrawing?, rest: TimeInterval?) -> Bool {\n        guard let before","    private func pencilGesture(on canvas: PageCanvasView, pageID: UUID, before: PKDrawing?, rest: TimeInterval?) -> Bool {\n        guard !laserOnly else { return true }\n        guard let before"],["    func catchInk(inside outline: [CGPoint]) {\n        guard inkLasso != nil, outline.count >= 3 else { return }","    func catchInk(inside outline: [CGPoint]) {\n        guard !laserOnly, inkLasso != nil, outline.count >= 3 else { return }"],["    @objc private func lassoPanned(_ gesture: GripPan) {\n        guard let overlay","    @objc private func lassoPanned(_ gesture: GripPan) {\n        guard !laserOnly, let overlay"],["    @objc private func inkGripped(_ gesture: GripPan) {\n        guard let overlay","    @objc private func inkGripped(_ gesture: GripPan) {\n        guard !laserOnly, let overlay"],["    @objc private func lassoTapped(_ gesture: UITapGestureRecognizer) {\n        guard bakedScale > 0","    @objc private func lassoTapped(_ gesture: UITapGestureRecognizer) {\n        guard !laserOnly, bakedScale > 0"],["    private func syncTool(_ canvas: PageCanvasView) {\n        canvas.take","    private func syncTool(_ canvas: PageCanvasView) {\n        canvas.isUserInteractionEnabled = !laserOnly\n        canvas.take"],["        scrollView.zoom(to: targetRect, animated: true)","        animateFitCamera(relative: relative, rect: targetRect, index: index)"],["    private func smoothFitPage() {","    private struct FitCameraAnimation {\n        let began: CFTimeInterval\n        let fromScale: CGFloat\n        let toScale: CGFloat\n        let fromCenter: CGPoint\n        let toCenter: CGPoint\n        let index: Int\n    }\n    private var fitCamera: FitCameraAnimation?\n    private var fitCameraLink: CADisplayLink?\n\n    private func stopFitCamera() {\n        fitCameraLink?.invalidate(); fitCameraLink = nil; fitCamera = nil\n    }\n\n    private func animateFitCamera(relative: CGFloat, rect: CGRect, index: Int) {\n        stopFitCamera()\n        let current = scrollView.zoomScale\n        guard relative > 0, current > 0 else { return }\n        let middle = CGPoint(x: (scrollView.contentOffset.x + scrollView.bounds.width/2)/current,\n                             y: (scrollView.contentOffset.y + scrollView.bounds.height/2)/current)\n        fitCamera = FitCameraAnimation(began: CACurrentMediaTime(), fromScale: current, toScale: relative,\n            fromCenter: middle, toCenter: CGPoint(x:rect.midX,y:rect.midY), index:index)\n        let link = CADisplayLink(target: self, selector: #selector(tickFitCamera(_:)))\n        link.preferredFrameRateRange = CAFrameRateRange(minimum:60, maximum:60, preferred:60)\n        link.add(to:.main, forMode:.common)\n        fitCameraLink = link\n    }\n\n    @objc private func tickFitCamera(_ link: CADisplayLink) {\n        guard let animation = fitCamera, view.window != nil, layout.frames.indices.contains(animation.index) else { stopFitCamera(); return }\n        let duration: CGFloat = UIAccessibility.isReduceMotionEnabled ? 0.001 : 0.30\n        let t = min(1,max(0,CGFloat(CACurrentMediaTime()-animation.began)/duration))\n        let progress = t*t*(3-2*t)\n        let scale = animation.fromScale * pow(animation.toScale/animation.fromScale, progress)\n        let center = CGPoint(x:animation.fromCenter.x+(animation.toCenter.x-animation.fromCenter.x)*progress,\n                             y:animation.fromCenter.y+(animation.toCenter.y-animation.fromCenter.y)*progress)\n        // Set the actual model transform on every display tick; HDMI consumes\n        // precisely this camera, rather than UIKit's final animation target.\n        isBaking = true\n        scrollView.setZoomScale(scale, animated:false)\n        updateInsets()\n        scrollView.contentOffset = clamped(CGPoint(x:center.x*scale-scrollView.bounds.width/2,\n                                                   y:center.y*scale-scrollView.bounds.height/2))\n        isBaking = false\n        pendingPage = animation.index\n        if t >= 1 {\n            stopFitCamera()\n            scrollViewDidEndZooming(scrollView, with:contentView, atScale:scale)\n        } else {\n            mirrorPresentation()\n            updateWindow()\n            updateLaserProjection()\n        }\n    }\n\n    private func smoothFitPage() {"],["    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {\n        guard scrollView === self.scrollView, !isBaking else { return }","    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {\n        guard scrollView === self.scrollView, !isBaking else { return }\n        stopFitCamera()"],["    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {\n        guard scrollView === self.scrollView, !isBaking else { return }","    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {\n        guard scrollView === self.scrollView, !isBaking else { return }\n        stopFitCamera()"]])
edit("OwlLuna/Editor/EditorView.swift", [["                ToolbarItem(placement: .topBarTrailing) {\n                    ToolTray(session: session, room: max(180,","                ToolbarItem(placement: .topBarLeading) {\n                    ToolTray(session: session, room: max(180,"]])
edit("OwlLuna/Editor/ToolTray.swift", [["                .frame(minHeight:44,alignment:.leading)\n            }\n            .scrollIndicators(.hidden)","                .frame(minHeight:44,alignment:.leading)\n                .frame(maxWidth:.infinity,alignment:.leading)\n            }\n            .defaultScrollAnchor(.leading)\n            .scrollIndicators(.hidden)"]])

# Fixed page content, combined item/lasso actions and pressure-aware round pen.
edit("OwlLuna/Models/PageItem.swift", [["    static let minimumSide: CGFloat = 24","    /// Fixed page artwork remains in the original rendering order, without a selectable object.\n    var isFlattened: Bool {\n        get { raw[\"owlFlattened\"]?.stringValue == \"yes\" }\n        set { raw[\"owlFlattened\"] = newValue ? .string(\"yes\") : nil }\n    }\n\n    static let minimumSide: CGFloat = 24"]])
edit("OwlLuna/Editor/EditorSession.swift", [["    func copyLassoScreenshot()","    func copyLassoScreenshot()\n    func copySelectedObject()"],["    func deleteSelection() {","    /// Fix the artwork in its exact page-space position without baking the paper or losing PDF vectors.\n    /// The manifest change is a single undoable operation, preserving the original asset and stacking order.\n    func flattenSelection() {\n        guard !document.isReadOnly, let selection, let item = selectedItem,\n              !item.isFlattened, item.tape == nil, item.content != .unknown else { return }\n        canvas?.select(nil)\n        document.updateItems(onPage: selection.pageID, actionName: String(localized: \"Flatten Object to Page\")) { items in\n            if let index = items.firstIndex(where: { $0.id == selection.itemID }) { items[index].isFlattened = true }\n        }\n    }\n\n    func deleteSelection() {"]])
edit("OwlLuna/Canvas/PageStack.swift", [["            let items = slot.page.items\n            let hit = items.last","            let items = slot.page.items.filter { !$0.isFlattened }\n            let hit = items.last"],["    private func activate(_ selection: ItemSelection) {\n        if let link","    private func activate(_ selection: ItemSelection) {\n        guard item(selection)?.isFlattened != true, !laserOnly else { return }\n        if let link"],["    func select(_ selection: ItemSelection?) {\n        if selection != nil","    func select(_ selection: ItemSelection?) {\n        if let selection, item(selection)?.isFlattened == true { return }\n        if selection != nil"],["              let item = slot.page.items.first(where: { $0.id == selection.itemID }) else { return nil }","              let item = slot.page.items.first(where: { $0.id == selection.itemID && !$0.isFlattened }) else { return nil }"],["for item in page.items where item.content != .unknown {","for item in page.items where item.content != .unknown && !item.isFlattened {"],["ids.intersection(Set(document.pages.flatMap(\\.items).map(\\.id)))","ids.intersection(Set(document.pages.flatMap(\\.items).filter { !$0.isFlattened }.map(\\.id)))"],["        setInkSelection(caught, items: objects)","        if caught.values.allSatisfy({ $0.isEmpty }), objects.values.reduce(0, { $0 + $1.count }) == 1,\n           let entry = objects.first, let id = entry.value.first {\n            clearInkSelection()\n            select(ItemSelection(pageID: entry.key, itemID: id))\n            return\n        }\n        setInkSelection(caught, items: objects)"],["    func copyLassoScreenshot() {\n        let outline: [CGPoint]\n        if session.inkSelectionCount > 0, let box = combinedLassoBox() {","    private func selectedObjectBox() -> InkBox? {\n        guard let selection = session.selection, let item = item(selection), let frame = stackFrames[selection.pageID] else { return nil }\n        return InkBox(center: CGPoint(x:item.center.x+frame.minX,y:item.center.y+frame.minY), size:item.size, turn:item.rotation)\n    }\n\n    func copySelectedObject() { _ = copyCaughtObjects() }\n\n    func copyLassoScreenshot() {\n        let outline: [CGPoint]\n        if let box = selectedObjectBox() ?? (session.inkSelectionCount > 0 ? combinedLassoBox() : nil) {"],["    @discardableResult private func copyCaughtObjects() -> Bool {\n        guard let box = combinedLassoBox() else { return false }\n        let frames = stackFrames","    @discardableResult private func copyCaughtObjects() -> Bool {\n        guard let box = selectedObjectBox() ?? combinedLassoBox() else { return false }\n        let chosen: [UUID: Set<UUID>] = session.selection.map { [$0.pageID: Set([$0.itemID])] } ?? caughtItems\n        let frames = stackFrames"],["            guard let ids = caughtItems[page.id], let frame = frames[page.id] else { return [] }","            guard let ids = chosen[page.id], let frame = frames[page.id] else { return [] }"]])
edit("OwlLuna/Canvas/PageItemViews.swift", [["        isUserInteractionEnabled = newItem.isOverInk","        isUserInteractionEnabled = newItem.isOverInk && !newItem.isFlattened\n        isAccessibilityElement = !newItem.isFlattened"]])
edit("OwlLuna/Editor/EditorView.swift", [["                if session.mode == .selecting || session.inkSelectionCount > 0 || Toolbox.shared.choice == .lasso {","                if session.crop != nil {\n                    AnyView(cropBar)\n                } else if session.selection != nil, session.mode != .presenting {\n                    AnyView(arrangeBar)\n                } else if session.mode == .selecting || session.inkSelectionCount > 0 || Toolbox.shared.choice == .lasso {"],["                } else if session.crop != nil {\n                    AnyView(cropBar)\n                } else if session.selection != nil, session.mode != .presenting {\n                    arrangeBar\n                } else {","                } else {"],["            arrangeButton(\"Delete\", \"trash\", role: .destructive) { session.deleteSelection() }","            OwlLunaMenu {\n                Button { session.canvas?.copySelectedObject() } label: { Label(\"Copy\", systemImage: \"doc.on.doc\") }\n                Button { session.canvas?.copySelectedObject(); session.deleteSelection() } label: { Label(\"Cut\", systemImage: \"scissors\") }\n                Button { session.canvas?.copyLassoScreenshot() } label: { Label(\"Screenshot\", systemImage: \"camera.viewfinder\") }\n                Button { document.undoManager.undo() } label: { Label(\"Undo\", systemImage: \"arrow.uturn.backward\") }.disabled(!session.canUndo)\n                Button { session.flattenSelection() } label: { Label(\"Flatten Object to Page\", systemImage: \"square.stack.3d.down.right\") }\n                    .disabled(item?.tape != nil || item?.content == .unknown)\n                    .accessibilityIdentifier(\"editor.arrange.flatten\")\n            } label: { Label(\"Lasso Actions\", systemImage: \"ellipsis.circle\") }\n            arrangeButton(\"Delete\", \"trash\", role: .destructive) { session.deleteSelection() }"]])
edit("OwlLuna/Models/ToolPreset.swift", [["var usesCustomFountain: Bool { inkType == .fountainPen }","var usesCustomFountain: Bool { inkType == .fountainPen || inkType == .pen }"]])
edit("OwlLuna/Editor/PenOptions.swift", [["            if ink == .fountainPen {\n                if pen.usesCustomFountain {","            if ink == .fountainPen || ink == .pen {\n                if pen.usesCustomFountain {"],["value: pen.tipSharpness ?? 0.5","value: pen.tipSharpness ?? (ink == .pen ? 0.15 : 0.5)"],["value: pen.tipFlatness ?? 0.3","value: pen.tipFlatness ?? (ink == .pen ? 0 : 0.3)"]])
edit("OwlLuna/Canvas/PageStackViews.swift", [["let sharpness = unit(preset.tipSharpness ?? 0.5)","let sharpness = unit(preset.tipSharpness ?? (preset.inkType == .pen ? 0.15 : 0.5))"],["let flatness = unit(preset.tipFlatness ?? 0.3)","let flatness = unit(preset.tipFlatness ?? (preset.inkType == .pen ? 0 : 0.3))"]])

# Consistent four-corner handles: three square resize-only tabs, one combined round knob.
edit("OwlLuna/Canvas/ItemSelectionView.swift", [["    private let handle = Handle()","    private let handle = Handle()\n    private let resizeCorners: [InkHandle] = [.topLeft, .topRight, .bottomLeft]\n    private lazy var cornerTabs = resizeCorners.map { _ in Handle(hold: .resize) }\n    private lazy var cornerPans = resizeCorners.map { _ in GripPan(target: self, action: #selector(dragCornerTab)) }"],["private var handles: [UIView] { [handle, turner] + grips }","private var handles: [UIView] { [handle, turner] + cornerTabs + grips }"],["        for pan in [handlePan, turnPan] {","        for (index, tab) in cornerTabs.enumerated() {\n            addSubview(tab)\n            tab.addGestureRecognizer(cornerPans[index])\n            tab.accessibilityIdentifier = \"page.resize.\\(resizeCorners[index].rawValue)\"\n            tab.accessibilityHint = String(localized: \"Resize without rotating.\")\n            tab.onStep = { [weak self] larger in self?.apply(.resize(larger: larger)) }\n        }\n        for pan in [handlePan, turnPan] + cornerPans {"],["        handle.hold = item.text == nil ? .both : .resize\n        handle.center = layout.corner","        handle.hold = .both\n        handle.center = layout.corner(.bottomRight)\n        for (index, tab) in cornerTabs.enumerated() {\n            tab.center = layout.corner(resizeCorners[index])\n            tab.isHidden = isEditing\n            tab.accessibilityValue = item.spokenSize\n        }"],["        turner.isHidden = isEditing || item.text == nil","        turner.isHidden = true"],["        for handle in [handle, turner] { handle.colour(traitCollection) }","        for handle in [handle, turner] + cornerTabs { handle.colour(traitCollection) }"],["recognizers + [handlePan, turnPan] + grips.map(\\.pan)","recognizers + [handlePan, turnPan] + cornerPans + grips.map(\\.pan)"],["    /// How much larger and how far round a drag on a handle makes the item, in page points, as if it were held at its own place.","    @objc private func dragCornerTab(_ gesture: GripPan) {\n        guard let superview, let index = cornerPans.firstIndex(where: { $0 === gesture }) else { return }\n        if gesture.state == .began { begin() }\n        guard let base else { return }\n        let unit = resizeCorners[index].unit\n        let held = CGPoint(x: 1-unit.x, y: 1-unit.y)\n        let box = InkBox(center: base.center, size: base.size, turn: base.rotation)\n        let opposite = box.point(held)\n        let scale = max(self.scale, 0.01)\n        let start = gesture.start(in: superview), point = gesture.location(in: superview)\n        let arm = CGPoint(x:start.x/scale-opposite.x, y:start.y/scale-opposite.y)\n        let now = CGPoint(x:point.x/scale-opposite.x, y:point.y/scale-opposite.y)\n        let length = max(arm.x*arm.x+arm.y*arm.y,1)\n        let factor = max(0.01,(arm.x*now.x+arm.y*now.y)/length)\n        var resized = base.scaled(by:factor, limit:max(pageSize.width,pageSize.height)*1.5)\n        resized.center = base.resized(to:resized.size, holding:held).center\n        report(resized,state:gesture.state)\n    }\n\n    /// How much larger and how far round a drag on a handle makes the item, in page points, as if it were held at its own place."],["let x = (base.text != nil || base.tape != nil ? -0.5 : 0.5) * base.size.width, y = base.size.height / 2","let x = (hold == .both ? 0.5 : (base.text != nil || base.tape != nil ? -0.5 : 0.5)) * base.size.width, y = base.size.height / 2"],["    var corner: CGPoint {\n        let x: CGFloat = item.text != nil || item.tape != nil ? 0 : 1, home = spot(x, 1)\n        if isIn(room, home) { return home }\n        let slides = [slid(from: home, to: spot(1 - x, 1), home: 0, in: room), slid(from: home, to: spot(x, 0), home: 0, in: room)].compactMap { $0 }","    var corner: CGPoint { corner(.bottomRight) }\n\n    func corner(_ handle: InkHandle) -> CGPoint {\n        let x = handle.unit.x, y = handle.unit.y, home = spot(x,y)\n        if isIn(room, home) { return home }\n        let slides = [slid(from: home, to: spot(1-x,y), home: 0, in: room), slid(from: home, to: spot(x,1-y), home: 0, in: room)].compactMap { $0 }"]])
edit("OwlLuna/Canvas/InkHandles.swift", [["        if handle == .knob {\n            let from = atan2(start.y - center.y, start.x - center.x)","        if handle == .bottomRight {\n            let arm = CGPoint(x:start.x-center.x,y:start.y-center.y)\n            let now = CGPoint(x:point.x-center.x,y:point.y-center.y)\n            let factor = Self.bounded(hypot(now.x,now.y)/max(1,hypot(arm.x,arm.y)), side:max(size.width,size.height), most:most)\n            let angle = ItemSelectionView.snapped(turn + atan2(now.y,now.x)-atan2(arm.y,arm.x))-turn\n            return stretching(by:CGSize(width:factor,height:factor),holding:center).concatenating(Self.turning(by:angle,about:center))\n        }\n        if handle == .knob {\n            let from = atan2(start.y - center.y, start.x - center.x)"],["        for handle in InkHandle.allCases {","        for handle in InkHandle.allCases where handle != .knob {"],["        case .knob: CGSize(width: Grip.knob, height: Grip.knob)","        case .knob, .bottomRight: CGSize(width: Grip.knob, height: Grip.knob)"],["shape.layer.cornerRadius = handle == .knob ? size.width / 2 : 2","shape.layer.cornerRadius = handle == .knob || handle == .bottomRight ? size.width / 2 : 2"],["        if handle == .knob {\n            shape.image = UIImage(systemName: \"arrow.clockwise\", withConfiguration: Grip.symbol)","        if handle == .knob || handle == .bottomRight {\n            shape.image = UIImage(systemName: handle == .bottomRight ? \"arrow.up.left.and.arrow.down.right\" : \"arrow.clockwise\", withConfiguration: Grip.symbol)"],["case .bottomRight: accessibilityLabel = String(localized: \"Resize\")","case .bottomRight: accessibilityLabel = String(localized: \"Resize and rotate\")"]])
edit("OwlLuna/Canvas/InkLasso.swift", [["    private let grips = InkHandle.allCases.map { InkGrip(handle: $0) }","    private let grips = InkHandle.allCases.filter { $0 != .knob }.map { InkGrip(handle: $0) }"],["                stalk.path = handled ? stem.cgPath : nil","                stalk.path = nil"]])
edit("OwlLuna/Canvas/PageStack.swift", [["handle == .knob ? String(localized: \"Rotate Ink\") : String(localized: \"Resize Ink\")","handle == .bottomRight ? String(localized: \"Resize and Rotate\") : handle == .knob ? String(localized: \"Rotate Ink\") : String(localized: \"Resize Ink\")"]])

# Persist edited swatches on dismissal; synchronize ink restyles and restore iPad artwork stacking after selection.
edit("OwlLuna/Editor/ToolTray.swift", [["    @State private var editingColour: UInt32?","    @State private var editingColour: UInt32?\n    @State private var colourEditSaved = false\n    @State private var colourEditPenID: UUID?"],["        if let pen = toolbox.pen, pen.inkType == ink { toolbox.changePen(pen.id) { $0.setTint(tint) } }","        if let id = colourEditPenID ?? toolbox.pen?.id,\n           toolbox.shelf.usable.contains(where: { $0.id == id && $0.inkType == ink }) {\n            toolbox.changePen(id) { $0.setTint(tint) }\n        }"],["                changeColour(colourDraft,replacing:previous,ink:ink)\n                editingColour = nil; addingColour = false\n            }.buttonStyle(.borderedProminent).padding(.bottom,12)\n        }\n    }\n    private func colourButton","                commitColourEdit(ink:ink, previous:previous)\n                editingColour = nil; addingColour = false\n            }.buttonStyle(.borderedProminent).padding(.bottom,12)\n        }\n        .onDisappear { commitColourEdit(ink:ink, previous:previous) }\n    }\n    private func commitColourEdit(ink:PKInkingTool.InkType, previous:UInt32?) {\n        guard !colourEditSaved else { return }\n        colourEditSaved = true\n        changeColour(colourDraft,replacing:previous,ink:ink)\n    }\n    private func colourButton"],["if selected { colourDraft = tint; optionTool = key; editingColour = tint }","if selected { colourEditSaved = false; colourEditPenID = pen.id; colourDraft = tint; optionTool = key; editingColour = tint }"],["Button(\"Edit Color\") { colourDraft = tint; optionTool = key; editingColour = tint }","Button(\"Edit Color\") { colourEditSaved = false; colourEditPenID = pen.id; colourDraft = tint; optionTool = key; editingColour = tint }"],["Button { colourDraft = pen.tint; optionTool = inkKey(ink); addingColour = true }","Button { colourEditSaved = false; colourEditPenID = pen.id; colourDraft = pen.tint; optionTool = inkKey(ink); addingColour = true }"]])
edit("OwlLuna/Editor/InkStyle.swift", [["        .disabled(tints.isEmpty)\n        .accessibilityElement(children: .contain)","        .disabled(tints.isEmpty)\n        .onDisappear { settleMix(); session.canvas?.settleInkTint() }\n        .accessibilityElement(children: .contain)"],["        guard mixed != nil else { return }\n        mixed = nil\n        session.canvas?.settleInkTint()","        mixed = nil\n        session.canvas?.settleInkTint()"]])
edit("OwlLuna/Canvas/PageStack.swift", [["                if let slot = slots[id] { refreshSharpSurface(in: slot, inkChanged: true, immediate: true) }\n            }\n            if liveOutput, let selection","                if let slot = slots[id] {\n                    syncItems(in: slot)\n                    refreshSharpSurface(in: slot, inkChanged: true, immediate: true)\n                }\n            }\n            if liveOutput, let selection"],["        let done = document.updateInk(restyled, actionName: actionName)\n        isMovingInk = false\n        return done","        let done = document.updateInk(restyled, actionName: actionName)\n        isMovingInk = false\n        if done {\n            for id in restyled.keys {\n                if let slot = slots[id], let canvas = slot.canvas, let saved = document.loadedInk(id) {\n                    show(saved, in: canvas)\n                    refreshSharpSurface(in: slot, inkChanged: true, immediate: true)\n                }\n            }\n            if liveOutput { mirrored = nil; mirrorPresentation() }\n        }\n        return done"],["            // The highlighter's canvas draws only if highlighter was caught, and the page's own only if other ink was.","            if let slot = slots[page] { refreshSharpSurface(in: slot, inkChanged: true) }\n            // The highlighter's canvas draws only if highlighter was caught, and the page's own only if other ink was."],["        var renderPage = slot.page\n        if let selected = session.selection","        // A lifted static image must never stay in front of ink once deselected.\n        slot.restoreArtworkOrder(selected: session.selection?.pageID == slot.page.id ? session.selection?.itemID : nil)\n        var renderPage = slot.page\n        if let selected = session.selection"]])
edit("OwlLuna/Canvas/PageStackViews.swift", [["    func showLifted(_ lifted: Set<UUID>, links: LinkTitles) {","    func restoreArtworkOrder(selected: UUID?) {\n        guard let canvas, canvas.superview === self else { return }\n        let lowest = canvas.lowest\n        guard let inkIndex = subviews.firstIndex(where: { $0 === lowest }) else { return }\n        let artwork = page.items.compactMap { item -> PageItemView? in\n            guard !item.isOverInk, item.assetFile.map(OwlMovingMedia.isMoving) != true,\n                  item.id != selected, let view = itemViews[item.id], view.superview === self else { return nil }\n            return view\n        }\n        let needsRepair = artwork.contains { view in\n            (subviews.firstIndex(where: { $0 === view }) ?? -1) > inkIndex\n        }\n        guard needsRepair else { return }\n        for view in artwork { insertSubview(view, belowSubview: lowest) }\n    }\n\n    func showLifted(_ lifted: Set<UUID>, links: LinkTitles) {"]])

# Pressure-sensitive transient laser with shared page-relative samples on iPad and HDMI.
edit("OwlLuna/Editor/ToolTray.swift", [["    @AppStorage(\"owlluna.laser.width\") private var laserWidth = 6.0","    @AppStorage(\"owlluna.laser.width\") private var laserWidth = 6.0\n    @AppStorage(\"owlluna.laser.pressure\") private var laserPressure = 0.5\n    @AppStorage(\"owlluna.laser.sharpness\") private var laserSharpness = 0.5\n    @AppStorage(\"owlluna.laser.flatness\") private var laserFlatness = 0.3\n    @AppStorage(\"owlluna.laser.stabilization\") private var laserStabilization = 0.2"],["                Slider(value: $laserWidth, in: 2...18, step: 1)\n                Capsule()","                Slider(value: $laserWidth, in: 2...18, step: 1)\n                laserNibSlider(\"Pressure Sensitivity\", value: $laserPressure)\n                laserNibSlider(\"Tip Sharpness\", value: $laserSharpness)\n                laserNibSlider(\"Tip Flatness\", value: $laserFlatness)\n                laserNibSlider(\"Stroke Stabilization\", value: $laserStabilization)\n                Capsule()"],["    private var laserButton: some View {","    private func laserNibSlider(_ title: String, value: Binding<Double>) -> some View {\n        VStack(alignment: .leading, spacing: 2) {\n            HStack {\n                Text(title).font(.subheadline)\n                Spacer()\n                Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0)))).font(.caption.monospacedDigit())\n            }\n            Slider(value: value, in: 0...1)\n        }\n    }\n\n    private var laserButton: some View {"]])
edit("OwlLuna/Canvas/LaserPointer.swift", [["        var points: [CGPoint]\n        let width: CGFloat\n        var rims:","        var points: [CGPoint]\n        var widths: [CGFloat]\n        var rims:"],["strokes.append(Stroke(points:[point],width:max(width,0.000001)))","strokes.append(Stroke(points:[point],widths:[max(width,0.000001)]))"],["    func move(to point: CGPoint) {\n        guard tracking, let index = strokes.indices.last else { return }","    func move(to point: CGPoint, width: CGFloat) {\n        guard tracking, let index = strokes.indices.last else { return }"],["        strokes[index].points.append(point)\n        let last","        strokes[index].points.append(point)\n        strokes[index].widths.append(max(width,0.000001))\n        let last"],["        line.fillColor = nil\n        line.strokeColor = color.cgColor","        line.fillColor = color.cgColor\n        line.strokeColor = nil\n        line.fillRule = .nonZero"],["        func midpoint(_ a: CGPoint,_ b: CGPoint) -> CGPoint {\n            CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)\n        }\n        let path = CGMutablePath()\n        path.move(to:first == 0 ? point(0) : midpoint(point(first-1),point(first)))\n        for j in first..<end {\n            let a = point(j), b = midpoint(a,point(j+1))\n            if j == 0 { path.addLine(to:b) }\n            else { path.addQuadCurve(to:b,control:a) }\n        }\n        if end == count-1 { path.addLine(to:point(end)) }\n        let width = max(0.5,strokes[i].width*projection.width)\n        let rim = strokes[i].rims[chunk], core = strokes[i].cores[chunk]\n        rim.lineWidth = width; core.lineWidth = width*0.42\n        rim.path = path; core.path = path","        // A small overlap at chunk boundaries preserves a continuous variable-width outline.\n        let samples = (max(0,first-2)...end).map { j in\n            InkVectors.Sample(location:point(j), radius:max(0.25,strokes[i].widths[j]*projection.width/2), azimuth:0)\n        }\n        let centerSamples = samples.map { InkVectors.Sample(location:$0.location, radius:$0.radius*0.42, azimuth:0) }\n        let rim = strokes[i].rims[chunk], core = strokes[i].cores[chunk]\n        rim.path = InkVectors.smoothFountainOutline(samples)\n        core.path = InkVectors.smoothFountainOutline(centerSamples)"],["    private var samples: [CGPoint] = []","    private var samples: [LaserInputSample] = []\n\n    private func sample(_ touch: UITouch, in view: UIView) -> LaserInputSample {\n        let force = touch.type == .pencil && touch.maximumPossibleForce > 0 ? touch.force/touch.maximumPossibleForce : 0.45\n        return LaserInputSample(point:touch.location(in:view), force:force, timestamp:touch.timestamp)\n    }"],["samples = [touch.location(in: view)]","samples = [sample(touch,in:view)]"],["samples = (event.coalescedTouches(for: touch) ?? [touch]).map { $0.location(in: view) }\n        state = .changed","samples = (event.coalescedTouches(for: touch) ?? [touch]).map { sample($0,in:view) }\n        state = .changed"],["samples = (event.coalescedTouches(for: touch) ?? [touch]).map { $0.location(in: view) }\n        state = .ended","samples = (event.coalescedTouches(for: touch) ?? [touch]).map { sample($0,in:view) }\n        state = .ended"],["    func sampleLocations(in destination: UIView) -> [CGPoint] {\n        guard let view else { return [] }\n        return samples.map { destination.convert($0, from: view) }\n    }","    func inputSamples(in destination: UIView) -> [LaserInputSample] {\n        guard let view else { return [] }\n        return samples.map { LaserInputSample(point:destination.convert($0.point,from:view),force:$0.force,timestamp:$0.timestamp) }\n    }"]])
edit("OwlLuna/Editor/ExternalDisplay.swift", [["    case began(CGPoint, width: CGFloat), moved(CGPoint)","    case began(CGPoint, width: CGFloat), moved(CGPoint, width: CGFloat)"],["case .moved(let unit): trail.move(to: unit)","case .moved(let unit, let width): trail.move(to: unit, width:width)"]])
edit("OwlLuna/Canvas/PageStack.swift", [["    private var laserPageID: UUID?","    private var laserPageID: UUID?\n    private var laserNib: LaserNib?"],["        let points = gesture.sampleLocations(in: laser)\n        let point = points.first ?? gesture.location(in: laser), frame = laser.projection","        let points = gesture.inputSamples(in: laser)\n        let point = points.first?.point ?? gesture.location(in: laser), frame = laser.projection"],["        let unit = CGPoint(x:(point.x-frame.minX)/frame.width, y:(point.y-frame.minY)/frame.height)\n        switch gesture.state","        switch gesture.state"],["            laser.begin(at: unit, width: width)\n            mirrorLaser(.began(unit, width:width))\n            for sample in points.dropFirst() {\n                let next = CGPoint(x:(sample.x-frame.minX)/frame.width, y:(sample.y-frame.minY)/frame.height)\n                laser.move(to: next); mirrorLaser(.moved(next))\n            }","            guard let first = points.first else { return }\n            laserNib = LaserNib(width:width)\n            guard let output = laserNib?.append(first, frame:frame, lifting:false) else { return }\n            laser.begin(at:output.point,width:output.width)\n            mirrorLaser(.began(output.point,width:output.width))\n            for sample in points.dropFirst() {\n                if let output = laserNib?.append(sample,frame:frame,lifting:false) {\n                    laser.move(to:output.point,width:output.width); mirrorLaser(.moved(output.point,width:output.width))\n                }\n            }"],["                for sample in points {\n                    let next = CGPoint(x:(sample.x-frame.minX)/frame.width, y:(sample.y-frame.minY)/frame.height)\n                    laser.move(to: next); mirrorLaser(.moved(next))\n                }","                for (index,sample) in points.enumerated() {\n                    if let output = laserNib?.append(sample,frame:frame,lifting:gesture.state == .ended && index == points.count-1) {\n                        laser.move(to:output.point,width:output.width); mirrorLaser(.moved(output.point,width:output.width))\n                    }\n                }"]])
with (root / "OwlLuna/Canvas/LaserPointer.swift").open("a") as f:
    f.write("\nstruct LaserInputSample {\n    let point: CGPoint\n    let force: CGFloat\n    let timestamp: TimeInterval\n}\n\n/// Page-relative, causal pressure and nib shaping. Both screens receive exactly\n/// the same finished samples, not independent pressure filters.\nstruct LaserNib {\n    let width: CGFloat\n    private let sensitivity: CGFloat\n    private let sharpness: CGFloat\n    private let flatness: CGFloat\n    private let stabilization: CGFloat\n    private var raw: CGPoint?\n    private var filtered: CGPoint?\n    private var timestamp: TimeInterval?\n    private var travelled: CGFloat = 0\n    private var pressure: CGFloat = 0.45\n    private var diameter: CGFloat?\n\n    init(width: CGFloat, defaults: UserDefaults = .standard) {\n        self.width = max(0.000001,width)\n        func setting(_ key:String, _ fallback:Double) -> CGFloat {\n            let value = defaults.object(forKey:key) == nil ? fallback : defaults.double(forKey:key)\n            return CGFloat(value.isFinite ? min(max(value,0),1) : fallback)\n        }\n        sensitivity = setting(\"owlluna.laser.pressure\",0.5)\n        sharpness = setting(\"owlluna.laser.sharpness\",0.5)\n        flatness = setting(\"owlluna.laser.flatness\",0.3)\n        stabilization = setting(\"owlluna.laser.stabilization\",0.2)\n    }\n\n    mutating func append(_ input:LaserInputSample, frame:CGRect, lifting:Bool) -> (point:CGPoint,width:CGFloat)? {\n        guard frame.width > 0, frame.height > 0, input.point.x.isFinite, input.point.y.isFinite,\n              input.timestamp.isFinite else { return nil }\n        if let timestamp, input.timestamp <= timestamp { return nil }\n        let point = CGPoint(x:(input.point.x-frame.minX)/frame.width,y:(input.point.y-frame.minY)/frame.height)\n        let aspect = frame.height/frame.width\n        let last = raw ?? point\n        let dx = point.x-last.x, dy = (point.y-last.y)*aspect\n        let distance = hypot(dx,dy)\n        if raw != nil && distance*frame.width < 0.015 { return nil }\n        let dt = min(max(input.timestamp-(timestamp ?? input.timestamp-1.0/120),1.0/240),0.05)\n        let speed = distance*frame.width/CGFloat(dt)\n        let alpha = 1-stabilization*0.82/(1+speed/110)\n        let old = filtered ?? point\n        let next = CGPoint(x:old.x+(point.x-old.x)*alpha,y:old.y+(point.y-old.y)*alpha)\n        travelled += hypot(next.x-old.x,(next.y-old.y)*aspect)\n        let force = min(max(input.force.isFinite ? input.force : 0.45,0.02),1)\n        pressure = raw == nil ? force : pressure+(force-pressure)*0.55\n        let angle = distance > 0.000001 ? atan2(dy,dx) : .pi/4\n        let nib = 1-flatness*0.75*(1-abs(sin(angle - .pi / 4)))\n        let forceFactor = 1+sensitivity*(pow(pressure,0.7)-0.5)*1.6\n        let start = 1-sharpness*0.82*max(0,1-travelled/max(width*2.2,0.000001))\n        let end = lifting ? 1-sharpness*0.45 : 1\n        let target = max(0.000001,width*nib*forceFactor*start*end)\n        let result = diameter.map { $0+(target-$0)*0.65 } ?? target\n        raw = point; filtered = next; timestamp = input.timestamp; diameter = result\n        return (next,result)\n    }\n}\n")

# Device feedback: stable Pencil input routing and screen-space eraser sizes.
edit("OwlLuna/Canvas/PageStack.swift", [["        wantsCustomPen(on: slot) && slot.sharpSurface?.isHidden == false &&\n        slot.sharpSurface?.hasRenderableFrame == true","        wantsCustomPen(on: slot)"],["            // Do not change engines midway through a Pencil gesture. A missing\n            // frame is a transient fallback for this stroke only; no preset is changed.\n            guard customPenAllowed(on: slot) else {\n                NSLog(\"OwlLuna custom ink fallback: render surface not ready\")\n                return\n            }","            // Acquire the renderer if it is cold, but keep accepting Pencil samples even if it has not drawn yet.\n            stopFitCamera()\n            refreshSharpSurface(in: slot, immediate: true)"],["            let point = CGPoint(x: p.x / bakedScale, y: p.y / bakedScale)\n            let force = sample.maximumPossibleForce","            let point = CGPoint(x: p.x / max(bakedScale,0.001), y: p.y / max(bakedScale,0.001))\n            let force = sample.maximumPossibleForce"],["customStroke = FountainStrokeBuilder(preset: pen, began: touch.timestamp)","customStroke = FountainStrokeBuilder(preset: pen, began: touch.timestamp, inputScale: max(effectiveScale,0.01))"],["        let diameter = toolbox.eraser.hitWidth\n        let location = touch.location(in: view)\n        drawEraserCursor(at: location, diameter: diameter * effectiveScale)","        let screenDiameter = toolbox.eraser.hitWidth\n        let diameter = screenDiameter / max(effectiveScale,0.01)\n        let location = touch.location(in: view)\n        drawEraserCursor(at: location, diameter: screenDiameter)"],["        canvas.isUserInteractionEnabled = !laserOnly\n        canvas.take(toolbox.tool, ruler: toolbox.isRulerActive, highlighterOnly: toolbox.eraser.highlighterOnly)","        canvas.isUserInteractionEnabled = !laserOnly\n        if toolbox.choice == .eraser && toolbox.eraser.kind == .part {\n            let scale = max(effectiveScale,0.01)\n            let range = Eraser.widths\n            let width = min(max(Double(toolbox.eraser.hitWidth/scale),range.lowerBound),range.upperBound)\n            let tool = PKEraserTool(.fixedWidthBitmap,width:width)\n            canvas.take(tool,ruler:false,highlighterOnly:toolbox.eraser.highlighterOnly)\n        } else {\n            canvas.take(toolbox.tool, ruler: toolbox.isRulerActive, highlighterOnly: toolbox.eraser.highlighterOnly)\n        }"],["        isPinching = false\n        // A gesture that hits the zoom limit without changing scale must not","        isPinching = false\n        defer {\n            if toolbox.choice == .eraser && toolbox.eraser.kind == .part {\n                for canvas in canvases.values { syncTool(canvas) }\n            }\n        }\n        // A gesture that hits the zoom limit without changing scale must not"]])
edit("OwlLuna/Canvas/PageStackViews.swift", [["    private let began: TimeInterval\n    private let creationDate = Date()","    private let began: TimeInterval\n    private let inputScale: CGFloat\n    private let creationDate = Date()"],["    init(preset: ToolPreset, began: TimeInterval) {\n        self.preset = preset\n        self.began = began\n    }","    init(preset: ToolPreset, began: TimeInterval, inputScale: CGFloat = 1) {\n        self.preset = preset\n        self.began = began\n        self.inputScale = max(inputScale,0.01)\n    }"],["        if !points.isEmpty && distance < 0.015 { return }\n        if previousRaw == nil || distance > 0.1 { fountainLastMovementClock = ProcessInfo.processInfo.systemUptime }\n        let speed = distance / dt","        if !points.isEmpty && distance*inputScale < 0.015 { return }\n        if previousRaw == nil || distance*inputScale > 0.1 { fountainLastMovementClock = ProcessInfo.processInfo.systemUptime }\n        let speed = distance*inputScale / dt"]])
edit("OwlLuna/Editor/ToolTray.swift", [["        let center = clamp(activeWidth)\n        let step = max(0.1,center*0.45)","        if currentKey == \"eraser\" { return [6.0,24.0,80.0].map(clamp) }\n        let center = clamp(activeWidth)\n        let step = max(0.1,center*0.45)"],["? (toolbox.eraser.kind == .strokes ? \"eraser-strokes\" : \"eraser-part\") : currentKey","? (toolbox.eraser.kind == .strokes ? \"eraser-screen-strokes\" : \"eraser-screen-part\") : currentKey"]])

# Separate customizable screenshot tool and lasso shape controls.
edit("OwlLuna/Editor/EditorSession.swift", [["    var rectangularLasso = false","    var rectangularLasso = false\n    var rectangularScreenshot = false"]])
edit("OwlLuna/Canvas/PageStack.swift", [["overlay.rectangularLasso = session.rectangularLasso","overlay.rectangularLasso = session.lassoScreenshotMode ? session.rectangularScreenshot : session.rectangularLasso"]])
edit("OwlLuna/Editor/ToolTray.swift", [["case .lasso: return \"lasso\"","case .lasso: return session.lassoScreenshotMode ? \"screenshot\" : \"lasso\""],["        case \"lasso\": return \"Lasso\"","        case \"lasso\": return \"Lasso\"\n        case \"screenshot\": return \"Screenshot\""],["        else if key == \"lasso\" { lassoButton }","        else if key == \"lasso\" { lassoButton }\n        else if key == \"screenshot\" { screenshotButton }"],["                    Button {\n                        session.canvas?.select(nil)\n                        session.canvas?.clearInkSelection()\n                        session.lassoScreenshotMode = true\n                        take(.lasso, named: String(localized: \"Capture Region\"))\n                    } label: { Label(\"Capture Region\",systemImage:\"camera.viewfinder\") }\n                        .buttonStyle(TrayIconStyle(isOn:toolbox.choice == .lasso && session.lassoScreenshotMode))\n                        .accessibilityIdentifier(\"editor.tools.captureRegion\")",""],["    private var lassoButton: some View {","    private var screenshotButton: some View {\n        Button {\n            session.canvas?.select(nil)\n            session.canvas?.clearInkSelection()\n            session.lassoScreenshotMode = true\n            take(.lasso, named: String(localized: \"Capture Region\"))\n        } label: { Label(\"Screenshot\",systemImage:\"camera.viewfinder\") }\n        .buttonStyle(TrayIconStyle(isOn:toolbox.choice == .lasso && session.lassoScreenshotMode))\n        .accessibilityIdentifier(\"editor.tools.captureRegion\")\n    }\n\n    private var lassoButton: some View {"],["ToolPreset.kinds.map(inkKey) + [\"eraser\",\"lasso\",\"laser\"]","ToolPreset.kinds.map(inkKey) + [\"eraser\",\"lasso\",\"screenshot\",\"laser\"]"],["return keys + [\"eraser\",\"lasso\",\"laser\"]","return keys + [\"eraser\",\"lasso\",\"screenshot\",\"laser\"]"]])
edit("OwlLuna/Editor/EditorView.swift", [["                    AnyView(arrangeBar)\n                } else if session.mode == .selecting || session.inkSelectionCount > 0 || Toolbox.shared.choice == .lasso {","                    AnyView(arrangeBar)\n                } else if session.lassoScreenshotMode && Toolbox.shared.choice == .lasso {\n                    AnyView(screenshotBar)\n                } else if session.mode == .selecting || session.inkSelectionCount > 0 || Toolbox.shared.choice == .lasso {"],["    private var inkBar: some View {","    private var screenshotBar: some View {\n        HStack(spacing:0) {\n            arrangeButton(\"Freehand Screenshot\", \"lasso\") { session.rectangularScreenshot = false }\n                .accessibilityAddTraits(!session.rectangularScreenshot ? .isSelected : [])\n            arrangeButton(\"Rectangular Screenshot\", \"rectangle.dashed\") { session.rectangularScreenshot = true }\n                .accessibilityAddTraits(session.rectangularScreenshot ? .isSelected : [])\n        }\n        .floatingBar(leading: Space.x1)\n        .padding(.top, Space.x2)\n        .accessibilityIdentifier(\"editor.screenshot.bar\")\n    }\n\n    private var inkBar: some View {"],["            arrangeButton(session.lassoScreenshotMode ? \"Screenshot On\" : \"Capture Region\", \"camera.viewfinder\") {\n                session.lassoScreenshotMode.toggle()\n            }\n            .accessibilityAddTraits(session.lassoScreenshotMode ? .isSelected : [])","            arrangeButton(\"Capture Region\", \"camera.viewfinder\") {\n                if count > 0 { session.canvas?.copyLassoScreenshot() }\n                else { session.canvas?.clearInkSelection(); session.lassoScreenshotMode = true }\n            }"],["            if count > 0 {\n                arrangeButton(\"Copy Selected Region\", \"doc.on.doc\") { session.canvas?.copyLassoScreenshot() }\n                    .accessibilityIdentifier(\"editor.ink.bar.screenshot\")\n            }",""],["            barRule\n            barDone { if session.mode == .selecting { enter(.writing) } else { session.canvas?.clearInkSelection() } }\n                .accessibilityIdentifier(\"editor.ink.done\")",""]])
edit("OwlLuna/Editor/ToolTray.swift", [["Label(\"Lasso\", systemImage: \"lasso\")","Label(\"Lasso\", systemImage: session.rectangularLasso ? \"rectangle.dashed\" : \"lasso\")"]])

# Whole-page crop with live preview and atomic geometry/ink undo.
edit("OwlLuna/Models/NotebookManifest.swift", [["    var appearanceKey: String {","    var paperCrop: CGRect? {\n        get {\n            guard let a = extra[\"owlPaperCrop\"]?.arrayValue?.compactMap(\\.doubleValue), a.count == 4,\n                  a.allSatisfy(\\.isFinite), a[2] > 0, a[3] > 0 else { return nil }\n            return CGRect(x:a[0],y:a[1],width:a[2],height:a[3])\n        }\n        set { extra[\"owlPaperCrop\"] = newValue.map { .array([$0.minX,$0.minY,$0.width,$0.height].map { .number(Double($0)) }) } }\n    }\n    var originalPaperSize: CGSize? {\n        get {\n            guard let a = extra[\"owlPaperSize\"]?.arrayValue?.compactMap(\\.doubleValue), a.count == 2,\n                  a.allSatisfy(\\.isFinite), a[0] > 0, a[1] > 0 else { return nil }\n            return CGSize(width:a[0],height:a[1])\n        }\n        set { extra[\"owlPaperSize\"] = newValue.map { .array([.number(Double($0.width)),.number(Double($0.height))]) } }\n    }\n\n    // Region of the original paper retained by earlier resize operations.\n    var retainedPaperBounds: CGRect? {\n        get {\n            guard let a = extra[\"owlRetainedPaperBounds\"]?.arrayValue?.compactMap(\\.doubleValue), a.count == 4,\n                  a.allSatisfy(\\.isFinite), a[2] >= 0, a[3] >= 0 else { return nil }\n            return CGRect(x:a[0],y:a[1],width:a[2],height:a[3])\n        }\n        set { extra[\"owlRetainedPaperBounds\"] = newValue.map { .array([$0.minX,$0.minY,$0.width,$0.height].map { .number(Double($0)) }) } }\n    }\n\n    var appearanceKey: String {"],["        let hash = fnv1a(\"\\(backgroundKey)|\\(paperColorRaw)|\\(Int(size.width))x\\(Int(size.height))\\(dayKey)\\(itemsKey)\\(styled ? \"|styled\" : \"\")\")","        let cropKey = paperCrop.map { \"|crop:\\($0)|\\(originalPaperSize ?? size)|\\(String(describing:retainedPaperBounds))\" } ?? \"\"\n        let hash = fnv1a(\"\\(backgroundKey)|\\(paperColorRaw)|\\(Int(size.width))x\\(Int(size.height))\\(dayKey)\\(itemsKey)\\(styled ? \"|styled\" : \"\")\\(cropKey)\")"]])
edit("OwlLuna/Canvas/PageRenderer.swift", [["    static func drawPaper(_ page: NotebookPage, assets: URL, in ctx: CGContext, size: CGSize, night: Bool) {\n        switch page.background {","    static func drawPaper(_ page: NotebookPage, assets: URL, in ctx: CGContext, size: CGSize, night: Bool) {\n        if let crop = page.paperCrop, let originalSize = page.originalPaperSize, page.size.width > 0, page.size.height > 0 {\n            var original = page\n            original.paperCrop = nil; original.originalPaperSize = nil; original.retainedPaperBounds = nil; original.size = originalSize\n            let sx = size.width/page.size.width, sy = size.height/page.size.height\n            ctx.saveGState()\n            ctx.clip(to: CGRect(origin:.zero,size:size))\n            ctx.translateBy(x:-crop.minX*sx,y:-crop.minY*sy)\n            let retained = page.retainedPaperBounds ?? CGRect(origin:.zero,size:originalSize)\n            ctx.clip(to:CGRect(x:retained.minX*sx,y:retained.minY*sy,width:retained.width*sx,height:retained.height*sy))\n            drawPaper(original,assets:assets,in:ctx,size:CGSize(width:originalSize.width*sx,height:originalSize.height*sy),night:night)\n            ctx.restoreGState()\n            return\n        }\n        switch page.background {"]])
edit("OwlLuna/Editor/NotebookDocument.swift", [["import PencilKit\n","import PencilKit\nimport PDFKit\nimport UIKit\n"],["    /// Changes that share a `run`, with no other step between them, are one undo step: a knob slid along, a button held.","    func resizePage(_ id: UUID, to requested: CGRect) async throws {\n        guard !isReadOnly, let index = index(of:id), !pages[index].isBoard else { return }\n        let before = pages[index]\n        let oldBounds = CGRect(origin:.zero,size:before.size)\n        let crop = requested.standardized\n        guard [crop.minX,crop.minY,crop.width,crop.height].allSatisfy(\\.isFinite),\n              crop.width >= 24, crop.height >= 24, crop.width <= 20000, crop.height <= 20000,\n              crop != oldBounds, crop.intersects(oldBounds) else { return }\n        let oldInk = await ink(id)\n        var next = before\n        switch before.background {\n        case .pdf(let file,let pageIndex) where oldBounds.contains(crop) && before.paperCrop == nil:\n            // An inward-only PDF resize preserves the original PDF objects and text.\n            let url = package.assetURL(file)\n            guard let source = PDFDocument(url:url), let sheet = source.page(at:pageIndex) else { throw ImportError.unreadable }\n            let pdfBounds = crop.applying(NotebookFind.transform(of:sheet,to:before.size).inverted()).standardized\n            sheet.setBounds(pdfBounds,for:.cropBox)\n            let output = PDFDocument()\n            output.insert(sheet,at:0)\n            guard let data = output.dataRepresentation() else { throw ImportError.unreadable }\n            let newFile = try await package.writeAsset(data,ext:\"pdf\")\n            next.background = .pdf(file:newFile,index:0)\n            next.paperCrop = nil; next.originalPaperSize = nil; next.retainedPaperBounds = nil\n        case .pdf:\n            // For expansion, write a new vector PDF page with the old paper clipped\n            // to its old bounds. No bitmap or handwriting is baked into the PDF.\n            let assets = package.assetsDirectory\n            let data = UIGraphicsPDFRenderer(bounds:CGRect(origin:.zero,size:crop.size)).pdfData { output in\n                output.beginPage()\n                let ctx = output.cgContext\n                ctx.setFillColor(UIColor.white.cgColor)\n                ctx.fill(CGRect(origin:.zero,size:crop.size))\n                ctx.saveGState()\n                ctx.translateBy(x:-crop.minX,y:-crop.minY)\n                ctx.clip(to:oldBounds)\n                PageRenderer.drawPaper(before,assets:assets,in:ctx,size:before.size,night:false)\n                ctx.restoreGState()\n            }\n            let newFile = try await package.writeAsset(data,ext:\"pdf\")\n            next.background = .pdf(file:newFile,index:0)\n            next.paperCrop = nil; next.originalPaperSize = nil; next.retainedPaperBounds = nil\n        default:\n            let origin = before.paperCrop?.origin ?? .zero\n            let originalSize = before.originalPaperSize ?? before.size\n            let window = crop.offsetBy(dx:origin.x,dy:origin.y)\n            let retained = before.retainedPaperBounds ?? (before.paperCrop ?? CGRect(origin:.zero,size:originalSize)).intersection(CGRect(origin:.zero,size:originalSize))\n            let visible = retained.intersection(window)\n            next.originalPaperSize = originalSize\n            next.paperCrop = window\n            next.retainedPaperBounds = visible.isNull ? .zero : visible\n        }\n        guard let current = self.index(of:id), pages[current].appearanceKey == before.appearanceKey,\n              let currentInk = loadedInk(id), currentInk.dataRepresentation() == oldInk.dataRepresentation() else { throw ImportError.unreadable }\n        next.size = crop.size\n        let move = CGAffineTransform(translationX:-crop.minX,y:-crop.minY)\n        next.items = before.items.filter { $0.boundingBox.intersects(crop) }.map { item in\n            var changed = item; changed.center = item.center.applying(move); return changed\n        }\n        let strokes = oldInk.strokes.filter { $0.renderBounds.intersects(crop) }.map { stroke in\n            var changed = stroke; changed.transform = changed.transform.concatenating(move); return changed\n        }\n        applyPageCrop(next, drawing:PKDrawing(strokes:strokes), restoring:before, previousInk:oldInk)\n    }\n\n    private func applyPageCrop(_ page:NotebookPage, drawing:PKDrawing, restoring before:NotebookPage, previousInk:PKDrawing) {\n        guard let index = index(of:page.id) else { return }\n        var updated = page\n        updated.inkHash = manifest.pages[index].inkHash\n        manifest.pages[index] = updated\n        replaceInk(page.id,with:drawing)\n        structureChanged()\n        undoManager.registerUndo(withTarget:self) { doc in\n            doc.applyPageCrop(before,drawing:previousInk,restoring:page,previousInk:drawing)\n        }\n        undoManager.setActionName(String(localized:\"Resize Page\"))\n    }\n\n    /// Changes that share a `run`, with no other step between them, are one undo step: a knob slid along, a button held."]])
edit("OwlLuna/Editor/EditorView.swift", [["    @State private var confirmingDelete = false","    @State private var confirmingDelete = false\n    @State private var croppingPage: NotebookPage?"],["        .sheet(item: $editingNotes) { target in","        .sheet(item: $croppingPage) { page in\n            WholePageCropSheet(document:document,page:page) { rect in\n                session.canvas?.select(nil)\n                session.canvas?.clearInkSelection()\n                do { try await document.resizePage(page.id,to:rect) }\n                catch { errorMessage = error.localizedDescription }\n            }\n        }\n        .sheet(item: $editingNotes) { target in"],["        Button { Task { await session.duplicatePage(at: session.currentPage) } } label: {","        if let current, !current.isBoard, !document.isReadOnly {\n            Button { croppingPage = current } label: { Label(\"Resize Page…\", systemImage:\"crop\") }\n        }\n        Button { Task { await session.duplicatePage(at: session.currentPage) } } label: {"]])
with (root / "OwlLuna/Editor/EditorView.swift").open("a") as f:
    f.write("\nprivate struct WholePageCropSheet: View {\n    let document: NotebookDocument\n    let page: NotebookPage\n    let apply: (CGRect) async -> Void\n    @Environment(\\.dismiss) private var dismiss\n    @State private var preview: UIImage?\n    @State private var left: CGFloat = 0\n    @State private var right: CGFloat = 1\n    @State private var top: CGFloat = 0\n    @State private var bottom: CGFloat = 1\n    @State private var applying = false\n\n    private var resizedBounds: CGRect {\n        CGRect(x:left*page.size.width,y:top*page.size.height,width:(right-left)*page.size.width,height:(bottom-top)*page.size.height)\n    }\n\n    var body: some View {\n        NavigationStack {\n            VStack(spacing:8) {\n                Text(\"Drag inward to crop, or outward to extend.\")\n                    .font(.subheadline).foregroundStyle(.secondary)\n                GeometryReader { proxy in\n                    let factor = min(max(1,proxy.size.width-48)/(page.size.width*2),max(1,proxy.size.height-48)/(page.size.height*2))\n                    let size = CGSize(width:page.size.width*factor,height:page.size.height*factor)\n                    let original = CGRect(x:size.width/2,y:size.height/2,width:size.width,height:size.height)\n                    let rect = CGRect(x:original.minX+left*size.width,y:original.minY+top*size.height,width:(right-left)*size.width,height:(bottom-top)*size.height)\n                    let visible = original.intersection(rect)\n                    ZStack(alignment:.topLeading) {\n                        Color.clear\n                        Rectangle().fill(Color.white)\n                            .frame(width:rect.width,height:rect.height).position(x:rect.midX,y:rect.midY)\n                        if let preview {\n                            Image(uiImage:preview).resizable()\n                                .frame(width:original.width,height:original.height).position(x:original.midX,y:original.midY)\n                        }\n                        Path { p in\n                            p.addRect(original)\n                            if !visible.isNull { p.addRect(visible) }\n                        }.fill(Color.black.opacity(0.55),style:FillStyle(eoFill:true))\n                        Rectangle().stroke(Color.accentColor,lineWidth:2)\n                            .frame(width:rect.width,height:rect.height).position(x:rect.midX,y:rect.midY)\n                        ForEach(0..<8) { handle in\n                            let horizontal = [-1,0,1,-1,1,-1,0,1][handle]\n                            let vertical = [-1,-1,-1,0,0,1,1,1][handle]\n                            Rectangle().fill(Color.accentColor)\n                                .frame(width:horizontal == 0 ? 24 : 13,height:vertical == 0 ? 24 : 13)\n                                .frame(width:44,height:44)\n                                .contentShape(Rectangle())\n                                .position(x:horizontal < 0 ? rect.minX : horizontal > 0 ? rect.maxX : rect.midX,\n                                          y:vertical < 0 ? rect.minY : vertical > 0 ? rect.maxY : rect.midY)\n                                .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named(\"wholePageResize\")).onChanged { value in\n                                    let x = (value.location.x-original.minX)/max(size.width,1)\n                                    let y = (value.location.y-original.minY)/max(size.height,1)\n                                    let minX = min(1,24/page.size.width), minY = min(1,24/page.size.height)\n                                    if horizontal < 0 { left = max(-0.5,min(min(1-minX,right-minX),x)) }\n                                    if horizontal > 0 { right = min(1.5,max(max(minX,left+minX),x)) }\n                                    if vertical < 0 { top = max(-0.5,min(min(1-minY,bottom-minY),y)) }\n                                    if vertical > 0 { bottom = min(1.5,max(max(minY,top+minY),y)) }\n                                })\n                        }\n                    }\n                    .frame(width:size.width*2,height:size.height*2)\n                    .coordinateSpace(name:\"wholePageResize\")\n                    .frame(maxWidth:.infinity,maxHeight:.infinity)\n                }\n                Text(\"\\(Int(resizedBounds.width.rounded())) × \\(Int(resizedBounds.height.rounded())) pt\")\n                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)\n                Button(\"Reset Bounds\") { left = 0; right = 1; top = 0; bottom = 1 }\n                    .disabled(applying)\n            }\n            .padding(.vertical,12)\n            .navigationTitle(\"Resize Page\")\n            .toolbar {\n                ToolbarItem(placement:.cancellationAction) { Button(\"Cancel\") { dismiss() }.disabled(applying) }\n                ToolbarItem(placement:.confirmationAction) {\n                    Button(\"Apply\") {\n                        applying = true\n                        let rect = resizedBounds\n                        Task { await apply(rect); dismiss() }\n                    }.disabled(applying || preview == nil || resizedBounds == CGRect(origin:.zero,size:page.size))\n                }\n            }\n            .task {\n                let ink = await document.ink(page.id)\n                preview = PageRenderer.image(of:page,ink:ink,assets:document.package.assetsDirectory,width:min(1000,page.size.width*2))\n            }\n            .interactiveDismissDisabled(applying)\n        }\n    }\n}\n")
edit("OwlLuna/Editor/EditorSession.swift", [["    var rectangularLasso = false\n    var rectangularScreenshot = false","    var rectangularLasso = UserDefaults.standard.bool(forKey:\"owlluna.lasso.rectangle\") { didSet { UserDefaults.standard.set(rectangularLasso,forKey:\"owlluna.lasso.rectangle\") } }\n    var rectangularScreenshot = UserDefaults.standard.bool(forKey:\"owlluna.screenshot.rectangle\") { didSet { UserDefaults.standard.set(rectangularScreenshot,forKey:\"owlluna.screenshot.rectangle\") } }"]])

# Pen width presets: one decimal place, including the actual saved value.
edit("OwlLuna/Editor/ToolTray.swift", [["Text(widthDraft.formatted(.number.precision(.fractionLength(0...2))))","Text(widthDraft.formatted(.number.precision(.fractionLength(1))))"],["Slider(value:$widthDraft,in:range)","Slider(value:$widthDraft,in:range,step:0.1)"],["        values[slot] = width\n        changeContext { $0.widths[key] = values }\n        takeWidth(width)","        let rounded = (width*10).rounded()/10\n        values[slot] = rounded\n        changeContext { $0.widths[key] = values }\n        takeWidth(rounded)"]])

# Permit deliberate finger object selection while Pencil is exclusively a laser.
edit("OwlLuna/Canvas/PageStack.swift", [["        contentView.isUserInteractionEnabled = !laserOnly","        contentView.isUserInteractionEnabled = true"],["        canvas.isUserInteractionEnabled = !laserOnly","        for layer in canvas.both { layer.isUserInteractionEnabled = !laserOnly }"],["        if laserOnly {\n            if gestureRecognizer === laserGesture { return true }\n            if gestureRecognizer === itemTap || gestureRecognizer === itemHold || gestureRecognizer === tapeTap ||","        if laserOnly {\n            if gestureRecognizer === laserGesture { return touch.type == .pencil || isPresenting }\n            // itemTap is finger-only. Select an object through the normal lasso transition.\n            if gestureRecognizer === itemTap { return touch.type == .direct && !isPresenting && !laser.isTracking }\n            if gestureRecognizer === itemHold || gestureRecognizer === tapeTap ||"],["if laserOnly && [lassoPan, lassoDrag, lassoTap, inkGrip, itemHold, itemTap, tapeTap, shapePan, heldScroll]","if laserOnly && [lassoPan, lassoDrag, lassoTap, inkGrip, itemHold, tapeTap, shapePan, heldScroll]"],["        guard toolbox.choice != .laser, !session.lassoScreenshotMode, !isOnSelection(gesture), !isFinding, cropView == nil else { return }","        guard !session.lassoScreenshotMode, !isOnSelection(gesture), !isFinding, cropView == nil else { return }\n        if laserOnly {\n            guard gesture === itemTap, !isPresenting, !isLocked, !document.isReadOnly, !laser.isTracking, replay == nil,\n                  let hit = item(at: gesture.location(in: scrollView)) else { return }\n            select(hit)\n            return\n        }"]])

# Independent anchored corner resize and centered rotation, with local-only degree badges.
edit("OwlLuna/Canvas/ItemSelectionView.swift", [["    private let turner = Handle(hold: .turn)","    private let turner = Handle(hold: .turn)\n    private let rotationBadge = RotationAngleBadge()\n    private var rotatingHandle = false"],["        addSubview(turner)\n        turner.addGestureRecognizer(turnPan)","        addSubview(turner)\n        addSubview(rotationBadge)\n        turner.addGestureRecognizer(turnPan)"],["        handle.hold = .both\n        handle.center = layout.corner(.bottomRight)","        handle.hold = .resize\n        handle.center = layout.corner(.bottomRight)"],["        turner.isHidden = true","        turner.isHidden = isEditing"],["        turner.accessibilityValue = item.spokenTurn\n        let stem","        turner.accessibilityValue = item.spokenTurn\n        rotationBadge.isHidden = !rotatingHandle || isEditing\n        rotationBadge.setAngle(item.rotation)\n        rotationBadge.transform = CGAffineTransform(rotationAngle: -item.rotation)\n        rotationBadge.center = CGPoint(x: bounds.midX, y: min(bounds.midY, 28))\n        let stem"],["    private func report(_ changed: PageItem, state: UIGestureRecognizer.State) {\n        let changed = keptOnPage(changed)","    private func report(_ changed: PageItem, state: UIGestureRecognizer.State, preservingCenter: Bool = false) {\n        let changed = preservingCenter ? changed : keptOnPage(changed)"],["    @objc private func dragHandle(_ gesture: GripPan) {\n        guard let superview, let hold = (gesture.view as? Handle)?.hold else { return }\n        if gesture.state == .began { begin() }\n        guard let base else { return }\n        let point = gesture.location(in: superview), start = gesture.start(in: superview), unit = 1 / max(scale, 0.01)\n        (pinch, twist) = Self.change(dragging: hold, of: base, from: CGPoint(x: start.x * unit, y: start.y * unit),\n                                     to: CGPoint(x: point.x * unit, y: point.y * unit), rise: ItemHandleLayout.rise * unit)\n        report(composed(from: base), state: gesture.state)\n    }","    @objc private func dragHandle(_ gesture: GripPan) {\n        guard let superview, let hold = (gesture.view as? Handle)?.hold else { return }\n        if hold == .resize { resizeCorner(.bottomRight, gesture: gesture); return }\n        if gesture.state == .began { begin(); rotatingHandle = true }\n        guard let base else { rotatingHandle = false; rotationBadge.isHidden = true; return }\n        let scale = max(self.scale,0.01)\n        let start = gesture.start(in:superview), point = gesture.location(in:superview)\n        let center = CGPoint(x:base.center.x*scale,y:base.center.y*scale)\n        let from = atan2(start.y-center.y,start.x-center.x)\n        let to = atan2(point.y-center.y,point.x-center.x)\n        var changed = base\n        changed.rotation = Self.snapped(base.rotation + remainder(to-from,2 * .pi))\n        let active = gesture.state == .began || gesture.state == .changed\n        rotatingHandle = active\n        rotationBadge.setAngle(changed.rotation)\n        rotationBadge.isHidden = !active\n        report(changed,state:gesture.state,preservingCenter:true)\n    }"],["        guard let superview, let index = cornerPans.firstIndex(where: { $0 === gesture }) else { return }\n        if gesture.state == .began { begin() }\n        guard let base else { return }\n        let unit = resizeCorners[index].unit","        guard let index = cornerPans.firstIndex(where: { $0 === gesture }) else { return }\n        resizeCorner(resizeCorners[index],gesture:gesture)\n    }\n\n    private func resizeCorner(_ corner: InkHandle, gesture: GripPan) {\n        guard let superview else { return }\n        if gesture.state == .began { begin() }\n        guard let base else { return }\n        let unit = corner.unit"],["        report(resized,state:gesture.state)","        report(resized,state:gesture.state,preservingCenter:true)"],["        handle.onStep = { [weak self] larger in self?.apply(.resize(larger: larger)) }","        handle.onStep = { [weak self] larger in self?.stepCorner(.bottomRight,larger:larger) }"],["            tab.onStep = { [weak self] larger in self?.apply(.resize(larger: larger)) }","            tab.onStep = { [weak self, corner = resizeCorners[index]] larger in self?.stepCorner(corner,larger:larger) }"],["    private func resizeCorner(_ corner: InkHandle, gesture: GripPan) {","    private func stepCorner(_ corner: InkHandle, larger: Bool) {\n        guard base == nil, !isEditing else { return }\n        let unit = corner.unit, held = CGPoint(x:1-unit.x,y:1-unit.y)\n        var changed = item.scaled(by:larger ? ItemStep.growth : 1/ItemStep.growth,limit:max(pageSize.width,pageSize.height)*1.5)\n        changed.center = item.resized(to:changed.size,holding:held).center\n        onChange?(changed,true)\n    }\n\n    private func resizeCorner(_ corner: InkHandle, gesture: GripPan) {"]])
edit("OwlLuna/Canvas/InkHandles.swift", [["        if handle == .bottomRight {\n            let arm = CGPoint(x:start.x-center.x,y:start.y-center.y)\n            let now = CGPoint(x:point.x-center.x,y:point.y-center.y)\n            let factor = Self.bounded(hypot(now.x,now.y)/max(1,hypot(arm.x,arm.y)), side:max(size.width,size.height), most:most)\n            let angle = ItemSelectionView.snapped(turn + atan2(now.y,now.x)-atan2(arm.y,arm.x))-turn\n            return stretching(by:CGSize(width:factor,height:factor),holding:center).concatenating(Self.turning(by:angle,about:center))\n        }\n",""],["        for handle in InkHandle.allCases where handle != .knob {","        for handle in InkHandle.allCases {"],["        case .knob, .bottomRight: CGSize(width: Grip.knob, height: Grip.knob)","        case .knob: CGSize(width: Grip.knob, height: Grip.knob)"],["shape.layer.cornerRadius = handle == .knob || handle == .bottomRight ? size.width / 2 : 2","shape.layer.cornerRadius = handle == .knob ? size.width / 2 : 2"],["        if handle == .knob || handle == .bottomRight {\n            shape.image = UIImage(systemName: handle == .bottomRight ? \"arrow.up.left.and.arrow.down.right\" : \"arrow.clockwise\", withConfiguration: Grip.symbol)","        if handle == .knob {\n            shape.image = UIImage(systemName: \"arrow.clockwise\", withConfiguration: Grip.symbol)"],["case .bottomRight: accessibilityLabel = String(localized: \"Resize and rotate\")","case .bottomRight: accessibilityLabel = String(localized: \"Resize\")"],["            return stretching(by: CGSize(width: factor, height: factor), holding: center)","            return stretching(by: CGSize(width: factor, height: factor), holding: point(CGPoint(x:1-handle.unit.x,y:1-handle.unit.y)))"]])
with (root / "OwlLuna/Canvas/InkHandles.swift").open("a") as f:
    f.write("\n/// Editor chrome only: never inserted into page content, exported drawings, or the HDMI renderer.\nfinal class RotationAngleBadge: UILabel {\n    override init(frame: CGRect) {\n        super.init(frame:CGRect(x:0,y:0,width:66,height:25))\n        textColor = .white\n        backgroundColor = UIColor.black.withAlphaComponent(0.82)\n        font = .monospacedDigitSystemFont(ofSize:13,weight:.semibold)\n        textAlignment = .center\n        layer.cornerRadius = 6\n        clipsToBounds = true\n        isUserInteractionEnabled = false\n        isHidden = true\n        isAccessibilityElement = false\n    }\n    convenience init() { self.init(frame:.zero) }\n    required init?(coder: NSCoder) { fatalError() }\n    func setAngle(_ radians: CGFloat) {\n        let degrees = InkBox(center:.zero,size:.zero,turn:radians).turnedDegrees\n        text = \"\\(degrees)°\"\n    }\n}\n")
edit("OwlLuna/Canvas/InkLasso.swift", [["    private let grips = InkHandle.allCases.filter { $0 != .knob }.map { InkGrip(handle: $0) }","    private let grips = InkHandle.allCases.map { InkGrip(handle: $0) }\n    private let rotationBadge = RotationAngleBadge()\n    var rotatingHandle = false {\n        didSet { if oldValue != rotatingHandle { redraw() } }\n    }"],["        colour()\n        registerForTraitChanges","        addSubview(rotationBadge)\n        colour()\n        registerForTraitChanges"],["                stalk.path = nil\n            } else {","                stalk.path = handled ? stem.cgPath : nil\n                rotationBadge.setAngle(layout.box.turn)\n                let top = layout.box.point(CGPoint(x:0.5,y:0))\n                rotationBadge.center = CGPoint(x:top.x-24*sin(layout.box.turn),y:top.y+24*cos(layout.box.turn))\n            } else {"],["            outlineUnder.path = outline.path","            rotationBadge.isHidden = !rotatingHandle || layout == nil || !handled\n            outlineUnder.path = outline.path"],["    func drop() {\n        lifted.forEach","    func drop() {\n        rotatingHandle = false\n        lifted.forEach"]])
edit("OwlLuna/Canvas/PageStack.swift", [["        overlay.follow(shaping.box.change(dragging: shaping.handle, from: shaping.start, to: stackPoint(inkGrip), most: shaping.most))","        overlay.rotatingHandle = shaping.handle == .knob\n        overlay.follow(shaping.box.change(dragging: shaping.handle, from: shaping.start, to: stackPoint(inkGrip), most: shaping.most))"],["handle == .bottomRight ? String(localized: \"Resize and Rotate\") : handle == .knob ? String(localized: \"Rotate Ink\") : String(localized: \"Resize Ink\")","handle == .knob ? String(localized: \"Rotate Ink\") : String(localized: \"Resize Ink\")"]])

# Shared PDFs imported as new notebooks open in additional tabs when the editor is already open.
edit("OwlLuna/Library/IncomingPDFCard.swift", [["    @ObservationIgnored var toShelf: ([URL]) -> Void = { _ in }","    @ObservationIgnored var toShelf: ([URL]) -> Void = { _ in }\n    @ObservationIgnored var shouldOpenNewTabs: () -> Bool = { false }\n    @ObservationIgnored var newNotebookFolder: () -> FolderRecord? = { nil }\n    @ObservationIgnored var openNewTab: (UUID) -> Void = { _ in }"],["    func makeNotebooks() {\n        toShelf(take())\n    }","    func makeNotebooks(store: LibraryStore? = nil) {\n        let urls = take()\n        guard !urls.isEmpty else { return }\n        guard shouldOpenNewTabs(), let store else { return toShelf(urls) }\n        let folder = newNotebookFolder(), run = PDFImportRun(), tally = Tally()\n        self.run = run\n        run.add(urls) { url, password, progress in\n            defer { IncomingPDFs.discard(url) }\n            let id = try await store.importPDF(from:url,folder:folder,password:password,progress:progress)\n            tally.notebooks.append(id)\n        }\n        Task {\n            await run.finish()\n            // Switch tabs only after the last import/password prompt completes.\n            for id in tally.notebooks { openNewTab(id) }\n        }\n    }"],["        var pages: [UUID] = []","        var pages: [UUID] = []\n        var notebooks: [UUID] = []"],["Button { choose(desk.makeNotebooks) } label: {","Button { choose { desk.makeNotebooks(store:store) } } label: {"]])
edit("OwlLuna/Library/LibraryRootView.swift", [["            incoming.toShelf = { shelfRequests.incomingPDFs += $0 }","            incoming.toShelf = { shelfRequests.incomingPDFs += $0 }\n            incoming.shouldOpenNewTabs = { open != nil && !window.isLeaving }\n            incoming.newNotebookFolder = { folder }\n            incoming.openNewTab = { id in\n                if open != nil && !window.isLeaving {\n                    guard !window.goesToItsWindow(id) else { return }\n                    window.show(OpenNotebook(id:id))\n                    window.active = id\n                } else if open == nil {\n                    openNotebook(id)\n                }\n            }"]])

# Presenter-only suppression of imported PDF hyperlink washes; leave the document and its tap targets intact.
edit("OwlLuna/Editor/ExternalDisplay.swift", [["        sourceContent = .init(page: page, ink: ink, assets: assets, links: links, lifted: lifted)","        var presenterPage = page\n        presenterPage.items.removeAll { $0.isPDFLink }\n        sourceContent = .init(page: presenterPage, ink: ink, assets: assets, links: links, lifted: lifted)"],["        guard live, let source = sourceContent, source.page.id == pageID else { return }\n        if previewObject?.item.id != item.id || retiringObject {","        guard live, let source = sourceContent, source.page.id == pageID else { return }\n        if item.isPDFLink {\n            if previewObject != nil { endItemPreview() }\n            return\n        }\n        if previewObject?.item.id != item.id || retiringObject {"]])

# Pencil contact is independent of any preceding finger contact or scroll gesture.
edit("OwlLuna/Canvas/PageStack.swift", [["    let strokeHold = StrokeHoldRecognizer()","    let strokeHold = StrokeHoldRecognizer()\n    private let pencilInput = IndependentPencilInput()\n    private var suspendedPencilScroll: (pan: Bool, pinch: Bool)?"],["        strokeHold.onRawPencilTouches = { [weak self] touches, event, phase in\n            self?.eraserTouches(touches, event: event, phase: phase)\n            self?.customFountainTouches(touches, event: event, phase: phase)\n        }","        pencilInput.onSamples = { [weak self] touches, event, phase in\n            guard let self else { return }\n            if phase == .began, canDraw, !isModalShowing, !isPresenting, replay == nil,\n               (toolbox.pen?.usesCustomFountain == true || toolbox.choice == .eraser) {\n                cancelCustomStroke()\n                suspendFingerScrollForPencil()\n            }\n            eraserTouches(touches, event: event, phase: phase)\n            customFountainTouches(touches, event: event, phase: phase)\n            if phase == .ended || phase == .cancelled { resumeFingerScrollAfterPencil() }\n        }\n        view.addGestureRecognizer(pencilInput)"],["    private func customFountainTouches(_ touches: Set<UITouch>, event: UIEvent, phase: UITouch.Phase) {","    private func suspendFingerScrollForPencil() {\n        guard suspendedPencilScroll == nil else { return }\n        let pan = scrollView.panGestureRecognizer, pinch = scrollView.pinchGestureRecognizer\n        suspendedPencilScroll = (pan.isEnabled,pinch?.isEnabled ?? false)\n        cancelEndPull()\n        stopFitCamera()\n        let offset = scrollView.contentOffset\n        pan.isEnabled = false\n        pinch?.isEnabled = false\n        scrollView.setContentOffset(offset,animated:false)\n        isPinching = false\n    }\n\n    private func resumeFingerScrollAfterPencil() {\n        guard let saved = suspendedPencilScroll else { return }\n        suspendedPencilScroll = nil\n        scrollView.panGestureRecognizer.isEnabled = saved.pan\n        scrollView.pinchGestureRecognizer?.isEnabled = saved.pinch\n    }\n\n    private func customFountainTouches(_ touches: Set<UITouch>, event: UIEvent, phase: UITouch.Phase) {"],["guard customStroke == nil, canDraw, !isModalShowing, !isPinching, !scrollView.isZooming,","guard customStroke == nil, canDraw, !isModalShowing,"],["guard canDraw, !isModalShowing, !isPinching, !scrollView.isZooming, !isPresenting, replay == nil else {","guard canDraw, !isModalShowing, !isPresenting, replay == nil else {"],["            customStrokePage = slot.page.id\n        }","            customStrokePage = slot.page.id\n            if liveOutput { mirrorPresentation() }\n        }"],["        if gestureRecognizer === itemHold {\n            guard toolbox.choice != .laser, !session.lassoScreenshotMode,","        if touch.type == .direct, suspendedPencilScroll != nil, gestureRecognizer !== strokeHold { return false }\n        if gestureRecognizer === itemHold {\n            guard toolbox.choice != .laser, !session.lassoScreenshotMode,"]])
with (root / "OwlLuna/Canvas/StrokeHold.swift").open("a") as f:
    f.write("\n/** A passive, Pencil-only sample stream. Finger gestures have a separate\n    recognizer lifecycle; an already-down finger cannot consume this Pencil. */\nfinal class IndependentPencilInput: UIGestureRecognizer {\n    var onSamples: ((Set<UITouch>, UIEvent, UITouch.Phase) -> Void)?\n    private weak var tracked: UITouch?\n    init() {\n        super.init(target:nil,action:nil)\n        allowedTouchTypes = [NSNumber(value:UITouch.TouchType.pencil.rawValue)]\n        requiresExclusiveTouchType = false\n        cancelsTouchesInView = false\n        delaysTouchesBegan = false\n        delaysTouchesEnded = false\n    }\n    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {\n        guard tracked == nil, let pencil = touches.first(where: { $0.type == .pencil }) else { return }\n        tracked = pencil\n        onSamples?([pencil],event,.began)\n    }\n    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {\n        guard let tracked, touches.contains(tracked) else { return }\n        onSamples?([tracked],event,.moved)\n    }\n    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {\n        guard let tracked, touches.contains(tracked) else { return }\n        onSamples?([tracked],event,.ended)\n        self.tracked = nil\n        state = .failed\n    }\n    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {\n        guard let tracked, touches.contains(tracked) else { return }\n        onSamples?([tracked],event,.cancelled)\n        self.tracked = nil\n        state = .failed\n    }\n    override func reset() { tracked = nil }\n    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }\n    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }\n}\n")
edit("OwlLuna/Canvas/PageStackLayout.swift", [["    static let margin: CGFloat = 16","    static let margin: CGFloat = 16\n    static let pageGap: CGFloat = 4"],["            defer { y += size.height + Self.margin }","            defer { y += size.height + Self.pageGap }"],["        size = CGSize(width: width, height: max(y, 1))","        size = CGSize(width: width, height: max(y + Self.margin - Self.pageGap, 1))"],["frames[mid].maxY + Self.margin / 2 < y","frames[mid].maxY + Self.pageGap / 2 < y"]])
edit("OwlLuna/Settings/SettingsKeys.swift", [["case .continuous: String(localized: \"Continuous\")","case .continuous: String(localized: \"Vertical Scrolling\")"],["case .single: String(localized: \"One Page at a Time\")","case .single: String(localized: \"Horizontal Page Turning\")"]])

# A common stack-space camera projects every adjacent page at one scale on the HDMI stage.
edit("OwlLuna/Canvas/PageStack.swift", [["    private var mirrored: String?","    private var mirrored: String?\n    private var hdmiLoadingPages = Set<UUID>()"],["    private var presentedPage: Int? {\n        let index = pendingPage ?? session.currentPage","    private var presentedPage: Int? {\n        let focused = liveOutput && !isPresenting ? (customStrokePage ?? erasing?.pageID ?? (laser.isTracking ? laserPageID : nil) ?? session.selection?.pageID) : nil\n        let index = focused.flatMap(index(of:)) ?? pendingPage ?? session.currentPage"],["        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)\n        ExternalDisplay.shared.setViewport","        if liveOutput && !isPresenting && layout.alone == nil && bakedScale > 0 && visible.width > 0 {\n            let camera = CGRect(x:visible.minX,y:visible.minY,width:visible.width,height:visible.width*9/16)\n            let near = camera.insetBy(dx:0,dy:-camera.height*0.5)\n            let range = layout.range(from:near.minY,to:near.maxY) ?? index...index\n            let lifted = session.liftedTapes\n            var sheets: [HDMIStackSheet] = []\n            for i in range where pages.indices.contains(i) && layout.isLaidOut(i,in:pages) {\n                let sheet = pages[i], sheetFrame = layout.frames[i]\n                let ink = erasing?.pageID == sheet.id ? slots[sheet.id]?.canvas?.ink : document.loadedInk(sheet.id)\n                if ink == nil, hdmiLoadingPages.insert(sheet.id).inserted {\n                    Task { [weak self] in\n                        guard let self else { return }\n                        _ = await document.ink(sheet.id)\n                        hdmiLoadingPages.remove(sheet.id)\n                        if liveOutput { mirrorPresentation() }\n                    }\n                }\n                let drawing = ink ?? PKDrawing()\n                let key = \"\\(sheet.thumbnailKey)-\\(sheet.inkRect)-\\(drawing.strokes.count)-\\(ink != nil)-\\(lifted.map(\\.uuidString).sorted().joined())-\\(EvenHighlights.isOn)\"\n                sheets.append(HDMIStackSheet(page:sheet,ink:drawing,frame:sheetFrame,key:key))\n            }\n            ExternalDisplay.shared.prepareStack(sheets,primary:page.id,camera:camera,assets:document.package.assetsDirectory,links:linkTitles,lifted:lifted,by:self)\n        } else {\n            ExternalDisplay.shared.clearStack(by:self)\n        }\n        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)\n        ExternalDisplay.shared.setViewport"]])
edit("OwlLuna/Editor/ExternalDisplay.swift", [["    func setViewport(_ viewport: CGRect, by presenter: AnyObject) {","    func prepareStack(_ sheets: [HDMIStackSheet], primary: UUID, camera: CGRect, assets: URL, links: LinkTitles?, lifted: Set<UUID>, by presenter: AnyObject) {\n        guard presenter === self.presenter else { return }\n        stage?.prepareStack(sheets,primary:primary,camera:camera,assets:assets,links:links,lifted:lifted)\n    }\n\n    func clearStack(by presenter: AnyObject) {\n        guard presenter === self.presenter else { return }\n        stage?.clearStack()\n    }\n\n    func setViewport(_ viewport: CGRect, by presenter: AnyObject) {"],["    private let liveView = LivePageSurface(frame: .zero)","    private var liveView = LivePageSurface(frame: .zero)\n    private var neighborViews: [UUID:LivePageSurface] = [:]\n    private var neighborKeys: [UUID:String] = [:]"],["    private func applyObjectBase() {","    func clearStack() {\n        for surface in neighborViews.values { surface.removeFromSuperview() }\n        neighborViews.removeAll(); neighborKeys.removeAll()\n    }\n\n    func prepareStack(_ sheets: [HDMIStackSheet], primary: UUID, camera: CGRect, assets: URL, links: LinkTitles?, lifted: Set<UUID>) {\n        loadViewIfNeeded()\n        let b = view.bounds, w = min(b.width,b.height*16/9), h = w*9/16\n        guard w > 0, camera.width > 0 else { return }\n        let stage = CGRect(x:b.midX-w/2,y:b.midY-h/2,width:w,height:h)\n        // Reuse the incoming sheet's existing sharp pixels when it becomes primary.\n        if let oldID = liveView.content?.page.id, oldID != primary, let next = neighborViews.removeValue(forKey:primary) {\n            let old = liveView\n            next.onCommittedFrame = old.onCommittedFrame\n            old.onCommittedFrame = nil\n            previewObject?.removeFromSuperview(); previewObject = nil; previewPage = nil\n            waitingForObjectBase = false; retiringObject = false\n            draftStroke = nil; draftDirty = false; old.draftMarker = nil\n            vectorWet.path = nil; wetLayer.path = nil\n            neighborViews[oldID]?.removeFromSuperview()\n            neighborViews[oldID] = old; neighborKeys[oldID] = nil\n            neighborKeys[primary] = nil\n            liveView = next; liveView.telemetry = telemetry\n            liveView.isHidden = false\n        }\n        let keep = Set(sheets.map { $0.page.id }).subtracting([primary])\n        for id in Array(neighborViews.keys) where !keep.contains(id) {\n            neighborViews.removeValue(forKey:id)?.removeFromSuperview(); neighborKeys[id] = nil\n        }\n        for sheet in sheets where sheet.page.id != primary {\n            let id = sheet.page.id, frame = sheet.frame\n            guard frame.width > 0, frame.height > 0 else { continue }\n            let surface: LivePageSurface\n            if let existing = neighborViews[id] { surface = existing }\n            else {\n                surface = LivePageSurface(frame:stage)\n                surface.isOpaque = false; surface.backgroundColor = .clear\n                surface.telemetry = telemetry\n                view.insertSubview(surface,belowSubview:liveView)\n                neighborViews[id] = surface\n            }\n            surface.isOpaque = false; surface.backgroundColor = .clear\n            surface.frame = stage\n            surface.viewport = CGRect(x:(camera.minX-frame.minX)/frame.width,y:(camera.minY-frame.minY)/frame.height,width:camera.width/frame.width,height:camera.height/frame.height)\n            if neighborKeys[id] != sheet.key {\n                var page = sheet.page; page.items.removeAll { $0.isPDFLink }\n                surface.content = .init(page:page,ink:sheet.ink,assets:assets,links:links,lifted:lifted)\n                neighborKeys[id] = sheet.key\n            }\n            surface.isHidden = false\n            _ = surface.presentIfDirty()\n        }\n    }\n\n    private func applyObjectBase() {"],["        let wasDirty = liveView.presentIfDirty()","        var wasDirty = liveView.presentIfDirty()\n        for surface in neighborViews.values { if surface.presentIfDirty() { wasDirty = true } }"],["        liveView.isHidden = false\n        wetPoints.removeAll(keepingCapacity: true)","        liveView.isHidden = false\n        liveView.isOpaque = false; liveView.backgroundColor = .clear\n        wetPoints.removeAll(keepingCapacity: true)"],["        stopLive()\n        live = false","        stopLive()\n        clearStack()\n        live = false"]])
with (root / "OwlLuna/Editor/ExternalDisplay.swift").open("a") as f:
    f.write("\nstruct HDMIStackSheet {\n    let page: NotebookPage\n    let ink: PKDrawing\n    let frame: CGRect\n    let key: String\n}\n")

# Keep page navigation in the toolbar, never over document content.
edit("OwlLuna/Editor/EditorView.swift", [["                        ToolTray(session: session, room: paneWidth, atTop: true, use: use)\n                            .padding(.vertical, 2)\n                            .background(Color.surface)","                        HStack(spacing: 4) {\n                            ToolTray(session: session, room: max(120,paneWidth-116), atTop: true, use: use)\n                                .frame(maxWidth:.infinity,alignment:.leading)\n                            toolbarPageControls\n                        }\n                        .padding(.trailing,8)\n                        .padding(.vertical,2)\n                        .background(Color.surface)"],["                    ToolTray(session: session, room: max(180, paneWidth - bar.buttons - bar.undo - 100 - (showsLeaveBoard ? bar.leaveBoard : 0) - (showsBoardMenu ? 60 : 0)), atTop: true, use: use)\n                        .environment(\\.panelAnchorHeight, 44)","                    HStack(spacing:4) {\n                        ToolTray(session: session, room: max(120, paneWidth - bar.buttons - bar.undo - 216 - (showsLeaveBoard ? bar.leaveBoard : 0) - (showsBoardMenu ? 60 : 0)), atTop: true, use: use)\n                            .environment(\\.panelAnchorHeight,44)\n                        toolbarPageControls\n                    }"],["case .writing: if !inStrip, !(isCompact && session.inkSelectionCount > 0) { ribbons }","case .writing: if !inStrip, !session.showsToolTray, !(isCompact && session.inkSelectionCount > 0) { ribbons }"],["    private var ribbons: some View {","    private var toolbarPageControls: some View {\n        HStack(spacing:2) {\n            bookmarkRibbon\n            ribbon\n        }\n        .fixedSize(horizontal:true,vertical:false)\n    }\n\n    private var ribbons: some View {"],["                .foregroundStyle(marked ? Color.onMustard : Color.textSecondary)\n                .frame(width: 28)\n                .padding(.top, Space.x2)\n                .padding(.bottom, Space.x2 + 28 * RibbonShape.notch)\n                .background { marked ? Color.mustard : Color.surface }\n                .clipShape(RibbonShape())\n                .overlay { if !marked { RibbonShape().stroke(Color.hairline, lineWidth: 1) } }\n                .shadow(color: .black.opacity(marked ? 0.15 : 0.06), radius: 1, y: 1)\n                .frame(width: 44, height: 44, alignment: .top)","                .foregroundStyle(marked ? Color.accentColor : Color.textSecondary)\n                .frame(width: 36,height:44)"],["            VStack(spacing: 0) {\n                // Formatted here: a Text given a format style resolves it through an attributed string, slow on the first open.\n                Text(page.formatted(.number.locale(locale)))\n                    .font(.subheadline.weight(.bold).monospacedDigit())\n                    .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(page)))\n                Text(\"of \\(count)\")\n                    .font(.caption.weight(.medium).monospacedDigit())\n                    .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(count)))\n            }\n            .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: page)\n            .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: count)\n            .foregroundStyle(cloth.onCloth)\n            .padding(.horizontal, Space.x2)\n            .padding(.top, Space.x2)\n            .frame(minWidth: 44)\n            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ribbonWidth = $0 }\n            .padding(.bottom, Space.x2 + ribbonWidth * RibbonShape.notch)\n            .background { cloth.color }\n            .clipShape(RibbonShape())\n            .shadow(color: .black.opacity(0.15), radius: 1, y: 1)","            Text(\"\\(page.formatted(.number.locale(locale))) of \\(count)\")\n                .font(.subheadline.weight(.medium).monospacedDigit())\n                .foregroundStyle(Color.ink)\n                .lineLimit(1)\n                .fixedSize()\n                .padding(.horizontal,6)\n                .frame(minHeight:44)\n                .contentShape(Rectangle())"]])

# Inline selection controls and stable More-based toolbar customization.
edit("OwlLuna/Editor/ToolTray.swift", [["    let room: CGFloat","    let room: CGFloat\n    var inlineSelection: AnyView? = nil"],["    private var contextualCustomization: some View {","    var contextualCustomization: some View {"],["                    if !widths.isEmpty {","                    if let inlineSelection {\n                        rule\n                        inlineSelection\n                    } else if !widths.isEmpty {"],["                    if let pen = toolbox.pen,let ink = pen.inkType {\n                        rule\n                        ForEach(palette(ink)","                    if inlineSelection == nil, let pen = toolbox.pen,let ink = pen.inkType {\n                        rule\n                        ForEach(palette(ink)"],["            Button { customising = true } label: { Label(\"Customise Toolbar\",systemImage:\"slider.horizontal.3\") }\n                .buttonStyle(TrayIconStyle(isOn:customising))\n                .panel(\"Customise Toolbar\",isPresented:$customising) {\n                    ScrollView { contextualCustomization }.scrollBounceBehavior(.basedOnSize)\n                }",""],["                Label(ToolPreset.name(of:ink),systemImage:ToolPreset.symbol(of:ink))","                if ink == .marker {\n                    SeesuMarkerGlyph().frame(width:22,height:22)\n                        .accessibilityLabel(Text(ToolPreset.name(of:ink)))\n                } else {\n                    Label(ToolPreset.name(of:ink),systemImage:ToolPreset.symbol(of:ink))\n                }"]])
with (root / "OwlLuna/Editor/ToolTray.swift").open("a") as f:
    f.write("\nprivate struct SeesuMarkerGlyph: View {\n    var body: some View {\n        Canvas { ctx, size in\n            let u = min(size.width,size.height)/24\n            var p = Path()\n            p.move(to:CGPoint(x:5*u,y:14*u)); p.addLine(to:CGPoint(x:14*u,y:5*u))\n            p.addLine(to:CGPoint(x:20*u,y:11*u)); p.addLine(to:CGPoint(x:11*u,y:20*u)); p.closeSubpath()\n            ctx.stroke(p,with:.foreground,lineWidth:1.6*u)\n            var nib = Path()\n            nib.move(to:CGPoint(x:5*u,y:14*u)); nib.addLine(to:CGPoint(x:2*u,y:19*u))\n            nib.addLine(to:CGPoint(x:5*u,y:22*u)); nib.addLine(to:CGPoint(x:11*u,y:20*u)); nib.closeSubpath()\n            ctx.fill(nib,with:.foreground)\n            var line = Path(); line.move(to:CGPoint(x:12*u,y:22*u)); line.addLine(to:CGPoint(x:22*u,y:22*u))\n            ctx.stroke(line,with:.foreground,lineWidth:2*u)\n        }\n    }\n}\n")
edit("OwlLuna/Editor/EditorView.swift", [["    @State private var ribbonWidth: CGFloat = 44","    @State private var ribbonWidth: CGFloat = 44\n    @State private var showingToolbarCustomization = false"],["ToolTray(session: session, room: max(120,paneWidth-116), atTop: true, use: use)","ToolTray(session: session, room: max(120,paneWidth-116), inlineSelection: inlineSelectionControls, atTop: true, use: use)"],["ToolTray(session: session, room: max(120, paneWidth - bar.buttons - bar.undo - 216 - (showsLeaveBoard ? bar.leaveBoard : 0) - (showsBoardMenu ? 60 : 0)), atTop: true, use: use)","ToolTray(session: session, room: max(120, paneWidth - bar.buttons - bar.undo - 216 - (showsLeaveBoard ? bar.leaveBoard : 0) - (showsBoardMenu ? 60 : 0)), inlineSelection: inlineSelectionControls, atTop: true, use: use)"],["                    AnyView(arrangeBar)\n                } else if session.lassoScreenshotMode && Toolbox.shared.choice == .lasso {\n                    AnyView(screenshotBar)\n                } else if session.mode == .selecting || session.inkSelectionCount > 0 || Toolbox.shared.choice == .lasso {\n                    AnyView(inkBar)","                    if !selectionInToolbar { AnyView(arrangeBar) }\n                } else if session.lassoScreenshotMode && Toolbox.shared.choice == .lasso {\n                    if !selectionInToolbar { AnyView(screenshotBar) }\n                } else if session.mode == .selecting || session.inkSelectionCount > 0 || Toolbox.shared.choice == .lasso {\n                    if !selectionInToolbar { AnyView(inkBar) }"],["    private var toolbarPageControls: some View {","    private var selectionInToolbar: Bool { session.showsToolTray && !isCovered && !inStrip && session.crop == nil }\n\n    private var inlineSelectionControls: AnyView? {\n        guard selectionInToolbar else { return nil }\n        if session.selection != nil { return AnyView(arrangeBar) }\n        if Toolbox.shared.choice == .lasso && session.lassoScreenshotMode { return AnyView(screenshotBar) }\n        if session.mode == .selecting || session.inkSelectionCount > 0 || Toolbox.shared.choice == .lasso { return AnyView(inkBar) }\n        return nil\n    }\n\n    private var toolbarPageControls: some View {"],["        .floatingBar(leading: Space.x1)\n        .padding(.top, Space.x2)\n        .accessibilityIdentifier(\"editor.screenshot.bar\")","        .modifier(SeesuSelectionBarStyle(inline:selectionInToolbar))\n        .accessibilityIdentifier(\"editor.screenshot.bar\")"],["        .floatingBar(leading: Space.x1)\n        .padding(.top, Space.x2)\n        .transition(.move(edge: .top).combined(with: .opacity))\n        .accessibilityElement(children: .contain)\n        .accessibilityLabel(Text(\"Select Ink\"))","        .modifier(SeesuSelectionBarStyle(inline:selectionInToolbar))\n        .accessibilityElement(children: .contain)\n        .accessibilityLabel(Text(\"Select Ink\"))"],["        .floatingBar()\n        .padding(.top, Space.x2)\n        .transition(.move(edge: .top).combined(with: .opacity))\n        .accessibilityElement(children: .contain)\n        .accessibilityLabel(Text(\"Arrange\"))","        .modifier(SeesuSelectionBarStyle(inline:selectionInToolbar))\n        .accessibilityElement(children: .contain)\n        .accessibilityLabel(Text(\"Arrange\"))"],["            OwlLunaMenu { viewRows } label: { Label(\"View\", systemImage: \"eye\") }","            OwlLunaMenu { viewRows } label: { Label(\"View\", systemImage: \"eye\") }\n            Button { showingToolbarCustomization = true } label: { Label(\"Customize Toolbar\",systemImage:\"slider.horizontal.3\") }"],["            .background {\n                Color.desk.ignoresSafeArea()","            .sheet(isPresented:$showingToolbarCustomization) {\n                NavigationStack {\n                    ScrollView {\n                        ToolTray(session:session,room:330,use:use).contextualCustomization\n                    }\n                    .navigationTitle(\"Customize Toolbar\")\n                    .toolbar { ToolbarItem(placement:.confirmationAction) { Button(\"Done\") { showingToolbarCustomization = false } } }\n                }.presentationDetents([.medium,.large])\n            }\n            .background {\n                Color.desk.ignoresSafeArea()"]])
with (root / "OwlLuna/Editor/EditorView.swift").open("a") as f:
    f.write("\nprivate struct SeesuSelectionBarStyle: ViewModifier {\n    let inline: Bool\n    @ViewBuilder func body(content: Content) -> some View {\n        if inline {\n            content.labelStyle(.iconOnly)\n                .buttonStyle(TrayIconStyle())\n                .fixedSize(horizontal:true,vertical:false)\n                .frame(height:44)\n        } else {\n            content.floatingBar(leading:Space.x1)\n                .padding(.top,Space.x2)\n        }\n    }\n}\n")
edit("OwlLuna/Settings/Appearance.swift", [["    case system, light, dark","    case system, light, dark, oledBlack"],["        case .dark: String(localized: \"Dark\")","        case .dark: String(localized: \"Dark\")\n        case .oledBlack: String(localized:\"OLED Black\")"],["        case .dark: .dark","        case .dark, .oledBlack: .dark"],["        for window in windows where window.overrideUserInterfaceStyle != appearance.style {\n            window.overrideUserInterfaceStyle = appearance.style\n        }","        for window in windows {\n            if window.overrideUserInterfaceStyle == appearance.style && appearance.style == .dark {\n                window.overrideUserInterfaceStyle = .light\n            }\n            window.overrideUserInterfaceStyle = appearance.style\n            window.setNeedsLayout()\n        }"]])
with (root / "OwlLuna/Settings/Appearance.swift").open("a") as f:
    f.write("\nextension UIColor {\n    static func seesuSurface(_ asset: String, oled: UInt32) -> UIColor {\n        UIColor { traits in\n            if traits.userInterfaceStyle == .dark && AppAppearance.current() == .oledBlack { return UIColor(hex:oled) }\n            return UIColor(named:asset)?.resolvedColor(with:traits) ?? UIColor.systemBackground.resolvedColor(with:traits)\n        }\n    }\n    static var seesuDesk: UIColor { seesuSurface(\"Desk\",oled:0x000000) }\n    static var seesuSurface: UIColor { seesuSurface(\"Surface\",oled:0x101010) }\n    static var seesuPaper: UIColor { seesuSurface(\"Paper\",oled:0x080808) }\n    static var seesuBoard: UIColor { seesuSurface(\"Board\",oled:0x181818) }\n    static var seesuWell: UIColor { seesuSurface(\"Well\",oled:0x080808) }\n}\nextension Color {\n    static var seesuDesk: Color { Color(uiColor:.seesuDesk) }\n    static var seesuSurface: Color { Color(uiColor:.seesuSurface) }\n    static var seesuPaper: Color { Color(uiColor:.seesuPaper) }\n    static var seesuBoard: Color { Color(uiColor:.seesuBoard) }\n    static var seesuWell: Color { Color(uiColor:.seesuWell) }\n}\n")

# Apply custom chrome colours without changing notebook/document pixels or export colours.
import re, json, plistlib, struct, zlib, math
for p in (root / "OwlLuna").rglob("*.swift"):
    if p.name == "Appearance.swift": continue
    s = p.read_text()
    for name in ("desk", "surface", "paper", "board", "well"):
        s = re.sub(r"\b(Color|UIColor)\."+name+r"\b",lambda m:m.group(1)+".seesu"+name.capitalize(),s)
    p.write_text(s)

# Rebrand localized UI text, keeping legacy lookup keys, storage identifiers, URLs and attribution.
brand = "Seesu Notes"
def display_brand(value):
    return re.sub(r'\b(?:OwlLuna|Jotu\s*Notes)\b', brand, value)
def rebrand_units(node):
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "value" and isinstance(value, str):
                node[key] = display_brand(value)
            else:
                rebrand_units(value)
    elif isinstance(node, list):
        for value in node: rebrand_units(value)
for p in (root / "OwlLuna").rglob("*.xcstrings"):
    data = json.loads(p.read_text())
    strings = data.get("strings", {})
    for key, entry in list(strings.items()):
        rebrand_units(entry)
        renamed = display_brand(key)
        if renamed != key:
            # Preserve existing translations for both old and new source literals.
            source = entry.setdefault("localizations", {}).setdefault(data.get("sourceLanguage", "en"), {})
            source["stringUnit"] = {"state": "translated", "value": renamed}
            strings.setdefault(renamed, entry)
    p.write_text(json.dumps(data, ensure_ascii=False, indent=2))
# Explicit verbatim branding in About and accessibility labels; localized strings use the catalog.
p = root / "OwlLuna/Settings/OwlLunaSettingsView.swift"
s = p.read_text().replace('Text(verbatim: "OwlLuna")', 'Text(verbatim: "Seesu Notes")')
s = s.replace('.accessibilityLabel("OwlLuna")', '.accessibilityLabel("Seesu Notes")')
p.write_text(s)

p = root / "OwlLuna.xcodeproj/project.pbxproj"
s = p.read_text().replace("INFOPLIST_KEY_CFBundleDisplayName = OwlLuna;",'INFOPLIST_KEY_CFBundleDisplayName = "Seesu Notes";')
p.write_text(s)
p = root / "Config/Info.plist"
data = plistlib.loads(p.read_bytes())
data["CFBundleDisplayName"] = brand
data["CFBundleName"] = brand
for key, value in list(data.items()):
    if key.startswith("NS") and key.endswith("UsageDescription") and isinstance(value, str):
        data[key] = display_brand(value)
for key in ("UTExportedTypeDeclarations","UTImportedTypeDeclarations"):
    for item in data.get(key,[]):
        if "UTTypeDescription" in item: item["UTTypeDescription"] = display_brand(item["UTTypeDescription"])
for item in data.get("CFBundleDocumentTypes", []):
    if "CFBundleTypeName" in item: item["CFBundleTypeName"] = display_brand(item["CFBundleTypeName"])
p.write_bytes(plistlib.dumps(data,sort_keys=False))

# New minimal notebook-and-pencil icon, generated as opaque PNGs for each iOS appearance.
def icon_png(path, bg, paper, ink, accent):
    n = 1024
    def rounded(x,y,l,t,r,b,rad):
        dx=max(l+rad-x,0,x-(r-rad)); dy=max(t+rad-y,0,y-(b-rad))
        return dx*dx+dy*dy<=rad*rad
    def segment(x,y,ax,ay,bx,by,r):
        dx=bx-ax; dy=by-ay
        q=max(0,min(1,((x-ax)*dx+(y-ay)*dy)/(dx*dx+dy*dy)))
        return (x-ax-q*dx)**2+(y-ay-q*dy)**2<=r*r
    rows=[]
    for y in range(n):
        row=bytearray([0])
        for x in range(n):
            c=bg
            if rounded(x,y,240,184,784,840,58): c=paper
            if rounded(x,y,270,184,292,840,10): c=accent
            for ly in (365,462,559,656):
                if rounded(x,y,340,ly,675,ly+17,8): c=ink
            if segment(x,y,586,704,811,479,32): c=accent
            if segment(x,y,805,485,843,447,32): c=ink
            if segment(x,y,568,722,590,700,12): c=ink
            row.extend(c)
        rows.append(row)
    def chunk(tag,payload): return struct.pack(">I",len(payload))+tag+payload+struct.pack(">I",zlib.crc32(tag+payload)&0xffffffff)
    path.write_bytes(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",n,n,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(b"".join(rows),9))+chunk(b"IEND",b""))
icons=root/"OwlLuna/Assets.xcassets/AppIcon.appiconset"
icon_png(icons/"AppIcon.png",(28,46,73),(250,250,247),(157,173,189),(67,117,176))
icon_png(icons/"AppIcon-Dark.png",(12,12,14),(45,46,49),(152,153,157),(117,172,244))
icon_png(icons/"AppIcon-Tinted.png",(0,0,0),(200,200,200),(112,112,112),(255,255,255))
