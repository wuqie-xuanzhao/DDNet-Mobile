#ifndef MOBILE_SPECTATOR_MOBILE_PLAYER_LIST_H
#define MOBILE_SPECTATOR_MOBILE_PLAYER_LIST_H

#include <engine/input.h>

#include <game/client/ui_rect.h>

#include <android/android_main.h>

#include <algorithm>
#include <cmath>
#include <optional>

namespace qm_mobile_spectator
{
	inline CUIRect PlayerPanel(const CUIRect &Screen, float MaxWidth)
	{
		const auto Insets = AndroidWindowInsets();
		const CUIRect SafeArea{Screen.w * Insets.m_Left, Screen.h * Insets.m_Top,
			Screen.w * std::max(0.0f, 1.0f - Insets.m_Left - Insets.m_Right),
			Screen.h * std::max(0.0f, 1.0f - Insets.m_Top - Insets.m_Bottom)};
		CUIRect Panel;
		SafeArea.Margin(std::min(24.0f, std::min(SafeArea.w, SafeArea.h) / 4.0f), &Panel);
		const float Width = std::min(Panel.w, MaxWidth);
		Panel.x += (Panel.w - Width) / 2.0f;
		Panel.w = Width;
		return Panel;
	}

	class CPlayerListTouch
	{
		std::optional<IInput::CTouchFinger> m_Finger;
		vec2 m_Start;
		vec2 m_Last;
		bool m_AwaitRelease = true;
		bool m_Dragging = false;
		bool m_CanScroll = false;
		bool m_VerticalDrag = false;

	public:
		struct SUpdate
		{
			bool m_Pressed = false;
			std::optional<vec2> m_Tap;
		};

		void Reset() { *this = CPlayerListTouch{}; }

		SUpdate Update(const std::vector<IInput::CTouchFingerState> &vFingers, vec2 ScreenSize, bool CanScroll, float &Scroll)
		{
			if(vFingers.empty())
			{
				SUpdate Result;
				if(m_Finger && !m_Dragging)
					Result.m_Tap = m_Last;
				Reset();
				m_AwaitRelease = false;
				return Result;
			}
			if(m_AwaitRelease || vFingers.size() != 1 || (m_Finger && *m_Finger != vFingers.front().m_Finger))
			{
				Reset();
				return {};
			}
			const auto &Finger = vFingers.front();
			const vec2 Position = Finger.m_Position * ScreenSize;
			if(!m_Finger)
			{
				m_Finger = Finger.m_Finger;
				m_Start = m_Last = Position;
				m_CanScroll = CanScroll;
				return {true, std::nullopt};
			}
			if(!m_Dragging && distance(m_Start, Position) >= 9.0f)
			{
				m_Dragging = true;
				m_VerticalDrag = std::abs(Position.y - m_Start.y) >= std::abs(Position.x - m_Start.x);
				m_Last = m_Start;
			}
			if(m_VerticalDrag && m_CanScroll)
				Scroll -= Position.y - m_Last.y;
			m_Last = Position;
			return {};
		}
	};

	inline void DrawPlayerListScrollbar(const CUIRect &Viewport, float Scroll, float ContentHeight)
	{
		if(ContentHeight <= Viewport.h || Viewport.h <= 0.0f)
			return;
		const float ThumbHeight = std::max(18.0f, Viewport.h * Viewport.h / ContentHeight);
		const float Y = Viewport.y + (Viewport.h - ThumbHeight) * Scroll / (ContentHeight - Viewport.h);
		CUIRect Thumb{Viewport.x + Viewport.w - 4.0f, Y, 3.0f, ThumbHeight};
		Thumb.Draw(ColorRGBA(1, 1, 1, 0.45f), 0, 0.0f);
	}
}
#endif
