#include "session.h"

#include "session_settings.h"

#include <base/io.h>

#include <engine/shared/protocol.h>

#include <SDL3/SDL.h>
#include <ace/xcomponent/native_interface_xcomponent.h>
#include <mobile/spectator/mobile_demo.h>
#include <mobile/spectator/mobile_menu.h>
#include <mobile/spectator/mobile_status.h>
#include <mobile/spectator/spectator_api.h>
#include <mobile/spectator/spectator_util.h>
#include <napi/native_api.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

static CHarmonySession gs_Session;
static bool gs_SessionEndRequested = false;
static std::atomic<bool> gs_SessionEndPending{false};
static std::mutex gs_SessionEndMutex;
static std::string gs_SessionEndReason;
static QmSpectator *gs_pRconSpectator = nullptr;
static std::atomic<bool> gs_MenuRequested{false};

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

void HarmonyVoteExpectedFrameRate()
{
	static int s_VotedFrameRate = -1;
	const int FrameRate = (int)gs_Session.m_Settings.frame_rate;
	if(FrameRate <= 0 || FrameRate == s_VotedFrameRate)
		return;
	int NumWindows = 0;
	SDL_Window **apWindows = SDL_GetWindows(&NumWindows);
	if(apWindows == nullptr || NumWindows <= 0)
	{
		SDL_free(apWindows);
		return;
	}
	void *pComponent = SDL_GetPointerProperty(SDL_GetWindowProperties(apWindows[0]), SDL_PROP_WINDOW_OPENHARMONY_XCOMPONENT_POINTER, nullptr);
	SDL_free(apWindows);
	if(pComponent == nullptr)
		return;
	OH_NativeXComponent_ExpectedRateRange Range{FrameRate, FrameRate, FrameRate};
	if(OH_NativeXComponent_SetExpectedFrameRateRange((OH_NativeXComponent *)pComponent, &Range) == OH_NATIVEXCOMPONENT_RESULT_SUCCESS)
		s_VotedFrameRate = FrameRate;
}

void QmHarmonyNotifySessionEnd(const char *pReason)
{
	{
		std::lock_guard<std::mutex> Lock(gs_SessionEndMutex);
		gs_SessionEndReason = pReason != nullptr ? pReason : "";
	}
	gs_SessionEndPending.store(true, std::memory_order_release);
}

bool QmHarmonySessionEndPending(std::string *pReason)
{
	if(!gs_SessionEndPending.exchange(false, std::memory_order_acq_rel))
		return false;
	if(pReason != nullptr)
	{
		std::lock_guard<std::mutex> Lock(gs_SessionEndMutex);
		*pReason = gs_SessionEndReason;
	}
	return true;
}

void QmHarmonyFinishSession()
{
	gs_SessionEndRequested = true;
}

void QmHarmonyShowSpectatorMenu()
{
	gs_MenuRequested.store(true, std::memory_order_release);
}

QmSpectator *HarmonySpectatorHandle()
{
	if(gs_pRconSpectator == nullptr)
	{
		if(qm_spectator_create(&gs_pRconSpectator) != QM_SPECTATOR_STATUS_OK)
		{
			gs_pRconSpectator = nullptr;
		}
	}
	return gs_pRconSpectator;
}

static QmSpectator *RconSpectator()
{
	return HarmonySpectatorHandle();
}

bool HarmonyGetStringArgument(napi_env Env, napi_value Value, std::string *pOut, size_t MaxLength)
{
	size_t Length = 0;
	if(napi_get_value_string_utf8(Env, Value, nullptr, 0, &Length) != napi_ok || Length > MaxLength)
	{
		return false;
	}
	pOut->resize(Length + 1);
	size_t Written = 0;
	if(napi_get_value_string_utf8(Env, Value, pOut->data(), pOut->size(), &Written) != napi_ok || Written != Length)
	{
		return false;
	}
	pOut->resize(Written);
	return pOut->find('\0') == std::string::npos;
}

napi_value HarmonyMakeInt32(napi_env Env, int32_t Value)
{
	napi_value Result;
	napi_create_int32(Env, Value, &Result);
	return Result;
}

static napi_value GetAbiVersion(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	QmSpectatorVersion Version{};
	Version.struct_size = sizeof(Version);
	const QmSpectatorStatus Status = qm_spectator_get_version(&Version);
	return HarmonyMakeInt32(Env, Status == QM_SPECTATOR_STATUS_OK ? static_cast<int32_t>(Version.abi_version) : 0);
}

static napi_value RconConnect(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[4];
	size_t Count = 4;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 4)
	{
		napi_throw_type_error(Env, nullptr, "Expected address, timeout, username and password");
		return nullptr;
	}
	std::string Address;
	std::string Username;
	std::string Password;
	int32_t Timeout = 0;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Address, 255) || Address.empty() ||
		napi_get_value_int32(Env, aArguments[1], &Timeout) != napi_ok || Timeout <= 0 || Timeout > 60000 ||
		!HarmonyGetStringArgument(Env, aArguments[2], &Username, 64) ||
		!HarmonyGetStringArgument(Env, aArguments[3], &Password, 256))
	{
		napi_throw_type_error(Env, nullptr, "Invalid RCON connection parameters");
		return nullptr;
	}
	QmSpectator *pHandle = RconSpectator();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "RCON session unavailable");
		return nullptr;
	}
	const QmSpectatorStatus Status = qm_spectator_rcon_session_connect(pHandle, Address.c_str(), static_cast<uint32_t>(Timeout), Username.c_str(), Password.c_str());
	std::memset(Password.data(), 0, Password.size());
	return HarmonyMakeInt32(Env, static_cast<int32_t>(Status));
}

static napi_value RconExecute(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "Expected a command");
		return nullptr;
	}
	std::string Command;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Command, 1024) || Command.empty())
	{
		napi_throw_type_error(Env, nullptr, "Invalid RCON command");
		return nullptr;
	}
	QmSpectator *pHandle = RconSpectator();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "RCON session unavailable");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, static_cast<int32_t>(qm_spectator_rcon_session_execute(pHandle, Command.c_str())));
}

static napi_value RconDisconnect(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	QmSpectator *pHandle = RconSpectator();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "RCON session unavailable");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, static_cast<int32_t>(qm_spectator_rcon_session_disconnect(pHandle)));
}

void HarmonySetStringProperty(napi_env Env, napi_value Object, const char *pName, const char *pValue)
{
	napi_value Value;
	napi_create_string_utf8(Env, pValue, NAPI_AUTO_LENGTH, &Value);
	napi_set_named_property(Env, Object, pName, Value);
}

static napi_value RconSnapshot(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	QmSpectatorRconSessionSnapshot Session{};
	Session.struct_size = sizeof(Session);
	std::vector<QmSpectatorRconPlayer> Players(256);
	QmSpectatorRconPlayersSnapshot PlayersSnapshot{};
	PlayersSnapshot.struct_size = sizeof(PlayersSnapshot);
	PlayersSnapshot.players = Players.data();
	PlayersSnapshot.capacity = static_cast<uint32_t>(Players.size());
	QmSpectator *pHandle = RconSpectator();
	const QmSpectatorStatus Status = pHandle != nullptr ?
						 qm_spectator_rcon_session_admin_snapshot(pHandle, &Session, &PlayersSnapshot) :
						 QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	napi_value Object;
	napi_create_object(Env, &Object);
	napi_value Value;
	napi_create_int32(Env, static_cast<int32_t>(Status), &Value);
	napi_set_named_property(Env, Object, "status", Value);
	napi_create_int32(Env, static_cast<int32_t>(Session.state), &Value);
	napi_set_named_property(Env, Object, "state", Value);
	napi_get_boolean(Env, Session.connected, &Value);
	napi_set_named_property(Env, Object, "connected", Value);
	napi_create_double(Env, static_cast<double>(Session.revision), &Value);
	napi_set_named_property(Env, Object, "revision", Value);
	HarmonySetStringProperty(Env, Object, "address", Session.server_address);
	HarmonySetStringProperty(Env, Object, "lastError", Session.last_error);
	napi_get_boolean(Env, Status == QM_SPECTATOR_STATUS_OK && PlayersSnapshot.complete != 0, &Value);
	napi_set_named_property(Env, Object, "playersComplete", Value);
	napi_value Array;
	napi_create_array(Env, &Array);
	if(Status == QM_SPECTATOR_STATUS_OK)
	{
		const uint32_t PlayerCount = (std::min)(PlayersSnapshot.player_count, PlayersSnapshot.capacity);
		uint32_t Index = 0;
		for(uint32_t i = 0; i < PlayerCount; i++)
		{
			const QmSpectatorRconPlayer &Player = Players[i];
			napi_value PlayerObject;
			napi_create_object(Env, &PlayerObject);
			napi_create_int32(Env, Player.id, &Value);
			napi_set_named_property(Env, PlayerObject, "id", Value);
			napi_create_uint32(Env, Player.flags, &Value);
			napi_set_named_property(Env, PlayerObject, "flags", Value);
			HarmonySetStringProperty(Env, PlayerObject, "name", Player.name);
			HarmonySetStringProperty(Env, PlayerObject, "address", Player.address);
			HarmonySetStringProperty(Env, PlayerObject, "client", Player.client);
			napi_set_element(Env, Array, Index++, PlayerObject);
		}
	}
	napi_set_named_property(Env, Object, "players", Array);
	return Object;
}

static napi_value RconPollLog(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "Expected a byte limit");
		return nullptr;
	}
	int32_t MaxBytes = 0;
	if(napi_get_value_int32(Env, aArguments[0], &MaxBytes) != napi_ok || MaxBytes <= 0)
	{
		napi_throw_type_error(Env, nullptr, "Invalid byte limit");
		return nullptr;
	}
	const uint32_t Capacity = static_cast<uint32_t>(MaxBytes > 65536 ? 65536 : MaxBytes);
	QmSpectator *pHandle = RconSpectator();
	napi_value Result;
	if(pHandle == nullptr)
	{
		napi_create_string_utf8(Env, "", 0, &Result);
		return Result;
	}
	std::vector<char> Buffer(Capacity + 1);
	uint32_t Length = 0;
	const QmSpectatorStatus Status = qm_spectator_rcon_session_poll_log(
		pHandle, Buffer.data(), Capacity, &Length, nullptr);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		Length = 0;
	}
	napi_create_string_utf8(Env, Buffer.data(), Length, &Result);
	std::memset(Buffer.data(), 0, Buffer.size());
	return Result;
}

static napi_value PrepareSession(napi_env Env, napi_callback_info Info)
{
	std::array<napi_value, 16> aArguments;
	size_t Count = aArguments.size();
	if(napi_get_cb_info(Env, Info, &Count, aArguments.data(), nullptr, nullptr) != napi_ok || Count != aArguments.size())
	{
		napi_throw_type_error(Env, nullptr, "Expected session paths and display settings");
		return nullptr;
	}

	std::array<std::string, 8> aValues;
	constexpr std::array<size_t, 8> aLimits = {IO_MAX_PATH_LENGTH, 256, MAX_NAME_LENGTH, IO_MAX_PATH_LENGTH,
		MAX_NAME_LENGTH, MAX_CLAN_LENGTH, 100, 128};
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

	int32_t FrameRate, SkinSource;
	bool AutoSpectate, HideHud, Vsync, AutoDemo;
	int32_t AutoDemoMax = 20;
	if(napi_get_value_int32(Env, aArguments[8], &FrameRate) != napi_ok || FrameRate < 30 || FrameRate > 240 ||
		napi_get_value_int32(Env, aArguments[9], &SkinSource) != napi_ok || SkinSource < 0 || SkinSource > 4 ||
		napi_get_value_bool(Env, aArguments[10], &AutoSpectate) != napi_ok ||
		napi_get_value_bool(Env, aArguments[11], &HideHud) != napi_ok ||
		napi_get_value_bool(Env, aArguments[12], &Vsync) != napi_ok ||
		napi_get_value_bool(Env, aArguments[13], &AutoDemo) != napi_ok ||
		napi_get_value_int32(Env, aArguments[14], &AutoDemoMax) != napi_ok || AutoDemoMax < 0 || AutoDemoMax > 1000)
	{
		napi_throw_type_error(Env, nullptr, "Invalid display settings");
		return nullptr;
	}
	// GameOptions wire array (same format as Android): applied to the
	// snapshot below before the explicit parameters, so explicit frame
	// rate / auto-demo values (including demo limit 0) stay authoritative.
	// A malformed array is ignored rather than failing session setup.
	std::vector<int32_t> aGameOptions;
	{
		uint32_t OptionCount = 0;
		if(napi_get_array_length(Env, aArguments[15], &OptionCount) == napi_ok && OptionCount >= 1 && OptionCount <= 37 && OptionCount % 2 == 1)
		{
			std::vector<int32_t> aWords(OptionCount, 0);
			bool Valid = true;
			for(uint32_t i = 0; i < OptionCount; i++)
			{
				napi_value Element = nullptr;
				if(napi_get_element(Env, aArguments[15], i, &Element) != napi_ok || napi_get_value_int32(Env, Element, &aWords[i]) != napi_ok)
				{
					Valid = false;
					break;
				}
			}
			if(Valid && aWords[0] == 1)
			{
				aGameOptions = std::move(aWords);
			}
		}
	}
	auto &[Directory, Server, FollowName, Demo, PlayerName, PlayerClan, SkinUrl, LanguageFile] = aValues;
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
	gs_Session = CHarmonySession{};
	gs_Session.m_Server = std::move(Server);
	gs_Session.m_FollowName = std::move(FollowName);
	gs_Session.m_Demo = std::move(Demo);
	QmSpectatorSettingsSnapshot &Settings = gs_Session.m_Settings;
	Settings = qm_spectator_api::DefaultSettingsSnapshot();
	qm_spectator_api::ApplyGameOptionsWire(Settings, aGameOptions.data(), aGameOptions.size());
	qm_spectator_api::ReadDragOptionsWire(aGameOptions.data(), aGameOptions.size(), &gs_Session.m_DragSmooth, &gs_Session.m_DragSpeed);
	qm_spectator_api::CopyString(Settings.player_name, PlayerName);
	qm_spectator_api::CopyString(Settings.player_clan, PlayerClan);
	qm_spectator_api::CopyString(Settings.skin_url, SkinUrl);
	qm_spectator_api::CopyString(Settings.language_file, LanguageFile);
	Settings.frame_rate = FrameRate;
	Settings.skin_source = SkinSource;
	Settings.auto_spectate = AutoSpectate ? 1 : 0;
	Settings.hide_hud = HideHud ? 1 : 0;
	Settings.vsync = Vsync ? 1 : 0;
	Settings.auto_demo_record = AutoDemo ? 1 : 0;
	Settings.auto_demo_max = AutoDemoMax;
	gs_SessionEndRequested = false;
	gs_SessionEndPending.store(false, std::memory_order_release);
	{
		std::lock_guard<std::mutex> Lock(gs_SessionEndMutex);
		gs_SessionEndReason.clear();
	}

	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value SetCacheDir(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "setCacheDir takes one string argument");
		return nullptr;
	}
	std::string Path;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Path, 4096))
	{
		napi_throw_type_error(Env, nullptr, "Invalid cache dir");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_set_cache_dir(RconSpectator(), Path.c_str()));
}

static napi_value SetPingTargets(napi_env Env, napi_callback_info Info)
{
	size_t Argc = 1;
	napi_value Argument = nullptr;
	if(napi_get_cb_info(Env, Info, &Argc, &Argument, nullptr, nullptr) != napi_ok || Argc != 1)
	{
		napi_throw_type_error(Env, nullptr, "setPingTargets takes one string array");
		return nullptr;
	}
	uint32_t Length = 0;
	if(napi_get_array_length(Env, Argument, &Length) != napi_ok || Length > 2048)
	{
		napi_throw_type_error(Env, nullptr, "Invalid ping targets array");
		return nullptr;
	}
	std::vector<std::string> Addresses;
	std::vector<const char *> Pointers;
	Addresses.reserve(Length);
	Pointers.reserve(Length);
	for(uint32_t i = 0; i < Length; i++)
	{
		napi_value Element = nullptr;
		if(napi_get_element(Env, Argument, i, &Element) != napi_ok)
		{
			continue;
		}
		std::string Addr;
		if(HarmonyGetStringArgument(Env, Element, &Addr, 256) && !Addr.empty())
		{
			Addresses.push_back(std::move(Addr));
		}
	}
	for(const std::string &Addr : Addresses)
	{
		Pointers.push_back(Addr.c_str());
	}
	return HarmonyMakeInt32(Env, qm_spectator_server_browser_set_ping_targets(RconSpectator(), Pointers.data(), static_cast<uint32_t>(Pointers.size())));
}

static napi_value ClearPings(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "clearPings takes no arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_server_browser_clear_pings(RconSpectator()));
}

static napi_value ResortServers(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "resortServers takes no arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_server_browser_resort(RconSpectator()));
}

static napi_value LobbyRevision(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "lobbyRevision takes no arguments");
		return nullptr;
	}
	uint64_t ServerRev = 0;
	uint64_t PingRev = 0;
	uint32_t Loading = 0;
	qm_spectator_lobby_revision(RconSpectator(), &ServerRev, &PingRev, &Loading);
	napi_value Object = nullptr;
	napi_create_object(Env, &Object);
	napi_value Value = nullptr;
	napi_create_int64(Env, static_cast<int64_t>(ServerRev), &Value);
	napi_set_named_property(Env, Object, "serverRevision", Value);
	napi_create_int64(Env, static_cast<int64_t>(PingRev), &Value);
	napi_set_named_property(Env, Object, "pingRevision", Value);
	napi_get_boolean(Env, Loading != 0, &Value);
	napi_set_named_property(Env, Object, "loading", Value);
	return Object;
}

struct CLookupPlayerWork
{
	char m_aName[129] = {};
	char m_aResult[129] = {};
	int m_Status = QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	napi_deferred m_Deferred = nullptr;
	napi_async_work m_Work = nullptr;
};

// qm_spectator_friends_lookup_player is blocking network I/O, so it runs on
// an async work item like PingBatch instead of the JS thread. Resolves with
// the canonical player name, resolves with "" when not found, and rejects
// on network/internal errors.
static napi_value LookupPlayer(napi_env Env, napi_callback_info Info)
{
	auto pWork = std::make_unique<CLookupPlayerWork>();
	napi_value aArguments[1];
	size_t Count = 1;
	napi_value Promise, Name;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1 ||
		napi_get_value_string_utf8(Env, aArguments[0], nullptr, 0, &Count) != napi_ok || Count >= sizeof(pWork->m_aName) ||
		napi_get_value_string_utf8(Env, aArguments[0], pWork->m_aName, sizeof(pWork->m_aName), &Count) != napi_ok || Count == 0)
	{
		napi_throw_type_error(Env, nullptr, "Invalid player name");
		return nullptr;
	}
	if(napi_create_promise(Env, &pWork->m_Deferred, &Promise) != napi_ok ||
		napi_create_string_utf8(Env, "LobbyLookupPlayer", NAPI_AUTO_LENGTH, &Name) != napi_ok ||
		napi_create_async_work(Env, nullptr, Name, [](napi_env, void *pData) {
			auto *pRequest = static_cast<CLookupPlayerWork *>(pData);
			pRequest->m_Status = static_cast<int>(qm_spectator_friends_lookup_player(pRequest->m_aName, pRequest->m_aResult, sizeof(pRequest->m_aResult))); }, [](napi_env CallbackEnv, napi_status WorkStatus, void *pData) {
			std::unique_ptr<CLookupPlayerWork> pRequest(static_cast<CLookupPlayerWork *>(pData));
			if(WorkStatus == napi_ok && pRequest->m_Status == QM_SPECTATOR_STATUS_OK)
			{
				napi_value Result;
				napi_create_string_utf8(CallbackEnv, pRequest->m_aResult, NAPI_AUTO_LENGTH, &Result);
				napi_resolve_deferred(CallbackEnv, pRequest->m_Deferred, Result);
			}
			else if(WorkStatus == napi_ok && pRequest->m_Status == QM_SPECTATOR_STATUS_NOT_FOUND)
			{
				napi_value Result;
				napi_create_string_utf8(CallbackEnv, "", 0, &Result);
				napi_resolve_deferred(CallbackEnv, pRequest->m_Deferred, Result);
			}
			else
			{
				napi_value Error, Code;
				napi_create_string_utf8(CallbackEnv, "player lookup failed", NAPI_AUTO_LENGTH, &Code);
				napi_create_error(CallbackEnv, nullptr, Code, &Error);
				napi_reject_deferred(CallbackEnv, pRequest->m_Deferred, Error);
			}
			napi_delete_async_work(CallbackEnv, pRequest->m_Work); }, pWork.get(), &pWork->m_Work) != napi_ok)
	{
		napi_throw_error(Env, nullptr, "Could not create player lookup request");
		return nullptr;
	}
	if(napi_queue_async_work(Env, pWork->m_Work) != napi_ok)
	{
		napi_delete_async_work(Env, pWork->m_Work);
		napi_throw_error(Env, nullptr, "Could not schedule player lookup request");
		return nullptr;
	}
	pWork.release();
	return Promise;
}

// 好友资料接口定义在 spectator_api.h；flags bit0/bit1 标记 color_body/color_feet 是否有效。
#define QM_SPECTATOR_FRIEND_PROFILE_FLAG_HAS_COLOR_BODY (1u << 0)
#define QM_SPECTATOR_FRIEND_PROFILE_FLAG_HAS_COLOR_FEET (1u << 1)

struct CFetchFriendProfileWork
{
	char m_aName[256] = {};
	QmSpectatorFriendProfile m_Profile{};
	int32_t m_Status = QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	napi_deferred m_Deferred = nullptr;
	napi_async_work m_Work = nullptr;
};

// qm_spectator_friends_fetch_profile is blocking network I/O, so it runs on an
// async work item like LookupPlayer instead of the JS thread. Always resolves
// with {ok, notFound, profile}: ok only on QM_SPECTATOR_STATUS_OK, notFound
// on QM_SPECTATOR_STATUS_NOT_FOUND; network/internal errors resolve ok=false.
static napi_value FetchFriendProfile(napi_env Env, napi_callback_info Info)
{
	auto pWork = std::make_unique<CFetchFriendProfileWork>();
	napi_value aArguments[1];
	size_t Count = 1;
	napi_value Promise, Name;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1 ||
		napi_get_value_string_utf8(Env, aArguments[0], nullptr, 0, &Count) != napi_ok || Count >= sizeof(pWork->m_aName) ||
		napi_get_value_string_utf8(Env, aArguments[0], pWork->m_aName, sizeof(pWork->m_aName), &Count) != napi_ok || Count == 0)
	{
		napi_throw_type_error(Env, nullptr, "Invalid player name");
		return nullptr;
	}
	if(napi_create_promise(Env, &pWork->m_Deferred, &Promise) != napi_ok ||
		napi_create_string_utf8(Env, "LobbyFetchFriendProfile", NAPI_AUTO_LENGTH, &Name) != napi_ok ||
		napi_create_async_work(Env, nullptr, Name, [](napi_env, void *pData) {
			auto *pRequest = static_cast<CFetchFriendProfileWork *>(pData);
			QmSpectatorFriendProfile Profile{};
			Profile.struct_size = sizeof(Profile);
			Profile.abi_version = QM_SPECTATOR_ABI_VERSION;
			pRequest->m_Status = static_cast<int32_t>(qm_spectator_friends_fetch_profile(pRequest->m_aName, &Profile));
			Profile.last_seen[sizeof(Profile.last_seen) - 1] = '\0';
			Profile.skin_name[sizeof(Profile.skin_name) - 1] = '\0';
			Profile.clan[sizeof(Profile.clan) - 1] = '\0';
			pRequest->m_Profile = Profile; }, [](napi_env CallbackEnv, napi_status WorkStatus, void *pData) {
			std::unique_ptr<CFetchFriendProfileWork> pRequest(static_cast<CFetchFriendProfileWork *>(pData));
			napi_value Result;
			napi_create_object(CallbackEnv, &Result);
			napi_value Value;
			const bool Ok = WorkStatus == napi_ok && pRequest->m_Status == QM_SPECTATOR_STATUS_OK;
			napi_get_boolean(CallbackEnv, Ok, &Value);
			napi_set_named_property(CallbackEnv, Result, "ok", Value);
			napi_get_boolean(CallbackEnv, WorkStatus == napi_ok && pRequest->m_Status == QM_SPECTATOR_STATUS_NOT_FOUND, &Value);
			napi_set_named_property(CallbackEnv, Result, "notFound", Value);
			if(Ok)
			{
				napi_value Profile;
				napi_create_object(CallbackEnv, &Profile);
				napi_create_int32(CallbackEnv, pRequest->m_Profile.country, &Value);
				napi_set_named_property(CallbackEnv, Profile, "country", Value);
				HarmonySetStringProperty(CallbackEnv, Profile, "lastSeen", pRequest->m_Profile.last_seen);
				HarmonySetStringProperty(CallbackEnv, Profile, "skinName", pRequest->m_Profile.skin_name);
				HarmonySetStringProperty(CallbackEnv, Profile, "clan", pRequest->m_Profile.clan);
				if((pRequest->m_Profile.flags & QM_SPECTATOR_FRIEND_PROFILE_FLAG_HAS_COLOR_BODY) != 0)
				{
					napi_create_int32(CallbackEnv, pRequest->m_Profile.color_body, &Value);
					napi_set_named_property(CallbackEnv, Profile, "colorBody", Value);
				}
				if((pRequest->m_Profile.flags & QM_SPECTATOR_FRIEND_PROFILE_FLAG_HAS_COLOR_FEET) != 0)
				{
					napi_create_int32(CallbackEnv, pRequest->m_Profile.color_feet, &Value);
					napi_set_named_property(CallbackEnv, Profile, "colorFeet", Value);
				}
				napi_set_named_property(CallbackEnv, Result, "profile", Profile);
			}
			else
			{
				napi_get_undefined(CallbackEnv, &Value);
				napi_set_named_property(CallbackEnv, Result, "profile", Value);
			}
			napi_resolve_deferred(CallbackEnv, pRequest->m_Deferred, Result);
			napi_delete_async_work(CallbackEnv, pRequest->m_Work); }, pWork.get(), &pWork->m_Work) != napi_ok)
	{
		napi_throw_error(Env, nullptr, "Could not create friend profile request");
		return nullptr;
	}
	if(napi_queue_async_work(Env, pWork->m_Work) != napi_ok)
	{
		napi_delete_async_work(Env, pWork->m_Work);
		napi_throw_error(Env, nullptr, "Could not schedule friend profile request");
		return nullptr;
	}
	pWork.release();
	return Promise;
}

static napi_value ConsumeSpectatorMenuRequest(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	napi_value Result;
	napi_get_boolean(Env, gs_MenuRequested.exchange(false, std::memory_order_acq_rel), &Result);
	return Result;
}

static napi_value SpectatorMenuAction(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "Expected one action");
		return nullptr;
	}
	int32_t Action = 0;
	if(napi_get_value_int32(Env, aArguments[0], &Action) != napi_ok ||
		Action < QM_MOBILE_MENU_ACTION_TOGGLE_CONSOLE ||
		Action > QM_MOBILE_MENU_ACTION_TOGGLE_VSYNC)
	{
		napi_throw_type_error(Env, nullptr, "Invalid spectator menu action");
		return nullptr;
	}
	QmMobileMenuEnqueueAction(Action);
	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value SpectatorMenuSnapshot(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	const SQmMobileMenuSnapshot Snapshot = QmMobileMenuSnapshot();
	napi_value Result = nullptr;
	napi_value Value = nullptr;
	napi_create_object(Env, &Result);
	napi_create_string_utf8(Env, Snapshot.m_ServerAddress.c_str(), Snapshot.m_ServerAddress.size(), &Value);
	napi_set_named_property(Env, Result, "address", Value);
	napi_create_string_utf8(Env, Snapshot.m_ServerInfo.c_str(), Snapshot.m_ServerInfo.size(), &Value);
	napi_set_named_property(Env, Result, "info", Value);
	napi_get_boolean(Env, Snapshot.m_HideHud, &Value);
	napi_set_named_property(Env, Result, "hideHud", Value);
	napi_get_boolean(Env, Snapshot.m_Vsync, &Value);
	napi_set_named_property(Env, Result, "vsync", Value);
	return Result;
}

static napi_value ConsumeSessionEnd(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	std::string Reason;
	if(!QmHarmonySessionEndPending(&Reason))
	{
		napi_value Null;
		napi_get_null(Env, &Null);
		return Null;
	}
	napi_value Result;
	napi_create_string_utf8(Env, Reason.c_str(), Reason.size(), &Result);
	return Result;
}

static napi_value FinishSession(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	QmHarmonyFinishSession();
	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value DemoSnapshot(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	const SQmMobileDemoSnapshot Snapshot = QmMobileDemoSnapshot();
	napi_value Object;
	napi_create_object(Env, &Object);
	napi_value Value;
	napi_get_boolean(Env, Snapshot.m_Active, &Value);
	napi_set_named_property(Env, Object, "active", Value);
	napi_get_boolean(Env, Snapshot.m_Paused, &Value);
	napi_set_named_property(Env, Object, "paused", Value);
	napi_create_double(Env, Snapshot.m_Speed, &Value);
	napi_set_named_property(Env, Object, "speed", Value);
	napi_create_int32(Env, Snapshot.m_FirstTick, &Value);
	napi_set_named_property(Env, Object, "firstTick", Value);
	napi_create_int32(Env, Snapshot.m_CurrentTick, &Value);
	napi_set_named_property(Env, Object, "currentTick", Value);
	napi_create_int32(Env, Snapshot.m_LastTick, &Value);
	napi_set_named_property(Env, Object, "lastTick", Value);
	napi_create_double(Env, Snapshot.m_CurrentSeconds, &Value);
	napi_set_named_property(Env, Object, "currentSeconds", Value);
	napi_create_double(Env, Snapshot.m_TotalSeconds, &Value);
	napi_set_named_property(Env, Object, "totalSeconds", Value);
	napi_create_double(Env, Snapshot.m_Progress, &Value);
	napi_set_named_property(Env, Object, "progress", Value);
	HarmonySetStringProperty(Env, Object, "name", Snapshot.m_aName);
	return Object;
}

static napi_value DemoTogglePause(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_TOGGLE_PAUSE);
	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value DemoSeekPercent(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "Expected a percentage");
		return nullptr;
	}
	double Percent = 0.0;
	if(napi_get_value_double(Env, aArguments[0], &Percent) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid percentage");
		return nullptr;
	}
	QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_SEEK_PERCENT, static_cast<float>(std::clamp(Percent, 0.0, 1.0)));
	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value DemoAdjustSpeed(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "Expected a direction");
		return nullptr;
	}
	int32_t Direction = 0;
	if(napi_get_value_int32(Env, aArguments[0], &Direction) != napi_ok || Direction == 0)
	{
		napi_throw_type_error(Env, nullptr, "Invalid speed direction");
		return nullptr;
	}
	QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_ADJUST_SPEED, Direction < 0 ? -1.0f : 1.0f);
	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value DemoClose(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_CLOSE);
	napi_value Undefined;
	napi_get_undefined(Env, &Undefined);
	return Undefined;
}

static napi_value GameStatus(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	const SQmMobileGameStatus Status = QmMobileGameStatusSnapshot();
	napi_value Object;
	napi_create_object(Env, &Object);
	napi_value Value;
	napi_create_int32(Env, Status.m_State, &Value);
	napi_set_named_property(Env, Object, "state", Value);
	napi_create_int32(Env, Status.m_LoadingDetail, &Value);
	napi_set_named_property(Env, Object, "loadingDetail", Value);
	napi_create_int32(Env, Status.m_MapDownloadAmount, &Value);
	napi_set_named_property(Env, Object, "downloadAmount", Value);
	napi_create_int32(Env, Status.m_MapDownloadTotal, &Value);
	napi_set_named_property(Env, Object, "downloadTotal", Value);
	napi_get_boolean(Env, Status.m_Ready, &Value);
	napi_set_named_property(Env, Object, "ready", Value);
	napi_get_boolean(Env, Status.m_Demo, &Value);
	napi_set_named_property(Env, Object, "demo", Value);
	napi_create_double(Env, Status.m_Fps, &Value);
	napi_set_named_property(Env, Object, "fps", Value);
	HarmonySetStringProperty(Env, Object, "backend", Status.m_aBackend);
	return Object;
}

using FJsonSnapshot = QmSpectatorStatus (*)(const QmSpectator *, char *, uint32_t, uint32_t *);

static bool ReadSpectatorJson(QmSpectator *pHandle, FJsonSnapshot Function, std::string *pOut)
{
	if(pHandle == nullptr || Function == nullptr)
	{
		return false;
	}
	// 两次调用之间快照可能变大，失败时按新长度重试，避免偶发空结果。
	for(int Attempt = 0; Attempt < 4; Attempt++)
	{
		uint32_t Length = 0;
		if(Function(pHandle, nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
		{
			return false;
		}
		pOut->assign(Length, '\0');
		if(Function(pHandle, pOut->data(), Length, &Length) == QM_SPECTATOR_STATUS_OK)
		{
			pOut->resize(Length);
			return true;
		}
	}
	return false;
}

static napi_value ServerBrowserRefresh(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "serverBrowserRefresh takes no arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_server_browser_refresh(RconSpectator()));
}

static napi_value ServerBrowserSnapshot(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "serverBrowserSnapshot takes no arguments");
		return nullptr;
	}
	std::string Json;
	if(!ReadSpectatorJson(RconSpectator(), qm_spectator_server_browser_snapshot_json, &Json))
	{
		napi_throw_error(Env, nullptr, "server browser snapshot unavailable");
		return nullptr;
	}
	napi_value Result;
	napi_create_string_utf8(Env, Json.c_str(), Json.size(), &Result);
	return Result;
}

static napi_value ServerClients(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "serverClients takes one address argument");
		return nullptr;
	}
	std::string Address;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Address, 512))
	{
		napi_throw_range_error(Env, nullptr, "server address is too large");
		return nullptr;
	}
	QmSpectator *pHandle = RconSpectator();
	uint32_t Length = 0;
	if(pHandle == nullptr || qm_spectator_server_clients_json(pHandle, Address.c_str(), nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
	{
		napi_throw_error(Env, nullptr, "server clients unavailable");
		return nullptr;
	}
	std::string Json(Length, '\0');
	if(qm_spectator_server_clients_json(pHandle, Address.c_str(), Json.data(), Length, &Length) != QM_SPECTATOR_STATUS_OK)
	{
		napi_throw_error(Env, nullptr, "server clients unavailable");
		return nullptr;
	}
	Json.resize(Length);
	napi_value Result;
	napi_create_string_utf8(Env, Json.c_str(), Json.size(), &Result);
	return Result;
}

static napi_value LobbyView(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "lobbyView takes no arguments");
		return nullptr;
	}
	std::string Json;
	if(!ReadSpectatorJson(RconSpectator(), qm_spectator_lobby_view_json, &Json))
	{
		napi_throw_error(Env, nullptr, "lobby view unavailable");
		return nullptr;
	}
	napi_value Result;
	napi_create_string_utf8(Env, Json.c_str(), Json.size(), &Result);
	return Result;
}

static napi_value LobbyQuerySet(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "setLobbyQuery takes one JSON argument");
		return nullptr;
	}
	std::string Json;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Json, 1024 * 1024))
	{
		napi_throw_range_error(Env, nullptr, "lobby query is too large");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_lobby_query_set_json(RconSpectator(), Json.c_str()));
}

static napi_value FriendsReplace(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "friendsReplace takes one JSON argument");
		return nullptr;
	}
	std::string Json;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Json, 1024 * 1024))
	{
		napi_throw_range_error(Env, nullptr, "friend list is too large");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_friends_replace(RconSpectator(), Json.c_str()));
}

static napi_value SetUserRoot(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "setUserRoot takes one string argument");
		return nullptr;
	}
	std::string Path;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Path, 4096))
	{
		napi_throw_type_error(Env, nullptr, "Invalid user root");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_set_user_root(RconSpectator(), Path.c_str()));
}

static napi_value ResourceRefresh(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "resourceRefresh takes no arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_resource_refresh(RconSpectator()));
}

static napi_value ResourceCatalog(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "resourceCatalog takes no arguments");
		return nullptr;
	}
	std::string Json;
	if(!ReadSpectatorJson(RconSpectator(), qm_spectator_resource_catalog_json, &Json))
	{
		napi_throw_error(Env, nullptr, "resource catalog unavailable");
		return nullptr;
	}
	napi_value Result;
	napi_create_string_utf8(Env, Json.c_str(), Json.size(), &Result);
	return Result;
}

static napi_value ResourceLibrary(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "resourceLibrary takes no arguments");
		return nullptr;
	}
	std::string Json;
	if(!ReadSpectatorJson(RconSpectator(), qm_spectator_resource_library_json, &Json))
	{
		napi_throw_error(Env, nullptr, "resource library unavailable");
		return nullptr;
	}
	napi_value Result;
	napi_create_string_utf8(Env, Json.c_str(), Json.size(), &Result);
	return Result;
}

static napi_value ResourceDownload(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "resourceDownload takes one hash argument");
		return nullptr;
	}
	std::string Hash;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Hash, 128))
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource hash");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_resource_download(RconSpectator(), Hash.c_str()));
}

static napi_value ResourceApply(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[2];
	size_t Count = 2;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 2)
	{
		napi_throw_type_error(Env, nullptr, "resourceApply takes slot and id arguments");
		return nullptr;
	}
	int32_t Slot = 0;
	std::string Id;
	if(napi_get_value_int32(Env, aArguments[0], &Slot) != napi_ok || !HarmonyGetStringArgument(Env, aArguments[1], &Id, 256))
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource apply arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_resource_apply(RconSpectator(), Slot, Id.c_str()));
}

static napi_value ResourceClearActive(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "resourceClearActive takes one slot argument");
		return nullptr;
	}
	int32_t Slot = 0;
	if(napi_get_value_int32(Env, aArguments[0], &Slot) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource slot");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_resource_clear_active(RconSpectator(), Slot));
}

static napi_value ResourceClearPointer(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "resourceClearPointer takes one slot argument");
		return nullptr;
	}
	int32_t Slot = 0;
	if(napi_get_value_int32(Env, aArguments[0], &Slot) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource slot");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_resource_clear_pointer(RconSpectator(), Slot));
}

static napi_value ResourceDelete(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[2];
	size_t Count = 2;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 2)
	{
		napi_throw_type_error(Env, nullptr, "resourceDelete takes slot and id arguments");
		return nullptr;
	}
	int32_t Slot = 0;
	std::string Id;
	if(napi_get_value_int32(Env, aArguments[0], &Slot) != napi_ok || !HarmonyGetStringArgument(Env, aArguments[1], &Id, 256))
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource delete arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_resource_delete(RconSpectator(), Slot, Id.c_str()));
}

static napi_value ResourceImport(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[3];
	size_t Count = 3;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 3)
	{
		napi_throw_type_error(Env, nullptr, "resourceImport takes slot, path and name arguments");
		return nullptr;
	}
	int32_t Slot = 0;
	std::string Path;
	std::string Name;
	if(napi_get_value_int32(Env, aArguments[0], &Slot) != napi_ok || !HarmonyGetStringArgument(Env, aArguments[1], &Path, 4096) || !HarmonyGetStringArgument(Env, aArguments[2], &Name, 512))
	{
		napi_throw_type_error(Env, nullptr, "Invalid resource import arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_resource_import(RconSpectator(), Slot, Path.c_str(), Name.c_str()));
}

static napi_value SoundPackImport(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "soundPackImport takes one path argument");
		return nullptr;
	}
	std::string Path;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Path, 4096))
	{
		napi_throw_type_error(Env, nullptr, "Invalid sound pack path");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_sound_pack_import(RconSpectator(), Path.c_str()));
}

static napi_value SoundPackClear(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "soundPackClear takes no arguments");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, qm_spectator_sound_pack_clear(RconSpectator()));
}

static napi_value SoundPackActive(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "soundPackActive takes no arguments");
		return nullptr;
	}
	int32_t Active = 0;
	const QmSpectatorStatus Status = qm_spectator_sound_pack_active(RconSpectator(), &Active);
	return HarmonyMakeInt32(Env, Status == QM_SPECTATOR_STATUS_OK ? Active : 0);
}

static napi_value ResourcePreviewPath(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[2];
	size_t Count = 2;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 2)
	{
		napi_throw_type_error(Env, nullptr, "resourcePreviewPath takes hash and url arguments");
		return nullptr;
	}
	std::string Hash;
	std::string Url;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Hash, 128) || !HarmonyGetStringArgument(Env, aArguments[1], &Url, 4096))
	{
		napi_throw_type_error(Env, nullptr, "Invalid preview arguments");
		return nullptr;
	}
	QmSpectator *pHandle = RconSpectator();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "resource preview unavailable");
		return nullptr;
	}
	uint32_t Length = 0;
	if(qm_spectator_resource_preview_path(pHandle, Hash.c_str(), Url.c_str(), nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
	{
		napi_value Empty;
		napi_create_string_utf8(Env, "", 0, &Empty);
		return Empty;
	}
	std::string Path(Length, '\0');
	if(qm_spectator_resource_preview_path(pHandle, Hash.c_str(), Url.c_str(), Path.data(), Length, &Length) != QM_SPECTATOR_STATUS_OK)
	{
		napi_value Empty;
		napi_create_string_utf8(Env, "", 0, &Empty);
		return Empty;
	}
	Path.resize(Length);
	napi_value Result;
	napi_create_string_utf8(Env, Path.c_str(), Path.size(), &Result);
	return Result;
}

static napi_value ResourceLocalPath(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[3];
	size_t Count = 3;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 3)
	{
		napi_throw_type_error(Env, nullptr, "resourceLocalPath takes slot, id and kind arguments");
		return nullptr;
	}
	int32_t Slot = 0;
	int32_t Kind = 0;
	std::string Id;
	if(napi_get_value_int32(Env, aArguments[0], &Slot) != napi_ok || !HarmonyGetStringArgument(Env, aArguments[1], &Id, 256) || napi_get_value_int32(Env, aArguments[2], &Kind) != napi_ok)
	{
		napi_throw_type_error(Env, nullptr, "Invalid local path arguments");
		return nullptr;
	}
	QmSpectator *pHandle = RconSpectator();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "resource local path unavailable");
		return nullptr;
	}
	uint32_t Length = 0;
	if(qm_spectator_resource_local_path(pHandle, Slot, Id.c_str(), Kind, nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
	{
		napi_value Empty;
		napi_create_string_utf8(Env, "", 0, &Empty);
		return Empty;
	}
	std::string Path(Length, '\0');
	if(qm_spectator_resource_local_path(pHandle, Slot, Id.c_str(), Kind, Path.data(), Length, &Length) != QM_SPECTATOR_STATUS_OK)
	{
		napi_value Empty;
		napi_create_string_utf8(Env, "", 0, &Empty);
		return Empty;
	}
	Path.resize(Length);
	napi_value Result;
	napi_create_string_utf8(Env, Path.c_str(), Path.size(), &Result);
	return Result;
}

static napi_value RegisterSession(napi_env Env, napi_value Exports)
{
	const napi_property_descriptor aDescriptors[] = {
		{"prepareSession", nullptr, PrepareSession, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"setCacheDir", nullptr, SetCacheDir, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"setPingTargets", nullptr, SetPingTargets, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"clearPings", nullptr, ClearPings, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resortServers", nullptr, ResortServers, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"lobbyRevision", nullptr, LobbyRevision, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"getAbiVersion", nullptr, GetAbiVersion, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"lookupPlayer", nullptr, LookupPlayer, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"fetchFriendProfile", nullptr, FetchFriendProfile, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"consumeSpectatorMenuRequest", nullptr, ConsumeSpectatorMenuRequest, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"spectatorMenuAction", nullptr, SpectatorMenuAction, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"spectatorMenuSnapshot", nullptr, SpectatorMenuSnapshot, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"consumeSessionEnd", nullptr, ConsumeSessionEnd, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"finishSession", nullptr, FinishSession, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"demoSnapshot", nullptr, DemoSnapshot, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"demoTogglePause", nullptr, DemoTogglePause, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"demoSeekPercent", nullptr, DemoSeekPercent, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"demoAdjustSpeed", nullptr, DemoAdjustSpeed, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"demoClose", nullptr, DemoClose, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"gameStatus", nullptr, GameStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"serverBrowserRefresh", nullptr, ServerBrowserRefresh, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"serverBrowserSnapshot", nullptr, ServerBrowserSnapshot, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"serverClients", nullptr, ServerClients, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"lobbyView", nullptr, LobbyView, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"setLobbyQuery", nullptr, LobbyQuerySet, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"friendsReplace", nullptr, FriendsReplace, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"setUserRoot", nullptr, SetUserRoot, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceRefresh", nullptr, ResourceRefresh, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceCatalog", nullptr, ResourceCatalog, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceLibrary", nullptr, ResourceLibrary, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceDownload", nullptr, ResourceDownload, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceApply", nullptr, ResourceApply, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceClearActive", nullptr, ResourceClearActive, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceClearPointer", nullptr, ResourceClearPointer, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"settingsSnapshot", nullptr, HarmonySettingsSnapshot, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"settingsApply", nullptr, HarmonySettingsApply, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"quickSettingsSnapshot", nullptr, HarmonyQuickSettingsSnapshot, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"setQuickSetting", nullptr, HarmonySetQuickSetting, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"validateTexture", nullptr, HarmonyValidateTexture, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"validateDemo", nullptr, HarmonyValidateDemo, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceDelete", nullptr, ResourceDelete, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceImport", nullptr, ResourceImport, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourcePreviewPath", nullptr, ResourcePreviewPath, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"resourceLocalPath", nullptr, ResourceLocalPath, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"soundPackImport", nullptr, SoundPackImport, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"soundPackClear", nullptr, SoundPackClear, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"soundPackActive", nullptr, SoundPackActive, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"rconConnect", nullptr, RconConnect, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"rconExecute", nullptr, RconExecute, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"rconDisconnect", nullptr, RconDisconnect, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"rconSnapshot", nullptr, RconSnapshot, nullptr, nullptr, nullptr, napi_default, nullptr},
		{"rconPollLog", nullptr, RconPollLog, nullptr, nullptr, nullptr, napi_default, nullptr},
	};
	napi_define_properties(Env, Exports, std::size(aDescriptors), aDescriptors);
	return Exports;
}

extern "C" __attribute__((constructor)) void RegisterDdnetHarmonyModule()
{
	static napi_module Module = {1, 0, nullptr, RegisterSession, "main", nullptr, {0}};
	napi_module_register(&Module);
}
