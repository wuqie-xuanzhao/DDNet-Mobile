package org.ddnet.client;

import android.content.Context;
import android.content.Intent;

final class ClientSession {
	static final String SERVER = "session.server";
	static final String FOLLOW_NAME = "session.followName";
	static final String FOLLOW_CLAN = "session.followClan";
	static final String DEMO = "session.demo";
	static final String FRAME_RATE = "session.frameRate";
	static final String AUTO_SPECTATE = "session.autoSpectate";
	static final String HIDE_HUD = "session.hideHud";
	static final String VSYNC = "session.vsync";
	static final String PLAYER_NAME = "session.playerName";
	static final String PLAYER_CLAN = "session.playerClan";
	static final String SKIN_SOURCE = "session.skinSource";
	static final String SKIN_URL = "session.skinUrl";
	static final String LANGUAGE_FILE = "session.languageFile";
	static final String BACKEND = "session.backend";
	static final String GAME_OPTIONS = "session.gameOptionsV1";
	static final String ADMIN_TOKEN = "session.adminToken";
	public static final String THEME_MODE = "ddnet.themeMode";
	public static final String DYNAMIC_COLOR = "ddnet.dynamicColor";
	public static final String ACCENT_COLOR = "ddnet.accentColor";

	static Intent intent(Context context, String server, String name, String clan, String demo,
		int frameRate, boolean autoSpectate, boolean hideHud,
		String playerName, String playerClan, int skinSource, String skinUrl, boolean vsync,
		String languageFile, String backend, int[] gameOptions) {
		return new Intent(context, ClientActivity.class)
			.putExtra(SERVER, server)
			.putExtra(FOLLOW_NAME, name)
			.putExtra(FOLLOW_CLAN, clan)
			.putExtra(DEMO, demo)
			.putExtra(FRAME_RATE, frameRate)
			.putExtra(AUTO_SPECTATE, autoSpectate)
			.putExtra(HIDE_HUD, hideHud)
			.putExtra(VSYNC, vsync)
			.putExtra(PLAYER_NAME, playerName)
			.putExtra(PLAYER_CLAN, playerClan)
			.putExtra(SKIN_SOURCE, skinSource)
			.putExtra(SKIN_URL, skinUrl)
			.putExtra(LANGUAGE_FILE, languageFile)
			.putExtra(BACKEND, backend)
			.putExtra(GAME_OPTIONS, gameOptions);
	}

	private ClientSession() {}
}
