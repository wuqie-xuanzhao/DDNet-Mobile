#ifndef MOBILE_SPECTATOR_MOBILE_SPECTATOR_UI_H
#define MOBILE_SPECTATOR_MOBILE_SPECTATOR_UI_H

#include "mobile_spectator_controls.h"

#include <base/color.h>

namespace ui_token::color
{
	inline constexpr ColorRGBA SURFACE_GLASS{0.08f, 0.09f, 0.12f, 0.70f};
	inline constexpr ColorRGBA SURFACE_OVERLAY{0.0f, 0.0f, 0.0f, 0.40f};
	inline constexpr ColorRGBA TINT_HUD_BAR{1.0f, 1.0f, 1.0f, 0.10f};
	inline constexpr ColorRGBA TEXT_SECONDARY{1.0f, 1.0f, 1.0f, 0.72f};
	inline constexpr ColorRGBA SUCCESS{0.42f, 0.85f, 0.52f, 1.0f};
	inline constexpr ColorRGBA DANGER{0.95f, 0.41f, 0.38f, 1.0f};
	inline constexpr ColorRGBA NEUTRAL_BLACK{0.0f, 0.0f, 0.0f, 1.0f};
	inline constexpr ColorRGBA NEUTRAL_WHITE{1.0f, 1.0f, 1.0f, 1.0f};
}

namespace qm_mobile_spectator_ui
{
	CUIRect MobileSafeArea(vec2 Screen);
	qm_mobile_spectator::SLayout SafeControlLayout(vec2 Screen, bool Demo = true, bool JoystickActive = true);
}

#endif
