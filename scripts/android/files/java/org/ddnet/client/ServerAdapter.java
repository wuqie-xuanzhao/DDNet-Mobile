package org.ddnet.client;

import android.content.Context;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.BaseAdapter;
import android.widget.TextView;

import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Map;

public final class ServerAdapter extends BaseAdapter {
	public interface Listener {
		void onSpectate(LobbyData.Server server);
	}

	private static final class Holder {
		TextView name;
		TextView map;
		TextView players;
		TextView community;
		TextView location;
		TextView spectate;
	}

	private final LayoutInflater inflater;
	private final Listener listener;
	private List<LobbyData.Server> items = Collections.emptyList();
	private Map<String, String> communityNames = Collections.emptyMap();

	public ServerAdapter(Context context, Listener listener) {
		this.inflater = LayoutInflater.from(context);
		this.listener = listener;
	}

	public void setCommunityNames(Map<String, String> communityNames) {
		this.communityNames = communityNames;
	}

	public void setItems(List<LobbyData.Server> items) {
		this.items = items;
		notifyDataSetChanged();
	}

	@Override
	public int getCount() {
		return items.size();
	}

	@Override
	public LobbyData.Server getItem(int position) {
		return items.get(position);
	}

	@Override
	public long getItemId(int position) {
		return position;
	}

	@Override
	public View getView(int position, View convertView, ViewGroup parent) {
		final Holder holder;
		if(convertView == null) {
			convertView = inflater.inflate(R.layout.item_server, parent, false);
			holder = new Holder();
			holder.name = convertView.findViewById(R.id.server_name);
			holder.map = convertView.findViewById(R.id.server_map);
			holder.players = convertView.findViewById(R.id.server_players);
			holder.community = convertView.findViewById(R.id.server_community);
			holder.location = convertView.findViewById(R.id.server_location);
			holder.spectate = convertView.findViewById(R.id.server_spectate);
			convertView.setTag(holder);
		} else {
			holder = (Holder)convertView.getTag();
		}

		final LobbyData.Server server = getItem(position);
		holder.name.setText(server.name);
		holder.map.setText(server.mapName.isEmpty() ? server.gameType : server.mapName + (server.gameType.isEmpty() ? "" : " · " + server.gameType));
		holder.players.setText(server.maxPlayers > 0 ? server.players + "/" + server.maxPlayers : String.valueOf(server.players));
		holder.players.setBackgroundResource(server.players > 0 ? R.drawable.bg_players_active : R.drawable.bg_players_idle);
		holder.players.setTextColor(convertView.getContext().getColor(server.players > 0 ? R.color.ping_good : R.color.text_secondary));
		final String communityName = communityNames.get(server.communityId);
		holder.community.setText(communityName != null ? communityName : server.communityId);
		holder.location.setText(locationLabel(server.location));

		final View.OnClickListener click = view -> listener.onSpectate(server);
		convertView.setOnClickListener(click);
		holder.spectate.setOnClickListener(click);
		return convertView;
	}

	private static String locationLabel(String location) {
		if(location.isEmpty()) return "未知地区";
		final String[] parts = location.split(":", 2);
		final String region;
		switch(parts[0].toLowerCase(Locale.ROOT)) {
		case "eu": region = "欧洲"; break;
		case "na": region = "北美"; break;
		case "sa": region = "南美"; break;
		case "as": region = "亚洲"; break;
		case "af": region = "非洲"; break;
		case "oc": region = "大洋洲"; break;
		default: region = parts[0].toUpperCase(Locale.ROOT); break;
		}
		return parts.length == 2 && !parts[1].isEmpty() ? region + " · " + parts[1].toUpperCase(Locale.ROOT) : region;
	}
}
