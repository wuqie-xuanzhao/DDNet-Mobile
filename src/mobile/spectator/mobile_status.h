#ifndef GAME_CLIENT_COMPONENTS_QMCLIENT_MOBILE_STATUS_H
#define GAME_CLIENT_COMPONENTS_QMCLIENT_MOBILE_STATUS_H

struct SQmMobileGameStatus
{
	int m_State = 0;
	int m_LoadingDetail = 0;
	int m_MapDownloadAmount = -1;
	int m_MapDownloadTotal = -1;
	bool m_Ready = false;
	bool m_Demo = false;
	float m_Fps = 0.0f;
	char m_aBackend[32] = "";
};

// Game-thread only: refresh the state consumed by the native loading overlay.
void QmMobileGameStatusUpdate(const SQmMobileGameStatus &Status);

// Thread-safe snapshot for JNI/NAPI. It never touches Client() or GameClient().
SQmMobileGameStatus QmMobileGameStatusSnapshot();

#endif
