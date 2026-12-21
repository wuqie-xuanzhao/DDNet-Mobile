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
	// Wire ids 17/18/19 (engine config, not snapshot); -1 = keep engine default.
	int32_t m_DragSmooth = -1;
	int32_t m_DragSpeed = -1;
	int32_t m_PanelOpacity = -1;
};

const CHarmonySession &HarmonySession();
void RequestHarmonySessionEnd();
bool HarmonySessionEndRequested();
// 向系统投票期望帧率（120Hz 档位）。SDL 鸿蒙后端不调
// OH_NativeXComponent_SetExpectedFrameRateRange，面板在省电策略下可能停在
// 60Hz 档，导致游戏已按 frame_rate 提交的帧被系统降频呈现。
// 须在游戏线程每帧调用；窗口就绪后只在目标帧率变化时实际下发。
void HarmonyVoteExpectedFrameRate();
// Game thread: tell the ArkUI host that the session went offline and the lobby
// should be brought back to the foreground. The game loop must keep running
// until the host acknowledges with QmHarmonyFinishSession().
void QmHarmonyNotifySessionEnd(const char *pReason);
bool QmHarmonySessionEndPending(std::string *pReason);
void QmHarmonyFinishSession();
void QmHarmonyShowSpectatorMenu();

#endif
