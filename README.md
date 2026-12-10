# HoloDisc

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-0EA5E9?style=flat-square)](LICENSE)
[![Release](https://img.shields.io/github/v/release/blosmo/holodisc?style=flat-square&color=8B5CF6)](https://github.com/blosmo/holodisc/releases/latest)
[![macOS 14+ Apple Silicon](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple&logoColor=white)](https://github.com/blosmo/holodisc/releases/latest)
[![GitHub Stars](https://img.shields.io/github/stars/blosmo/holodisc?style=flat-square&color=F59E0B)](https://github.com/blosmo/holodisc/stargazers)
[![Local-First: Zero Telemetry](https://img.shields.io/badge/Local--First-Zero%20Telemetry-10B981?style=flat-square)](https://www.holodisc.app/privacy/)

**Burn real 3D rainbow holograms onto blank 25 GB Blu-ray discs** using an off-the-shelf USB Blu-ray writer. A Windows 10/11 studio in `windows/` runs the same encoder, and the CLI can also target DVD±R and CD-R (lower quality than BD-R).

Every bright pixel on a HoloDisc is a physical diffraction grating etched directly into the disc's `0.32 µm` ISO/IEC 30190 `1-7PP` spiral data track, splitting white LED light into full-spectrum 3D depth and smooth horizontal stereo parallax—no lasers or optical tables required.

Website: [holodisc.vercel.app](https://www.holodisc.app) · [Recommended Hardware Kit](https://www.holodisc.app/#hardware)

<p align="center">
  <img src="macos/docs/media/holodisc-studio.png" width="900" alt="HoloDisc macOS Metal Studio showing a real-time 3D Blu-ray hologram preview, layer stack, and optical inspector" />
</p>

---

## Download for macOS

- **Direct download:** [HoloDisc-macOS.dmg](https://github.com/blosmo/holodisc/releases/latest/download/HoloDisc-macOS.dmg) (Apple Silicon, macOS 14.0+)
- **All releases:** [GitHub Releases](https://github.com/blosmo/holodisc/releases)

---

## Build from Source

### Native macOS Studio (`macos/`)

Requires macOS 14.0+ and Xcode / Swift 6 toolchain:

```bash
cd macos

# Build, ad-hoc sign, and launch HoloDisc.app
./script/build_and_run.sh

# Install Release build into /Applications/HoloDisc.app
./script/build_and_run.sh --install --release

# Run full E2E verification (hygiene checks, Swift tests, and GUI smoke test)
./script/e2e.sh
```

See [macos/README.md](macos/README.md) for architecture details, `.holodisc` project bundles, and optional Bring-Your-Own-Key (BYOK) AI configuration (Apache-2.0 Depth Anything V2 Core ML, Gemini, Meshy 3D, ChatGPT).

### CLI & optical encoder (`src/bd/`, `src/cli/`)

Requires Node.js 22+. The repo's `.npmrc` sets `legacy-peer-deps=true` so install succeeds on npm 10.

```bash
npm install
npm test
npm run typecheck
npm run holodisc -- --help
npm run holodisc -- media
npm run holodisc -- encode --media bd --model star --clusters 64 --out holodisc.iso
```

`--media bd`, `--media dvd` or `--media cd` selects the blank. A path after `--media` still mounts a file or folder onto the image (`./bd` if the file is literally named `bd`). `--image photo.png` (PNG, binary PGM or HDB1) and `--depth depth.png` build the hologram from a picture. `--project Folder.holodisc` reads a macOS project package.

On Windows the printed burn line is `HoloDiscBurn.exe` (IMAPI2). On macOS and Linux it stays `xorriso` / `cdrskin`. The drive defaults to `auto` on Windows and `/dev/sr0` elsewhere.

### Windows studio (`windows/`)

Windows 10/11 x64. The Swift/Metal macOS app is unchanged. The Windows app is an Electron shell around the same TypeScript encoder, plus a small .NET 8 helper that burns the ISO through IMAPI2.

```bash
# from the repo root, once
npm install && npm test

# IMAPI2 burner (Windows, or any OS with the .NET 8 SDK for a win-x64 publish)
dotnet publish windows/burner/HoloDiscBurn.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o windows/burner/publish

cd windows
npm install
npm run build          # local bundle: dist/main.js
npm run dist           # NSIS installer + portable zip (on Windows)
```

GitHub Actions (`.github/workflows/windows.yml`) runs the TypeScript tests on `windows-latest`, publishes the burner, and uploads `HoloDisc-Windows-x64.exe` and the portable zip. A real disc burn is not part of CI: it needs a drive and a blank.

What the Windows app does: import a PNG/PGM/HDB1 image (optional matching depth map), open a `.holodisc` folder, preview the annulus, encode an ISO, and burn BD-R, DVD+R, DVD-R or CD-R. The preview uses the same grating math as the CLI and shows DVD/CD as milkier and less colourful.

What it does not do, because those pieces are Apple-only:

| macOS studio | Windows |
| --- | --- |
| Metal live 3D studio, layers, curved text, relief | Annulus preview and a single image, model or first project asset |
| Core ML Depth Anything V2 | A user-supplied depth image shifts views for parallax. The Apache-2.0 ONNX weights are not bundled; wiring ONNX Runtime is a follow-up, not a silent substitute |
| Gemini, Meshy, ChatGPT, local agent CLIs | Not ported |
| IOKit SCSI burner, defect-management control | IMAPI2 data burn. Some BD-R drives still enable defect management; the app warns about that |
| DVD/CD in the SwiftUI app | Not added there, so the macOS build stays as it is. Use the CLI or Windows app |

### DVD±R and CD-R

BD-R remains the reference (0.32 µm pitch, 74.5 nm channel bit, 1-7PP, 405 nm / NA 0.85). The other profiles use the nominal figures from the standards:

| | BD-R | DVD±R | CD-R |
| --- | --- | --- | --- |
| Standard | ISO/IEC 30190 | ECMA-267, ECMA-349, ECMA-359 | ECMA-130 (Red Book / Yellow Book Mode 1) |
| Track pitch | 0.32 µm | 0.74 µm ± 0.03 µm | 1.6 µm ± 0.1 µm |
| Channel bit | 74.5 nm | 133.3 nm ± 1.4 nm | 277.7 nm at 1.20 m/s and 4.3218 Mbit/s |
| Modulation | 1-7PP, 2T–8T | EFM+ 8-to-16, 3T–11T (sync up to 14T) | EFM 8-to-14 + 3 merging bits, 3T–11T |
| Optics | 405 nm, NA 0.85, 0.1 mm cover | 650 nm, NA 0.60, 0.6 mm, n 1.55 | 780 nm, NA 0.45, 1.2 mm, n 1.55 |
| Data zone | r 24–58 mm, 12,219,392 sectors | r 24–58 mm; the image stops at 2,295,104 sectors so the spiral stays inside 58 mm (the usual 2,298,496 count sits a few hundredths of a millimetre past that in this model) | r 25–58 mm at 1.20 m/s, 336,096 sectors (about 74.7 minutes). A marketed 80-minute disc needs a longer channel bit or the outer buffer, which does not improve the hologram |

DVD and CD are worse holograms. The coarser groove scatters visible light (the dark field goes milky), the shortest legal mark is longer, and a 25°–55° viewing cone sees fewer distinct hues — none for CD-R at the 1.20 m/s reference, because even a 3T+3T grating throws 550 nm at only about 19°. CD encoding is phase-1: bytes are chosen so EFM would draw the grating, but the drive's CIRC interleave still perturbs it. The CLI, the preview and the Windows disc picker all say this before you burn.

---

## Hardware You Need

**Recommended setup:** Browse the full [HoloDisc Hardware Kit](https://www.holodisc.app/#hardware) (USB Blu-ray writer, 25 GB HTL discs, 5000K point LED, acrylic stands, EVA storage binder, slim jewel cases, desk LED spotlight, and USB-C display turntable).

1. **USB Blu-ray writer** (e.g., Buffalo `BRXL-PUS6U3-BK/N`, LG `BU40N` / `BP71N`)
2. **25 GB single-layer BD-R HTL discs** (never LTH organic-dye, dual-layer BD-R DL, or BD-RE)
3. **Single-LED point light** (white penlight or phone LED held ~40° off-axis — **never use lasers**)

---

## How the Physics Works

1. **Track pitch & grating equation:** Blank BD-R tracks sit `0.32 µm` apart. Varying mark lengths encoded as `1-7PP` channel runs (`2T`–`8T`+) tunes the tangential period `Λ_t` along each track, steering escaping first-order wavelengths into calibrated rainbow hues across the CIE 1931 spectrum.
2. **Total internal reflection dark field:** High-frequency `2T`/`3T` carrier runs diffract light above the polycarbonate/air critical angle (`n = 1.62`), trapping stray reflections inside the disc cover so dark areas stay ink-black.
3. **3D binocular stereo parallax:** Azimuthal projection maps multi-view depth fields onto sectors around the spiral so your left and right eyes intercept slightly shifted parallax perspectives as you tilt the disc.

| Physical CIE 1931 Diffraction Simulation | `0.32 µm` BD-R Optical Bench |
| :---: | :---: |
| <img src="macos/docs/media/holodisc-diffraction-preview.png" width="440" alt="Real-time 3D CIE 1931 diffraction simulation on a 25 GB Blu-ray disc" /> | <img src="macos/docs/media/holodisc-optical-bench.png" width="440" alt="Interactive 0.32 um BD-R optical bench cross-section and 1-7PP grating solver" /> |

---

## License

Licensed under the **Apache License, Version 2.0** — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
