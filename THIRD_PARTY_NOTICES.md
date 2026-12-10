# Third-Party Notices

HoloDisc's own source code (including the web optical diffraction simulator, CLI BD-R encoder, and native macOS Studio) is licensed under the **Apache License, Version 2.0** (see [`LICENSE`](./LICENSE)).

Optional external models, runtime weights, and third-party APIs are **never bundled** inside the HoloDisc repository or pre-packaged builds. If you choose to download or connect to them, they remain governed by their respective licenses and terms of service:

## Optional On-Device ML Weights (User-Triggered Download)

- **Apple Depth Pro 2 (Core ML weights)**
  - Source: `https://huggingface.co/apple/DepthPro2-coreml`
  - License: Apple Machine Learning Research Model License (non-commercial research and personal use).
  - Usage: Downloaded directly from Hugging Face to your Mac only when you explicitly initiate photo-to-depth conversion in HoloDisc Studio. Never redistributed with HoloDisc source or binaries.

## Optional Bring-Your-Own-Key (BYO) Third-Party APIs

- **Google Gemini API** — Subject to Google's Generative AI Terms of Service.
- **Meshy 3D API** — Subject to Meshy's Terms of Service.
- **OpenAI / ChatGPT API** — Subject to OpenAI's Terms of Use.

API credentials you enter in HoloDisc Studio are stored locally in your macOS Keychain and sent directly from your Mac to the selected provider.

## Open-Source Runtime Libraries

- **React** and **React DOM** — MIT License.
- **Three.js** — MIT License.
- **xorriso** (optional external macOS burning backend invoked via system path) — GNU General Public License v3+; never linked into HoloDisc source code.
