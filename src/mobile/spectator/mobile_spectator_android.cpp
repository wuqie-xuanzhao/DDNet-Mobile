#include "mobile_demo.h"
#include "mobile_spectator.h"
#include "mobile_spectator_ui.h"

#include <base/str.h>
#include <base/time.h>

#include <engine/client.h>
#include <engine/demo.h>
#include <engine/graphics.h>
#include <engine/textrender.h>

#include <game/client/gameclient.h>
#include <game/localization.h>

#if defined(CONF_PLATFORM_ANDROID)

#include <algorithm>
#include <cmath>
#include <limits>

using namespace qm_mobile_spectator;
using namespace qm_mobile_spectator_ui;

namespace
{
	void FormatDemoTime(double Seconds, char *pBuf, size_t Size)
	{
		if(!std::isfinite(Seconds) || Seconds < 0.0)
		{
			str_copy(pBuf, "--:--", Size);
			return;
		}
		const int Total = static_cast<int>(Seconds);
		str_format(pBuf, Size, "%d:%02d", Total / 60, Total % 60);
	}

	void FormatDemoSpeed(float Speed, char *pBuf, size_t Size)
	{
		if(!std::isfinite(Speed) || Speed <= 0.0f)
		{
			str_copy(pBuf, "--", Size);
			return;
		}
		str_format(pBuf, Size, "%gx", static_cast<double>(Speed));
	}

	int NextDemoSpeedSteps(float Speed)
	{
		constexpr int s_aCycle[] = {2, 4, 6, 7, 9, 11, 13}; // 0.5x, 1x, 1.5x, 2x, 4x, 8x, 16x
		int CurrentIndex = DEMO_SPEED_INDEX_DEFAULT;
		float BestDistance = std::numeric_limits<float>::max();
		for(int i = 0; i < static_cast<int>(std::size(DEMO_SPEEDS)); ++i)
		{
			const float Distance = std::fabs(DEMO_SPEEDS[i] - Speed);
			if(Distance < BestDistance)
			{
				BestDistance = Distance;
				CurrentIndex = i;
			}
		}

		int NextIndex = s_aCycle[0];
		for(size_t i = 0; i < std::size(s_aCycle); ++i)
		{
			if(s_aCycle[i] == CurrentIndex)
			{
				NextIndex = s_aCycle[(i + 1) % std::size(s_aCycle)];
				break;
			}
		}
		return NextIndex - CurrentIndex;
	}
} // namespace

CQmMobileSpectator::SQmAndroidDemoBarLayout CQmMobileSpectator::AndroidDemoBarLayout(vec2 Screen) const
{
	SQmAndroidDemoBarLayout Result{};
	constexpr float Margin = 16.0f;
	constexpr float Height = 50.0f;
	constexpr float Gap = 8.0f;
	constexpr float PauseWidth = 48.0f;
	constexpr float TimeWidth = 52.0f;
	constexpr float SpeedWidth = 54.0f;
	constexpr float CloseWidth = 46.0f;

	const CUIRect Area = MobileSafeArea(Screen);
	const float Width = std::max(0.0f, std::min(Area.w - Margin * 2.0f, 760.0f));
	const bool Compact = Width < 440.0f;
	// 安全区矮于控制条时先缩高、再钳顶边，避免 Bar 与展开行越出挖孔/手势条区。
	const float BarHeight = std::min(Compact ? Height + 42.0f : Height, Area.h);
	Result.m_Bar = {Area.Center().x - Width * 0.5f, std::clamp(Area.y + Area.h - BarHeight - 22.0f, Area.y, Area.y + Area.h - BarHeight), Width, BarHeight};

	CUIRect Row;
	Result.m_Bar.Margin(9.0f, &Row);
	CUIRect SeekRow;
	if(Compact)
	{
		Row.HSplitTop(36.0f, &SeekRow, &Row);
		Row.HSplitTop(5.0f, nullptr, &Row);
		const float ButtonWidth = Row.w / 4.0f;
		Row.VSplitLeft(ButtonWidth, &Result.m_Pause, &Row);
		Row.VSplitLeft(ButtonWidth, &Result.m_Speed, &Row);
		Row.VSplitMid(&Result.m_More, &Result.m_Close);
	}
	else
	{
		Row.VSplitRight(CloseWidth, &Row, &Result.m_Close);
		Row.VSplitRight(Gap, &Row, nullptr);
		Row.VSplitRight(50.0f, &Row, &Result.m_More);
		Row.VSplitRight(Gap, &Row, nullptr);
		Row.VSplitRight(SpeedWidth, &Row, &Result.m_Speed);
		Row.VSplitRight(Gap, &Row, nullptr);
		Row.VSplitRight(TimeWidth, &Row, &Result.m_TotalTime);
		Row.VSplitRight(Gap, &Row, nullptr);
		Row.VSplitLeft(PauseWidth, &Result.m_Pause, &Row);
		Row.VSplitLeft(Gap, nullptr, &Row);
		SeekRow = Row;
	}
	if(Compact)
		SeekRow.VSplitRight(std::min(TimeWidth, SeekRow.w * 0.22f), &SeekRow, &Result.m_TotalTime);
	SeekRow.VSplitLeft(std::min(TimeWidth, SeekRow.w * 0.28f), &Result.m_CurrentTime, &SeekRow);
	SeekRow.VMargin(std::min(Gap, SeekRow.w * 0.10f), &SeekRow);

	Result.m_Seek = {SeekRow.x, SeekRow.Center().y - 9.0f, SeekRow.w, 18.0f};
	Result.m_SeekHit = {SeekRow.x - 4.0f, SeekRow.y, SeekRow.w + 8.0f, SeekRow.h};
	if(m_DemoStepsVisible)
	{
		const float StepsWidth = std::min(Width, 380.0f);
		Result.m_Steps = {Area.Center().x - StepsWidth * 0.5f, std::max(Area.y, Result.m_Bar.y - 46.0f), StepsWidth, 40.0f};
		const float ItemWidth = (StepsWidth - 24.0f) / 5.0f;
		CUIRect Steps = Result.m_Steps;
		for(CUIRect *pItem : {&Result.m_Backward, &Result.m_Forward, &Result.m_PreviousPlayer, &Result.m_Players})
		{
			Steps.VSplitLeft(ItemWidth, pItem, &Steps);
			Steps.VSplitLeft(6.0f, nullptr, &Steps);
		}
		Result.m_NextPlayer = Steps;
	}
	return Result;
}

void CQmMobileSpectator::RenderZenMenu(const vec2 &Screen)
{
	Graphics()->MapScreenToSize(Screen.x, Screen.y);
	const CUIRect Menu = SafeControlLayout(Screen, Client()->State() == IClient::STATE_DEMOPLAYBACK).m_aButtons[MENU];
	DrawButtonSurface(Menu, ColorRGBA(0.0f, 0.0f, 0.0f, 0.18f), 12.0f);
	RenderIcon("\xEE\x89\xB0", Menu, 18.0f, SLabelProperties{});
}

void CQmMobileSpectator::RenderAndroidDemoBar(const vec2 &Screen)
{
	Graphics()->MapScreenToSize(Screen.x, Screen.y);
	const SQmMobileDemoSnapshot Snapshot = QmMobileDemoSnapshot();
	const SQmAndroidDemoBarLayout Layout = AndroidDemoBarLayout(Screen);

	DrawButtonSurface(Layout.m_Bar, ColorRGBA(0.0f, 0.0f, 0.0f, 0.62f), 16.0f);
	DrawButtonSurface(Layout.m_Pause, ui_token::color::SURFACE_GLASS, 10.0f);
	DrawButtonSurface(Layout.m_Speed, ui_token::color::SURFACE_GLASS, 10.0f);
	DrawButtonSurface(Layout.m_Close, ui_token::color::SURFACE_GLASS, 10.0f);
	DrawButtonSurface(Layout.m_More, ui_token::color::SURFACE_GLASS, 10.0f);
	Ui()->DoLabel(&Layout.m_More, m_DemoStepsVisible ? "−" : "+", 16.0f, TEXTALIGN_MC);
	if(m_DemoStepsVisible)
	{
		const CUIRect aControls[] = {Layout.m_Backward, Layout.m_Forward, Layout.m_PreviousPlayer, Layout.m_Players, Layout.m_NextPlayer};
		const char *apLabels[] = {"−5 s", "+5 s", "◀", Localize("Players"), "▶"};
		for(size_t i = 0; i < std::size(aControls); ++i)
		{
			DrawButtonSurface(aControls[i], ColorRGBA(0.0f, 0.0f, 0.0f, 0.62f), 10.0f);
			Ui()->DoLabel(&aControls[i], apLabels[i], 12.0f, TEXTALIGN_MC);
		}
	}

	SLabelProperties Props;
	Props.m_StopAtEnd = true;
	Props.m_MinimumFontSize = 7.0f;
	RenderIcon(Snapshot.m_Active && Snapshot.m_Paused ? "\xEE\x8F\x90" : "\xEE\x8E\x9E", Layout.m_Pause, 18.0f, Props);
	RenderIcon("\xEE\x93\xB6", Layout.m_Close, 17.0f, Props);

	char aSpeed[16];
	FormatDemoSpeed(Snapshot.m_Active ? Snapshot.m_Speed : 0.0f, aSpeed, sizeof(aSpeed));
	Ui()->DoLabel(&Layout.m_Speed, aSpeed, 12.5f, TEXTALIGN_MC);

	const float Progress = Snapshot.m_Active ? (m_DemoSeekPreview >= 0.0f ? std::clamp(m_DemoSeekPreview, 0.0f, 1.0f) : std::clamp(Snapshot.m_Progress, 0.0f, 1.0f)) : 0.0f;
	const float CurrentSeconds = m_DemoSeekPreview >= 0.0f ? Snapshot.m_TotalSeconds * Progress : Snapshot.m_CurrentSeconds;
	char aCurrent[16];
	char aTotal[16];
	FormatDemoTime(Snapshot.m_Active ? CurrentSeconds : -1.0, aCurrent, sizeof(aCurrent));
	FormatDemoTime(Snapshot.m_Active ? Snapshot.m_TotalSeconds : -1.0, aTotal, sizeof(aTotal));
	Ui()->DoLabel(&Layout.m_CurrentTime, aCurrent, 11.5f, TEXTALIGN_MC);
	Ui()->DoLabel(&Layout.m_TotalTime, aTotal, 11.5f, TEXTALIGN_MC);

	CUIRect Track = {Layout.m_Seek.x, Layout.m_Seek.Center().y - 3.0f, Layout.m_Seek.w, 6.0f};
	Track.Draw(ColorRGBA(1.0f, 1.0f, 1.0f, 0.18f), IGraphics::CORNER_ALL, 3.0f);
	if(Progress > 0.0f)
	{
		CUIRect Fill = Track;
		Fill.w *= Progress;
		Fill.Draw(ColorRGBA(0.35f, 0.59f, 0.89f, 1.0f), IGraphics::CORNER_ALL, 3.0f);
	}
	const vec2 Knob = {Track.x + Track.w * Progress, Track.Center().y};
	const CUIRect KnobRect = {Knob.x - 5.0f, Knob.y - 5.0f, 10.0f, 10.0f};
	KnobRect.Draw(ColorRGBA(1.0f, 1.0f, 1.0f, 0.92f), IGraphics::CORNER_ALL, 5.0f);
}

void CQmMobileSpectator::HandleAndroidDemoBarTouch(std::vector<IInput::CTouchFingerState> &vFingers, const vec2 &Screen)
{
	const SQmAndroidDemoBarLayout Layout = AndroidDemoBarLayout(Screen);
	const SQmMobileDemoSnapshot Snapshot = QmMobileDemoSnapshot();
	const std::vector<IInput::CTouchFinger> PreviousFingers = m_vDemoBarPreviousFingers;
	m_vDemoBarPreviousFingers.clear();
	for(const auto &Finger : vFingers)
		m_vDemoBarPreviousFingers.push_back(Finger.m_Finger);

	m_vDemoBarFingers.erase(std::remove_if(m_vDemoBarFingers.begin(), m_vDemoBarFingers.end(), [&](const IInput::CTouchFinger &Finger) {
		return std::none_of(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == Finger; });
	}),
		m_vDemoBarFingers.end());
	if(m_DemoSeekFinger.has_value())
	{
		const bool StillDown = std::any_of(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == *m_DemoSeekFinger; });
		if(!StillDown)
		{
			if(m_DemoSeekPreview >= 0.0f)
				QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_SEEK_PERCENT, m_DemoSeekPreview);
			m_DemoSeekFinger.reset();
			m_DemoSeekPreview = -1.0f;
		}
	}

	for(auto It = vFingers.begin(); It != vFingers.end();)
	{
		const vec2 Position = It->m_Position * Screen;
		const bool WasBarFinger = std::find(m_vDemoBarFingers.begin(), m_vDemoBarFingers.end(), It->m_Finger) != m_vDemoBarFingers.end();
		if(WasBarFinger)
		{
			if(m_DemoSeekFinger.has_value() && It->m_Finger == *m_DemoSeekFinger)
			{
				const float Percent = std::clamp((Position.x - Layout.m_Seek.x) / std::max(Layout.m_Seek.w, 1.0f), 0.0f, 1.0f);
				m_DemoSeekPreview = Percent;
			}
			It = vFingers.erase(It);
			continue;
		}

		const bool NewPress = std::find(PreviousFingers.begin(), PreviousFingers.end(), It->m_Finger) == PreviousFingers.end();
		if(!NewPress || (!Layout.m_Bar.Inside(Position) && !(m_DemoStepsVisible && Layout.m_Steps.Inside(Position))))
		{
			++It;
			continue;
		}

		m_vDemoBarFingers.push_back(It->m_Finger);
		if(Layout.m_Pause.Inside(Position))
		{
			QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_TOGGLE_PAUSE);
		}
		else if(Layout.m_Speed.Inside(Position))
		{
			if(Snapshot.m_Active)
				QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_ADJUST_SPEED, static_cast<float>(NextDemoSpeedSteps(Snapshot.m_Speed)));
		}
		else if(Layout.m_Close.Inside(Position))
		{
			QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_CLOSE);
		}
		else if(Layout.m_More.Inside(Position))
		{
			m_DemoStepsVisible = !m_DemoStepsVisible;
		}
		else if(Snapshot.m_Active && (Layout.m_Backward.Inside(Position) || Layout.m_Forward.Inside(Position)))
		{
			DemoPlayer()->SeekTime(Layout.m_Backward.Inside(Position) ? -5.0f : 5.0f);
		}
		else if(Layout.m_Players.Inside(Position))
		{
			GameClient()->m_Spectator.OpenMobileDemoPicker();
		}
		else if(Layout.m_PreviousPlayer.Inside(Position) || Layout.m_NextPlayer.Inside(Position))
		{
			GameClient()->m_Spectator.SpectateNext(Layout.m_PreviousPlayer.Inside(Position));
		}
		else if(Layout.m_SeekHit.Inside(Position))
		{
			m_DemoSeekFinger = It->m_Finger;
			const float Percent = std::clamp((Position.x - Layout.m_Seek.x) / std::max(Layout.m_Seek.w, 1.0f), 0.0f, 1.0f);
			m_DemoSeekPreview = Percent;
		}
		It = vFingers.erase(It);
	}
}

bool CQmMobileSpectator::AndroidLoadingOverlayVisible() const
{
	if(!qm_mobile_spectator::Enabled())
		return false;
	const int State = Client()->State();
	if(State == IClient::STATE_CONNECTING || State == IClient::STATE_LOADING)
		return true;
	return State == IClient::STATE_ONLINE && GameClient()->m_Snap.m_pGameInfoObj == nullptr;
}

CQmMobileSpectator::SQmAndroidLoadingLayout CQmMobileSpectator::AndroidLoadingLayout(vec2 Screen) const
{
	SQmAndroidLoadingLayout Result{};
	const CUIRect Area = MobileSafeArea(Screen);
	const float Width = std::min(Area.w * 0.66f, 480.0f);
	// 卡片高度钳到安全区内：居中计算才不会在短横屏上上下溢出。
	const float Height = std::min(226.0f, Area.h);
	Result.m_Card = {Area.Center().x - Width * 0.5f, Area.Center().y - Height * 0.5f, Width, Height};
	CUIRect Inner;
	Result.m_Card.Margin(18.0f, &Inner);
	Inner.HSplitBottom(40.0f, &Inner, &Result.m_Return);
	Result.m_Return.VMargin(70.0f, &Result.m_Return);
	return Result;
}

void CQmMobileSpectator::HandleAndroidChatScroll(std::vector<IInput::CTouchFingerState> &vFingers)
{
	const auto vPrevious = std::move(m_vChatPreviousFingers);
	m_vChatPreviousFingers.clear();
	for(const auto &Finger : vFingers)
		m_vChatPreviousFingers.push_back(Finger.m_Finger);
	if(m_ChatScrollFinger && std::find(m_vChatPreviousFingers.begin(), m_vChatPreviousFingers.end(), *m_ChatScrollFinger) == m_vChatPreviousFingers.end())
		m_ChatScrollFinger.reset();
	if(!m_ChatScrollFinger && vFingers.size() == 1)
	{
		const auto &Finger = vFingers.front();
		if(std::find(vPrevious.begin(), vPrevious.end(), Finger.m_Finger) == vPrevious.end() &&
			GameClient()->m_Chat.MobileHitChat(Finger.m_Position))
		{
			m_ChatScrollFinger = Finger.m_Finger;
			m_ChatScrollY = Finger.m_Position.y;
		}
	}
	if(m_ChatScrollFinger)
	{
		auto It = std::find_if(vFingers.begin(), vFingers.end(), [&](const auto &Finger) { return Finger.m_Finger == *m_ChatScrollFinger; });
		if(It != vFingers.end())
		{
			constexpr float STEP = 0.035f;
			const int Delta = static_cast<int>((It->m_Position.y - m_ChatScrollY) / STEP);
			if(Delta != 0)
			{
				GameClient()->m_Chat.MobileScrollChat(Delta);
				m_ChatScrollY += Delta * STEP;
			}
			vFingers.erase(It);
		}
	}
}

void CQmMobileSpectator::RenderAndroidLoadingStage(const char *pCaption, const char *pContent, std::optional<float> Progress)
{
	if(Client()->State() == IClient::STATE_LOADING)
		RenderAndroidLoadingOverlay(ScreenSize(), pCaption, pContent, Progress);
}

void CQmMobileSpectator::RenderAndroidLoadingOverlay(const vec2 &Screen, const char *pCaption, const char *pContent, std::optional<float> StageProgress)
{
	Graphics()->MapScreenToSize(Screen.x, Screen.y);
	Graphics()->TextureClear();
	Graphics()->QuadsBegin();
	Graphics()->SetColor4(
		ColorRGBA(0.05f, 0.18f, 0.21f, 1.0f), ColorRGBA(0.11f, 0.12f, 0.26f, 1.0f),
		ColorRGBA(0.03f, 0.09f, 0.14f, 1.0f), ColorRGBA(0.04f, 0.07f, 0.14f, 1.0f));
	const IGraphics::CQuadItem Background(0.0f, 0.0f, Screen.x, Screen.y);
	Graphics()->QuadsDrawTL(&Background, 1);
	Graphics()->QuadsEnd();

	const SQmAndroidLoadingLayout Layout = AndroidLoadingLayout(Screen);
	DrawButtonSurface(Layout.m_Card, ColorRGBA(0.06f, 0.10f, 0.17f, 1.0f), 18.0f);

	char aTitle[192] = "";
	char aDetail[256] = "";
	char aHint[128] = "";
	float Progress = -1.0f;
	const int State = Client()->State();
	const int Total = Client()->MapDownloadTotalsize();
	const int Amount = std::max(0, Client()->MapDownloadAmount());
	const int ElapsedSeconds = std::max(0, static_cast<int>((time_get() - Client()->StateStartTime()) / (double)time_freq()));

	if(pCaption != nullptr)
	{
		str_copy(aTitle, pCaption);
		if(pContent != nullptr)
			str_copy(aDetail, pContent);
		if(StageProgress)
			Progress = std::clamp(*StageProgress, 0.0f, 1.0f);
	}
	else if(Total > 0)
	{
		Progress = std::clamp(Amount / (float)Total, 0.0f, 1.0f);
		str_copy(aTitle, Localize("Downloading map"), sizeof(aTitle));
		const char *pMapName = Client()->MapDownloadName();
		str_format(aDetail, sizeof(aDetail), "%s", pMapName != nullptr ? pMapName : "");
		str_format(aHint, sizeof(aHint), "%d%%  %d / %d KiB", static_cast<int>(Progress * 100.0f), Amount / 1024, Total / 1024);
	}
	else if(State == IClient::STATE_CONNECTING)
	{
		str_copy(aTitle, Localize("Connecting to"), sizeof(aTitle));
		const char *pAddress = Client()->ConnectAddressString();
		const char *pEndpoint = str_find(pAddress, "://");
		str_copy(aDetail, pEndpoint ? pEndpoint + 3 : pAddress);
		if(ElapsedSeconds >= 4)
			str_copy(aHint, Localize("No answer from server yet."), sizeof(aHint));
	}
	else if(State == IClient::STATE_LOADING)
	{
		switch(Client()->LoadingStateDetail())
		{
		case IClient::LOADING_STATE_DETAIL_INITIAL:
			str_copy(aTitle, Localize("Getting game info"), sizeof(aTitle));
			break;
		case IClient::LOADING_STATE_DETAIL_LOADING_MAP:
			str_copy(aTitle, Localize("Loading map file from storage"), sizeof(aTitle));
			break;
		case IClient::LOADING_STATE_DETAIL_LOADING_DEMO:
			str_copy(aTitle, Localize("Loading demo file from storage"), sizeof(aTitle));
			break;
		case IClient::LOADING_STATE_DETAIL_SENDING_READY:
			str_copy(aTitle, Localize("Requesting to join the game"), sizeof(aTitle));
			break;
		case IClient::LOADING_STATE_DETAIL_GETTING_READY:
			str_copy(aTitle, Localize("Sending initial client info"), sizeof(aTitle));
			break;
		}
		const char *pAddress = Client()->ConnectAddressString();
		const char *pEndpoint = str_find(pAddress, "://");
		str_copy(aDetail, pEndpoint ? pEndpoint + 3 : pAddress);
	}
	else
	{
		str_copy(aTitle, Localize("Connected"), sizeof(aTitle));
		str_copy(aDetail, Localize("Getting game info"), sizeof(aDetail));
	}

	CUIRect Inner;
	Layout.m_Card.Margin(18.0f, &Inner);
	CUIRect Button;
	Inner.HSplitBottom(40.0f, &Inner, &Button);

	CUIRect Line;
	Inner.HSplitTop(28.0f, &Line, &Inner);
	Ui()->DoLabel(&Line, aTitle, 19.0f, TEXTALIGN_MC);
	Inner.HSplitTop(8.0f, nullptr, &Inner);
	Inner.HSplitTop(22.0f, &Line, &Inner);
	SLabelProperties Props;
	Props.m_EllipsisAtEnd = true;
	Props.m_MaxWidth = Line.w;
	Ui()->DoLabel(&Line, aDetail, 14.0f, TEXTALIGN_MC, Props);

	if(Progress >= 0.0f)
	{
		Inner.HSplitTop(12.0f, nullptr, &Inner);
		CUIRect Track;
		Inner.HSplitTop(8.0f, &Track, &Inner);
		Track.VMargin(40.0f, &Track);
		Track.Draw(ColorRGBA(1.0f, 1.0f, 1.0f, 0.16f), IGraphics::CORNER_ALL, 4.0f);
		CUIRect Fill = Track;
		Fill.w *= Progress;
		Fill.Draw(ColorRGBA(0.35f, 0.59f, 0.89f, 1.0f), IGraphics::CORNER_ALL, 4.0f);
	}

	if(aHint[0] != '\0' || ((State == IClient::STATE_CONNECTING || State == IClient::STATE_LOADING) && ElapsedSeconds >= 3))
	{
		Inner.HSplitTop(10.0f, nullptr, &Inner);
		Inner.HSplitTop(18.0f, &Line, &Inner);
		if(aHint[0] != '\0' && ElapsedSeconds >= 3)
		{
			char aTimedHint[192];
			str_format(aTimedHint, sizeof(aTimedHint), "%s  |  %d s", aHint, ElapsedSeconds);
			str_copy(aHint, aTimedHint);
		}
		else if(aHint[0] == '\0')
			str_format(aHint, sizeof(aHint), "%d s", ElapsedSeconds);
		Ui()->DoLabel(&Line, aHint, 12.0f, TEXTALIGN_MC);
	}

	DrawButtonSurface(Layout.m_Return, ui_token::color::SURFACE_GLASS, 10.0f);
	Ui()->DoLabel(&Layout.m_Return, Localize("Disconnect"), 13.0f, TEXTALIGN_MC);
}

void CQmMobileSpectator::HandleAndroidLoadingTouch(std::vector<IInput::CTouchFingerState> &vFingers, const vec2 &Screen)
{
	const SQmAndroidLoadingLayout Layout = AndroidLoadingLayout(Screen);
	for(const auto &Finger : vFingers)
	{
		if(Layout.m_Return.Inside(Finger.m_Position * Screen))
		{
			Client()->Disconnect();
			return;
		}
	}
}

#endif
