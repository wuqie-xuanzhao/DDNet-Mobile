/* (c) Magnus Auvinen. See licence.txt in the root of the distribution for more information. */
/* If you are missing that file, acquire a complete release at teeworlds.com.                */
#ifndef GAME_CLIENT_COMPONENTS_SOUNDS_H
#define GAME_CLIENT_COMPONENTS_SOUNDS_H

#include <base/vmath.h>

#include <engine/shared/jobs.h>
#include <engine/sound.h>

#include <game/client/component.h>

#include <utility>
#include <vector>

struct CDataSound;

class CSoundLoading : public IJob
{
	CGameClient *m_pGameClient;
	bool m_Render;
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
	bool m_StageForReload;
	bool m_Staged = false;
	std::vector<std::pair<CDataSound *, int>> m_vStagedSamples;
#endif

public:
	CSoundLoading(CGameClient *pGameClient, bool Render
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
		,
		bool StageForReload = false
#endif
	);
	void Run() override;
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
	bool FinishStagedSamples(bool Commit);
#endif
};

class CSounds : public CComponent
{
	enum
	{
		QUEUE_SIZE = 32,
	};
	class CQueueEntry
	{
	public:
		int m_Channel;
		int m_SetId;
	};
	CQueueEntry m_aQueue[QUEUE_SIZE];
	int m_QueuePos;
	int64_t m_QueueWaitTime;
	std::shared_ptr<CSoundLoading> m_pSoundJob;
	bool m_WaitForSoundJob;
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
	int64_t m_ReloadRequest = 0;
	std::shared_ptr<CSoundLoading> m_pReloadJob;
#endif

	void UpdateChannels();
	int GetSampleId(int SetId);

	float m_GuiSoundVolume = -1.0f;
	float m_GameSoundVolume = -1.0f;
	float m_MapSoundVolume = -1.0f;
	float m_BackgroundMusicVolume = -1.0f;

public:
	// sound channels
	enum
	{
		CHN_GUI = 0,
		CHN_MUSIC,
		CHN_WORLD,
		CHN_GLOBAL,
		CHN_MAPSOUND,
	};

	int Sizeof() const override { return sizeof(*this); }
	void OnInit() override;
	void OnReset() override;
	void OnStateChange(int NewState, int OldState) override;
	void OnRender() override;
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
	void RequestReload(int64_t Request);
#endif

	void ClearQueue();
	void Enqueue(int Channel, int SetId);
	void Play(int Channel, int SetId, float Volume);
	void PlayAt(int Channel, int SetId, float Volume, vec2 Position);
	void PlayAndRecord(int Channel, int SetId, float Volume, vec2 Position);
	void Stop(int SetId);
	bool IsPlaying(int SetId);

	ISound::CVoiceHandle PlaySample(int Channel, int SampleId, int Flags, float Volume);
	ISound::CVoiceHandle PlaySampleAt(int Channel, int SampleId, int Flags, float Volume, vec2 Position);
};

#endif
