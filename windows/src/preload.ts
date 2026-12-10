import { contextBridge, ipcRenderer } from "electron";

export interface StudioImage {
  width: number;
  height: number;
  luminance: Uint8Array;
  depth?: Uint8Array;
}

export interface StudioRequest {
  media: "bd" | "dvd" | "cd";
  views: number;
  elevation: number;
  clusters: number;
  model: "star" | "crystal" | "torus";
  image?: StudioImage;
  projectPath?: string;
}

const api = {
  quality: (media: string) => ipcRenderer.invoke("quality", media),
  preview: (request: StudioRequest) => ipcRenderer.invoke("preview", request),
  encode: (request: StudioRequest) => ipcRenderer.invoke("encode", request),
  listDrives: () => ipcRenderer.invoke("list-drives"),
  burn: (payload: { iso: string; drive: string; media: string }) => ipcRenderer.invoke("burn", payload),
  chooseProject: () => ipcRenderer.invoke("choose-project"),
  chooseImage: () => ipcRenderer.invoke("choose-image"),
  decodeImage: (bytes: Uint8Array, name: string) => ipcRenderer.invoke("decode-image", bytes, name),
};

contextBridge.exposeInMainWorld("holodisc", api);

export type HoloDiscApi = typeof api;
