#include "mobile_spectator_ui.h"

#if defined(CONF_PLATFORM_ANDROID)
#include <android/android_main.h>
#endif

#include <algorithm>
#include <cmath>

using namespace qm_mobile_spectator;
using namespace qm_mobile_spectator_ui;

namespace
{
#if defined(CONF_PLATFORM_ANDROID)
	float ClampInsetFraction(float Value)
	{
		if(!std::isfinite(Value))
			return 0.0f;
		return std::clamp(Value, 0.0f, 1.0f);
	}
#endif

	// 把控件矩形限制在安全区内：安全区比设计尺寸还小（窄长屏、分屏）时先缩尺寸，
	// 再钳位置，保证绘制与触摸命中都不会越出安全区。
	void ClampToSafeArea(CUIRect &Rect, const CUIRect &Area)
	{
		Rect.w = std::clamp(Rect.w, 0.0f, Area.w);
		Rect.h = std::clamp(Rect.h, 0.0f, Area.h);
		Rect.x = std::clamp(Rect.x, Area.x, Area.x + Area.w - Rect.w);
		Rect.y = std::clamp(Rect.y, Area.y, Area.y + Area.h - Rect.h);
	}
}

CUIRect qm_mobile_spectator_ui::MobileSafeArea(vec2 Screen)
{
#if defined(CONF_PLATFORM_ANDROID)
	const auto Insets = AndroidWindowInsets();
	float Left = ClampInsetFraction(Insets.m_Left);
	float Right = ClampInsetFraction(Insets.m_Right);
	float Top = ClampInsetFraction(Insets.m_Top);
	float Bottom = ClampInsetFraction(Insets.m_Bottom);
	// 两侧 inset 之和超过整屏时按比例回收，避免安全区宽高被钳到 0。
	if(Left + Right > 1.0f)
	{
		const float Scale = 1.0f / (Left + Right);
		Left *= Scale;
		Right *= Scale;
	}
	if(Top + Bottom > 1.0f)
	{
		const float Scale = 1.0f / (Top + Bottom);
		Top *= Scale;
		Bottom *= Scale;
	}
	return {Left * Screen.x, Top * Screen.y,
		(1.0f - Left - Right) * Screen.x,
		(1.0f - Top - Bottom) * Screen.y};
#else
	return {0.0f, 0.0f, Screen.x, Screen.y};
#endif
}

qm_mobile_spectator::SLayout qm_mobile_spectator_ui::SafeControlLayout(vec2 Screen, bool Demo, bool JoystickActive)
{
	const CUIRect Area = MobileSafeArea(Screen);
	SLayout Result = Layout(vec2(Area.w, Area.h), Demo, JoystickActive);
	auto Offset = [&](CUIRect &Rect) {
		Rect.x += Area.x;
		Rect.y += Area.y;
	};
	Offset(Result.m_Joystick);
	Offset(Result.m_Island);
	for(auto &Button : Result.m_aButtons)
		Offset(Button);
	ClampToSafeArea(Result.m_Joystick, Area);
	ClampToSafeArea(Result.m_Island, Area);
	for(auto &Button : Result.m_aButtons)
		ClampToSafeArea(Button, Area);
	return Result;
}
