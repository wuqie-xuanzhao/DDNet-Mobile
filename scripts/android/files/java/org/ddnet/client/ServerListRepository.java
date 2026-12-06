package org.ddnet.client;

import android.os.Handler;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

public final class ServerListRepository {
	private static final String MASTER_URL = "https://master1.ddnet.org/ddnet/15/servers.json";
	private static final Map<String, String> KNOWN_COMMUNITIES = new HashMap<>();

	static {
		KNOWN_COMMUNITIES.put("ddnet", "DDraceNetwork");
		KNOWN_COMMUNITIES.put("kog", "King of Gores");
		KNOWN_COMMUNITIES.put("blockworlds", "Blockworlds");
		KNOWN_COMMUNITIES.put("unique", "Unique");
		KNOWN_COMMUNITIES.put("ntcn", "新中文社区");
		KNOWN_COMMUNITIES.put("axiom", "Axiom");
		KNOWN_COMMUNITIES.put("other", "其他社区");
	}

	public interface Callback {
		void onLoaded(LobbyData.Snapshot snapshot);

		void onError(String message);
	}

	private ServerListRepository() {
	}

	public static void load(final Handler handler, final Callback callback) {
		new Thread(() -> {
			try {
				final LobbyData.Snapshot snapshot = parse(fetch());
				handler.post(() -> callback.onLoaded(snapshot));
			} catch(final Exception exception) {
				final String message = exception.getMessage() != null ? exception.getMessage() : "无法连接 DDNet 主服务器";
				handler.post(() -> callback.onError(message));
			}
		}, "ddnet-lobby-fetch").start();
	}

	private static String fetch() throws IOException {
		final HttpURLConnection connection = (HttpURLConnection)new URL(MASTER_URL).openConnection();
		connection.setConnectTimeout(10_000);
		connection.setReadTimeout(20_000);
		connection.setRequestMethod("GET");
		connection.setRequestProperty("Accept", "application/json");
		connection.setRequestProperty("User-Agent", "DDNet-Mobile-MVP/0.1");
		try {
			final int code = connection.getResponseCode();
			if(code < 200 || code >= 300) {
				throw new IOException("主服务器返回 HTTP " + code);
			}
			final StringBuilder builder = new StringBuilder();
			try(final BufferedReader reader = new BufferedReader(new InputStreamReader(connection.getInputStream(), StandardCharsets.UTF_8))) {
				final char[] buffer = new char[8192];
				int read;
				while((read = reader.read(buffer)) != -1) {
					builder.append(buffer, 0, read);
				}
			}
			return builder.toString();
		} finally {
			connection.disconnect();
		}
	}

	private static LobbyData.Snapshot parse(String body) throws Exception {
		final JSONObject root = new JSONObject(body);
		final LinkedHashMap<String, String> names = new LinkedHashMap<>();
		final JSONArray communityArray = root.optJSONArray("communities");
		if(communityArray != null) {
			for(int i = 0; i < communityArray.length(); i++) {
				final JSONObject item = communityArray.optJSONObject(i);
				if(item == null) continue;
				final String id = item.optString("id").trim();
				if(id.isEmpty()) continue;
				final String name = item.optString("name").trim();
				names.put(id, name.isEmpty() ? id : name);
			}
		}
		for(final Map.Entry<String, String> entry : KNOWN_COMMUNITIES.entrySet()) {
			if(!names.containsKey(entry.getKey())) {
				names.put(entry.getKey(), entry.getValue());
			}
		}

		final HashMap<String, Integer> counts = new HashMap<>();
		final List<LobbyData.Server> servers = new ArrayList<>();
		final JSONArray serverArray = root.optJSONArray("servers");
		if(serverArray != null) {
			for(int i = 0; i < serverArray.length(); i++) {
				final JSONObject item = serverArray.optJSONObject(i);
				if(item == null) continue;
				final JSONObject info = item.optJSONObject("info");
				if(info == null) continue;
				final String name = info.optString("name").trim();
				if(name.isEmpty()) continue;
				final String address = pickAddress(item.optJSONArray("addresses"));
				if(address == null) continue;
				String communityId = item.optString("community").trim();
				if(communityId.isEmpty()) {
					communityId = inferCommunity(name, info.optString("game_type"));
				}
				final int players = info.has("num_players") ? info.optInt("num_players", 0) : clientsCount(info);
				final int maxPlayers = info.optInt("max_players", info.optInt("max_clients", 0));
				final JSONObject map = info.optJSONObject("map");
				servers.add(new LobbyData.Server(
					address,
					name,
					map != null ? map.optString("name").trim() : "",
					info.optString("game_type").trim(),
					communityId,
					item.optString("location").trim(),
					Math.max(0, players),
					Math.max(0, maxPlayers)));
				counts.put(communityId, counts.containsKey(communityId) ? counts.get(communityId) + 1 : 1);
			}
		}

		final List<LobbyData.Community> communities = new ArrayList<>();
		for(final Map.Entry<String, Integer> entry : counts.entrySet()) {
			final String id = entry.getKey();
			final String name = names.containsKey(id) ? names.get(id) : id;
			communities.add(new LobbyData.Community(id, name, entry.getValue()));
		}
		communities.sort((left, right) -> {
			final int count = Integer.compare(right.serverCount, left.serverCount);
			return count != 0 ? count : left.name.compareToIgnoreCase(right.name);
		});

		servers.sort(Comparator
			.comparingInt((LobbyData.Server server) -> server.players).reversed()
			.thenComparing(server -> server.name.toLowerCase(Locale.ROOT)));
		return new LobbyData.Snapshot(Collections.unmodifiableList(communities), Collections.unmodifiableList(servers));
	}

	private static int clientsCount(JSONObject info) {
		final JSONArray clients = info.optJSONArray("clients");
		return clients != null ? clients.length() : 0;
	}

	private static String pickAddress(JSONArray addresses) {
		if(addresses == null || addresses.length() == 0) return null;
		String fallback = null;
		for(int i = 0; i < addresses.length(); i++) {
			final String raw = addresses.optString(i).trim();
			if(raw.isEmpty()) continue;
			if(raw.startsWith("tw-0.7+udp://")) {
				return raw.substring("tw-0.7+udp://".length());
			}
			if(fallback == null) {
				final int scheme = raw.indexOf("://");
				fallback = scheme >= 0 ? raw.substring(scheme + 3) : raw;
			}
		}
		return fallback;
	}

	private static String inferCommunity(String name, String gameType) {
		if(name.regionMatches(true, 0, "DDNet", 0, 5)) return "ddnet";
		if(gameType.equalsIgnoreCase("Gores")) return "kog";
		return "other";
	}
}
