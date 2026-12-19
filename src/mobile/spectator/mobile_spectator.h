#ifndef MOBILE_SPECTATOR_MOBILE_SPECTATOR_H
#define MOBILE_SPECTATOR_MOBILE_SPECTATOR_H

#include "mobile_spectator_controls.h"
#include "mobile_vote_bar.h"

#include <game/client/component.h>

struct SLabelProperties;

class CQmMobileSpectator : public CComponent
{
	qm_mobile_spectator::CTouchState m_Touch;

	// 聊天按钮最近一次打开聊天的时间；同一根手指不能立刻又被判为关闭手势。
	std::chrono::nanoseconds m_ChatToggleActivationTime{};
	// 计分板最近一次被按钮打开的时间；同一根手指不能立刻又把面板关掉。
	std::chrono::nanoseconds m_ScoreboardToggleActivationTime{};
	// 基础可用性：窗口活跃、在服务器/回放里、没有其它全屏界面。
	bool BaseControlsAvailable() const;
	// 完整触控层：基础可用且聊天、计分板都未占用输入。
	bool ControlsAvailable() const;
	// 计分板打开时只保留“关闭计分板”这一个按钮。
	bool ScoreboardOnlyControls() const;
	// 手机端顶部投票条：在线投票且没有全屏界面遮挡时显示。
	void RenderMobileVoteBar(const SQmMobileVoteBarLayout &Layout);
	// 落在投票条上的手指归它所有，不参与镜头拖动；只在新按下时投一次。
	std::vector<IInput::CTouchFinger> m_vVoteBarFingers;
	// 上一帧是否处于拖动态：拖动启动沿才切自由视角，持续拖动不重复触发。
	bool m_DragWasMoving = false;
	std::vector<IInput::CTouchFinger> m_vPreviousTouchFingers;
	// 计分板打开时的下滑关闭：从面板顶部区域起手、向下滑过阈值即关闭。
	std::optional<IInput::CTouchFinger> m_ScoreboardSwipeFinger;
	// 面板外的候选点击：抬起时才判定，滑动不关闭（避免吃掉三指截图等系统手势）。
	std::optional<IInput::CTouchFinger> m_ScoreboardOutsideFinger;
	vec2 m_ScoreboardOutsideStart{};
	float m_ScoreboardOutsideMaxMove = 0.0f;
	std::chrono::nanoseconds m_ScoreboardOutsidePressTime{};
	float m_ScoreboardSwipeStartY = 0.0f;
	// 左边缘右滑 = 返回；800ms 内再滑一次 = 退出确认。
	void PerformBack();
	// 按钮按下后的顶部提示：说明这次生效了什么（1.8s 后淡出）。
	void ShowToast(const char *pText);
	// 灵动岛点击：回到自由视角（原「自由视角」按钮的职责）。
	void PerformFreeView();
	void RenderToast(const vec2 &Screen);
	// 底部灵动岛：常驻取景状态，同时是 HUD 编辑器里的一个元素。
	void RenderIsland(const vec2 &Screen);
	// 按钮底板：先模糊身后的画面，再叠半透明色，避免按钮直接压在场景上看不清。
	void DrawButtonSurface(const CUIRect &Rect, const ColorRGBA &Color, float Rounding);
	void RenderIcon(const char *pIcon, const CUIRect &Rect, float Size, const SLabelProperties &Props);
	char m_aToastText[128] = "";
	std::chrono::nanoseconds m_ToastUntil{};
	std::chrono::nanoseconds m_LastBackTime{};
	std::optional<IInput::CTouchFinger> m_EdgeSwipeFinger;
	float m_EdgeSwipeStartX = 0.0f;
	// 底部灵动岛：一次按下只触发一次，松手才能再点。
	std::optional<IInput::CTouchFinger> m_IslandFinger;
	// 上一帧按文字量出来的岛体矩形：宽度自适应，两侧不留空白。
	CUIRect m_IslandRect{};
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS)
	// 回放控制条（三端共用同一套语义）：暂停/倍速/进度/±5 秒/选人与关闭。
	struct SQmDemoBarLayout
	{
		CUIRect m_Bar;
		CUIRect m_Pause;
		CUIRect m_CurrentTime;
		CUIRect m_Seek;
		CUIRect m_SeekHit;
		CUIRect m_TotalTime;
		CUIRect m_Speed;
		CUIRect m_Close;
		CUIRect m_More;
		CUIRect m_Steps;
		CUIRect m_Backward;
		CUIRect m_Forward;
		CUIRect m_PreviousPlayer;
		CUIRect m_Players;
		CUIRect m_NextPlayer;
	};
	bool m_DemoStepsVisible = true;
	SQmDemoBarLayout DemoBarLayout(vec2 Screen) const;
	void RenderDemoBar(const vec2 &Screen);
	void HandleDemoBarTouch(std::vector<IInput::CTouchFingerState> &vFingers, const vec2 &Screen);
	std::vector<IInput::CTouchFinger> m_vDemoBarPreviousFingers;
	std::vector<IInput::CTouchFinger> m_vDemoBarFingers;
	std::optional<IInput::CTouchFinger> m_DemoSeekFinger;
	float m_DemoSeekPreview = -1.0f;
#endif
#if defined(CONF_PLATFORM_ANDROID)
	struct SQmAndroidLoadingLayout
	{
		CUIRect m_Card;
		CUIRect m_Return;
	};
	bool AndroidLoadingOverlayVisible() const;
	SQmAndroidLoadingLayout AndroidLoadingLayout(vec2 Screen) const;
	void RenderAndroidLoadingOverlay(const vec2 &Screen, const char *pCaption = nullptr, const char *pContent = nullptr, std::optional<float> StageProgress = std::nullopt);
	void HandleAndroidChatScroll(std::vector<IInput::CTouchFingerState> &vFingers);
	void HandleAndroidLoadingTouch(std::vector<IInput::CTouchFingerState> &vFingers, const vec2 &Screen);
	std::vector<IInput::CTouchFinger> m_vChatPreviousFingers;
	std::optional<IInput::CTouchFinger> m_ChatScrollFinger;
	float m_ChatScrollY = 0.0f;
#endif
	// 禅模式菜单入口三端通用（实现在 mobile_spectator.cpp）。
	void RenderZenMenu(const vec2 &Screen);

	bool FreeViewActive() const;
	vec2 ScreenSize() const;
	void PerformAction(int Action);
	// 原生浮层动作只在这里消费，保证 Client()/GameClient() 始终在游戏线程访问。
	void ProcessMenuActions();
#if defined(CONF_PLATFORM_ANDROID)
	void ProcessResourceReload();
#endif
	// 原生 demo 控制条动作同样只在游戏线程消费。
	void ProcessDemoActions();
	void UpdateMobileDemoSnapshot();
	void UpdateMobileGameStatus();

public:
#if defined(CONF_PLATFORM_ANDROID)
	void RenderAndroidLoadingStage(const char *pCaption, const char *pContent, std::optional<float> Progress);
#endif
	int Sizeof() const override { return sizeof(*this); }
	void OnReset() override;
	void OnRelease() override { m_Touch.Cancel(); }
	void OnWindowResize() override { m_Touch.Cancel(); }
	void OnStateChange(int NewState, int OldState) override { OnReset(); }
	bool OnTouchState(std::vector<IInput::CTouchFingerState> &vFingers) override;
#if defined(CONF_PLATFORM_ANDROID)
	bool OnInput(const IInput::CEvent &Event) override;
#endif
	void OnRender() override;
	bool MobileVoteBarVisible() const;
};

#endif
