# HoloDisc for Windows

Electron studio plus an IMAPI2 burner. The hologram math stays in `src/bd/` (Apache-2.0). The macOS Swift app is not involved.

## Build

From the repository root, with Node.js 22+:

```bash
npm install
npm test
npm run typecheck
```

Publish the burner with the .NET 8 SDK:

```bash
dotnet publish windows/burner/HoloDiscBurn.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o windows/burner/publish
```

Then the studio:

```bash
cd windows
npm install
npm run build
```

On Windows, `npm run dist` writes an NSIS installer and a portable zip to `windows/dist-package/`. Set `CSC_IDENTITY_AUTO_DISCOVERY=false` if you are not code-signing. GitHub Actions does this on `windows-latest` and uploads both artifacts.

`npm start` is not wired. After `npm run build`, launch with `npx electron .` from `windows/` on a Windows machine (Electron's Linux build will not load the IMAPI helper).

## What works

- Image (PNG, PGM, HDB1), optional depth map, built-in star/crystal/torus, or a `.holodisc` folder.
- Live annulus preview. DVD and CD look duller because the preview adds the real track-pitch glare.
- ISO encode through the shared encoder (`--media` on the CLI is the same choice).
- Burn via `HoloDiscBurn.exe`: BD-R, DVD+R, DVD-R or CD-R only. CD-RW, DVD±RW, RAM and dual-layer discs are rejected.

## What is not ported

Core ML Depth Anything V2, Metal, layer stacks, curved text, relief, and the Gemini / Meshy / ChatGPT integrations. A depth image is the parallax substitute. ONNX Runtime for Depth Anything V2 Small (Apache-2.0 weights, not redistributed here) is the natural next step and is not bundled.

IMAPI2 does not expose a reliable "defect management off" switch for every BD-R drive. Cluster remapping will tear a hologram; the burner turns verification off and tells you when the disc type is wrong. Burning itself cannot be tested without a drive.
