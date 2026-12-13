#ifndef HARMONYOS_SESSION_H
#define HARMONYOS_SESSION_H

#include <mobile/spectator/spectator_api.h>

#include <string>

struct CHarmonySession
{
	std::string m_Server;
	std::string m_FollowName;
	std::string m_Demo;
	// 会话层只带路径；设置统一在快照里（PrepareSession 按默认值打底后覆盖）。
	QmSpectatorSettingsSnapshot m_Settings{};
	// Wire ids 17/18 (engine config, not snapshot); -1 = keep engine default.
	int32_t m_DragSmooth = -1;
	int32_t m_DragSpeed = -1;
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
