package org.ddnet.client;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

public final class LobbyActivity extends Activity implements ServerAdapter.Listener {
	private final Handler handler = new Handler(Looper.getMainLooper());
	private final List<LobbyData.Server> allServers = new ArrayList<>();
	private List<LobbyData.Community> communities = new ArrayList<>();
	private final Map<String, String> communityNames = new HashMap<>();

	private EditText search;
	private TextView status;
	private TextView empty;
	private TextView errorText;
	private TextView refresh;
	private TextView retry;
	private View loading;
	private View errorPanel;
	private ListView serverList;
	private LinearLayout chips;
	private ServerAdapter adapter;

	private String selectedCommunity = "all";
	private boolean onlyNonEmpty = true;
	private boolean destroyed;
	private boolean hasContent;
	private int loadGeneration;

	@Override
	protected void onCreate(Bundle savedInstanceState) {
		super.onCreate(savedInstanceState);
		setContentView(R.layout.activity_lobby);

		search = findViewById(R.id.search);
		status = findViewById(R.id.status);
		empty = findViewById(R.id.empty);
		errorText = findViewById(R.id.error_text);
		refresh = findViewById(R.id.refresh);
		retry = findViewById(R.id.retry);
		loading = findViewById(R.id.loading);
		errorPanel = findViewById(R.id.error_panel);
		serverList = findViewById(R.id.server_list);
		chips = findViewById(R.id.chips);

		adapter = new ServerAdapter(this, this);
		serverList.setAdapter(adapter);
		serverList.setOnItemClickListener((parent, view, position, id) -> onSpectate(adapter.getItem(position)));

		refresh.setOnClickListener(view -> loadServers());
		retry.setOnClickListener(view -> loadServers());
		search.addTextChangedListener(new TextWatcher() {
			@Override
			public void beforeTextChanged(CharSequence text, int start, int count, int after) {
			}

			@Override
			public void onTextChanged(CharSequence text, int start, int before, int count) {
			}

			@Override
			public void afterTextChanged(Editable editable) {
				applyFilter();
			}
		});

		final View root = findViewById(R.id.root);
		root.setOnApplyWindowInsetsListener((view, insets) -> {
			view.setPadding(
				insets.getSystemWindowInsetLeft(),
				insets.getSystemWindowInsetTop(),
				insets.getSystemWindowInsetRight(),
				insets.getSystemWindowInsetBottom());
			return insets;
		});

		loadServers();
	}

	@Override
	protected void onDestroy() {
		destroyed = true;
		loadGeneration++;
		super.onDestroy();
	}

	private void loadServers() {
		final int generation = ++loadGeneration;
		showLoading();
		ServerListRepository.load(handler, new ServerListRepository.Callback() {
			@Override
			public void onLoaded(LobbyData.Snapshot snapshot) {
				if(destroyed || generation != loadGeneration) return;
				allServers.clear();
				allServers.addAll(snapshot.servers);
				communities = snapshot.communities;
				communityNames.clear();
				for(final LobbyData.Community community : communities) {
					communityNames.put(community.id, community.name);
				}
				if(!"all".equals(selectedCommunity) && !communityNames.containsKey(selectedCommunity)) {
					selectedCommunity = "all";
				}
				adapter.setCommunityNames(communityNames);
				hasContent = true;
				showContent();
				buildChips();
				applyFilter();
			}

			@Override
			public void onError(String message) {
				if(destroyed || generation != loadGeneration) return;
				showError(message);
			}
		});
	}

	private void showLoading() {
		hasContent = false;
		loading.setVisibility(View.VISIBLE);
		serverList.setVisibility(View.GONE);
		empty.setVisibility(View.GONE);
		errorPanel.setVisibility(View.GONE);
		status.setText("正在同步 DDNet 主服务器…");
	}

	private void showContent() {
		loading.setVisibility(View.GONE);
		errorPanel.setVisibility(View.GONE);
		serverList.setVisibility(View.VISIBLE);
	}

	private void showError(String message) {
		hasContent = false;
		loading.setVisibility(View.GONE);
		serverList.setVisibility(View.GONE);
		empty.setVisibility(View.GONE);
		errorPanel.setVisibility(View.VISIBLE);
		errorText.setText(message);
		status.setText("主服务器连接失败");
	}

	private void applyFilter() {
		if(!hasContent) return;
		final String query = search.getText().toString().trim().toLowerCase(Locale.ROOT);
		final List<LobbyData.Server> filtered = new ArrayList<>();
		for(final LobbyData.Server server : allServers) {
			if(onlyNonEmpty && server.players <= 0) continue;
			if(!"all".equals(selectedCommunity) && !selectedCommunity.equals(server.communityId)) continue;
			if(!query.isEmpty() &&
				!server.name.toLowerCase(Locale.ROOT).contains(query) &&
				!server.mapName.toLowerCase(Locale.ROOT).contains(query)) {
				continue;
			}
			filtered.add(server);
		}
		adapter.setItems(filtered);
		status.setText(String.format(Locale.ROOT, "%d 个服务器 · %d 个结果", allServers.size(), filtered.size()));
		final boolean isEmpty = filtered.isEmpty();
		empty.setVisibility(isEmpty ? View.VISIBLE : View.GONE);
		serverList.setVisibility(isEmpty ? View.GONE : View.VISIBLE);
	}

	private void buildChips() {
		chips.removeAllViews();
		addChip("仅看有人", onlyNonEmpty, view -> {
			onlyNonEmpty = !onlyNonEmpty;
			buildChips();
			applyFilter();
		});
		addChip("全部社区", "all".equals(selectedCommunity), view -> {
			selectedCommunity = "all";
			buildChips();
			applyFilter();
		});
		for(final LobbyData.Community community : communities) {
			addChip(community.name + " " + community.serverCount, community.id.equals(selectedCommunity), view -> {
				selectedCommunity = community.id;
				buildChips();
				applyFilter();
			});
		}
	}

	private void addChip(String text, boolean selected, View.OnClickListener listener) {
		final TextView chip = new TextView(this);
		chip.setText(text);
		chip.setTextSize(13);
		chip.setGravity(Gravity.CENTER);
		chip.setPadding(dp(14), dp(8), dp(14), dp(8));
		chip.setBackgroundResource(R.drawable.bg_chip);
		chip.setTextColor(getColorStateList(R.color.chip_text));
		chip.setSelected(selected);
		chip.setOnClickListener(listener);
		final LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(
			LinearLayout.LayoutParams.WRAP_CONTENT,
			LinearLayout.LayoutParams.WRAP_CONTENT);
		params.rightMargin = dp(8);
		chips.addView(chip, params);
	}

	private int dp(int value) {
		return (int)(value * getResources().getDisplayMetrics().density + 0.5f);
	}

	@Override
	public void onSpectate(LobbyData.Server server) {
		final Intent intent = new Intent(this, ClientActivity.class);
		intent.putExtra("extra-commands", new String[] {
			"cl_spectate_on_join 1",
			"connect " + server.address,
		});
		startActivity(intent);
	}
}
