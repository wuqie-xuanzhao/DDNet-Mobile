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

	static Intent intent(Context context, String server, String name, String clan, String demo,
		int frameRate, boolean autoSpectate, boolean hideHud) {
		return new Intent(context, ClientActivity.class)
			.putExtra(SERVER, server)
			.putExtra(FOLLOW_NAME, name)
			.putExtra(FOLLOW_CLAN, clan)
			.putExtra(DEMO, demo)
			.putExtra(FRAME_RATE, frameRate)
			.putExtra(AUTO_SPECTATE, autoSpectate)
			.putExtra(HIDE_HUD, hideHud);
	}

	private ClientSession() {}
}
