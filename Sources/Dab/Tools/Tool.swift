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

    // Drawing & Painting
    case brush = "Brush"
    case pencil = "Pencil"
    case eraser = "Eraser"
    case bucketFill = "Paint Bucket"
    case colorPicker = "Color Picker"
    case line = "Line"
    case rectangle = "Rectangle"
    case ellipse = "Ellipse"
    case text = "Text"

    var symbolName: String {
        switch self {
        case .rectSelect: return "rectangle.dashed"
        case .ellipseSelect: return "circle.dashed"
        case .lassoSelect: return "lasso"
        case .magicWand: return "wand.and.stars"
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .moveSelection: return "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left"
        case .pan: return "hand.raised"
        case .zoom: return "magnifyingglass"
        case .brush: return "paintbrush.pointed"
        case .pencil: return "pencil"
        case .eraser: return "eraser"
        case .bucketFill: return "drop.fill"
        case .colorPicker: return "eyedropper"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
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
        case .colorPicker: return "k"
        case .line: return "l"
        case .rectangle: return "r"
        case .ellipse: return "o"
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
        didSet { onChange?() }
    }

    var primaryColor: NSColor = .black {
        didSet { onColorChange?() }
    }

    var secondaryColor: NSColor = .white {
        didSet { onColorChange?() }
    }

    var brushSize: CGFloat = 12 {
        didSet { onChange?() }
    }

    /// 0.0 (soft feathered edge) to 1.0 (hard edge)
    var hardness: CGFloat = 0.85 {
        didSet { onChange?() }
    }

    var antialiasing: Bool = true {
        didSet { onChange?() }
    }

    var blendMode: LayerBlendMode = .normal {
        didSet { onChange?() }
    }

    var fillMode: ShapeFillMode = .outline {
        didSet { onChange?() }
    }

    /// 0...100% tolerance for paint bucket & magic wand
    var tolerance: Int = 25 {
        didSet { onChange?() }
    }

    var selectionCombineMode: SelectionCombineMode = .replace {
        didSet { onChange?() }
    }

    var floodMode: FloodMode = .contiguous {
        didSet { onChange?() }
    }

    var fontSize: CGFloat = 36 {
        didSet { onChange?() }
    }

    var isBold: Bool = false {
        didSet { onChange?() }
    }

    var isItalic: Bool = false {
        didSet { onChange?() }
    }

    var onChange: (() -> Void)?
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
