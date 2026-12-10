interface Quality {
  label: string;
  standard: string;
  warning: string | null;
  trackPitchUm: number;
  channelBitNm: number;
  modulation: string;
  minMarkUm: number;
  minPeriodUm: number;
  maxPeriodUm: number;
  tracksPerMm: number;
  glare: number;
  visibleRuns: number;
  laserNm: number;
  numericalAperture: number;
  channelControl: string;
  fullSectors: number;
  fullClusters: number;
}

interface PreviewResult {
  width: number;
  height: number;
  rgba: Uint8Array;
  source: string;
  gaps: string[];
  clusters: number;
  radius: [number, number];
  carrier: string;
  periodUm: number;
  darkLuminance: number;
  brightSaturation: number;
}

interface HoloApi {
  quality: (media: string) => Promise<Quality>;
  preview: (request: unknown) => Promise<PreviewResult>;
  encode: (request: unknown) => Promise<{ canceled: boolean; path?: string; bytes?: number; warning?: string | null; gaps?: string[] }>;
  listDrives: () => Promise<{ code: number; lines: Array<Record<string, unknown>>; stderr: string }>;
  burn: (payload: { iso: string; drive: string; media: string }) => Promise<{ code: number; lines: Array<Record<string, unknown>>; stderr: string }>;
  chooseProject: () => Promise<{ path: string; title: string; gaps: string[]; views: number } | null>;
  chooseImage: () => Promise<{ name: string; width: number; height: number; luminance: Uint8Array } | null>;
  decodeImage: (bytes: Uint8Array, name: string) => Promise<{ width: number; height: number; luminance: Uint8Array }>;
}

const api = (window as unknown as { holodisc: HoloApi }).holodisc;

const mediaEl = document.querySelector<HTMLSelectElement>("#media")!;
const modelEl = document.querySelector<HTMLSelectElement>("#model")!;
const viewsEl = document.querySelector<HTMLInputElement>("#views")!;
const elevationEl = document.querySelector<HTMLInputElement>("#elevation")!;
const clustersEl = document.querySelector<HTMLSelectElement>("#clusters")!;
const warningEl = document.querySelector<HTMLElement>("#warning")!;
const factsEl = document.querySelector<HTMLElement>("#facts")!;
const logEl = document.querySelector<HTMLElement>("#log")!;
const canvas = document.querySelector<HTMLCanvasElement>("#disc")!;
const context = canvas.getContext("2d")!;

let fullClusters = 64;
let image: { width: number; height: number; luminance: Uint8Array } | null = null;
let depth: Uint8Array | null = null;
let projectPath: string | null = null;
let lastIso: string | null = null;

function log(text: string): void {
  logEl.textContent = text;
}

function requestBody() {
  const clusters = clustersEl.value === "full" ? fullClusters : Number(clustersEl.value);
  return {
    media: mediaEl.value,
    views: Number(viewsEl.value),
    elevation: Number(elevationEl.value),
    clusters,
    model: modelEl.value,
    image: image
      ? { width: image.width, height: image.height, luminance: image.luminance, depth: depth ?? undefined }
      : undefined,
    projectPath: image ? undefined : projectPath ?? undefined,
  };
}

async function refreshQuality(): Promise<void> {
  const quality = await api.quality(mediaEl.value);
  fullClusters = quality.fullClusters;
  clustersEl.options[clustersEl.options.length - 1].textContent = `Full disc (${quality.fullSectors.toLocaleString()} sectors)`;
  warningEl.hidden = !quality.warning;
  warningEl.textContent = quality.warning ?? "";
  factsEl.textContent = [
    quality.standard,
    `Pitch ${quality.trackPitchUm} µm · channel bit ${quality.channelBitNm.toFixed(1)} nm · ${quality.modulation}`,
    `Laser ${quality.laserNm} nm, NA ${quality.numericalAperture} · minimum mark ${quality.minMarkUm.toFixed(3)} µm`,
    `Grating period ${quality.minPeriodUm.toFixed(3)}–${quality.maxPeriodUm.toFixed(3)} µm · ${quality.tracksPerMm.toFixed(0)} tracks/mm`,
    `Track glare ${Math.round(quality.glare * 100)}% · hues in a 25°–55° cone: ${quality.visibleRuns}`,
    quality.channelControl,
  ].join("\n");
}

function paint(preview: PreviewResult): void {
  canvas.width = preview.width;
  canvas.height = preview.height;
  const pixels = new ImageData(preview.width, preview.height);
  pixels.data.set(preview.rgba);
  context.putImageData(pixels, 0, 0);
}

async function preview(): Promise<void> {
  log("Building the preview…");
  const result = await api.preview(requestBody());
  paint(result);
  const gaps = result.gaps.length ? `\n${result.gaps.map((gap) => `• ${gap}`).join("\n")}` : "";
  log(
    `${result.source} · carrier ${result.carrier} · period ${result.periodUm.toFixed(3)} µm · r ${result.radius[0].toFixed(2)}–${result.radius[1].toFixed(2)} mm\nDark-pixel luminance ${result.darkLuminance.toFixed(1)} · bright-pixel colour spread ${result.brightSaturation.toFixed(1)}. Coarser discs look milkier.${gaps}`,
  );
}

document.querySelector("#preview")!.addEventListener("click", () => {
  void preview().catch((error: Error) => log(error.message));
});

document.querySelector("#encode")!.addEventListener("click", () => {
  void (async () => {
    log("Encoding the image…");
    const result = await api.encode(requestBody());
    if (result.canceled || !result.path) {
      log("Encode cancelled.");
      return;
    }
    lastIso = result.path;
    const warning = result.warning ? `\nWARNING: ${result.warning}` : "";
    log(`Wrote ${(result.bytes! / 1048576).toFixed(1)} MiB to ${result.path}${warning}`);
  })().catch((error: Error) => log(error.message));
});

document.querySelector("#drives")!.addEventListener("click", () => {
  void (async () => {
    const result = await api.listDrives();
    if (result.stderr && result.lines.length === 0) {
      log(result.stderr);
      return;
    }
    const rows = result.lines.map((line) => JSON.stringify(line)).join("\n");
    log(rows || "No drives reported.");
  })().catch((error: Error) => log(error.message));
});

document.querySelector("#burn")!.addEventListener("click", () => {
  void (async () => {
    if (!lastIso) {
      log("Encode an image before burning.");
      return;
    }
    const drive = document.querySelector<HTMLInputElement>("#drive")!.value.trim() || "auto";
    log(`Burning ${lastIso} as ${mediaEl.value}. This waits for the drive and is not something CI can test.`);
    const result = await api.burn({ iso: lastIso, drive, media: mediaEl.value });
    const text = result.lines.map((line) => (typeof line.message === "string" ? line.message : JSON.stringify(line))).join("\n");
    log(text || result.stderr || `burner exited ${result.code}`);
  })().catch((error: Error) => log(error.message));
});

document.querySelector("#open-image")!.addEventListener("click", () => {
  void (async () => {
    const picked = await api.chooseImage();
    if (!picked) return;
    image = picked;
    projectPath = null;
    log(`Image ${picked.width}×${picked.height} from ${picked.name}`);
  })().catch((error: Error) => log(error.message));
});

document.querySelector("#open-depth")!.addEventListener("click", () => {
  void (async () => {
    const picked = await api.chooseImage();
    if (!picked) return;
    if (image && (picked.width !== image.width || picked.height !== image.height)) {
      log("Depth map size does not match the image.");
      return;
    }
    depth = picked.luminance;
    log(`Depth map ${picked.width}×${picked.height}. This is the Windows stand-in for Core ML depth.`);
  })().catch((error: Error) => log(error.message));
});

document.querySelector("#open-project")!.addEventListener("click", () => {
  void (async () => {
    const picked = await api.chooseProject();
    if (!picked) return;
    projectPath = picked.path;
    image = null;
    depth = null;
    viewsEl.value = String(picked.views);
    log(`${picked.title}\n${picked.gaps.map((gap) => `• ${gap}`).join("\n")}`);
  })().catch((error: Error) => log(error.message));
});

document.querySelector("#clear-image")!.addEventListener("click", () => {
  image = null;
  depth = null;
  projectPath = null;
  log("Using the built-in model.");
});

mediaEl.addEventListener("change", () => {
  void refreshQuality().catch((error: Error) => log(error.message));
});

void refreshQuality();
