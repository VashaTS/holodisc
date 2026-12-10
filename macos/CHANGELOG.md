# Changelog

All notable changes to HoloDisc are documented in this file. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [2.0.0] - 2026-12-10

### Added
- Native SwiftUI + MetalKit macOS studio (`Design`, `Animate`, `Mixtape`) with real-time BD-R diffraction preview and camera axis locking.
- True binocular 3D stereo parallax encoding (`StereoParallax3D`), sculpted relief (`Sculpted3D`), crisp 2D holograms, and multi-frame tilt flipbooks.
- Direct IOKit `SCSITask` MMC-5 BD-R writer with live media ID detection (`CMCMAG BA5`, `VERBATIM`, `RITEK`), per-spindle spiral straightness calibration, Smart Outer-Ring Trim, and Virtual Dry-Run mode.
- Hybrid playable ISO-9660 + Joliet filesystem writer (`Mixtape` mode) with automatic file sorting into `/Audio/`, `/Video/`, `/Images/`, `/3D/`, and `/Extras/`.
- 3D Gaussian Splat importer (`.ply` and `.splat`), STL/OBJ/USDZ mesh import, curved 3D text, and 600 DPI / vector PDF Zoetrope top-label decal exporter.
- Optional BYOK AI tools: on-device Apple Depth Pro 2 Core ML & Nano Banana 3 depth/normal relief, Meshy 3D, unified Antigravity / Codex / Claude onboarding, AI Disc Designer with visual analysis, and Multi-Agent Pre-Burn Review.
- Four bundled photorealistic Real-BD-R macOS app icons (`Cat Scan` default) with live Dock switching in Settings (`⌘,`).
- Open-source hygiene gate (`./script/e2e.sh`), `SECURITY.md`, `CONTRIBUTING.md`, `ARCHITECTURE.md`, `THIRD_PARTY_NOTICES.md`, and reproducible release packager (`./script/release.sh`).
