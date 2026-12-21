#ifndef HARMONYOS_RCON_API_H
#define HARMONYOS_RCON_API_H

#include <napi/native_api.h>

// RCON NAPI 入口（从 session.cpp 拆出以控制文件长度并承载跨进程实时画面代理）。
napi_value RconConnect(napi_env Env, napi_callback_info Info);
napi_value RconExecute(napi_env Env, napi_callback_info Info);
napi_value RconNormalizeAddress(napi_env Env, napi_callback_info Info);
napi_value RconPlayerAction(napi_env Env, napi_callback_info Info);
napi_value RconDisconnect(napi_env Env, napi_callback_info Info);
napi_value RconSnapshot(napi_env Env, napi_callback_info Info);
napi_value RconPollLog(napi_env Env, napi_callback_info Info);
napi_value RconStartLiveShare(napi_env Env, napi_callback_info Info);
napi_value RconAttachLiveShare(napi_env Env, napi_callback_info Info);

#endif
