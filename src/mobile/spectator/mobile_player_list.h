#ifndef MOBILE_SPECTATOR_MOBILE_PLAYER_LIST_H
#define MOBILE_SPECTATOR_MOBILE_PLAYER_LIST_H

#include <engine/input.h>

#include <game/client/ui_rect.h>

#include <android/android_main.h>

#include <algorithm>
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

	inline int PlayerRows(int Count, int Columns)
	{
		return (Count + Columns - 1) / Columns;
	}

	struct SPlayerGrid
	{
		CUIRect m_Area{};
		int m_Columns = 1;
		int m_Rows = 1;
		float m_RowHeight = 0.0f;

		CUIRect Entry(int Index) const
		{
			const float Width = m_Area.w / m_Columns;
			return {m_Area.x + (Index / m_Rows) * Width, m_Area.y + (Index % m_Rows) * m_RowHeight, Width, m_RowHeight};
		}
	};

	inline SPlayerGrid FitPlayerGrid(const CUIRect &Area, int Count, float MinWidth, float PreferredHeight)
	{
		const int PreferredRows = std::max(1, static_cast<int>(Area.h / PreferredHeight));
		const int MaxColumns = std::max(1, static_cast<int>(Area.w / MinWidth));
		const int Columns = std::clamp(PlayerRows(Count, PreferredRows), 1, MaxColumns);
		const int Rows = std::max(1, PlayerRows(Count, Columns));
		return {Area, Columns, Rows, std::min(PreferredHeight, Area.h / Rows)};
	}

	class CPlayerListTouch
	{
		std::optional<IInput::CTouchFinger> m_Finger;
		vec2 m_Start;
		vec2 m_Last;
		bool m_AwaitRelease = true;
		bool m_Dragging = false;

	public:
		struct SUpdate
		{
			bool m_Pressed = false;
			std::optional<vec2> m_Tap;
		};

		void Reset() { *this = CPlayerListTouch{}; }

		SUpdate Update(const std::vector<IInput::CTouchFingerState> &vFingers, vec2 ScreenSize)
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
				return {true, std::nullopt};
			}
			m_Dragging = m_Dragging || distance(m_Start, Position) >= 9.0f;
			m_Last = Position;
			return {};
		}
	};
}
#endif
