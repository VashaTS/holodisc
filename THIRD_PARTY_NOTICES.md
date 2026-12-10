# Third-Party Notices

HoloDisc's own source code (including the web optical diffraction simulator, CLI BD-R encoder, and native macOS Studio) is licensed under the **Apache License, Version 2.0** (see [`LICENSE`](./LICENSE)).

Optional external models, runtime weights, fonts, and third-party APIs are **never bundled** inside the HoloDisc repository or pre-packaged builds. If you choose to download or connect to them, they remain governed by their respective licenses and terms of service:

## Ported & Vendored Open-Source Code

### RayInk (MIT License)
Ported Blu-ray ECC / Reed-Solomon (`bd_ecc.c`, `bd_ecc.h`) and 1-7PP trellis encoder (`trellis_17pp.c`, `trellis_17pp.h`) under `macos/Sources/CHoloDiscFast/`.
- Source: `https://github.com/r-value/RayInk`
- Copyright (c) 2026 RayInk Contributors
- Licensed under the MIT License:
  > Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.

### Fluid Functionalism (MIT License)
Vendored UI primitives, hooks, and styling tokens (`src/components/`, `src/hooks/`, `src/lib/`, `fluid.css`) used on the HoloDisc website (excluded from the `blosmo/holodisc` CLI/macOS OSS export).
- Source: `https://fluidfunctionalism.com`
- Copyright (c) 2026 Micka Touillaud
- Licensed under the MIT License (same terms as above).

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

## Windows studio

The Windows app in `windows/` is HoloDisc source under the Apache License 2.0. It is packaged with:

- **Electron** and **electron-builder** — MIT License. Used to host the studio UI. Not vendored as source; installed from npm when you build `windows/`.
- **.NET 8 runtime** — MIT License. `dotnet publish -r win-x64 --self-contained` copies it into `HoloDiscBurn.exe`. HoloDisc does not modify the runtime.
- **IMAPI2** — Windows system component, used only at burn time. Not redistributed.

EFM and EFM+ code words in `src/bd/modulationTables.ts` are the normative tables from ECMA-130 Annex D and ECMA-267 Annex G, transcribed so the encoder matches what a drive writes. They are interface data from those standards, not a third-party library.

## Open-Source Runtime Libraries

- **React** and **React DOM** — MIT License.
- **Three.js** — MIT License.
- **Tailwind CSS / tailwind-merge / clsx / Base UI / Motion / Sonner** — MIT License.
- **xorriso** (optional external macOS burning backend invoked via system path) — GNU General Public License v3+; never linked into HoloDisc source code.
