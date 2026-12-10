# HoloDisc

Native macOS studio for designing, previewing, and burning 3D optical holograms onto standard 25 GB single-layer BD-R discs — optionally carrying playable ISO-9660 + Joliet data files on the same disc.

## Features

- **Real-time Metal optical preview** — physically modeled BD-R diffraction grating shader with interactive camera orbit, studio lamp positioning (`Option`-drag), polar guides/snap, and L / Center / R stereo eye preview.
- **True 3D stereo parallax & tilt animation** — multi-viewpoint 1-7PP channel encoding (`StereoParallax3D`, `Sculpted3D`, `CrispHologram`, and multi-frame tilt flipbooks) with per-layer depth staging and shimmer tints.
- **Hybrid playable data discs (Mixtape mode)** — packs real files (`/AUDIO/`, `/VIDEO/`, `/IMAGES/`, `/3D/`, `/LINER/`) into a valid ISO-9660 + Joliet filesystem while filling the optical band with the encoded hologram.
- **Native USB BD-R burner** — direct IOKit `SCSITask` MMC-5 streaming writer with live media ID detection (`CMCMAG BA5`, `VERBATIM`, `RITEK`, etc.), per-spindle spiral straightness calibration, and a built-in Virtual Dry-Run drive for hardware-free testing.
- **Zoetrope top-label studio** — 600 DPI direct-to-disc PNG and 1:1 vector PDF decal export synchronized to turntable RPM and camera shutter speed.
- **Optional BYOK AI tools** — Prompt/Photo → 3D relief (on-device Apple Depth Pro 2 Core ML or Nano Banana 3 via Gemini / Vercel AI Gateway), Meshy text/image → 3D meshes, and AI Disc Designer / Mixtape Curator (ChatGPT sign-in or Gemini `gemini-3.5-flash-lite`).

## Requirements

- macOS 14.0+ (Apple silicon recommended; macOS 15+ required for on-device Depth Pro 2 Core ML)
- Xcode / Swift 6 toolchain
- Optional: USB BD-R writer (e.g. LG BU40N / BP71N) + blank 25 GB BD-R discs for physical burns

## Quick Start

```bash
# Build, ad-hoc sign, and launch HoloDisc.app
./script/build_and_run.sh

# Install Release build into /Applications/HoloDisc.app
./script/build_and_run.sh --install --release

# Run full E2E verification (hygiene check + unit/E2E tests + live GUI launch check)
./script/e2e.sh
```

## Optional API Keys (Bring Your Own Keys)

HoloDisc works completely offline for 3D shapes, STL/OBJ/USDZ/PNG/SVG imports, curved 3D text, Zoetrope decals, hybrid `.iso` export, and burning.

To enable optional cloud AI features, either open **Settings (`⌘,`)** in HoloDisc (stored locally with owner-only `0600` permissions in `~/Library/Application Support/HoloDisc/credentials.json`, avoiding Keychain ACL popups on ad-hoc builds) or export environment variables before launching:

| Feature | Environment Variable |
|---|---|
| Gemini (AI Disc Designer & Image/Depth) | `GEMINI_API_KEY` (or `GOOGLE_API_KEY`) |
| Vercel AI Gateway (optional routing) | `AI_GATEWAY_API_KEY` (or `VERCEL_AI_GATEWAY_API_KEY`) |
| Meshy (Text/Image → 3D mesh) | `MESHY_API_KEY` |
| ChatGPT Plan (Mixtape & AI Disc Designer) | Interactive OAuth sign-in in **Settings (`⌘,`)** |

Set `HOLODISC_SUPPORT_DIR=/path/to/dir` to isolate projects, caches, and credentials (used automatically by `./script/e2e.sh`).

## Project Format

Projects save as `<Name>.holodisc` packages (`org.holodisc.project`) containing `project.json` and content-addressed binary assets under `assets/`. Auto-save and crash recovery live under `~/Library/Application Support/HoloDisc/Projects/`.

## Architecture

| Target | Purpose |
|---|---|
| `CHoloDiscFast` | C hot loops for BD-R EDC, data scrambler, 1-7PP modulation, and radial lookup |
| `CSCSIBurner` | IOKit `SCSITask` MMC-5 optical burner bridge |
| `HoloDiscCore` | Spiral geometry, diffraction & multiview stereo solvers, 3D mesh/depth/text engines, hybrid ISO-9660/Joliet writer, Metal renderer, `OpticalBurner`, Zoetrope exporter, project & credential storage, and optional AI clients |
| `HoloDiscMac` | Native SwiftUI + MetalKit macOS studio app (`Design`, `Animate`, `Mixtape`, `Settings`) |
| `HoloDiscTests` | Unit, optical/channel/ISO, and end-to-end verification tests |

## License

Apache License 2.0 — see [LICENSE](LICENSE).
