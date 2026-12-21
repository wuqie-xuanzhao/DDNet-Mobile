#include "session_settings.h"

#include <base/io.h>

#include <mobile/spectator/mobile_menu.h>
#include <mobile/spectator/spectator_api.h>
#include <mobile/spectator/spectator_util.h>
#include <napi/native_api.h>

#include <cstdint>
#include <string>

// 设置/校验/快捷设置与轻量服务查询的 NAPI 实现（从 session.cpp 拆出以守 1500 行门禁）。
// 句柄与字符串/整数助手由 session.cpp 提供（见 session_settings.h）。

napi_value NormalizeServerAddress(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "normalizeServerAddress takes one string argument");
		return nullptr;
	}
	std::string Input;
	char aOut[512];
	std::string Result;
	if(HarmonyGetStringArgument(Env, aArguments[0], &Input, 512) &&
		qm_spectator_normalize_server_address(Input.c_str(), aOut, sizeof(aOut)) == QM_SPECTATOR_STATUS_OK)
	{
		Result = aOut;
	}
	napi_value Value;
	napi_create_string_utf8(Env, Result.c_str(), Result.size(), &Value);
	return Value;
}

napi_value ResourceCatalogQuery(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[3];
	size_t Count = 3;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 3)
	{
		napi_throw_type_error(Env, nullptr, "resourceCatalogQuery takes folder, search and sort");
		return nullptr;
	}
	std::string Folder;
	std::string Search;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Folder, 128) || !HarmonyGetStringArgument(Env, aArguments[1], &Search, 512))
	{
		napi_throw_type_error(Env, nullptr, "Invalid catalog query");
		return nullptr;
	}
	int32_t Sort = 0;
	if(napi_get_value_int32(Env, aArguments[2], &Sort) != napi_ok || Sort < 0 || Sort > 4)
	{
		napi_throw_range_error(Env, nullptr, "Invalid catalog sort");
		return nullptr;
	}
	QmSpectator *pHandle = HarmonySpectatorHandle();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "resource catalog unavailable");
		return nullptr;
	}
	std::string Json;
	for(int Attempt = 0; Attempt < 4; Attempt++)
	{
		uint32_t Length = 0;
		if(qm_spectator_resource_catalog_query_json(pHandle, Folder.c_str(), Search.c_str(), Sort, nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
		{
			break;
		}
		Json.resize(Length);
		if(qm_spectator_resource_catalog_query_json(pHandle, Folder.c_str(), Search.c_str(), Sort, Json.data(), Length, &Length) == QM_SPECTATOR_STATUS_OK)
		{
			Json.resize(Length);
			napi_value Result;
			napi_create_string_utf8(Env, Json.c_str(), Json.size(), &Result);
			return Result;
		}
		Json.clear();
	}
	napi_throw_error(Env, nullptr, "resource catalog unavailable");
	return nullptr;
}

napi_value PlayerSearch(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "playerSearch takes one string argument");
		return nullptr;
	}
	std::string Query;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Query, 512))
	{
		napi_throw_type_error(Env, nullptr, "Invalid player search query");
		return nullptr;
	}
	QmSpectator *pHandle = HarmonySpectatorHandle();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "player search unavailable");
		return nullptr;
	}
	std::string Json;
	for(int Attempt = 0; Attempt < 4; Attempt++)
	{
		uint32_t Length = 0;
		if(qm_spectator_player_search_json(pHandle, Query.c_str(), nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
		{
			break;
		}
		Json.resize(Length);
		if(qm_spectator_player_search_json(pHandle, Query.c_str(), Json.data(), Length, &Length) == QM_SPECTATOR_STATUS_OK)
		{
			Json.resize(Length);
			napi_value Result;
			napi_create_string_utf8(Env, Json.c_str(), Json.size(), &Result);
			return Result;
		}
		Json.clear();
	}
	napi_throw_error(Env, nullptr, "player search unavailable");
	return nullptr;
}

static void SetIntProperty(napi_env Env, napi_value Object, const char *pName, int32_t Value)
{
	napi_value Property = nullptr;
	napi_create_int32(Env, Value, &Property);
	napi_set_named_property(Env, Object, pName, Property);
}

static void SetBoolProperty(napi_env Env, napi_value Object, const char *pName, bool Value)
{
	napi_value Property = nullptr;
	napi_get_boolean(Env, Value, &Property);
	napi_set_named_property(Env, Object, pName, Property);
}

static bool GetObjectInt32(napi_env Env, napi_value Object, const char *pName, int32_t *pOut)
{
	napi_value Property = nullptr;
	if(napi_get_named_property(Env, Object, pName, &Property) != napi_ok || Property == nullptr)
	{
		return false;
	}
	napi_valuetype Type = napi_undefined;
	napi_typeof(Env, Property, &Type);
	if(Type != napi_number)
	{
		return false;
	}
	return napi_get_value_int32(Env, Property, pOut) == napi_ok;
}

static bool GetObjectBool(napi_env Env, napi_value Object, const char *pName, bool *pOut)
{
	napi_value Property = nullptr;
	if(napi_get_named_property(Env, Object, pName, &Property) != napi_ok || Property == nullptr)
	{
		return false;
	}
	napi_valuetype Type = napi_undefined;
	napi_typeof(Env, Property, &Type);
	if(Type != napi_boolean)
	{
		return false;
	}
	return napi_get_value_bool(Env, Property, pOut) == napi_ok;
}

static bool GetObjectString(napi_env Env, napi_value Object, const char *pName, size_t MaxLength, std::string *pOut)
{
	napi_value Property = nullptr;
	if(napi_get_named_property(Env, Object, pName, &Property) != napi_ok || Property == nullptr)
	{
		return false;
	}
	napi_valuetype Type = napi_undefined;
	napi_typeof(Env, Property, &Type);
	if(Type != napi_string)
	{
		return false;
	}
	return HarmonyGetStringArgument(Env, Property, pOut, MaxLength);
}

static bool ReadSettingsObject(napi_env Env, napi_value Object, QmSpectatorSettingsSnapshot *pSettings)
{
	bool AutoSpectate = false;
	bool HideHud = false;
	bool Vsync = false;
	if(GetObjectInt32(Env, Object, "frameRate", &pSettings->frame_rate) &&
		GetObjectBool(Env, Object, "autoSpectate", &AutoSpectate) &&
		GetObjectBool(Env, Object, "hideHud", &HideHud) &&
		GetObjectBool(Env, Object, "vsync", &Vsync) &&
		GetObjectInt32(Env, Object, "skinSource", &pSettings->skin_source) &&
		GetObjectInt32(Env, Object, "showFps", &pSettings->show_fps) &&
		GetObjectInt32(Env, Object, "nameplates", &pSettings->nameplates) &&
		GetObjectInt32(Env, Object, "nameplatesClan", &pSettings->nameplates_clan) &&
		GetObjectInt32(Env, Object, "showGuide", &pSettings->show_guide) &&
		GetObjectInt32(Env, Object, "showOthers", &pSettings->show_others) &&
		GetObjectInt32(Env, Object, "showOthersAlpha", &pSettings->show_others_alpha) &&
		GetObjectInt32(Env, Object, "showChat", &pSettings->show_chat) &&
		GetObjectInt32(Env, Object, "showKillfeed", &pSettings->show_killfeed) &&
		GetObjectInt32(Env, Object, "highDetail", &pSettings->high_detail) &&
		GetObjectInt32(Env, Object, "showMotd", &pSettings->show_motd) &&
		GetObjectInt32(Env, Object, "showHudScore", &pSettings->show_hud_score) &&
		GetObjectInt32(Env, Object, "autoDemoRecord", &pSettings->auto_demo_record) &&
		GetObjectInt32(Env, Object, "autoDemoMax", &pSettings->auto_demo_max) &&
		GetObjectInt32(Env, Object, "sndVolume", &pSettings->snd_volume) &&
		GetObjectInt32(Env, Object, "sndVolumeAmbient", &pSettings->snd_volume_ambient) &&
		GetObjectInt32(Env, Object, "sndVolumeEffect", &pSettings->snd_volume_effect) &&
		GetObjectInt32(Env, Object, "sndVolumeUi", &pSettings->snd_volume_ui))
	{
		pSettings->auto_spectate = AutoSpectate ? 1u : 0u;
		pSettings->hide_hud = HideHud ? 1u : 0u;
		pSettings->vsync = Vsync ? 1u : 0u;
		std::string PlayerName;
		std::string PlayerClan;
		std::string SkinUrl;
		std::string LanguageFile;
		std::string Backend;
		if(GetObjectString(Env, Object, "playerName", sizeof(pSettings->player_name) - 1, &PlayerName) &&
			GetObjectString(Env, Object, "playerClan", sizeof(pSettings->player_clan) - 1, &PlayerClan) &&
			GetObjectString(Env, Object, "skinUrl", sizeof(pSettings->skin_url) - 1, &SkinUrl) &&
			GetObjectString(Env, Object, "languageFile", sizeof(pSettings->language_file) - 1, &LanguageFile) &&
			GetObjectString(Env, Object, "backend", sizeof(pSettings->backend) - 1, &Backend))
		{
			qm_spectator_api::CopyString(pSettings->player_name, PlayerName);
			qm_spectator_api::CopyString(pSettings->player_clan, PlayerClan);
			qm_spectator_api::CopyString(pSettings->skin_url, SkinUrl);
			qm_spectator_api::CopyString(pSettings->language_file, LanguageFile);
			qm_spectator_api::CopyString(pSettings->backend, Backend);
			return true;
		}
	}
	return false;
}

napi_value HarmonySettingsSnapshot(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	QmSpectator *pHandle = HarmonySpectatorHandle();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "spectator unavailable");
		return nullptr;
	}
	QmSpectatorSettingsSnapshot Settings{};
	Settings.struct_size = sizeof(Settings);
	if(qm_spectator_settings_snapshot(pHandle, &Settings) != QM_SPECTATOR_STATUS_OK)
	{
		napi_throw_error(Env, nullptr, "settings snapshot failed");
		return nullptr;
	}
	napi_value Result = nullptr;
	napi_create_object(Env, &Result);
	SetIntProperty(Env, Result, "frameRate", Settings.frame_rate);
	SetBoolProperty(Env, Result, "autoSpectate", Settings.auto_spectate != 0);
	SetBoolProperty(Env, Result, "hideHud", Settings.hide_hud != 0);
	SetBoolProperty(Env, Result, "vsync", Settings.vsync != 0);
	SetIntProperty(Env, Result, "skinSource", Settings.skin_source);
	SetIntProperty(Env, Result, "showFps", Settings.show_fps);
	SetIntProperty(Env, Result, "nameplates", Settings.nameplates);
	SetIntProperty(Env, Result, "nameplatesClan", Settings.nameplates_clan);
	SetIntProperty(Env, Result, "showGuide", Settings.show_guide);
	SetIntProperty(Env, Result, "showOthers", Settings.show_others);
	SetIntProperty(Env, Result, "showOthersAlpha", Settings.show_others_alpha);
	SetIntProperty(Env, Result, "showChat", Settings.show_chat);
	SetIntProperty(Env, Result, "showKillfeed", Settings.show_killfeed);
	SetIntProperty(Env, Result, "highDetail", Settings.high_detail);
	SetIntProperty(Env, Result, "showMotd", Settings.show_motd);
	SetIntProperty(Env, Result, "showHudScore", Settings.show_hud_score);
	SetIntProperty(Env, Result, "autoDemoRecord", Settings.auto_demo_record);
	SetIntProperty(Env, Result, "autoDemoMax", Settings.auto_demo_max);
	SetIntProperty(Env, Result, "sndVolume", Settings.snd_volume);
	SetIntProperty(Env, Result, "sndVolumeAmbient", Settings.snd_volume_ambient);
	SetIntProperty(Env, Result, "sndVolumeEffect", Settings.snd_volume_effect);
	SetIntProperty(Env, Result, "sndVolumeUi", Settings.snd_volume_ui);
	SetIntProperty(Env, Result, "revision", static_cast<int32_t>(Settings.revision));
	HarmonySetStringProperty(Env, Result, "playerName", Settings.player_name);
	HarmonySetStringProperty(Env, Result, "playerClan", Settings.player_clan);
	HarmonySetStringProperty(Env, Result, "skinUrl", Settings.skin_url);
	HarmonySetStringProperty(Env, Result, "languageFile", Settings.language_file);
	HarmonySetStringProperty(Env, Result, "backend", Settings.backend);
	return Result;
}

napi_value HarmonySettingsApply(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "settingsApply takes one settings object");
		return nullptr;
	}
	QmSpectator *pHandle = HarmonySpectatorHandle();
	if(pHandle == nullptr)
	{
		return HarmonyMakeInt32(Env, QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	}
	QmSpectatorSettingsSnapshot Settings{};
	Settings.struct_size = sizeof(Settings);
	if(qm_spectator_settings_snapshot(pHandle, &Settings) != QM_SPECTATOR_STATUS_OK || !ReadSettingsObject(Env, aArguments[0], &Settings))
	{
		return HarmonyMakeInt32(Env, QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	}
	return HarmonyMakeInt32(Env, qm_spectator_settings_apply(pHandle, &Settings));
}

napi_value HarmonyQuickSettingsSnapshot(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, QmMobileQuickSettingsSnapshot());
}

napi_value HarmonySetQuickSetting(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[2];
	size_t Count = 2;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 2)
	{
		napi_throw_type_error(Env, nullptr, "setQuickSetting takes flag and enabled arguments");
		return nullptr;
	}
	int32_t Flag = 0;
	bool Enabled = false;
	if(napi_get_value_int32(Env, aArguments[0], &Flag) != napi_ok || napi_get_value_bool(Env, aArguments[1], &Enabled) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid quick setting arguments");
		return nullptr;
	}
	QmMobileSetQuickSetting(Flag, Enabled);
	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

napi_value HarmonyPanelOpacity(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, QmMobilePanelOpacity());
}

napi_value HarmonySetPanelOpacity(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "setPanelOpacity takes one percent argument");
		return nullptr;
	}
	int32_t Percent = 0;
	if(napi_get_value_int32(Env, aArguments[0], &Percent) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid panel opacity argument");
		return nullptr;
	}
	QmMobileSetPanelOpacity(Percent);
	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value HarmonyMakeInt64(napi_env Env, int64_t Value)
{
	napi_value Result;
	napi_create_int64(Env, Value, &Result);
	return Result;
}

napi_value HarmonyRequestResourceReload(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "requestResourceReload takes one action argument");
		return nullptr;
	}
	int32_t Action = 0;
	if(napi_get_value_int32(Env, aArguments[0], &Action) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource reload action");
		return nullptr;
	}
	return HarmonyMakeInt64(Env, QmMobileRequestResourceReload(Action));
}

napi_value HarmonyResourceReloadResult(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "resourceReloadResult takes one request argument");
		return nullptr;
	}
	int64_t Request = 0;
	if(napi_get_value_int64(Env, aArguments[0], &Request) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource reload request");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, QmMobileResourceReloadResult(Request));
}

napi_value HarmonyCancelResourceReload(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "cancelResourceReload takes one request argument");
		return nullptr;
	}
	int64_t Request = 0;
	if(napi_get_value_int64(Env, aArguments[0], &Request) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource reload request");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, QmMobileCancelResourceReload(Request) ? 1 : 0);
}

napi_value HarmonyValidateTexture(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[4];
	size_t Count = 4;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 4)
	{
		napi_throw_type_error(Env, nullptr, "validateTexture takes data, columns, rows and requireRgba arguments");
		return nullptr;
	}
	void *pData = nullptr;
	size_t Length = 0;
	napi_typedarray_type Type = napi_uint8_array;
	size_t ByteOffset = 0;
	napi_value ArrayBuffer = nullptr;
	if(napi_get_typedarray_info(Env, aArguments[0], &Type, &Length, &pData, &ArrayBuffer, &ByteOffset) != napi_ok)
	{
		napi_value Result;
		napi_get_boolean(Env, false, &Result);
		return Result;
	}
	int32_t Columns = 0;
	int32_t Rows = 0;
	bool RequireRgba = false;
	int32_t Valid = 0;
	const bool HasColumns = napi_get_value_int32(Env, aArguments[1], &Columns) == napi_ok;
	const bool HasRows = napi_get_value_int32(Env, aArguments[2], &Rows) == napi_ok;
	const bool HasRequireRgba = napi_get_value_bool(Env, aArguments[3], &RequireRgba) == napi_ok;
	QmSpectatorStatus Status = QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	if(HasColumns && HasRows && HasRequireRgba)
	{
		Status = qm_spectator_validate_texture(pData, static_cast<uint32_t>(Length), Columns, Rows, RequireRgba ? 1 : 0, &Valid);
	}
	napi_value Result;
	napi_get_boolean(Env, Status == QM_SPECTATOR_STATUS_OK && Valid != 0, &Result);
	return Result;
}

napi_value HarmonyValidateDemo(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "validateDemo takes one path argument");
		return nullptr;
	}
	std::string Path;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Path, IO_MAX_PATH_LENGTH))
	{
		napi_throw_type_error(Env, nullptr, "Invalid demo path");
		return nullptr;
	}
	int32_t Valid = 0;
	const QmSpectatorStatus Status = qm_spectator_validate_demo(Path.c_str(), &Valid);
	napi_value Result;
	napi_get_boolean(Env, Status == QM_SPECTATOR_STATUS_OK && Valid != 0, &Result);
	return Result;
}
