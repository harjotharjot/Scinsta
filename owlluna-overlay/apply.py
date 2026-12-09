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
                    if session.showsToolTray, !isCovered, !inStrip {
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
'''    private func smoothFitPage() {
        guard !pages.isEmpty, layout.frames.indices.contains(currentPage), !isSolo,
              !UIAccessibility.isReduceMotionEnabled else { fit(.page); return }
        let frame = layout.frames[currentPage].scaled(by: bakedScale)
        let area = readableArea
        let target = min(fitZoom(.page, page: currentPage), maximumZoom)
        minimumZoom = min(minimumZoom, target)
        scrollView.minimumZoomScale = min(scrollView.minimumZoomScale, target / zoom)
        let scale = max(target / zoom, 0.001)
        let size = CGSize(width: scrollView.bounds.width / scale, height: scrollView.bounds.height / scale)
        let origin = CGPoint(x: frame.midX - area.midX / scale, y: frame.midY - area.midY / scale)
        scrollView.zoom(to: CGRect(origin: origin, size: size), animated: true)
    }

    func fit(_ fit: PageFit) {'''),
('''        let inset = scrollView.contentInset
        catchUpWithWidth()
        bake(zoom: before / fitScale)
        let ratio = bakedScale / before
        scrollView.contentOffset = clamped(CGPoint(x: (offset.x + inset.left) * ratio - scrollView.contentInset.left,
                                                   y: (offset.y + inset.top) * ratio - scrollView.contentInset.top))''',
'''        let area = readableArea
        let anchor = CGPoint(x: (offset.x + area.midX) / before, y: (offset.y + area.midY) / before)
        catchUpWithWidth()
        bake(zoom: before / fitScale)
        let newArea = readableArea
        let desired = CGPoint(x: anchor.x * bakedScale - newArea.midX, y: anchor.y * bakedScale - newArea.midY)
        let target = clamped(desired)
        scrollView.contentOffset = desired
        scrollView.setContentOffset(target, animated: !UIAccessibility.isReduceMotionEnabled && hypot(target.x-desired.x, target.y-desired.y) > 1)''')
])
print("Applied verified OwlLuna source transformations.")

edit("OwlLuna/Models/ToolPreset.swift", [["    var width: Double\n\n    init(id:","    var width: Double\n    var tipSharpness: Double? = nil\n    var tipFlatness: Double? = nil\n\n    init(id:"]])

edit("OwlLuna/Editor/PenOptions.swift", [["            if ink == .marker { evenColour }","            if [.pen, .monoline, .fountainPen].contains(ink) {\n                VStack(alignment: .leading, spacing: 3) {\n                    Text(\"Tip Sharpness\")\n                    Slider(value: Binding(get: { pen.tipSharpness ?? 0 }, set: { value in\n                        toolbox.changePen(id) { $0.tipSharpness = value }\n                    }), in: 0...1)\n                    Text(\"Tip Flatness\")\n                    Slider(value: Binding(get: { pen.tipFlatness ?? 0 }, set: { value in\n                        toolbox.changePen(id) { $0.tipFlatness = value }\n                    }), in: 0...1)\n                }\n            }\n            if ink == .marker { evenColour }"]])

edit("OwlLuna/Canvas/PageStack.swift", [["        let level = LineSmoothness.current\n        guard level != .standard, let drawn, canvas.tool is PKInkingTool, !canvas.rulerIsOut, !document.isReadOnly,\n              let reshaped = LineSmoothing.reshaped(drawn, level, zoom: canvas.zoomScale) else { return }\n        canvas.hold(reshaped, for: drawn)","        let level = LineSmoothness.current\n        guard let drawn, canvas.tool is PKInkingTool, !canvas.rulerIsOut, !document.isReadOnly else { return }\n        let smoothed = LineSmoothing.reshaped(drawn, level, zoom: canvas.zoomScale)\n        let tipped = toolbox.pen.flatMap { PenTipProfile.apply(to: smoothed ?? drawn, preset: $0) }\n        if let changed = tipped ?? smoothed { canvas.hold(changed, for: drawn) }"]])
