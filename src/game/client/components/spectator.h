/* (c) Magnus Auvinen. See licence.txt in the root of the distribution for more information. */
/* If you are missing that file, acquire a complete release at teeworlds.com.                */
#ifndef GAME_CLIENT_COMPONENTS_SPECTATOR_H
#define GAME_CLIENT_COMPONENTS_SPECTATOR_H
#include <base/vmath.h>

#include <engine/console.h>

#include <game/client/component.h>
#include <game/client/ui.h>

#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
#include <generated/protocol.h>

#include <mobile/spectator/mobile_player_list.h>

#include <array>
#include <string>
#endif

class CSpectator : public CComponent
{
	enum
	{
		MULTI_VIEW = -4,
		NO_SELECTION = -3,
	};

	bool m_Active;
	bool m_WasActive;

	int m_SelectedSpectatorId;
	vec2 m_SelectorMouse;

	CUi::CTouchState m_TouchState;

	float m_MultiViewActivateDelay;
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
	qm_mobile_spectator::CPlayerListTouch m_MobileListTouch;
	std::array<int, MAX_CLIENTS> m_aMobilePlayers{};
	int m_MobilePlayerCount = 0;
	int m_MobilePressedTarget = NO_SELECTION;
	std::string m_MobilePressedName;

	struct CMobileLayout
	{
		CUIRect m_Panel;
		CUIRect m_Title;
		CUIRect m_FreeView;
		CUIRect m_MultiView;
		CUIRect m_Follow;
		qm_mobile_spectator::SPlayerGrid m_Grid;
	};
	CMobileLayout MobileLayout();
	int MobileTargetAt(const CMobileLayout &Layout, vec2 Position) const;
	void RenderMobile();
#endif

	bool CanChangeSpectatorId();

	static void ConKeySpectator(IConsole::IResult *pResult, void *pUserData);
	static void ConSpectate(IConsole::IResult *pResult, void *pUserData);
	static void ConSpectateNext(IConsole::IResult *pResult, void *pUserData);
	static void ConSpectatePrevious(IConsole::IResult *pResult, void *pUserData);
	static void ConSpectateClosest(IConsole::IResult *pResult, void *pUserData);
	static void ConMultiView(IConsole::IResult *pResult, void *pUserData);

public:
	CSpectator();
	int Sizeof() const override { return sizeof(*this); }

	void OnConsoleInit() override;
	bool OnCursorMove(float x, float y, IInput::ECursorType CursorType) override;
	bool OnInput(const IInput::CEvent &Event) override;
	void OnRender() override;
	void OnRelease() override;
	void OnReset() override;

	void Spectate(int SpectatorId, bool Automatic = false);
	void SpectateNext(bool Reverse);
	void SpectateClosest();
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
	void OpenMobileDemoPicker();
	bool OnTouchState(std::vector<IInput::CTouchFingerState> &vFingers) override;
#endif

	bool IsActive() const { return m_Active; }
};

#endif
