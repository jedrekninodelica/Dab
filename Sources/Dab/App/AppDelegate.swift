import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?
    private var repeatEffectMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()

        let controller = MainWindowController()
        mainWindowController = controller
        controller.onLastEffectChanged = { [weak self] title in
            self?.repeatEffectMenuItem?.title = "Repeat \(title)"
            self?.repeatEffectMenuItem?.isEnabled = true
        }

        // Start with a blank 1920x1080 document so the user can draw immediately
        controller.addDocument(DabDocument.makeBlank(title: "Untitled 1"))
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            mainWindowController?.openURL(url)
        }
    }

    // MARK: - Native Menu Bar

    private func setupMenus() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Dab")
        appMenu.addItem(withTitle: "About Dab", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Dab", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Dab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New…", action: #selector(newDocument(_:)), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "Open…", action: #selector(openDocument(_:)), keyEquivalent: "o")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Tab", action: #selector(closeTab(_:)), keyEquivalent: "w")
        fileMenu.addItem(withTitle: "Save", action: #selector(saveDocument(_:)), keyEquivalent: "s")
        let saveAs = fileMenu.addItem(withTitle: "Save As / Export…", action: #selector(saveDocumentAs(_:)), keyEquivalent: "S")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: "Export…", action: #selector(saveDocumentAs(_:)), keyEquivalent: "e")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        let undoItem = editMenu.addItem(withTitle: "Undo", action: #selector(undoEdit(_:)), keyEquivalent: "z")
        undoItem.target = self
        let redoItem = editMenu.addItem(withTitle: "Redo", action: #selector(redoEdit(_:)), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        redoItem.target = self
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(cutEdit(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(copyEdit(_:)), keyEquivalent: "c")
        let copyMerged = editMenu.addItem(withTitle: "Copy Merged", action: #selector(copyMergedEdit(_:)), keyEquivalent: "C")
        copyMerged.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(withTitle: "Paste", action: #selector(pasteEdit(_:)), keyEquivalent: "v")
        let pasteLayer = editMenu.addItem(withTitle: "Paste into New Layer", action: #selector(pasteNewLayerEdit(_:)), keyEquivalent: "V")
        pasteLayer.keyEquivalentModifierMask = [.command, .shift]
        let pasteNew = editMenu.addItem(withTitle: "Paste into New Image", action: #selector(pasteNewImageEdit(_:)), keyEquivalent: "v")
        pasteNew.keyEquivalentModifierMask = [.command, .option]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Fill Selection", action: #selector(fillSelection(_:)), keyEquivalent: "")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Select All", action: #selector(selectAllSelection(_:)), keyEquivalent: "a")
        editMenu.addItem(withTitle: "Deselect", action: #selector(deselectSelection(_:)), keyEquivalent: "d")
        editMenu.addItem(withTitle: "Invert Selection", action: #selector(invertSelection(_:)), keyEquivalent: "i")
        editMenu.addItem(withTitle: "Feather Selection…", action: #selector(featherSelection(_:)), keyEquivalent: "")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Image Menu
        let imageMenuItem = NSMenuItem()
        let imageMenu = NSMenu(title: "Image")
        let cropItem = imageMenu.addItem(withTitle: "Crop to Selection", action: #selector(cropToSelection(_:)), keyEquivalent: "X")
        cropItem.keyEquivalentModifierMask = [.command, .shift]
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Resize…", action: #selector(resizeImage(_:)), keyEquivalent: "r")
        let canvasSizeItem = imageMenu.addItem(withTitle: "Canvas Size…", action: #selector(canvasSize(_:)), keyEquivalent: "R")
        canvasSizeItem.keyEquivalentModifierMask = [.command, .shift]
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Flip Horizontal", action: #selector(flipHorizontal(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Flip Vertical", action: #selector(flipVertical(_:)), keyEquivalent: "")
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Rotate 90° Clockwise", action: #selector(rotate90CW(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Rotate 90° Counter-Clockwise", action: #selector(rotate90CCW(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Rotate 180°", action: #selector(rotate180(_:)), keyEquivalent: "")
        imageMenuItem.submenu = imageMenu
        mainMenu.addItem(imageMenuItem)

        // Layers Menu
        let layersMenuItem = NSMenuItem()
        let layersMenu = NSMenu(title: "Layers")
        let addLayer = layersMenu.addItem(withTitle: "Add New Layer", action: #selector(addLayer(_:)), keyEquivalent: "N")
        addLayer.keyEquivalentModifierMask = [.command, .shift]
        let dupLayer = layersMenu.addItem(withTitle: "Duplicate Layer", action: #selector(duplicateLayer(_:)), keyEquivalent: "D")
        dupLayer.keyEquivalentModifierMask = [.command, .shift]
        layersMenu.addItem(withTitle: "Delete Layer", action: #selector(deleteLayer(_:)), keyEquivalent: "")
        layersMenu.addItem(.separator())
        let mergeDown = layersMenu.addItem(withTitle: "Merge Layer Down", action: #selector(mergeLayerDown(_:)), keyEquivalent: "M")
        mergeDown.keyEquivalentModifierMask = [.command, .shift]
        let flatten = layersMenu.addItem(withTitle: "Flatten", action: #selector(flattenImage(_:)), keyEquivalent: "F")
        flatten.keyEquivalentModifierMask = [.command, .shift]
        layersMenu.addItem(.separator())
        layersMenu.addItem(withTitle: "Import from File…", action: #selector(importLayerFromFile(_:)), keyEquivalent: "")
        layersMenu.addItem(.separator())
        layersMenu.addItem(withTitle: "Flip Layer Horizontal", action: #selector(flipLayerHorizontal(_:)), keyEquivalent: "")
        layersMenu.addItem(withTitle: "Flip Layer Vertical", action: #selector(flipLayerVertical(_:)), keyEquivalent: "")
        layersMenu.addItem(.separator())
        layersMenu.addItem(withTitle: "Move Layer Up", action: #selector(moveLayerUp(_:)), keyEquivalent: "]")
        layersMenu.addItem(withTitle: "Move Layer Down", action: #selector(moveLayerDown(_:)), keyEquivalent: "[")
        layersMenuItem.submenu = layersMenu
        mainMenu.addItem(layersMenuItem)

        // Adjustments Menu
        let adjMenuItem = NSMenuItem()
        let adjMenu = NSMenu(title: "Adjustments")
        let autoLvl = adjMenu.addItem(withTitle: "Auto-Level", action: #selector(autoLevel(_:)), keyEquivalent: "L")
        autoLvl.keyEquivalentModifierMask = [.command, .shift]
        adjMenu.addItem(.separator())
        adjMenu.addItem(withTitle: "Brightness / Contrast…", action: #selector(brightnessContrast(_:)), keyEquivalent: "")
        adjMenu.addItem(withTitle: "Hue / Saturation…", action: #selector(hueSaturation(_:)), keyEquivalent: "")
        adjMenu.addItem(withTitle: "Exposure…", action: #selector(exposure(_:)), keyEquivalent: "")
        adjMenu.addItem(withTitle: "Shadows / Highlights…", action: #selector(shadowsHighlights(_:)), keyEquivalent: "")
        adjMenu.addItem(withTitle: "Temperature / Tint…", action: #selector(temperatureTint(_:)), keyEquivalent: "")
        adjMenu.addItem(withTitle: "Levels…", action: #selector(levels(_:)), keyEquivalent: "")
        adjMenu.addItem(withTitle: "Curves…", action: #selector(curves(_:)), keyEquivalent: "")
        adjMenu.addItem(withTitle: "Posterize…", action: #selector(posterize(_:)), keyEquivalent: "")
        adjMenu.addItem(.separator())
        let invertItem = adjMenu.addItem(withTitle: "Invert Colors", action: #selector(invertColors(_:)), keyEquivalent: "I")
        invertItem.keyEquivalentModifierMask = [.command, .shift]
        let bwItem = adjMenu.addItem(withTitle: "Black and White", action: #selector(blackAndWhite(_:)), keyEquivalent: "G")
        bwItem.keyEquivalentModifierMask = [.command, .shift]
        let sepiaItem = adjMenu.addItem(withTitle: "Sepia", action: #selector(sepia(_:)), keyEquivalent: "E")
        sepiaItem.keyEquivalentModifierMask = [.command, .shift]
        adjMenuItem.submenu = adjMenu
        mainMenu.addItem(adjMenuItem)

        // Effects Menu (Paint.NET submenus + Repeat Last Effect ⌘F)
        let fxMenuItem = NSMenuItem()
        let fxMenu = NSMenu(title: "Effects")
        let repeatItem = fxMenu.addItem(withTitle: "Repeat Last Effect", action: #selector(repeatLastEffect(_:)), keyEquivalent: "f")
        repeatItem.isEnabled = false
        repeatEffectMenuItem = repeatItem
        fxMenu.addItem(.separator())

        let artisticMenu = NSMenu(title: "Artistic")
        artisticMenu.addItem(withTitle: "Ink Sketch", action: #selector(inkSketch(_:)), keyEquivalent: "")
        let artisticItem = NSMenuItem(title: "Artistic", action: nil, keyEquivalent: "")
        artisticItem.submenu = artisticMenu
        fxMenu.addItem(artisticItem)

        let blursMenu = NSMenu(title: "Blurs")
        blursMenu.addItem(withTitle: "Box Blur…", action: #selector(boxBlur(_:)), keyEquivalent: "")
        blursMenu.addItem(withTitle: "Gaussian Blur…", action: #selector(gaussianBlur(_:)), keyEquivalent: "")
        blursMenu.addItem(withTitle: "Motion Blur…", action: #selector(motionBlur(_:)), keyEquivalent: "")
        blursMenu.addItem(withTitle: "Unfocus…", action: #selector(unfocus(_:)), keyEquivalent: "")
        blursMenu.addItem(withTitle: "Zoom Blur…", action: #selector(zoomBlur(_:)), keyEquivalent: "")
        let blursItem = NSMenuItem(title: "Blurs", action: nil, keyEquivalent: "")
        blursItem.submenu = blursMenu
        fxMenu.addItem(blursItem)

        let distortMenu = NSMenu(title: "Distort")
        distortMenu.addItem(withTitle: "Bulge…", action: #selector(bulge(_:)), keyEquivalent: "")
        distortMenu.addItem(withTitle: "Crystallize…", action: #selector(crystallize(_:)), keyEquivalent: "")
        distortMenu.addItem(withTitle: "Pixelate…", action: #selector(pixelate(_:)), keyEquivalent: "")
        distortMenu.addItem(withTitle: "Twist…", action: #selector(twist(_:)), keyEquivalent: "")
        let distortItem = NSMenuItem(title: "Distort", action: nil, keyEquivalent: "")
        distortItem.submenu = distortMenu
        fxMenu.addItem(distortItem)

        let noiseMenu = NSMenu(title: "Noise")
        noiseMenu.addItem(withTitle: "Add Noise…", action: #selector(addNoise(_:)), keyEquivalent: "")
        noiseMenu.addItem(withTitle: "Median", action: #selector(median(_:)), keyEquivalent: "")
        noiseMenu.addItem(withTitle: "Reduce Noise…", action: #selector(reduceNoise(_:)), keyEquivalent: "")
        let noiseItem = NSMenuItem(title: "Noise", action: nil, keyEquivalent: "")
        noiseItem.submenu = noiseMenu
        fxMenu.addItem(noiseItem)

        let photoMenu = NSMenu(title: "Photo")
        photoMenu.addItem(withTitle: "Glow…", action: #selector(glow(_:)), keyEquivalent: "")
        photoMenu.addItem(withTitle: "Sharpen…", action: #selector(sharpen(_:)), keyEquivalent: "")
        photoMenu.addItem(withTitle: "Vignette…", action: #selector(vignette(_:)), keyEquivalent: "")
        let photoItem = NSMenuItem(title: "Photo", action: nil, keyEquivalent: "")
        photoItem.submenu = photoMenu
        fxMenu.addItem(photoItem)

        let stylizeMenu = NSMenu(title: "Stylize")
        stylizeMenu.addItem(withTitle: "Edge Detect…", action: #selector(edgeDetect(_:)), keyEquivalent: "")
        stylizeMenu.addItem(withTitle: "Emboss…", action: #selector(emboss(_:)), keyEquivalent: "")
        stylizeMenu.addItem(withTitle: "Outline…", action: #selector(outline(_:)), keyEquivalent: "")
        let stylizeItem = NSMenuItem(title: "Stylize", action: nil, keyEquivalent: "")
        stylizeItem.submenu = stylizeMenu
        fxMenu.addItem(stylizeItem)

        fxMenuItem.submenu = fxMenu
        mainMenu.addItem(fxMenuItem)

        // View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Zoom In", action: #selector(zoomIn(_:)), keyEquivalent: "=")
        viewMenu.addItem(withTitle: "Zoom Out", action: #selector(zoomOut(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "Actual Size", action: #selector(zoomToActualSize(_:)), keyEquivalent: "1")
        viewMenu.addItem(withTitle: "Zoom to Fit", action: #selector(zoomToFit(_:)), keyEquivalent: "0")
        viewMenu.addItem(.separator())
        let gridItem = viewMenu.addItem(withTitle: "Show Pixel Grid", action: #selector(togglePixelGrid(_:)), keyEquivalent: "'")
        gridItem.state = .on
        let rulerItem = viewMenu.addItem(withTitle: "Show Rulers", action: #selector(toggleRulers(_:)), keyEquivalent: "u")
        rulerItem.keyEquivalentModifierMask = [.command, .shift]
        rulerItem.state = .on
        let snapItem = viewMenu.addItem(withTitle: "Snap to Edges & Center", action: #selector(toggleSnap(_:)), keyEquivalent: ";")
        snapItem.state = .on
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Menu Actions

    @objc private func newDocument(_ sender: Any?) {
        mainWindowController?.showNewDocumentDialog()
    }

    @objc private func openDocument(_ sender: Any?) {
        mainWindowController?.openDocumentPanel()
    }

    @objc private func saveDocument(_ sender: Any?) {
        mainWindowController?.saveActiveDocument()
    }

    @objc private func saveDocumentAs(_ sender: Any?) {
        mainWindowController?.saveActiveDocumentAs()
    }

    @objc private func closeTab(_ sender: Any?) {
        mainWindowController?.closeActiveTab()
    }

    @objc private func zoomIn(_ sender: Any?) {
        mainWindowController?.zoomInAction(sender)
    }

    @objc private func zoomOut(_ sender: Any?) {
        mainWindowController?.zoomOutAction(sender)
    }

    @objc private func zoomToActualSize(_ sender: Any?) {
        mainWindowController?.zoomToActualSizeAction(sender)
    }

    @objc private func zoomToFit(_ sender: Any?) {
        mainWindowController?.zoomToFitAction(sender)
    }

    @objc private func togglePixelGrid(_ sender: Any?) {
        mainWindowController?.togglePixelGridAction(sender)
    }

    @objc private func toggleRulers(_ sender: Any?) {
        mainWindowController?.toggleRulersAction(sender)
    }

    @objc private func toggleSnap(_ sender: Any?) {
        mainWindowController?.toggleSnapAction(sender)
    }

    @objc private func addLayer(_ sender: Any?) {
        mainWindowController?.addLayerAction(sender)
    }

    @objc private func deleteLayer(_ sender: Any?) {
        mainWindowController?.deleteLayerAction(sender)
    }

    @objc private func duplicateLayer(_ sender: Any?) {
        mainWindowController?.duplicateLayerAction(sender)
    }

    @objc private func moveLayerUp(_ sender: Any?) {
        mainWindowController?.moveLayerUpAction(sender)
    }

    @objc private func moveLayerDown(_ sender: Any?) {
        mainWindowController?.moveLayerDownAction(sender)
    }

    @objc private func mergeLayerDown(_ sender: Any?) {
        mainWindowController?.mergeLayerDownAction(sender)
    }

    @objc private func flattenImage(_ sender: Any?) {
        mainWindowController?.flattenImageAction(sender)
    }

    @objc private func importLayerFromFile(_ sender: Any?) {
        mainWindowController?.importLayerFromFileAction(sender)
    }

    @objc private func flipLayerHorizontal(_ sender: Any?) {
        mainWindowController?.flipLayerHorizontalAction(sender)
    }

    @objc private func flipLayerVertical(_ sender: Any?) {
        mainWindowController?.flipLayerVerticalAction(sender)
    }

    @objc private func selectAllSelection(_ sender: Any?) {
        mainWindowController?.selectAllAction(sender)
    }

    @objc private func deselectSelection(_ sender: Any?) {
        mainWindowController?.deselectAction(sender)
    }

    @objc private func invertSelection(_ sender: Any?) {
        mainWindowController?.invertSelectionAction(sender)
    }

    @objc private func featherSelection(_ sender: Any?) {
        mainWindowController?.featherSelectionAction(sender)
    }

    @objc private func undoEdit(_ sender: Any?) {
        mainWindowController?.undoAction(sender)
    }

    @objc private func redoEdit(_ sender: Any?) {
        mainWindowController?.redoAction(sender)
    }

    @objc private func brightnessContrast(_ sender: Any?) {
        mainWindowController?.brightnessContrastAction(sender)
    }

    @objc private func hueSaturation(_ sender: Any?) {
        mainWindowController?.hueSaturationAction(sender)
    }

    @objc private func levels(_ sender: Any?) {
        mainWindowController?.levelsAction(sender)
    }

    @objc private func curves(_ sender: Any?) {
        mainWindowController?.curvesAction(sender)
    }

    @objc private func invertColors(_ sender: Any?) {
        mainWindowController?.invertColorsAction(sender)
    }

    @objc private func blackAndWhite(_ sender: Any?) {
        mainWindowController?.blackAndWhiteAction(sender)
    }

    @objc private func sepia(_ sender: Any?) {
        mainWindowController?.sepiaAction(sender)
    }

    @objc private func autoLevel(_ sender: Any?) {
        mainWindowController?.autoLevelAction(sender)
    }

    @objc private func exposure(_ sender: Any?) {
        mainWindowController?.exposureAction(sender)
    }

    @objc private func shadowsHighlights(_ sender: Any?) {
        mainWindowController?.shadowsHighlightsAction(sender)
    }

    @objc private func posterize(_ sender: Any?) {
        mainWindowController?.posterizeAction(sender)
    }

    @objc private func temperatureTint(_ sender: Any?) {
        mainWindowController?.temperatureTintAction(sender)
    }

    @objc private func gaussianBlur(_ sender: Any?) {
        mainWindowController?.gaussianBlurAction(sender)
    }

    @objc private func sharpen(_ sender: Any?) {
        mainWindowController?.sharpenAction(sender)
    }

    @objc private func addNoise(_ sender: Any?) {
        mainWindowController?.noiseAction(sender)
    }

    @objc private func pixelate(_ sender: Any?) {
        mainWindowController?.pixelateAction(sender)
    }

    @objc private func vignette(_ sender: Any?) {
        mainWindowController?.vignetteAction(sender)
    }

    @objc private func repeatLastEffect(_ sender: Any?) {
        mainWindowController?.repeatLastEffectAction(sender)
    }

    @objc private func boxBlur(_ sender: Any?) { mainWindowController?.boxBlurAction(sender) }
    @objc private func motionBlur(_ sender: Any?) { mainWindowController?.motionBlurAction(sender) }
    @objc private func zoomBlur(_ sender: Any?) { mainWindowController?.zoomBlurAction(sender) }
    @objc private func unfocus(_ sender: Any?) { mainWindowController?.unfocusAction(sender) }
    @objc private func bulge(_ sender: Any?) { mainWindowController?.bulgeAction(sender) }
    @objc private func crystallize(_ sender: Any?) { mainWindowController?.crystallizeAction(sender) }
    @objc private func twist(_ sender: Any?) { mainWindowController?.twistAction(sender) }
    @objc private func median(_ sender: Any?) { mainWindowController?.medianAction(sender) }
    @objc private func reduceNoise(_ sender: Any?) { mainWindowController?.reduceNoiseAction(sender) }
    @objc private func glow(_ sender: Any?) { mainWindowController?.glowAction(sender) }
    @objc private func inkSketch(_ sender: Any?) { mainWindowController?.inkSketchAction(sender) }
    @objc private func edgeDetect(_ sender: Any?) { mainWindowController?.edgeDetectAction(sender) }
    @objc private func emboss(_ sender: Any?) { mainWindowController?.embossAction(sender) }
    @objc private func outline(_ sender: Any?) { mainWindowController?.outlineAction(sender) }

    @objc private func resizeImage(_ sender: Any?) {
        mainWindowController?.resizeImageAction(sender)
    }

    @objc private func canvasSize(_ sender: Any?) {
        mainWindowController?.canvasSizeAction(sender)
    }

    @objc private func cropToSelection(_ sender: Any?) {
        mainWindowController?.cropToSelectionAction(sender)
    }

    @objc private func flipHorizontal(_ sender: Any?) {
        mainWindowController?.flipHorizontalAction(sender)
    }

    @objc private func flipVertical(_ sender: Any?) {
        mainWindowController?.flipVerticalAction(sender)
    }

    @objc private func rotate90CW(_ sender: Any?) {
        mainWindowController?.rotate90CWAction(sender)
    }

    @objc private func rotate90CCW(_ sender: Any?) {
        mainWindowController?.rotate90CCWAction(sender)
    }

    @objc private func rotate180(_ sender: Any?) {
        mainWindowController?.rotate180Action(sender)
    }

    @objc private func cutEdit(_ sender: Any?) {
        mainWindowController?.cutAction(sender)
    }

    @objc private func copyEdit(_ sender: Any?) {
        mainWindowController?.copyAction(sender)
    }

    @objc private func copyMergedEdit(_ sender: Any?) {
        mainWindowController?.copyMergedAction(sender)
    }

    @objc private func pasteEdit(_ sender: Any?) {
        mainWindowController?.pasteAction(sender)
    }

    @objc private func pasteNewImageEdit(_ sender: Any?) {
        mainWindowController?.pasteIntoNewImageAction(sender)
    }

    @objc private func pasteNewLayerEdit(_ sender: Any?) {
        mainWindowController?.pasteIntoNewLayerAction(sender)
    }

    @objc private func fillSelection(_ sender: Any?) {
        mainWindowController?.fillSelectionAction(sender)
    }
}
