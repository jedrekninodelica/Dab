import AppKit

enum SelectionCombineMode: String, CaseIterable {
    case replace = "Replace"
    case add = "Add (Union)"
    case subtract = "Subtract"
    case intersect = "Intersect"
    case xor = "Invert (XOR)"
}

enum FloodMode: String, CaseIterable {
    case contiguous = "Contiguous"
    case global = "Global"
}

enum GradientStyle: String, CaseIterable {
    case linear = "Linear"
    case linearReflected = "Reflected"
    case radial = "Radial"
    case diamond = "Diamond"
}

enum GradientColorMode: String, CaseIterable {
    case color = "Color"
    case transparency = "Transparency"
}

enum ShapeKind: String, CaseIterable {
    case rectangle = "Rectangle"
    case roundedRect = "Rounded Rect"
    case ellipse = "Ellipse"
    case triangle = "Triangle"
    case diamond = "Diamond"
    case pentagon = "Pentagon"
    case hexagon = "Hexagon"
    case star = "5-Point Star"
    case arrow = "Arrow"
}

enum ToolKind: String, CaseIterable {
    // Selection & Navigation
    case rectSelect = "Rectangle Select"
    case ellipseSelect = "Ellipse Select"
    case lassoSelect = "Lasso Select"
    case magicWand = "Magic Wand"
    case move = "Move Selected Pixels"
    case moveSelection = "Move Selection"
    case pan = "Pan"
    case zoom = "Zoom"

    // Fill & Painting
    case bucketFill = "Paint Bucket"
    case gradient = "Gradient"
    case brush = "Paintbrush"
    case eraser = "Eraser"
    case pencil = "Pencil"
    case colorPicker = "Color Picker"
    case cloneStamp = "Clone Stamp"
    case recolor = "Recolor"

    // Text & Shapes
    case text = "Text"
    case line = "Line / Curve"
    case rectangle = "Shapes"
    case ellipse = "Ellipse"

    var symbolName: String {
        switch self {
        case .rectSelect: return "rectangle.dashed"
        case .ellipseSelect: return "circle.dashed"
        case .lassoSelect: return "lasso"
        case .magicWand: return "wand.and.stars"
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .moveSelection: return "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left"
        case .pan: return "hand.raised.fill"
        case .zoom: return "magnifyingglass"
        case .brush: return "paintbrush.pointed.fill"
        case .pencil: return "pencil"
        case .eraser: return "eraser.fill"
        case .bucketFill: return "drop.fill"
        case .gradient: return "circle.lefthalf.filled"
        case .colorPicker: return "eyedropper.halffull"
        case .cloneStamp: return "square.on.square.dashed"
        case .recolor: return "paintpalette.fill"
        case .line: return "line.diagonal"
        case .rectangle: return "square.on.circle.fill"
        case .ellipse: return "circle.fill"
        case .text: return "textformat"
        }
    }

    /// Paint.NET-inspired color coding so every tool is recognizable at a glance.
    var iconColor: NSColor {
        switch self {
        case .rectSelect, .ellipseSelect, .lassoSelect: return .systemBlue
        case .magicWand: return .systemYellow
        case .move: return .systemGreen
        case .moveSelection: return .systemTeal
        case .pan: return .systemOrange
        case .zoom: return .systemCyan
        case .bucketFill: return .systemIndigo
        case .gradient: return .systemPurple
        case .brush: return .systemOrange
        case .eraser: return .systemPink
        case .pencil: return .systemYellow
        case .colorPicker: return .systemMint
        case .cloneStamp: return .systemBrown
        case .recolor: return .systemPurple
        case .text: return .labelColor
        case .line: return .systemRed
        case .rectangle: return .systemBlue
        case .ellipse: return .systemTeal
        }
    }

    var shortcutKey: String? {
        switch self {
        case .rectSelect: return "s"
        case .magicWand: return "w"
        case .move: return "m"
        case .moveSelection: return "m"
        case .pan: return "h"
        case .zoom: return "z"
        case .brush: return "b"
        case .pencil: return "p"
        case .eraser: return "e"
        case .bucketFill: return "f"
        case .gradient: return "g"
        case .colorPicker: return "k"
        case .cloneStamp: return "l"
        case .recolor: return "r"
        case .line: return "o"
        case .rectangle: return "o"
        case .ellipse: return nil
        case .text: return "t"
        default: return nil
        }
    }

    var isSelectionTool: Bool {
        switch self {
        case .rectSelect, .ellipseSelect, .lassoSelect, .magicWand, .move, .moveSelection:
            return true
        default:
            return false
        }
    }
}

enum ShapeFillMode: String, CaseIterable {
    case outline = "Outline"
    case fill = "Fill"
    case fillAndOutline = "Fill + Outline"
}

final class ToolState {
    var activeTool: ToolKind = .rectSelect {
        didSet {
            if oldValue != activeTool {
                onToolChanged?()
            }
        }
    }

    var primaryColor: NSColor = .black {
        didSet { onColorChange?() }
    }

    var secondaryColor: NSColor = .white {
        didSet { onColorChange?() }
    }

    var brushSize: CGFloat = 12 {
        didSet { onOptionChanged?() }
    }

    /// 0.0 (soft feathered edge) to 1.0 (hard edge)
    var hardness: CGFloat = 0.85 {
        didSet { onOptionChanged?() }
    }

    var antialiasing: Bool = true {
        didSet { onOptionChanged?() }
    }

    var blendMode: LayerBlendMode = .normal {
        didSet { onOptionChanged?() }
    }

    var fillMode: ShapeFillMode = .outline {
        didSet { onOptionChanged?() }
    }

    /// 0...100% tolerance for paint bucket & magic wand
    var tolerance: Int = 25 {
        didSet { onOptionChanged?() }
    }

    var selectionCombineMode: SelectionCombineMode = .replace {
        didSet { onOptionChanged?() }
    }

    var floodMode: FloodMode = .contiguous {
        didSet { onOptionChanged?() }
    }

    var gradientStyle: GradientStyle = .linear {
        didSet { onOptionChanged?() }
    }

    var gradientColorMode: GradientColorMode = .color {
        didSet { onOptionChanged?() }
    }

    var shapeKind: ShapeKind = .rectangle {
        didSet { onOptionChanged?() }
    }

    var fontSize: CGFloat = 36 {
        didSet { onOptionChanged?() }
    }

    var isBold: Bool = false {
        didSet { onOptionChanged?() }
    }

    var isItalic: Bool = false {
        didSet { onOptionChanged?() }
    }

    /// Fires ONLY when `activeTool` changes (safe to rebuild ToolOptionsBar).
    var onToolChanged: (() -> Void)?
    /// Fires when a tool option slider/toggle changes (updates labels/canvas WITHOUT rebuilding sliders).
    var onOptionChanged: (() -> Void)?
    var onColorChange: (() -> Void)?

    func swapColors() {
        let tmp = primaryColor
        primaryColor = secondaryColor
        secondaryColor = tmp
    }

    func resetColors() {
        primaryColor = .black
        secondaryColor = .white
    }
}
