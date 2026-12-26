#include <base/log.h>
#include <base/time.h>

#include <engine/client.h>

#include <game/client/components/menus.h>
#include <game/client/gameclient.h>

#include <utility>

ColorRGBA CMenus::ms_GuiColor;
ColorRGBA CMenus::ms_ColorTabbarInactiveOutgame;
ColorRGBA CMenus::ms_ColorTabbarActiveOutgame;
ColorRGBA CMenus::ms_ColorTabbarHoverOutgame;
ColorRGBA CMenus::ms_ColorTabbarInactive;
ColorRGBA CMenus::ms_ColorTabbarActive = ColorRGBA(0, 0, 0, 0.5f);
ColorRGBA CMenus::ms_ColorTabbarHover;
ColorRGBA CMenus::ms_ColorTabbarInactiveIngame;
ColorRGBA CMenus::ms_ColorTabbarActiveIngame;
ColorRGBA CMenus::ms_ColorTabbarHoverIngame;

float CMenus::ms_ButtonHeight = 25.0f;
float CMenus::ms_ListheaderHeight = 17.0f;
float CMenus::ms_ListitemAdditionalHeight = 0.0f;

CMenus::CMenus()
{
	m_MenuPage = 0;
	m_GamePage = PAGE_GAME;
	m_Popup = POPUP_NONE;
	m_ShowStart = false;
	m_MenuActive = false;
	m_NeedRestartGraphics = false;
	m_NeedRestartSound = false;
	m_NeedRestartUpdate = false;
	m_NeedSendinfo = false;
	m_NeedSendDummyinfo = false;
	m_DemolistSelectedIndex = 0;
	m_DemoPlayerState = DEMOPLAYER_NONE;
	m_Dummy = false;
	m_LoadingState.m_LastRender = std::chrono::nanoseconds(0);
	m_LoadingState.m_Current = 0;
	m_LoadingState.m_Total = 0;
}

void CMenus::OnInterfacesInit(CGameClient *pClient)
{
	CComponentInterfaces::OnInterfacesInit(pClient);
}

void CMenus::OnInit()
{
	m_IsInit = true;
	m_MenuActive = false;
}

void CMenus::OnStateChange(int NewState, int OldState)
{
	(void)OldState;
	m_MenuActive = false;
	if(NewState == IClient::STATE_ONLINE || NewState == IClient::STATE_DEMOPLAYBACK)
	{
		SetActive(false);
	}
}

void CMenus::OnWindowResize()
{
}

void CMenus::OnRender()
{
	Ui()->ClearHotkeys();
}

bool CMenus::OnInput(const IInput::CEvent &Event)
{
	(void)Event;
	return false;
}

bool CMenus::OnCursorMove(float x, float y, IInput::ECursorType CursorType)
{
	(void)x;
	(void)y;
	(void)CursorType;
	return false;
}

void CMenus::OnShutdown()
{
}

void CMenus::SetActive(bool Active)
{
	if(Active)
	{
		m_MenuActive = false;
		return;
	}
	m_MenuActive = false;
	if(Client()->State() == IClient::STATE_ONLINE)
	{
		GameClient()->OnRelease();
	}
}

void CMenus::RenderLoadingDirect(const char *pCaption, const char *pContent, std::optional<float> Progress)
{
	(void)pCaption;
	(void)pContent;
	(void)Progress;

	const std::chrono::nanoseconds Now = time_get_nanoseconds();
	if(Now - m_LoadingState.m_LastRender < std::chrono::milliseconds(16))
		return;
	m_LoadingState.m_LastRender = Now;
#if defined(CONF_PLATFORM_ANDROID)
	GameClient()->m_MobileSpectator.RenderAndroidLoadingStage(pCaption, pContent, Progress);
#endif
	Client()->UpdateAndSwap();
}

void CMenus::RenderLoading(const char *pCaption, const char *pContent, int IncreaseCounter)
{
	(void)IncreaseCounter;
	RenderLoadingDirect(pCaption, pContent, std::nullopt);
}

void CMenus::FinishLoading()
{
}

void CMenus::PopupWarning(const char *pTopic, const char *pBody, const char *pButton, std::chrono::nanoseconds Duration)
{
	(void)pButton;
	(void)Duration;
	log_warn("client", "%s: %s", pTopic, pBody);
}

bool CMenus::CanDisplayWarning() const
{
	return true;
}

void CMenus::DemoSeekTick(IDemoPlayer::ETickOffset TickOffset)
{
	GameClient()->m_SuppressEvents = true;
	DemoPlayer()->SeekTick(TickOffset);
	GameClient()->m_SuppressEvents = false;
	DemoPlayer()->Pause();
}

void CMenus::ForceRefreshLanPage()
{
}

void CMenus::Connect(const char *pAddress)
{
	Client()->Connect(pAddress);
}

void CMenus::GhostlistPopulate()
{
	m_vGhosts.clear();
}

CMenus::CGhostItem *CMenus::GetOwnGhost()
{
	return nullptr;
}

void CMenus::UpdateOwnGhost(CGhostItem Item)
{
	(void)Item;
}

void CMenusSettingsControls::OnInterfacesInit(CGameClient *pClient)
{
	CComponentInterfaces::OnInterfacesInit(pClient);
}

CMenusIngameTouchControls::CBehaviorElements::CBehaviorElements() noexcept
{
	Reset();
}

CMenusIngameTouchControls::CBehaviorElements::CBehaviorElements(CBehaviorElements &&Other) noexcept :
	m_InputCommand(std::move(Other.m_InputCommand)), m_InputLabel(std::move(Other.m_InputLabel)), m_CachedCommands(std::move(Other.m_CachedCommands))
{
}

CMenusIngameTouchControls::CBehaviorElements::~CBehaviorElements()
{
	m_InputCommand.Deactivate();
	m_InputLabel.Deactivate();
}

CMenusIngameTouchControls::CBehaviorElements &CMenusIngameTouchControls::CBehaviorElements::operator=(CBehaviorElements &&Other) noexcept
{
	if(this == &Other)
	{
		return *this;
	}
	m_InputCommand = std::move(Other.m_InputCommand);
	m_InputLabel = std::move(Other.m_InputLabel);
	m_CachedCommands = std::move(Other.m_CachedCommands);
	return *this;
}

void CMenusIngameTouchControls::CBehaviorElements::Reset()
{
	m_CachedCommands = {};
	m_InputCommand.Clear();
	m_InputLabel.Clear();
}
