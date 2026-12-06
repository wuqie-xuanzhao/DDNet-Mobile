#include "session.h"

#include <base/io.h>
#include <engine/shared/protocol.h>

#include <napi/native_api.h>

#include <array>
#include <string>
#include <utility>

#include <unistd.h>

static CHarmonySession gs_Session;
static bool gs_SessionEndRequested = false;

const CHarmonySession &HarmonySession()
{
	return gs_Session;
}

void RequestHarmonySessionEnd()
{
	gs_SessionEndRequested = true;
}

bool HarmonySessionEndRequested()
{
	return gs_SessionEndRequested;
}

static napi_value PrepareSession(napi_env Env, napi_callback_info Info)
{
	std::array<napi_value, 4> aArguments;
	size_t Count = aArguments.size();
	if(napi_get_cb_info(Env, Info, &Count, aArguments.data(), nullptr, nullptr) != napi_ok || Count != aArguments.size())
	{
		napi_throw_type_error(Env, nullptr, "Expected directory, server, follow name and demo path");
		return nullptr;
	}

	std::array<std::string, 4> aValues;
	constexpr std::array<size_t, 4> aLimits = {IO_MAX_PATH_LENGTH, 256, MAX_NAME_LENGTH, IO_MAX_PATH_LENGTH};
	for(size_t i = 0; i < aValues.size(); ++i)
	{
		size_t Length = 0;
		if(napi_get_value_string_utf8(Env, aArguments[i], nullptr, 0, &Length) != napi_ok || Length >= aLimits[i])
		{
			napi_throw_type_error(Env, nullptr, "Invalid session parameter");
			return nullptr;
		}
		aValues[i].resize(Length + 1);
		if(napi_get_value_string_utf8(Env, aArguments[i], aValues[i].data(), aValues[i].size(), &Length) != napi_ok)
		{
			napi_throw_type_error(Env, nullptr, "Invalid session parameter");
			return nullptr;
		}
		aValues[i].resize(Length);
		if(aValues[i].find('\0') != std::string::npos)
		{
			napi_throw_type_error(Env, nullptr, "Invalid session parameter");
			return nullptr;
		}
	}

	auto &[Directory, Server, FollowName, Demo] = aValues;
	if(Directory.empty() || Server.empty() == Demo.empty() || (Server.empty() && !FollowName.empty()))
	{
		napi_throw_type_error(Env, nullptr, "Expected either a server or a demo");
		return nullptr;
	}
	if(chdir(Directory.c_str()) != 0)
	{
		napi_throw_error(Env, nullptr, "Could not prepare the DDNet session");
		return nullptr;
	}
	gs_Session = {std::move(Server), std::move(FollowName), std::move(Demo)};

	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value RegisterSession(napi_env Env, napi_value Exports)
{
	napi_property_descriptor Descriptor = {"prepareSession", nullptr, PrepareSession, nullptr, nullptr, nullptr, napi_default, nullptr};
	napi_define_properties(Env, Exports, 1, &Descriptor);
	return Exports;
}

extern "C" __attribute__((constructor)) void RegisterDdnetHarmonyModule()
{
	static napi_module Module = {1, 0, nullptr, RegisterSession, "main", nullptr, {0}};
	napi_module_register(&Module);
}
