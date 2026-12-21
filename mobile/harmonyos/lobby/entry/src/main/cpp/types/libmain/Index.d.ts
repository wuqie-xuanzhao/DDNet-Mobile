export const prepareSession: (directory: string, server: string, followName: string, demo: string,
  playerName: string, playerClan: string, skinUrl: string, languageFile: string,
  frameRate: number, skinSource: number, autoSpectate: boolean, hideHud: boolean, vsync: boolean,
  autoDemo: boolean, autoDemoMax: number, gameOptions: number[], backend: string) => void;
export const setCacheDir: (cacheDir: string) => number;
export const setPingTargets: (addresses: string[]) => number;
export const clearPings: () => number;
export const resortServers: () => number;
export interface LobbyRevisionInfo {
  serverRevision: number;
  pingRevision: number;
  loading: boolean;
}
export const lobbyRevision: () => LobbyRevisionInfo;
export const getAbiVersion: () => number;
export const lookupPlayer: (name: string) => Promise<string>;

export interface FriendProfileSnapshot {
  country: number;
  colorBody?: number;
  colorFeet?: number;
  lastSeen: string;
  skinName: string;
  clan: string;
}

export interface FriendProfileFetchResult {
  ok: boolean;
  notFound: boolean;
  profile?: FriendProfileSnapshot;
}

export const fetchFriendProfile: (name: string) => Promise<FriendProfileFetchResult>;

export interface DemoSnapshot {
  active: boolean;
  paused: boolean;
  speed: number;
  firstTick: number;
  currentTick: number;
  lastTick: number;
  currentSeconds: number;
  totalSeconds: number;
  progress: number;
  name: string;
}

export interface GameStatusSnapshot {
  state: number;
  loadingDetail: number;
  downloadAmount: number;
  downloadTotal: number;
  ready: boolean;
  demo: boolean;
  fps: number;
  backend: string;
}

export interface RconSnapshot {
  status: number;
  state: number;
  connected: boolean;
  revision: number;
  address: string;
  lastError: string;
  playersComplete: boolean;
  players: RconPlayer[];
}

export interface RconPlayer {
  id: number;
  flags: number;
  name: string;
  address: string;
  client: string;
}

export const rconConnect: (address: string, timeoutMs: number, username: string, password: string) => number;
export const rconExecute: (command: string) => number;
export const rconNormalizeAddress: (address: string) => string;
export const rconPlayerAction: (playerId: number, expectedName: string, action: number, duration: number, reason: string) => number;
export const rconDisconnect: () => number;
export const rconSnapshot: () => RconSnapshot;
export const rconPollLog: (maxBytes: number) => string;
export const rconStartLiveShare: () => string;
export const rconAttachLiveShare: (port: number, token: string) => number;
export const consumeSpectatorMenuRequest: () => boolean;
export const spectatorMenuAction: (action: number) => void;
export interface SpectatorMenuSnapshot {
  address: string;
  info: string;
  hideHud: boolean;
  vsync: boolean;
}
export const spectatorMenuSnapshot: () => SpectatorMenuSnapshot;
export const consumeSessionEnd: () => string | null;
export const finishSession: () => void;
export const demoSnapshot: () => DemoSnapshot;
export const demoTogglePause: () => void;
export const demoSeekPercent: (percent: number) => void;
export const demoAdjustSpeed: (direction: number) => void;
export const demoClose: () => void;
export const gameStatus: () => GameStatusSnapshot;
export const normalizeServerAddress: (input: string) => string;
export const serverBrowserRefresh: () => number;
export const serverBrowserSnapshot: () => string;
export const lobbyView: () => string;
export const setLobbyQuery: (json: string) => number;
export const friendsReplace: (json: string) => number;
export const setUserRoot: (userRoot: string) => number;
export const resourceRefresh: () => number;
export const playerSearch: (query: string) => string;
export const resourceCatalog: () => string;
export const resourceCatalogQuery: (folder: string, search: string, sort: number) => string;
export const resourceLibrary: () => string;
export const resourceDownload: (hash: string) => number;
export const resourceApply: (slot: number, id: string) => number;
export const resourceClearActive: (slot: number) => number;
export const resourceDelete: (slot: number, id: string) => number;
export const resourceImport: (slot: number, path: string, name: string) => number;
export const resourcePreviewPath: (hash: string, url: string) => string;
export const resourceLocalPath: (slot: number, id: string, kind: number) => string;
export const soundPackImport: (path: string) => number;
export const soundPackClear: () => number;
export const soundPackActive: () => number;
export const resourceClearPointer: (slot: number) => number;
export const validateTexture: (data: Uint8Array, columns: number, rows: number, requireRgba: boolean) => boolean;
export const validateDemo: (path: string) => boolean;
export const quickSettingsSnapshot: () => number;
export const setQuickSetting: (flag: number, enabled: boolean) => void;
export const panelOpacity: () => number;
export const setPanelOpacity: (percent: number) => void;
export const requestResourceReload: (action: number) => number;
export const resourceReloadResult: (request: number) => number;
export const cancelResourceReload: (request: number) => number;

export interface SettingsSnapshotFull {
  frameRate: number;
  autoSpectate: boolean;
  hideHud: boolean;
  vsync: boolean;
  skinSource: number;
  showFps: number;
  nameplates: number;
  nameplatesClan: number;
  showGuide: number;
  showOthers: number;
  showOthersAlpha: number;
  showChat: number;
  showKillfeed: number;
  highDetail: number;
  showMotd: number;
  showHudScore: number;
  autoDemoRecord: number;
  autoDemoMax: number;
  sndVolume: number;
  sndVolumeAmbient: number;
  sndVolumeEffect: number;
  sndVolumeUi: number;
  revision: number;
  playerName: string;
  playerClan: string;
  skinUrl: string;
  languageFile: string;
  backend: string;
}

export const settingsSnapshot: () => SettingsSnapshotFull;
export const settingsApply: (settings: SettingsSnapshotFull) => number;
