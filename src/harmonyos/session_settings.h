#ifndef HARMONYOS_SESSION_SETTINGS_H
#define HARMONYOS_SESSION_SETTINGS_H

#include <mobile/spectator/spectator_api.h>
#include <napi/native_api.h>

#include <cstddef>
#include <cstdint>
#include <string>

// session.cpp 提供的共享助手（资源/RCON 与设置共用同一句柄）。
QmSpectator *HarmonySpectatorHandle();
bool HarmonyGetStringArgument(napi_env Env, napi_value Value, std::string *pOut, size_t MaxLength);
napi_value HarmonyMakeInt32(napi_env Env, int32_t Value);
void HarmonySetStringProperty(napi_env Env, napi_value Object, const char *pName, const char *pValue);

// session_settings.cpp 实现，RegisterSession 注册。
napi_value HarmonySettingsSnapshot(napi_env Env, napi_callback_info Info);
napi_value HarmonySettingsApply(napi_env Env, napi_callback_info Info);
napi_value HarmonyQuickSettingsSnapshot(napi_env Env, napi_callback_info Info);
napi_value HarmonySetQuickSetting(napi_env Env, napi_callback_info Info);
napi_value HarmonyPanelOpacity(napi_env Env, napi_callback_info Info);
napi_value HarmonySetPanelOpacity(napi_env Env, napi_callback_info Info);
napi_value HarmonyRequestResourceReload(napi_env Env, napi_callback_info Info);
napi_value HarmonyResourceReloadResult(napi_env Env, napi_callback_info Info);
napi_value HarmonyCancelResourceReload(napi_env Env, napi_callback_info Info);
napi_value HarmonyValidateTexture(napi_env Env, napi_callback_info Info);
napi_value HarmonyValidateDemo(napi_env Env, napi_callback_info Info);
napi_value NormalizeServerAddress(napi_env Env, napi_callback_info Info);
napi_value ResourceCatalogQuery(napi_env Env, napi_callback_info Info);
napi_value PlayerSearch(napi_env Env, napi_callback_info Info);

#endif
