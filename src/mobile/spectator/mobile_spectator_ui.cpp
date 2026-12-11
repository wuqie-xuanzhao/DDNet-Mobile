#include "mobile_spectator_ui.h"

#if defined(CONF_PLATFORM_ANDROID)
#include <android/android_main.h>
#endif

#include <algorithm>

using namespace qm_mobile_spectator;
using namespace qm_mobile_spectator_ui;

CUIRect qm_mobile_spectator_ui::MobileSafeArea(vec2 Screen)
{
#if defined(CONF_PLATFORM_ANDROID)
	const auto Insets = AndroidWindowInsets();
	return {Insets.m_Left * Screen.x, Insets.m_Top * Screen.y,
		std::max(0.0f, 1.0f - Insets.m_Left - Insets.m_Right) * Screen.x,
		std::max(0.0f, 1.0f - Insets.m_Top - Insets.m_Bottom) * Screen.y};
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
	return Result;
}
