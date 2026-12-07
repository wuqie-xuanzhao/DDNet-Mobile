#ifndef GAME_CLIENT_COMPONENTS_QMCLIENT_MOBILE_DEMO_H
#define GAME_CLIENT_COMPONENTS_QMCLIENT_MOBILE_DEMO_H

#include <cstddef>

struct SQmMobileDemoSnapshot
{
	bool m_Active = false;
	bool m_Paused = false;
	float m_Speed = 1.0f;
	int m_FirstTick = -1;
	int m_CurrentTick = -1;
	int m_LastTick = -1;
	double m_CurrentSeconds = 0.0;
	double m_TotalSeconds = 0.0;
	float m_Progress = 0.0f;
	char m_aName[128] = "";
};

enum EQmMobileDemoAction
{
	QM_MOBILE_DEMO_ACTION_TOGGLE_PAUSE = 1,
	QM_MOBILE_DEMO_ACTION_SEEK_PERCENT = 2,
	QM_MOBILE_DEMO_ACTION_ADJUST_SPEED = 3,
	QM_MOBILE_DEMO_ACTION_CLOSE = 4,
};

// Thread-safe: may be called from the UI thread. Actions are queued and
// executed by the game thread in CQmMobileSpectator::OnRender.
void QmMobileDemoEnqueueAction(int Action, float Value = 0.0f);
void QmMobileDemoClearActions();

// Game-thread only: refresh the state consumed by the native overlay.
void QmMobileDemoUpdateSnapshot(const SQmMobileDemoSnapshot &Snapshot);

// Thread-safe snapshot for JNI/NAPI. It never touches Client() or GameClient().
SQmMobileDemoSnapshot QmMobileDemoSnapshot();

#endif
