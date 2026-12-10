# Third-Party Notices

HoloDisc's own source code (including the web optical diffraction simulator, CLI BD-R encoder, and native macOS Studio) is licensed under the **Apache License, Version 2.0** (see [`LICENSE`](./LICENSE)).

Optional external models, runtime weights, fonts, and third-party APIs are **never bundled** inside the HoloDisc repository or pre-packaged builds. If you choose to download or connect to them, they remain governed by their respective licenses and terms of service:

## Optional On-Device ML Weights (User-Triggered Download)

- **Depth Anything V2 Small (Apple Core ML weights)**
  - Source: `https://huggingface.co/apple/coreml-depth-anything-v2-small`
  - License: Apache License, Version 2.0.
  - Usage: Downloaded directly from Hugging Face to your Mac only when you explicitly initiate on-device photo-to-depth conversion in HoloDisc Studio. Verified against expected byte sizes before installation and never redistributed with HoloDisc source or binaries.

## Optional On-Demand Fonts

- **Google Fonts** (`fonts.google.com`, `fonts.googleapis.com`, `fonts.gstatic.com`)
  - Open-source font families (primarily SIL Open Font License 1.1 and Apache-2.0) loaded on the website for display typography and downloaded on demand in macOS Studio only when you browse or pick a Google Font for 3D curved text.

## Optional Bring-Your-Own-Key (BYO) Third-Party APIs & Local CLIs

- **Google Gemini API** (`generativelanguage.googleapis.com`) — Subject to Google's Generative AI Terms of Service.
- **Vercel AI Gateway** (`ai-gateway.vercel.sh`) — Subject to Vercel's Terms of Service.
- **Meshy 3D API** (`api.meshy.ai`) — Subject to Meshy's Terms of Service.
- **OpenAI / ChatGPT API & OAuth** (`auth.openai.com`, `api.openai.com`) — Subject to OpenAI's Terms of Use.
- **Local Subscription CLIs (Antigravity `agy`, OpenAI `codex`, Anthropic `claude`)** — Invoked headlessly in read-only sandboxed mode when connected by the user; HoloDisc never reads or copies CLI OAuth tokens.

API keys and OAuth tokens you enter in HoloDisc Studio are stored locally in `~/Library/Application Support/HoloDisc/credentials.json` with owner-only `0600` permissions (excluded from Time Machine and cloud backups) and sent directly from your Mac to the selected provider.

## Open-Source Runtime Libraries

- **React** and **React DOM** — MIT License.
- **Three.js** — MIT License.
- **Tailwind CSS / tailwind-merge / clsx / Base UI / Lucide / Motion / Sonner** — MIT License.
- **xorriso** (optional external macOS burning backend invoked via system path) — GNU General Public License v3+; never linked into HoloDisc source code.
