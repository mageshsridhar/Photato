# Photato

Minimal Apple-style photography framing app for Mac, iPad, and iPhone.

Reads EXIF metadata (`Device`, `Lens`, `Aperture`, `Shutter speed`, `ISO`) directly from your photos, renders them on a clean `3:4` (`1080 × 1440`) Instagram-ready mat with a single-line two-group Ribbon and automatic phone/camera icon detection, supports 1:1 drag/zoom cropping, and keeps a local non-destructive gallery.

## Setup

```bash
xcodegen generate
open Photato.xcodeproj
```

## Tests

```bash
swift test --package-path Packages/PhotatoCore
```
