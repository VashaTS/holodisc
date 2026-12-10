# HoloDisc

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-0EA5E9?style=flat-square)](LICENSE)
[![Release](https://img.shields.io/github/v/release/blosmo/holodisc?style=flat-square&color=8B5CF6)](https://github.com/blosmo/holodisc/releases/latest)
[![macOS 14+ Apple Silicon](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple&logoColor=white)](https://github.com/blosmo/holodisc/releases/latest)
[![GitHub Stars](https://img.shields.io/github/stars/blosmo/holodisc?style=flat-square&color=F59E0B)](https://github.com/blosmo/holodisc/stargazers)
[![Local-First: Zero Telemetry](https://img.shields.io/badge/Local--First-Zero%20Telemetry-10B981?style=flat-square)](https://holodisc.vercel.app/privacy/)

**Burn real 3D rainbow holograms onto blank 25 GB Blu-ray discs** using an off-the-shelf USB Blu-ray writer.

Every bright pixel on a HoloDisc is a physical diffraction grating etched directly into the disc's `0.32 µm` ISO/IEC 30190 `1-7PP` spiral data track, splitting white LED light into full-spectrum 3D depth and smooth horizontal stereo parallax—no lasers or optical tables required.

Website: [holodisc.vercel.app](https://holodisc.vercel.app) · [Recommended Hardware Kit](https://holodisc.vercel.app/#hardware)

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

### CLI & BD-R Optical Encoder (`src/bd/`, `src/cli/`)

Requires Node.js 22+:

```bash
npm install
npm test
npm run typecheck
npm run holodisc -- --help
```

---

## Hardware You Need

**Recommended setup:** Browse the full [HoloDisc Hardware Kit](https://holodisc.vercel.app/#hardware) (USB Blu-ray writer, 25 GB HTL discs, 5000K point LED, acrylic stands, EVA storage binder, slim jewel cases, desk LED spotlight, and USB-C display turntable).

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
