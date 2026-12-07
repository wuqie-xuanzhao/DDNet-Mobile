#ifndef HARMONYOS_SESSION_H
#define HARMONYOS_SESSION_H

#include <string>

struct CHarmonySession
{
	std::string m_Server;
	std::string m_FollowName;
	std::string m_Demo;
	std::string m_PlayerName;
	std::string m_PlayerClan;
	std::string m_SkinUrl;
	std::string m_LanguageFile;
	int m_FrameRate;
	int m_SkinSource;
	bool m_AutoSpectate;
	bool m_HideHud;
	bool m_Vsync;
};

const CHarmonySession &HarmonySession();
void RequestHarmonySessionEnd();
bool HarmonySessionEndRequested();
// Game thread: tell the ArkUI host that the session went offline and the lobby
// should be brought back to the foreground. The game loop must keep running
// until the host acknowledges with QmHarmonyFinishSession().
void QmHarmonyNotifySessionEnd(const char *pReason);
bool QmHarmonySessionEndPending(std::string *pReason);
void QmHarmonyFinishSession();
void QmHarmonyShowSpectatorMenu();

#endif
