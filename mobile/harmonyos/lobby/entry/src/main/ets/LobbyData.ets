import { http } from '@kit.NetworkKit';

interface MasterClient {
  name?: string;
  is_player?: boolean;
}

interface MasterMap {
  name?: string;
}

interface MasterInfo {
  name?: string;
  map?: MasterMap;
  game_type?: string;
  max_players?: number;
  clients?: MasterClient[];
}

interface MasterServer {
  addresses?: string[];
  info?: MasterInfo;
}

interface MasterList {
  servers: MasterServer[];
}

export class LobbyServer {
  address: string;
  name: string;
  map: string;
  mode: string;
  players: number;
  capacity: number;
  clientNames: string[];

  constructor(address: string, name: string, map: string, mode: string, players: number,
    capacity: number, clientNames: string[]) {
    this.address = address;
    this.name = name;
    this.map = map;
    this.mode = mode;
    this.players = players;
    this.capacity = capacity;
    this.clientNames = clientNames;
  }
}

export async function loadServers(): Promise<LobbyServer[]> {
  const request = http.createHttp();
  try {
    const response = await request.request('https://master1.ddnet.org/ddnet/15/servers.json', {
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000,
      readTimeout: 20000
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') {
      throw new Error('Server directory request failed');
    }
    const entries = (JSON.parse(response.result) as MasterList).servers;
    if (!Array.isArray(entries)) {
      throw new Error('Invalid server directory');
    }
    const result: LobbyServer[] = [];
    const addresses = new Set<string>();
    entries.forEach((entry: MasterServer) => {
      const info = entry?.info;
      const name = info?.name;
      const address = entry?.addresses?.find((value: string) => value.startsWith('tw-0.6+udp://'));
      if (!info || !name || !address || addresses.has(address)) {
        return;
      }
      addresses.add(address);
      const players = info.clients?.filter((client: MasterClient) => client.is_player !== false).length ?? 0;
      result.push(new LobbyServer(address, name, info.map?.name ?? '', info.game_type ?? '',
        players, info.max_players ?? 0, (info.clients ?? []).map((client: MasterClient) => client.name ?? '')));
    });
    return result.sort((a: LobbyServer, b: LobbyServer) => b.players - a.players || a.name.localeCompare(b.name));
  } finally {
    request.destroy();
  }
}
