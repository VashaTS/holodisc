import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { app, BrowserWindow, dialog, ipcMain } from "electron";
import { decodeRaster } from "../../src/bd/raster";
import { fullDiscClusters, mediaQuality, parseMediaId, type MediaId } from "../../src/bd/media";
import { readHolodiscProject } from "../../src/bd/holodiscProject";
import { previewStudio, writeStudioIso, type StudioRequest } from "../../src/bd/studio";

function burnerExecutable(): string {
  const packaged = join(process.resourcesPath, "burner", "HoloDiscBurn.exe");
  const beside = join(__dirname, "..", "burner", "publish", "HoloDiscBurn.exe");
  if (existsSync(packaged)) return packaged;
  if (existsSync(beside)) return beside;
  return "HoloDiscBurn.exe";
}

function runBurner(args: string[]): Promise<{ code: number; lines: unknown[]; stderr: string }> {
  return new Promise((resolve) => {
    const child = spawn(burnerExecutable(), args, { windowsHide: true });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (chunk: Buffer) => {
      stdout += chunk.toString("utf8");
    });
    child.stderr.on("data", (chunk: Buffer) => {
      stderr += chunk.toString("utf8");
    });
    child.on("error", (error) => resolve({ code: 1, lines: [], stderr: error.message }));
    child.on("close", (code) => {
      const lines = stdout
        .split(/\r?\n/)
        .map((line) => line.trim())
        .filter(Boolean)
        .map((line) => {
          try {
            return JSON.parse(line) as unknown;
          } catch {
            return { type: "log", message: line };
          }
        });
      resolve({ code: code ?? 1, lines, stderr });
    });
  });
}

function asRequest(raw: StudioRequest): StudioRequest {
  return {
    ...raw,
    media: parseMediaId(raw.media),
    image: raw.image
      ? {
          width: raw.image.width,
          height: raw.image.height,
          luminance: Uint8Array.from(raw.image.luminance),
          depth: raw.image.depth ? Uint8Array.from(raw.image.depth) : undefined,
        }
      : undefined,
  };
}

function createWindow(): void {
  const window = new BrowserWindow({
    width: 1180,
    height: 780,
    minWidth: 960,
    minHeight: 640,
    backgroundColor: "#101114",
    title: "HoloDisc",
    webPreferences: {
      preload: join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });
  void window.loadFile(join(__dirname, "index.html"));
}

app.whenReady().then(() => {
  ipcMain.handle("quality", (_event, media: string) => {
    const quality = mediaQuality(parseMediaId(media));
    return {
      label: quality.profile.label,
      standard: quality.profile.standard,
      warning: quality.warning,
      trackPitchUm: quality.profile.trackPitchUm,
      channelBitNm: quality.profile.channelBitNm,
      modulation: quality.profile.modulation,
      minMarkUm: quality.minMarkUm,
      minPeriodUm: quality.minPeriodUm,
      maxPeriodUm: quality.maxPeriodUm,
      tracksPerMm: quality.tracksPerMm,
      glare: quality.glareEscapingFraction,
      visibleRuns: quality.visibleRuns,
      laserNm: quality.profile.laserNm,
      numericalAperture: quality.profile.numericalAperture,
      channelControl: quality.profile.channelControl,
      fullSectors: quality.profile.fullSectors,
      fullClusters: fullDiscClusters(quality.profile.id),
    };
  });

  ipcMain.handle("preview", (_event, raw: StudioRequest) => {
    const { built, preview } = previewStudio(asRequest(raw), 420);
    return {
      width: preview.width,
      height: preview.height,
      rgba: preview.rgba,
      source: built.source,
      gaps: built.gaps,
      clusters: built.plan.clusters,
      radius: built.plan.coveredRadiusMm,
      psnStart: built.plan.psnStart,
      carrier: built.field.cell.carrier.label,
      periodUm: built.field.cell.carrier.periodUm,
      darkLuminance: preview.darkLuminance,
      brightSaturation: preview.brightSaturation,
    };
  });

  ipcMain.handle("encode", async (_event, raw: StudioRequest) => {
    const request = asRequest(raw);
    const quality = mediaQuality(request.media);
    const picked = await dialog.showSaveDialog({
      title: "Save hologram image",
      defaultPath: `holodisc-${request.media}.iso`,
      filters: [{ name: "Disc image", extensions: ["iso"] }],
    });
    if (picked.canceled || !picked.filePath) return { canceled: true };
    const written = writeStudioIso(request, picked.filePath);
    return {
      canceled: false,
      path: picked.filePath,
      bytes: written.bytes,
      warning: quality.warning,
      gaps: written.built.gaps,
    };
  });

  ipcMain.handle("choose-project", async () => {
    const picked = await dialog.showOpenDialog({
      title: "Open .holodisc project",
      properties: ["openDirectory"],
    });
    if (picked.canceled || !picked.filePaths[0]) return null;
    const project = readHolodiscProject(picked.filePaths[0]);
    return { path: picked.filePaths[0], title: project.title, gaps: project.gaps, views: project.views };
  });

  ipcMain.handle("choose-image", async () => {
    const picked = await dialog.showOpenDialog({
      title: "Open image or depth map",
      properties: ["openFile"],
      filters: [{ name: "Images", extensions: ["png", "pgm", "hdb1"] }],
    });
    if (picked.canceled || !picked.filePaths[0]) return null;
    const { readFileSync } = await import("node:fs");
    const raster = decodeRaster(readFileSync(picked.filePaths[0]));
    return { name: picked.filePaths[0], width: raster.width, height: raster.height, luminance: raster.luminance };
  });

  ipcMain.handle("decode-image", (_event, bytes: Uint8Array, _name: string) => {
    const raster = decodeRaster(Uint8Array.from(bytes));
    return { width: raster.width, height: raster.height, luminance: raster.luminance };
  });

  ipcMain.handle("list-drives", () => runBurner(["list"]));

  ipcMain.handle("burn", (_event, payload: { iso: string; drive: string; media: MediaId }) =>
    runBurner(["write", "--drive", payload.drive || "auto", "--iso", payload.iso, "--media", parseMediaId(payload.media)]),
  );

  createWindow();
  app.on("activate", () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on("window-all-closed", () => {
  if (process.platform !== "darwin") app.quit();
});
