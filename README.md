# Dab

A lightweight, native macOS image editor inspired by Paint.NET's workflow — built with Swift, AppKit, Core Graphics, and Core Image with zero third-party dependencies.

- **~1.8 MB** app bundle, fast launch, dark mode & Retina support
- **Target:** macOS 14+ (Apple Silicon first)

## Features

- **Canvas & Navigation:** Smooth pinch-to-zoom (`5%–3200%`), two-finger pan / Space-drag, transparency checkerboard, high-zoom pixel grid (`⌘'`), toggleable rulers (`⌘⇧U`), magnetic snapping to canvas edges/corners/centers (`⌘;`), and thumbnail document tabs.
- **Layers:** Add, delete, duplicate, drag-to-reorder, merge down, flatten (`⌘⇧F`), import layer from file, flip layer, visibility toggles, opacity slider, and 14 blend modes (*Normal, Multiply, Additive, Color Burn, Color Dodge, Overlay, Soft Light, Hard Light, Difference, Negation, Lighten, Darken, Screen, XOR*).
- **Tools:** Rectangle/Ellipse/Lasso Select (`S` cycles), Magic Wand (Contiguous & Global, tolerance), Move Selected Pixels & Move Selection (`M` cycles) with 8 resize handles + corner rotation + arrow-key nudging, Pan (`H`), Zoom (`Z`), Paint Bucket (`F`), Gradient (`G` — Linear, Reflected, Radial, Diamond; Color & Transparency modes), Paintbrush (`B` — size, hardness, blend mode, tablet pressure), Eraser (`E`), Pencil (`P`), Color Picker (`K`), Clone Stamp (`L`), Recolor (`R`), live draggable on-canvas Text (`T`), Line/Bézier Curve (`O`), and editable Shapes (Rectangle, Rounded Rect, Ellipse, Triangle, Diamond, Pentagon, Hexagon, Star, Arrow).
- **History:** Clickable undo/redo History panel (`⌘Z` / `⌘⇧Z` or `Ctrl+Z` / `Ctrl+Y`) backed by deduplicated LZFSE-compressed layer snapshots.
- **Adjustments:** Auto-Level (`⌘⇧L`), Brightness/Contrast, Hue/Saturation, Exposure, Shadows/Highlights, Temperature/Tint, Levels, Curves, Posterize, Invert (`⌘⇧I`), Black & White (`⌘⇧G`), and Sepia (`⌘⇧E`).
- **Effects (GPU / Async with Live Preview):** Artistic (*Ink Sketch*), Blurs (*Box, Gaussian, Motion, Unfocus, Zoom*), Distort (*Bulge, Crystallize, Pixelate, Twist*), Noise (*Add Noise, Median, Reduce Noise*), Photo (*Glow, Sharpen, Vignette*), Stylize (*Edge Detect, Emboss, Outline*), plus **Repeat Last Effect (`⌘F`)**.
- **Image Operations & I/O:** Resize (`⌘R`), Canvas Size (`⌘⇧R`), Crop to Selection (`⌘⇧X`), Flip & Rotate, clipboard Cut/Copy/Copy Merged/Paste (floating with handles)/Paste into New Layer (`⌘⇧V`)/Paste into New Image (`⌘⌥V`), drag-and-drop import, and export to `.dab` (layered project), `.png`, `.jpg`, `.heic`, `.tiff`, `.bmp`, and `.gif`.

## Building & Running

Requires Xcode (macOS 14+ SDK, Swift 5.9+).

```bash
# Build Dab.app and launch it
./scripts/run.sh

# Or build only without launching
./scripts/run.sh --build-only

# Or open directly in Xcode
open Package.swift
```

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| New / Open / Save / Export | `⌘N` / `⌘O` / `⌘S` / `⌘E` |
| Undo / Redo | `⌘Z` / `⌘⇧Z` (or `Ctrl+Z` / `Ctrl+Y`) |
| Copy / Copy Merged / Paste | `⌘C` / `⌘⇧C` / `⌘V` |
| Paste into New Layer / New Image | `⌘⇧V` / `⌘⌥V` |
| Select All / Deselect / Invert | `⌘A` / `⌘D` (`Esc`) / `⌘I` |
| Zoom In / Out / 100% / Fit | `⌘=` / `⌘-` / `⌘1` / `⌘0` |
| Toggle Pixel Grid / Rulers / Snap | `⌘'` / `⌘⇧U` / `⌘;` |
| Swap / Reset Colors | `X` / `D` |
| Brush Size Smaller / Larger | `[` / `]` |
| Repeat Last Effect | `⌘F` |
