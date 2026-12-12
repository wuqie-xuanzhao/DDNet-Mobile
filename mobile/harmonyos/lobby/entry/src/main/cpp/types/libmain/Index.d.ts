export const prepareSession: (directory: string, server: string, followName: string, demo: string,
  playerName: string, playerClan: string, skinUrl: string, languageFile: string,
  frameRate: number, skinSource: number, autoSpectate: boolean, hideHud: boolean, vsync: boolean) => void;
export const pingServer: (address: string) => Promise<number>;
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
}

export interface RconPlayer {
  id: number;
  flags: number;
  name: string;
  address: string;
  client: string;
}

export const rconConnect: (address: string, timeoutMs: number) => number;
export const rconAuth: (username: string, password: string) => number;
export const rconExecute: (command: string) => number;
export const rconStatus: () => number;
export const rconDisconnect: () => number;
export const rconSnapshot: () => RconSnapshot;
export const rconPollLog: (maxBytes: number) => string;
export const rconPlayers: () => RconPlayer[];
export const rconPlayersComplete: () => boolean;
export const consumeSpectatorMenuRequest: () => boolean;
export const spectatorMenuAction: (action: number) => void;
export const spectatorMenuServerAddress: () => string;
export const spectatorMenuHideHud: () => boolean;
export const spectatorMenuVsync: () => boolean;
export const consumeSessionEnd: () => string | null;
export const finishSession: () => void;
export const demoSnapshot: () => DemoSnapshot;
export const demoTogglePause: () => void;
export const demoSeekPercent: (percent: number) => void;
export const demoAdjustSpeed: (direction: number) => void;
export const demoClose: () => void;
export const gameStatus: () => GameStatusSnapshot;
export const serverBrowserRefresh: () => number;
export const serverBrowserSnapshot: () => string;
export const lobbyView: () => string;
export const setLobbyQuery: (json: string) => number;
export const friendsReplace: (json: string) => number;
