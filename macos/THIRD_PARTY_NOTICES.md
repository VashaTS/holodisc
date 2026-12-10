# Third-Party Notices & Research Credits

HoloDisc is licensed under the [Apache License 2.0](LICENSE) and has **zero external SwiftPM binary dependencies**. The optional runtime models, optical standards, and research foundations referenced by HoloDisc carry their own terms and attribution:

## Optional On-Device ML Models (Downloaded Only on User Request)
- **Depth Anything V2 Small (Core ML — `apple/coreml-depth-anything-v2-small`):** Model weights are downloaded directly by the user only when selecting **Depth Anything V2 · On-Device** in Settings or Create 3D Hologram. Weights are licensed under the **Apache 2.0 License** and are never bundled inside this repository or release binaries.

## Optical & Channel Coding Foundations
- **ECMA-367 / Blu-ray Disc Recordable (BD-R) Physical Format:** Track pitch (`0.32 µm`), 1-7PP RLL modulation, cluster framing (`65,536` payload bytes / `32` sectors per cluster), EDC, and data scrambler polynomial.
- **Optical Disc Diffraction Holography (RayInk / BD-R Grating Synthesis):** Multi-viewpoint grating period modulation, radial spiral shear compensation, and binocular stereo diffraction principles.

## System Frameworks
- Built on Apple macOS SDK frameworks: `SwiftUI`, `AppKit`, `Metal`, `MetalKit`, `ModelIO`, `CoreText`, `CoreML`, `ImageIO`, `IOKit`, `AuthenticationServices`, and `Network`.
