#include "mobile_spectator.h"
#include "mobile_spectator_ui.h"

#include <base/str.h>
#include <base/time.h>

#include <engine/font_icons.h>
#include <engine/graphics.h>
#include <engine/shared/config.h>
#include <engine/textrender.h>

#include <game/client/animstate.h>
#include <game/client/gameclient.h>
#include <game/client/render.h>
#include <game/localization.h>

#include <algorithm>
#include <chrono>
#include <vector>

using namespace qm_mobile_spectator;
using namespace qm_mobile_spectator_ui;

void CQmMobileSpectator::ShowToast(const char *pText)
{
	str_copy(m_aToastText, pText, sizeof(m_aToastText));
	m_ToastUntil = time_get_nanoseconds() + std::chrono::milliseconds(2400);
}

void CQmMobileSpectator::DrawButtonSurface(const CUIRect &Rect, const ColorRGBA &Color, float Rounding)
{
	Rect.Draw(Color, IGraphics::CORNER_ALL, Rounding);
}

void CQmMobileSpectator::RenderIcon(const char *pIcon, const CUIRect &Rect, float Size, const SLabelProperties &Props)
{
	TextRender()->SetFontPreset(EFontPreset::MOBILE_SPECTATOR_ICONS);
	Ui()->DoLabel(&Rect, pIcon, Size, TEXTALIGN_MC, Props);
	TextRender()->SetFontPreset(EFontPreset::DEFAULT_FONT);
}

void CQmMobileSpectator::RenderIsland(const vec2 &Screen)
{
	// 底部观战灵动岛：常驻显示当前取景对象（含多视角锁定的 Tee 列表、自动镜头标识），点一下回自由视角。
	// 宽度跟着内容走，两侧不留空白；命中判定用同一矩形，避免和显示错位。
	char aBuf[128];
	const int SpectatorId = GameClient()->m_Snap.m_SpecInfo.m_SpectatorId;
	const bool MultiView = GameClient()->m_MultiViewActivated;
	const bool Following = !MultiView && GameClient()->m_Snap.m_SpecInfo.m_Active &&
			       SpectatorId >= 0 && SpectatorId < MAX_CLIENTS && GameClient()->m_aClients[SpectatorId].m_Active;

	std::vector<int> vLockedIds;
	if(MultiView)
	{
		const bool AnyExplicit = std::any_of(std::begin(GameClient()->m_aMultiViewId), std::end(GameClient()->m_aMultiViewId), [](bool Active) { return Active; });
		for(int Id = 0; Id < MAX_CLIENTS; ++Id)
		{
			const auto *pInfo = GameClient()->m_Snap.m_apPlayerInfos[Id];
			if(!pInfo || pInfo->m_Team == TEAM_SPECTATORS || !GameClient()->m_aClients[Id].m_Active)
				continue;
			if(AnyExplicit ? GameClient()->m_aMultiViewId[Id] : GameClient()->m_Teams.Team(Id) == GameClient()->m_MultiViewTeam)
				vLockedIds.push_back(Id);
		}
		if(vLockedIds.empty())
			str_copy(aBuf, Localize("Multi-View"));
		else
			str_format(aBuf, sizeof(aBuf), "%s (%d)", Localize("Multi-View"), static_cast<int>(vLockedIds.size()));
	}
	else if(Following)
	{
		const auto &Player = GameClient()->m_aClients[SpectatorId];
		if(g_Config.m_ClShowIds)
			str_format(aBuf, sizeof(aBuf), Localize("Following %d: %s", "Spectating"), SpectatorId, Player.m_aName);
		else
			str_format(aBuf, sizeof(aBuf), Localize("Following %s", "Spectating"), Player.m_aName);
	}
	else
	{
		str_copy(aBuf, Localize("Free-View"));
	}

	constexpr float IslandFontSize = 10.0f;
	const float TextWidth = TextRender()->TextWidth(IslandFontSize, aBuf);

	// 锁定的 Tee 头像（单视角跟随展示 1 个，多视角最多展示 4 个 + 溢出计数）。
	std::vector<int> vPreviewIds;
	if(MultiView)
	{
		const size_t MaxAvatars = 4;
		for(size_t i = 0; i < std::min(vLockedIds.size(), MaxAvatars); ++i)
			vPreviewIds.push_back(vLockedIds[i]);
	}
	else if(Following)
	{
		vPreviewIds.push_back(SpectatorId);
	}
	const int OverflowCount = MultiView && vLockedIds.size() > vPreviewIds.size() ? static_cast<int>(vLockedIds.size() - vPreviewIds.size()) : 0;
	char aOverflow[16] = "";
	float OverflowWidth = 0.0f;
	if(OverflowCount > 0)
	{
		str_format(aOverflow, sizeof(aOverflow), "+%d", OverflowCount);
		OverflowWidth = TextRender()->TextWidth(8.0f, aOverflow) + 4.0f;
	}
	constexpr float AvatarStep = 15.0f;
	const float AvatarsWidth = vPreviewIds.empty() ? 0.0f : (vPreviewIds.size() * AvatarStep + OverflowWidth + 6.0f);

	const bool ShowAutoTag = !MultiView && Following &&
				 Client()->State() != IClient::STATE_DEMOPLAYBACK &&
				 GameClient()->m_Camera.SpectatingPlayer() &&
				 GameClient()->m_Camera.CanUseAutoSpecCamera() &&
				 g_Config.m_ClSpecAutoSync;
	const char *pAutoLabel = Localize("AUTO", "Spectating Camera Mode Icon");
	const float AutoTagWidth = ShowAutoTag ? (6.0f + TextRender()->TextWidth(6.5f, pAutoLabel) + 12.0f) : 0.0f;

	// 按安全区布局：底部手势条/挖孔都避开，安全区窄时先缩宽度、再钳位置，不越界。
	const CUIRect Area = MobileSafeArea(Screen);
	const float DesiredWidth = TextWidth + AvatarsWidth + AutoTagWidth + 28.0f;
	const float IslandWidth = std::min(std::max(DesiredWidth, std::min(120.0f, Area.w)), Area.w);
	const float IslandHeight = std::min(32.0f, Area.h);
	const CUIRect Nominal = {Area.Center().x - IslandWidth * 0.5f,
		std::clamp(Area.y + Area.h - 46.0f, Area.y, Area.y + Area.h - IslandHeight), IslandWidth, IslandHeight};

	DrawButtonSurface(Nominal, ui_token::color::SURFACE_OVERLAY, Nominal.h * 0.5f);

	CUIRect Content = Nominal;
	Content.VMargin(10.0f, &Content);
	if(ShowAutoTag && Content.w > AutoTagWidth + 24.0f)
	{
		CUIRect AutoTag;
		Content.VSplitRight(AutoTagWidth, &Content, &AutoTag);
		Content.VSplitRight(6.0f, &Content, nullptr);
		AutoTag.HMargin((AutoTag.h - 16.0f) * 0.5f, &AutoTag);
		const bool AutoEnabled = GameClient()->m_Camera.m_AutoSpecCamera;
		AutoTag.Draw(ColorRGBA(1.0f, 1.0f, 1.0f, AutoEnabled ? 0.42f : 0.12f), IGraphics::CORNER_ALL, 4.0f);
		TextRender()->TextColor(1.0f, 1.0f, 1.0f, AutoEnabled ? 1.0f : 0.65f);
		CUIRect IconRect, TextRect;
		AutoTag.VSplitLeft(11.0f, &IconRect, &TextRect);
		RenderIcon(FontIcon::CAMERA, IconRect, 6.5f, SLabelProperties{});
		Ui()->DoLabel(&TextRect, pAutoLabel, 6.5f, TEXTALIGN_MC);
		TextRender()->TextColor(TextRender()->DefaultTextColor());
	}

	if(!vPreviewIds.empty() && Content.w > AvatarsWidth + 32.0f)
	{
		CUIRect AvatarsRect;
		if(MultiView)
		{
			Content.VSplitRight(AvatarsWidth, &Content, &AvatarsRect);
			Content.VSplitRight(4.0f, &Content, nullptr);
		}
		else
		{
			Content.VSplitLeft(AvatarsWidth, &AvatarsRect, &Content);
			Content.VSplitLeft(2.0f, nullptr, &Content);
		}
		const CAnimState *pIdle = CAnimState::GetIdle();
		float AvatarX = AvatarsRect.x + 8.0f;
		for(int Id : vPreviewIds)
		{
			CTeeRenderInfo Tee = GameClient()->m_aClients[Id].m_RenderInfo;
			Tee.m_Size = 15.0f;
			vec2 Offset;
			CRenderTools::GetRenderTeeOffsetToRenderedTee(pIdle, &Tee, Offset);
			RenderTools()->RenderTee(pIdle, &Tee, EMOTE_NORMAL, vec2(1.0f, 0.0f), vec2(AvatarX, AvatarsRect.Center().y + Offset.y));
			AvatarX += AvatarStep;
		}
		if(OverflowCount > 0)
		{
			CUIRect OverflowRect{AvatarX - 4.0f, AvatarsRect.y, OverflowWidth, AvatarsRect.h};
			TextRender()->TextColor(1.0f, 1.0f, 1.0f, 0.8f);
			Ui()->DoLabel(&OverflowRect, aOverflow, 8.0f, TEXTALIGN_MC);
			TextRender()->TextColor(TextRender()->DefaultTextColor());
		}
	}

	SLabelProperties IslandProps;
	IslandProps.m_EllipsisAtEnd = true;
	IslandProps.m_MaxWidth = Content.w;
	Ui()->DoLabel(&Content, aBuf, IslandFontSize, TEXTALIGN_MC, IslandProps);

	m_IslandRect = Nominal;
}

void CQmMobileSpectator::RenderToast(const vec2 &Screen)
{
	if(m_aToastText[0] == '\0' || m_ToastUntil == std::chrono::nanoseconds::zero())
		return;
	const std::chrono::nanoseconds Now = time_get_nanoseconds();
	if(Now >= m_ToastUntil)
	{
		m_aToastText[0] = '\0';
		m_ToastUntil = std::chrono::nanoseconds::zero();
		return;
	}
	// 最后 400ms 淡出，避免提示突然消失。
	const float Remaining = std::chrono::duration<float>(m_ToastUntil - Now).count();
	const float Alpha = std::clamp(Remaining / 0.4f, 0.0f, 1.0f);

	// 只包住文字：不做固定宽度的大底板，字号也比按钮标签小一号。
	const float FontSize = 10.0f;
	const float TextWidth = TextRender()->TextWidth(FontSize, m_aToastText);
	const CUIRect Area = MobileSafeArea(Screen);
	const float ToastWidth = std::min(std::max(TextWidth + 26.0f, 96.0f), Area.w * 0.6f);
	CUIRect Toast = {Area.Center().x - ToastWidth * 0.5f, Area.y + 12.0f, ToastWidth, std::min(28.0f, Area.h)};
	// 顶部投票条占着中间时把提示让到它下面；安全区矮时钳回底边以内。
	if(MobileVoteBarVisible())
		Toast.y = Area.y + 96.0f;
	Toast.y = std::clamp(Toast.y, Area.y, Area.y + Area.h - Toast.h);

	DrawButtonSurface(Toast, ColorRGBA(0.0f, 0.0f, 0.0f, 0.55f * Alpha), 10.0f);
	TextRender()->TextColor(ColorRGBA(1.0f, 1.0f, 1.0f, Alpha));
	Ui()->DoLabel(&Toast, m_aToastText, FontSize, TEXTALIGN_MC);
	TextRender()->TextColor(TextRender()->DefaultTextColor());
}

bool CQmMobileSpectator::MobileVoteBarVisible() const
{
	// 计分板打开时投票面板由计分板自己画（且那一层本来就可交互），不重复叠一条。
	return QmMobileVoteBarVisible(Enabled(), Client()->State() == IClient::STATE_ONLINE,
		       GameClient()->m_Voting.IsVoting(), GameClient()->m_Menus.IsActive(), GameClient()->m_GameConsole.IsActive(),
		       false) &&
	       !GameClient()->m_Chat.IsActive() && !GameClient()->m_Scoreboard.IsActive() && !GameClient()->m_Spectator.IsActive();
}

void CQmMobileSpectator::RenderMobileVoteBar(const SQmMobileVoteBarLayout &Layout)
{
	CVoting &Voting = GameClient()->m_Voting;
	DrawButtonSurface(Layout.m_Panel, ui_token::color::NEUTRAL_BLACK.WithMultipliedAlpha(0.45f), 10.0f);

	char aBuf[256];
	str_format(aBuf, sizeof(aBuf), Localize("%ds left"), std::max(0, Voting.SecondsLeft()));
	CUIRect Description = Layout.m_Description;
	CUIRect Time;
	const float TimeWidth = std::min(80.0f, TextRender()->TextWidth(Layout.m_FontSize, aBuf));
	Description.VSplitRight(TimeWidth, &Description, &Time);
	SLabelProperties Props;
	Props.m_EllipsisAtEnd = true;
	Props.m_MaxWidth = Description.w;
	Ui()->DoLabel(&Description, Voting.VoteDescription(), Layout.m_FontSize, TEXTALIGN_ML, Props);
	Ui()->DoLabel(&Time, aBuf, Layout.m_FontSize, TEXTALIGN_MR);

	str_format(aBuf, sizeof(aBuf), "%s %s", Localize("Reason:"), Voting.VoteReason());
	Props.m_MaxWidth = Layout.m_Reason.w;
	Ui()->DoLabel(&Layout.m_Reason, aBuf, Layout.m_SmallFontSize, TEXTALIGN_ML, Props);

	// 进度条：是和否按票数比例铺满，和计分板里的投票面板同一语义。
	Layout.m_Bars.Draw(ui_token::color::TINT_HUD_BAR, IGraphics::CORNER_ALL, Layout.m_Bars.h / 2.0f);
	const int Total = Voting.TotalCount();
	if(Total > 0)
	{
		if(Voting.YesCount() > 0)
		{
			CUIRect YesArea;
			Layout.m_Bars.VSplitLeft(Layout.m_Bars.w * Voting.YesCount() / Total, &YesArea, nullptr);
			YesArea.Draw(ui_token::color::SUCCESS.WithMultipliedAlpha(0.85f), IGraphics::CORNER_ALL, YesArea.h / 2.0f);
		}
		if(Voting.NoCount() > 0)
		{
			CUIRect NoArea;
			Layout.m_Bars.VSplitRight(Layout.m_Bars.w * Voting.NoCount() / Total, nullptr, &NoArea);
			NoArea.Draw(ui_token::color::DANGER.WithMultipliedAlpha(0.85f), IGraphics::CORNER_ALL, NoArea.h / 2.0f);
		}
	}

	for(int Index = 0; Index < 2; ++Index)
	{
		const int Choice = Index == 0 ? 1 : -1;
		const CUIRect &Button = Index == 0 ? Layout.m_Yes : Layout.m_No;
		const bool Selected = Voting.TakenChoice() == Choice;
		const ColorRGBA ChoiceColor = Choice == 1 ? ui_token::color::SUCCESS : ui_token::color::DANGER;
		DrawButtonSurface(Button, Selected ? ChoiceColor.WithAlpha(0.35f) : ui_token::color::SURFACE_GLASS, 8.0f);
		TextRender()->TextColor(Selected ? ChoiceColor : TextRender()->DefaultTextColor());
		Ui()->DoLabel(&Button, Choice == 1 ? Localize("Vote yes") : Localize("Vote no"), Layout.m_ButtonFontSize, TEXTALIGN_MC);
		TextRender()->TextColor(TextRender()->DefaultTextColor());
	}
}
