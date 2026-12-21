#include "spectator_api.h"

#include "friends_service.h"
#include "lobby_format.h"
#include "lobby_view.h"
#include "map_difficulty.h"
#include "ping_cache.h"
#include "rcon_session.h"
#include "resource_library.h"
#include "server_browser_service.h"
#include "snapshot_json.h"
#include "spectator_util.h"

#include <base/io.h>

#include <engine/gfx/image_loader.h>
#include <engine/shared/demo.h>
#include <engine/shared/linereader.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <thread>
#include <vector>

struct QmSpectator
{
	~QmSpectator()
	{
		ServerBrowser.SetOnDataUpdated({});
		ServerBrowser.Stop();
		MapDifficulty.Stop();
		Resources.Stop();
		PingCache.Stop();
		Rcon.Disconnect();
	}

	mutable std::mutex Mutex;
	int32_t FrameRate = 0;
	bool AutoSpectate = true;
	bool HideHud = false;
	bool Vsync = false;
	bool ShowCenterCrosshair = true;
	bool ShowHudScore = false;
	/* Tail settings; defaults mirror the engine config defaults
	 * (config_variables.h: volumes 30/30/30/30, motd on) so an
	 * unseeded field is a no-op for the engine. Auto demo max 例外：
	 * 三端统一为 20（产品默认），高于引擎默认 10。 */
	int32_t SkinSource = 0;
	bool ShowFps = false;
	bool Nameplates = true;
	bool NameplatesClan = false;
	bool ShowGuide = true;
	int32_t ShowOthers = 0;
	int32_t ShowOthersAlpha = 40;
	bool ShowChat = true;
	bool ShowKillfeed = true;
	bool HighDetail = true;
	bool ShowMotd = true;
	bool AutoDemoRecord = true;
	int32_t AutoDemoMax = 20;
	int32_t SndVolume = 30;
	int32_t SndVolumeAmbient = 30;
	int32_t SndVolumeEffect = 30;
	int32_t SndVolumeUi = 30;
	std::string PlayerName;
	std::string PlayerClan;
	std::string SkinUrl = "https://skins.ddnet.org/skin/";
	std::string LanguageFile;
	std::string Backend;
	uint64_t Revision = 1;
	CQmRconSession Rcon;
	CQmServerBrowserService ServerBrowser;
	CQmFriendsService Friends;
	qm_spectator_api::CQmPingCache PingCache;
	qm_spectator_api::CQmMapDifficultyCatalog MapDifficulty;
	qm_spectator_api::CQmResourceService Resources;
	mutable std::mutex LobbyQueryMutex;
	qm_spectator_api::SLobbyQuery LobbyQuery;
	mutable qm_spectator_api::SPingCacheSnapshot FrozenSortPings;
	mutable bool HasFrozenSortPings = false;
	mutable bool ForceResort = false;
	mutable uint64_t LastSortDataRevision = 0;
	mutable std::string LastSortQuerySignature;

	uint32_t SpectateState = QM_SPECTATOR_SPECTATE_SESSION_STATE_IDLE;
	uint32_t SpectateFlags = 0;
	uint64_t SpectateRevision = 1;
	std::string SpectateServerAddress;
	std::string SpectateFollowName;
	std::string SpectateFollowClan;
	std::string CaBundlePath;
};

template<typename T>
static bool BeginSnapshot(T *p_snapshot)
{
	if(p_snapshot == nullptr || p_snapshot->struct_size < sizeof(T))
	{
		return false;
	}
	p_snapshot->struct_size = sizeof(T);
	p_snapshot->abi_version = QM_SPECTATOR_ABI_VERSION;
	return true;
}

static bool StringFits(const char *p_value, size_t MaxLength)
{
	return p_value != nullptr && qm_spectator_api::BoundedLength(p_value, MaxLength) < MaxLength;
}

static bool OptionalStringFits(const char *p_value, size_t MaxLength)
{
	return p_value == nullptr || qm_spectator_api::BoundedLength(p_value, MaxLength) < MaxLength;
}

static QmSpectatorStatus CopyJsonToBuffer(const std::string &Json, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const uint32_t Required = static_cast<uint32_t>(Json.size());
	*p_length = Required;
	if(capacity == 0)
	{
		return QM_SPECTATOR_STATUS_OK;
	}
	if(p_out == nullptr || capacity < Required)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::memcpy(p_out, Json.data(), Json.size());
	return QM_SPECTATOR_STATUS_OK;
}

using qm_spectator_api::CopyString;

static std::string BuildSortSignature(const qm_spectator_api::SLobbyQuery &Query)
{
	return std::to_string(static_cast<uint32_t>(Query.m_ServerSort)) + "|" +
	       (Query.m_Reverse ? "1|" : "0|") +
	       (Query.m_OnlyNonEmpty ? "1|" : "0|") +
	       Query.m_ServerCommunity + "|" +
	       Query.m_ServerSearch;
}

extern "C" QmSpectatorStatus qm_spectator_get_version(QmSpectatorVersion *p_out)
{
	if(p_out == nullptr || p_out->struct_size < sizeof(QmSpectatorVersion))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_out->struct_size = sizeof(QmSpectatorVersion);
	p_out->abi_version = QM_SPECTATOR_ABI_VERSION;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_create(QmSpectator **pp_out)
{
	if(pp_out == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	QmSpectator *pHandle = new(std::nothrow) QmSpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
	}
	pHandle->ServerBrowser.SetOnDataUpdated([pHandle](const std::shared_ptr<const QmServerListData> &pData) {
		pHandle->PingCache.SetServerTargets(pData);
	});
	*pp_out = pHandle;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" void qm_spectator_destroy(QmSpectator *p_self)
{
	delete p_self;
}

extern "C" QmSpectatorStatus qm_spectator_set_cache_dir(QmSpectator *p_self, const char *p_cache_dir)
{
	if(p_self == nullptr || p_cache_dir == nullptr || p_cache_dir[0] == '\0')
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const bool PingOk = p_self->PingCache.OpenCacheDir(p_cache_dir);
	p_self->ServerBrowser.SetCacheDir(p_cache_dir);
	p_self->MapDifficulty.OpenCacheDir(p_cache_dir);
	p_self->Resources.SetCacheDir(p_cache_dir);
	p_self->CaBundlePath = qm_spectator_api::CaBundlePathForCacheDir(p_cache_dir);
	return PingOk ? QM_SPECTATOR_STATUS_OK : QM_SPECTATOR_STATUS_INTERNAL_ERROR;
}

extern "C" QmSpectatorStatus qm_spectator_friends_lookup_player_ex(const QmSpectator *p_self, const char *p_name, char *p_out, uint32_t capacity)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_api::LookupFriendPlayerWithCa(p_name, p_out, capacity, p_self->CaBundlePath.c_str());
}

extern "C" QmSpectatorStatus qm_spectator_friends_fetch_profile_ex(const QmSpectator *p_self, const char *p_name, QmSpectatorFriendProfile *p_out)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_api::FetchFriendProfileWithCa(p_name, p_out, p_self->CaBundlePath.c_str());
}

extern "C" QmSpectatorStatus qm_spectator_normalize_server_address(const char *p_input, char *p_out, uint32_t capacity)
{
	if(p_out == nullptr || capacity == 0)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_out[0] = '\0';
	if(p_input == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const std::string Normalized = qm_spectator_api::NormalizeBookmarkAddress(p_input);
	if(Normalized.size() >= capacity)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::memcpy(p_out, Normalized.c_str(), Normalized.size() + 1);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_refresh(QmSpectator *p_self)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_self->PingCache.InvalidateFreshness();
	p_self->MapDifficulty.MaybeRefreshAsync();
	p_self->ServerBrowser.Refresh();
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_set_user_root(QmSpectator *p_self, const char *p_user_root)
{
	if(p_self == nullptr || p_user_root == nullptr || p_user_root[0] == '\0')
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_self->Resources.SetUserRoot(p_user_root);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_resource_refresh(QmSpectator *p_self)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_self->Resources.RefreshCatalog();
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_resource_catalog_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return CopyJsonToBuffer(p_self->Resources.CatalogJson(), p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_resource_catalog_query_json(const QmSpectator *p_self, const char *p_folder, const char *p_search, int32_t sort, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_length == nullptr || sort < 0 || sort > 4)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return CopyJsonToBuffer(p_self->Resources.CatalogQueryJson(p_folder == nullptr ? "" : p_folder, p_search == nullptr ? "" : p_search, sort), p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_resource_library_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return CopyJsonToBuffer(p_self->Resources.LibraryJson(), p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_resource_download(QmSpectator *p_self, const char *p_hash)
{
	if(p_self == nullptr || p_hash == nullptr || p_hash[0] == '\0')
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Resources.Download(p_hash);
}

extern "C" QmSpectatorStatus qm_spectator_resource_apply(QmSpectator *p_self, int32_t slot_index, const char *p_id)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Resources.Apply(slot_index, p_id);
}

extern "C" QmSpectatorStatus qm_spectator_resource_clear_active(QmSpectator *p_self, int32_t slot_index)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Resources.ClearActive(slot_index);
}

extern "C" QmSpectatorStatus qm_spectator_resource_clear_pointer(QmSpectator *p_self, int32_t slot_index)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Resources.ClearPointer(slot_index);
}

extern "C" QmSpectatorStatus qm_spectator_resource_delete(QmSpectator *p_self, int32_t slot_index, const char *p_id)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Resources.Delete(slot_index, p_id);
}

extern "C" QmSpectatorStatus qm_spectator_resource_import(QmSpectator *p_self, int32_t slot_index, const char *p_source_path, const char *p_display_name)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Resources.Import(slot_index, p_source_path, p_display_name);
}

extern "C" QmSpectatorStatus qm_spectator_resource_preview_path(const QmSpectator *p_self, const char *p_hash, const char *p_url, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_hash == nullptr || p_url == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::string Path;
	const QmSpectatorStatus Status = p_self->Resources.PreviewPath(p_hash, p_url, &Path);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return Status;
	}
	return CopyJsonToBuffer(Path, p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_resource_local_path(const QmSpectator *p_self, int32_t slot_index, const char *p_id, int32_t kind, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_id == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::string Path;
	const QmSpectatorStatus Status = p_self->Resources.LocalPath(slot_index, p_id, kind, &Path);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return Status;
	}
	return CopyJsonToBuffer(Path, p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_sound_pack_import(QmSpectator *p_self, const char *p_source_path)
{
	if(p_self == nullptr || p_source_path == nullptr || p_source_path[0] == '\0')
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Resources.ImportSoundPack(p_source_path);
}

extern "C" QmSpectatorStatus qm_spectator_sound_pack_clear(QmSpectator *p_self)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Resources.ClearSoundPack();
}

extern "C" QmSpectatorStatus qm_spectator_sound_pack_active(const QmSpectator *p_self, int32_t *p_active)
{
	if(p_self == nullptr || p_active == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	*p_active = p_self->Resources.SoundPackActive() ? 1 : 0;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_validate_texture(const void *p_data, uint32_t size, int32_t columns, int32_t rows, int32_t require_rgba, int32_t *p_out_valid)
{
	if(p_data == nullptr || p_out_valid == nullptr || columns <= 0 || rows <= 0 || size == 0 || size > 12 * 1024 * 1024)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	*p_out_valid = 0;
	CImageInfo Image;
	CByteBufferReader Reader(static_cast<const uint8_t *>(p_data), size);
	int PngliteIncompatible;
	const bool Valid = CImageLoader::LoadPng(Reader, "resource import", Image, PngliteIncompatible, 4096) &&
			   Image.m_Width % columns == 0 && Image.m_Height % rows == 0 &&
			   (!require_rgba || Image.m_Format == CImageInfo::FORMAT_RGBA);
	Image.Free();
	*p_out_valid = Valid ? 1 : 0;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_validate_demo(const char *p_path, int32_t *p_out_valid)
{
	if(p_path == nullptr || p_out_valid == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	*p_out_valid = 0;
	CDemoHeader Header;
	CTimelineMarkers Markers;
	CMapInfo Map;
	IOHANDLE File;
	if(!CDemoPlayer::ReadDemoInfo(io_open(p_path, IOFLAG_READ), nullptr, &Header, &Markers, &Map, &File))
	{
		return QM_SPECTATOR_STATUS_OK;
	}
	const auto Position = io_tell(File);
	const auto Length = io_length(File);
	io_close(File);
	*p_out_valid = Position >= 0 && Length >= Position && static_cast<uint64_t>(Length - Position) > Map.m_Size ? 1 : 0;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_revision(const QmSpectator *p_self, uint64_t *p_revision, uint32_t *p_loading)
{
	if(p_self == nullptr || p_revision == nullptr || p_loading == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::shared_ptr<const CQmServerBrowserService::SData> p_data;
	bool Loading = false;
	uint64_t Revision = 0;
	p_self->ServerBrowser.SnapshotState(&p_data, &Loading, &Revision);
	*p_revision = Revision;
	*p_loading = Loading ? 1u : 0u;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_lobby_revision(const QmSpectator *p_self, uint64_t *p_server_revision, uint64_t *p_ping_revision, uint32_t *p_loading)
{
	if(p_self == nullptr || p_server_revision == nullptr || p_ping_revision == nullptr || p_loading == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::shared_ptr<const CQmServerBrowserService::SData> p_data;
	bool Loading = false;
	uint64_t Revision = 0;
	p_self->ServerBrowser.SnapshotState(&p_data, &Loading, &Revision);
	*p_server_revision = Revision;
	*p_ping_revision = p_self->PingCache.Revision();
	*p_loading = Loading ? 1u : 0u;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_set_ping_targets(QmSpectator *p_self, const char *const *p_addresses, uint32_t count)
{
	if(p_self == nullptr || (count > 0 && p_addresses == nullptr) || count > 2048)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::vector<std::string> Targets;
	Targets.reserve(count);
	for(uint32_t i = 0; i < count; i++)
	{
		if(p_addresses[i] != nullptr && p_addresses[i][0] != '\0' && std::strlen(p_addresses[i]) < 256)
		{
			Targets.emplace_back(p_addresses[i]);
		}
	}
	p_self->PingCache.SetPriorityTargets(std::move(Targets));
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_clear_pings(QmSpectator *p_self)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	{
		const std::lock_guard<std::mutex> Lock(p_self->LobbyQueryMutex);
		p_self->FrozenSortPings = {};
		p_self->HasFrozenSortPings = false;
		p_self->ForceResort = true;
	}
	p_self->PingCache.ClearAll();
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_resort(QmSpectator *p_self)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const qm_spectator_api::SPingCacheSnapshot Latest = p_self->PingCache.Snapshot();
	const std::lock_guard<std::mutex> Lock(p_self->LobbyQueryMutex);
	p_self->FrozenSortPings = Latest;
	p_self->HasFrozenSortPings = true;
	p_self->ForceResort = false;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_pings_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::shared_ptr<const CQmServerBrowserService::SData> p_data;
	p_self->ServerBrowser.SnapshotState(&p_data, nullptr, nullptr);
	const std::string Json = p_self->PingCache.BuildPingsJson(p_data);
	return CopyJsonToBuffer(Json, p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_snapshot_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::shared_ptr<const CQmServerBrowserService::SData> p_data;
	bool Loading = false;
	uint64_t Revision = 0;
	p_self->ServerBrowser.SnapshotState(&p_data, &Loading, &Revision);
	const qm_spectator_api::SPingCacheSnapshot PingSnap = p_self->PingCache.Snapshot();
	const auto DifficultySnap = p_self->MapDifficulty.Snapshot();
	const std::string Json = qm_spectator_api::BuildServerSnapshotJson(
		p_data.get(), Loading, Revision, &PingSnap, DifficultySnap.get());
	return CopyJsonToBuffer(Json, p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_ping_measure(const QmSpectator *p_self, const char *const *p_addresses, uint32_t count, uint32_t timeout_ms, QmSpectatorPingResultsSnapshot *p_out)
{
	if(p_self == nullptr || p_addresses == nullptr || count == 0 || count > 256 || p_out == nullptr || !BeginSnapshot(p_out))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_out->capacity < count || p_out->latencies_ms == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(timeout_ms == 0)
	{
		timeout_ms = 1200;
	}
	else if(timeout_ms > 60000)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	for(uint32_t i = 0; i < count; i++)
	{
		p_out->latencies_ms[i] = -1;
	}
	p_out->count = count;

	std::atomic<uint32_t> NextIndex{0};
	const auto Worker = [&]() {
		while(true)
		{
			const uint32_t Index = NextIndex.fetch_add(1, std::memory_order_acq_rel);
			if(Index >= count)
			{
				return;
			}
			const char *pAddress = p_addresses[Index];
			if(pAddress == nullptr || pAddress[0] == '\0' || std::strlen(pAddress) >= 256)
			{
				continue;
			}
			p_out->latencies_ms[Index] = qm_spectator_api::MeasurePingLatency(pAddress, timeout_ms, nullptr);
		}
	};
	const uint32_t Threads = (std::min<uint32_t>)(12, count);
	std::vector<std::thread> Workers;
	Workers.reserve(Threads);
	for(uint32_t t = 0; t < Threads; t++)
	{
		Workers.emplace_back(Worker);
	}
	for(std::thread &Thread : Workers)
	{
		Thread.join();
	}
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_friends_replace(QmSpectator *p_self, const char *p_json)
{
	if(p_self == nullptr || p_json == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::vector<qm_spectator_api::SQmFriendEntry> Entries;
	std::string Error;
	if(!qm_spectator_api::ParseFriendsJson(p_json, &Entries, &Error))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::vector<CQmFriendsService::SFriend> Friends;
	Friends.reserve(Entries.size());
	for(const qm_spectator_api::SQmFriendEntry &Entry : Entries)
	{
		Friends.push_back({Entry.m_Name, Entry.m_Clan, Entry.m_Pinned, 0, Entry.m_Note, Entry.m_Category});
	}
	return p_self->Friends.Replace(Friends);
}

extern "C" QmSpectatorStatus qm_spectator_lobby_query_set_json(QmSpectator *p_self, const char *p_json)
{
	if(p_self == nullptr || p_json == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const std::lock_guard<std::mutex> Lock(p_self->LobbyQueryMutex);
	std::string Error;
	qm_spectator_api::SLobbyQuery Next = p_self->LobbyQuery;
	if(!qm_spectator_api::ParseLobbyQueryJson(p_json, &Next, &Error))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const std::string NextSignature = BuildSortSignature(Next);
	if(NextSignature != p_self->LastSortQuerySignature)
	{
		p_self->ForceResort = true;
	}
	p_self->LobbyQuery = std::move(Next);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_lobby_view_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::shared_ptr<const CQmServerBrowserService::SData> p_data;
	bool Loading = false;
	uint64_t Revision = 0;
	p_self->ServerBrowser.SnapshotState(&p_data, &Loading, &Revision);
	const qm_spectator_api::SPingCacheSnapshot DisplayPings = p_self->PingCache.Snapshot();
	qm_spectator_api::SLobbyQuery Query;
	qm_spectator_api::SPingCacheSnapshot SortPings;
	bool SortStale = false;
	{
		const std::lock_guard<std::mutex> Lock(p_self->LobbyQueryMutex);
		Query = p_self->LobbyQuery;
		const uint64_t DataRevision = p_data != nullptr ? p_data->m_Revision : 0;
		const std::string Signature = BuildSortSignature(Query);
		const bool InitialColdWaveReady =
			p_self->FrozenSortPings.Empty() &&
			Query.m_ServerSort != qm_spectator_api::ELobbyServerSort::Players &&
			(DisplayPings.m_Endpoints.size() + DisplayPings.m_Hosts.size() >= 12);
		const bool ShouldResnapshot =
			p_self->ForceResort ||
			!p_self->HasFrozenSortPings ||
			(DataRevision != 0 && DataRevision != p_self->LastSortDataRevision) ||
			Signature != p_self->LastSortQuerySignature ||
			InitialColdWaveReady;
		if(ShouldResnapshot)
		{
			p_self->FrozenSortPings = DisplayPings;
			p_self->HasFrozenSortPings = true;
			p_self->ForceResort = false;
			p_self->LastSortDataRevision = DataRevision;
			p_self->LastSortQuerySignature = Signature;
		}
		SortPings = p_self->FrozenSortPings;
		SortStale = Query.m_ServerSort != qm_spectator_api::ELobbyServerSort::Players &&
			    p_self->FrozenSortPings.m_Revision != DisplayPings.m_Revision;
	}
	const std::vector<qm_spectator_api::SLobbyFriend> Friends = p_self->Friends.CollectFriends(p_data);
	const auto DifficultySnap = p_self->MapDifficulty.Snapshot();
	const std::string Json = qm_spectator_api::BuildLobbyViewJson(
		p_data.get(), Friends, Loading, Revision, Query, &SortPings, &DisplayPings,
		DisplayPings.m_Revision, SortStale, DifficultySnap.get());
	return CopyJsonToBuffer(Json, p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_player_search_json(const QmSpectator *p_self, const char *p_query, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_query == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const std::shared_ptr<const CQmServerBrowserService::SData> p_data = p_self->ServerBrowser.Data();
	return CopyJsonToBuffer(qm_spectator_api::BuildPlayerSearchJson(p_data.get(), p_query, 40), p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_spectate_session_snapshot(const QmSpectator *p_self, QmSpectatorSpectateSessionSnapshot *p_out)
{
	if(p_self == nullptr || p_out == nullptr || !BeginSnapshot(p_out))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const std::lock_guard<std::mutex> Lock(p_self->Mutex);
	p_out->revision = p_self->SpectateRevision;
	p_out->state = p_self->SpectateState;
	p_out->flags = p_self->SpectateFlags;
	CopyString(p_out->server_address, p_self->SpectateServerAddress);
	CopyString(p_out->follow_name, p_self->SpectateFollowName);
	CopyString(p_out->follow_clan, p_self->SpectateFollowClan);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_spectate_session_start(QmSpectator *p_self, const char *p_server_address, const char *p_follow_name, const char *p_follow_clan)
{
	if(p_self == nullptr || !StringFits(p_server_address, 256) || !OptionalStringFits(p_follow_name, 128) || !OptionalStringFits(p_follow_clan, 64))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	std::string ServerAddress;
	if(!qm_spectator_api::NormalizeServerAddress(p_server_address, &ServerAddress))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const std::string FollowName = p_follow_name != nullptr ? p_follow_name : "";
	const std::string FollowClan = p_follow_clan != nullptr ? p_follow_clan : "";

	const std::lock_guard<std::mutex> Lock(p_self->Mutex);
	p_self->SpectateState = QM_SPECTATOR_SPECTATE_SESSION_STATE_CONNECTING;
	p_self->SpectateFlags = 0;
	if(!FollowName.empty() || !FollowClan.empty())
	{
		p_self->SpectateFlags |= QM_SPECTATOR_SPECTATE_SESSION_FLAG_FOLLOW;
	}
	if(!FollowClan.empty())
	{
		p_self->SpectateFlags |= QM_SPECTATOR_SPECTATE_SESSION_FLAG_FOLLOW_CLAN;
	}
	p_self->SpectateServerAddress = ServerAddress;
	p_self->SpectateFollowName = FollowName;
	p_self->SpectateFollowClan = FollowClan;
	p_self->SpectateRevision++;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_settings_snapshot(const QmSpectator *p_self, QmSpectatorSettingsSnapshot *p_out)
{
	if(p_self == nullptr || p_out == nullptr || !BeginSnapshot(p_out))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const std::lock_guard<std::mutex> Lock(p_self->Mutex);
	p_out->revision = p_self->Revision;
	p_out->frame_rate = p_self->FrameRate;
	p_out->auto_spectate = p_self->AutoSpectate ? 1 : 0;
	p_out->hide_hud = p_self->HideHud ? 1 : 0;
	p_out->show_center_crosshair = p_self->ShowCenterCrosshair ? 1 : 0;
	p_out->show_hud_score = p_self->ShowHudScore ? 1 : 0;
	p_out->vsync = p_self->Vsync ? 1 : 0;
	p_out->skin_source = p_self->SkinSource;
	p_out->show_fps = p_self->ShowFps ? 1 : 0;
	p_out->nameplates = p_self->Nameplates ? 1 : 0;
	p_out->nameplates_clan = p_self->NameplatesClan ? 1 : 0;
	p_out->show_guide = p_self->ShowGuide ? 1 : 0;
	p_out->show_others = p_self->ShowOthers;
	p_out->show_others_alpha = p_self->ShowOthersAlpha;
	p_out->show_chat = p_self->ShowChat ? 1 : 0;
	p_out->show_killfeed = p_self->ShowKillfeed ? 1 : 0;
	p_out->high_detail = p_self->HighDetail ? 1 : 0;
	p_out->show_motd = p_self->ShowMotd ? 1 : 0;
	p_out->auto_demo_record = p_self->AutoDemoRecord ? 1 : 0;
	p_out->auto_demo_max = p_self->AutoDemoMax;
	p_out->snd_volume = p_self->SndVolume;
	p_out->snd_volume_ambient = p_self->SndVolumeAmbient;
	p_out->snd_volume_effect = p_self->SndVolumeEffect;
	p_out->snd_volume_ui = p_self->SndVolumeUi;
	CopyString(p_out->player_name, p_self->PlayerName);
	CopyString(p_out->player_clan, p_self->PlayerClan);
	CopyString(p_out->skin_url, p_self->SkinUrl);
	CopyString(p_out->language_file, p_self->LanguageFile);
	CopyString(p_out->backend, p_self->Backend);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_settings_apply(QmSpectator *p_self, const QmSpectatorSettingsSnapshot *p_settings)
{
	if(p_self == nullptr || p_settings == nullptr || p_settings->struct_size < sizeof(QmSpectatorSettingsSnapshot))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const auto InRange = [](int32_t Value, int32_t Min, int32_t Max) { return Value >= Min && Value <= Max; };
	const bool FieldsValid = InRange(p_settings->frame_rate, 0, 1000) &&
				 InRange(p_settings->skin_source, 0, 4) &&
				 InRange(p_settings->show_others, 0, 2) &&
				 InRange(p_settings->show_others_alpha, 0, 100) &&
				 InRange(p_settings->auto_demo_max, 0, 1000) &&
				 InRange(p_settings->snd_volume, 0, 100) &&
				 InRange(p_settings->snd_volume_ambient, 0, 100) &&
				 InRange(p_settings->snd_volume_effect, 0, 100) &&
				 InRange(p_settings->snd_volume_ui, 0, 100);
	if(!FieldsValid)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const bool StringsValid =
		qm_spectator_api::BoundedLength(p_settings->player_name, sizeof(p_settings->player_name)) < sizeof(p_settings->player_name) &&
		qm_spectator_api::BoundedLength(p_settings->player_clan, sizeof(p_settings->player_clan)) < sizeof(p_settings->player_clan) &&
		qm_spectator_api::BoundedLength(p_settings->skin_url, sizeof(p_settings->skin_url)) < sizeof(p_settings->skin_url) &&
		qm_spectator_api::BoundedLength(p_settings->language_file, sizeof(p_settings->language_file)) < sizeof(p_settings->language_file) &&
		qm_spectator_api::BoundedLength(p_settings->backend, sizeof(p_settings->backend)) < sizeof(p_settings->backend);
	if(!StringsValid)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const std::string PlayerName(p_settings->player_name);
	const std::string PlayerClan(p_settings->player_clan);
	const std::string SkinUrl(p_settings->skin_url);
	const std::string LanguageFile(p_settings->language_file);
	const std::string Backend(p_settings->backend);
	const std::lock_guard<std::mutex> Lock(p_self->Mutex);
	p_self->FrameRate = p_settings->frame_rate;
	p_self->AutoSpectate = p_settings->auto_spectate != 0;
	p_self->HideHud = p_settings->hide_hud != 0;
	p_self->ShowCenterCrosshair = p_settings->show_center_crosshair != 0;
	p_self->ShowHudScore = p_settings->show_hud_score != 0;
	p_self->Vsync = p_settings->vsync != 0;
	p_self->SkinSource = p_settings->skin_source;
	p_self->ShowFps = p_settings->show_fps != 0;
	p_self->Nameplates = p_settings->nameplates != 0;
	p_self->NameplatesClan = p_settings->nameplates_clan != 0;
	p_self->ShowGuide = p_settings->show_guide != 0;
	p_self->ShowOthers = p_settings->show_others;
	p_self->ShowOthersAlpha = p_settings->show_others_alpha;
	p_self->ShowChat = p_settings->show_chat != 0;
	p_self->ShowKillfeed = p_settings->show_killfeed != 0;
	p_self->HighDetail = p_settings->high_detail != 0;
	p_self->ShowMotd = p_settings->show_motd != 0;
	p_self->AutoDemoRecord = p_settings->auto_demo_record != 0;
	p_self->AutoDemoMax = p_settings->auto_demo_max;
	p_self->SndVolume = p_settings->snd_volume;
	p_self->SndVolumeAmbient = p_settings->snd_volume_ambient;
	p_self->SndVolumeEffect = p_settings->snd_volume_effect;
	p_self->SndVolumeUi = p_settings->snd_volume_ui;
	p_self->PlayerName = PlayerName;
	p_self->PlayerClan = PlayerClan;
	p_self->SkinUrl = SkinUrl;
	p_self->LanguageFile = LanguageFile;
	p_self->Backend = Backend;
	p_self->Revision++;
	return QM_SPECTATOR_STATUS_OK;
}

static std::string SanitizeRconReason(const char *pReason, const char *pDefault)
{
	std::string Out;
	const char *pSource = pReason != nullptr ? pReason : "";
	const size_t Length = std::strlen(pSource);
	for(size_t i = 0; i < Length && Out.size() < 120;)
	{
		const unsigned char Ch = static_cast<unsigned char>(pSource[i]);
		if(Ch < 0x80)
		{
			if(Ch < 0x20 || Ch == 0x7f)
			{
				if(!Out.empty() && Out.back() != ' ')
					Out.push_back(' ');
			}
			else if(Ch != ' ' || (!Out.empty() && Out.back() != ' '))
			{
				Out.push_back(static_cast<char>(Ch));
			}
			i++;
			continue;
		}
		size_t SequenceLength = 0;
		uint32_t CodePoint = 0;
		if((Ch & 0xe0) == 0xc0)
		{
			SequenceLength = 2;
			CodePoint = Ch & 0x1f;
		}
		else if((Ch & 0xf0) == 0xe0)
		{
			SequenceLength = 3;
			CodePoint = Ch & 0x0f;
		}
		else if((Ch & 0xf8) == 0xf0)
		{
			SequenceLength = 4;
			CodePoint = Ch & 0x07;
		}
		else
		{
			i++;
			continue;
		}
		if(i + SequenceLength > Length)
		{
			break;
		}
		bool Valid = true;
		for(size_t j = 1; j < SequenceLength; j++)
		{
			const unsigned char Continuation = static_cast<unsigned char>(pSource[i + j]);
			if((Continuation & 0xc0) != 0x80)
			{
				Valid = false;
				break;
			}
			CodePoint = (CodePoint << 6) | (Continuation & 0x3f);
		}
		if(!Valid)
		{
			i++;
			continue;
		}
		if(CodePoint >= 0x80 && CodePoint <= 0x9f)
		{
			if(!Out.empty() && Out.back() != ' ')
				Out.push_back(' ');
		}
		else
		{
			if(Out.size() + SequenceLength > 120)
				break;
			Out.append(pSource + i, SequenceLength);
		}
		i += SequenceLength;
	}
	while(!Out.empty() && Out.back() == ' ')
		Out.pop_back();
	if(Out.empty())
		Out = pDefault != nullptr ? pDefault : "";
	return Out;
}

static std::string EncodeRconReason(const std::string &Reason)
{
	std::string Encoded = "\"";
	for(const char Ch : Reason)
	{
		if(Ch == '\\' || Ch == '"')
			Encoded.push_back('\\');
		Encoded.push_back(Ch);
	}
	Encoded.push_back('"');
	return Encoded;
}

static bool BuildRconPlayerCommand(int32_t PlayerId, uint32_t Action, uint32_t Duration, const char *pReason, std::string *pOut)
{
	if(PlayerId < 0 || pOut == nullptr)
		return false;
	const std::string Id = std::to_string(PlayerId);
	switch(Action)
	{
	case QM_SPECTATOR_RCON_ACTION_KICK:
		*pOut = "kick " + Id + " " + EncodeRconReason(SanitizeRconReason(pReason, "管理员移出"));
		return true;
	case QM_SPECTATOR_RCON_ACTION_BAN:
		if(Duration > 525600)
			return false;
		*pOut = "ban " + Id + " " + std::to_string(Duration) + " " + EncodeRconReason(SanitizeRconReason(pReason, "违反服务器规则"));
		return true;
	case QM_SPECTATOR_RCON_ACTION_MUTE:
		if(Duration < 1 || Duration > 86400)
			return false;
		*pOut = "muteid " + Id + " " + std::to_string(Duration) + " " + EncodeRconReason(SanitizeRconReason(pReason, "违反服务器规则"));
		return true;
	case QM_SPECTATOR_RCON_ACTION_UNMUTE:
		*pOut = "unmuteid " + Id;
		return true;
	case QM_SPECTATOR_RCON_ACTION_MOVE_SPECTATORS:
		*pOut = "set_team " + Id + " -1";
		return true;
	default:
		return false;
	}
}

extern "C" QmSpectatorStatus qm_spectator_rcon_normalize_address(const char *p_input, char *p_out, uint32_t capacity)
{
	if(p_out == nullptr || capacity == 0)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_out[0] = '\0';
	if(p_input == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::string Normalized;
	if(!qm_spectator_api::NormalizeRconAddress(p_input, &Normalized) || Normalized.size() >= capacity)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::memcpy(p_out, Normalized.c_str(), Normalized.size() + 1);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_admin_snapshot(const QmSpectator *p_self, QmSpectatorRconSessionSnapshot *p_session, QmSpectatorRconPlayersSnapshot *p_players)
{
	if(p_self == nullptr || (p_session == nullptr && p_players == nullptr))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_session != nullptr && !BeginSnapshot(p_session))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_players != nullptr && (!BeginSnapshot(p_players) || (p_players->capacity != 0 && p_players->players == nullptr)))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const CQmRconSession::SAdminView View = p_self->Rcon.AdminView();
	if(p_session != nullptr)
	{
		p_session->revision = View.m_Snapshot.m_Revision;
		p_session->state = static_cast<uint32_t>(View.m_Snapshot.m_State);
		p_session->connected = View.m_Snapshot.m_Connected ? 1 : 0;
		CopyString(p_session->server_address, View.m_Snapshot.m_ServerAddress);
		CopyString(p_session->last_error, View.m_Snapshot.m_LastError);
	}
	if(p_players != nullptr)
	{
		p_players->revision = View.m_Snapshot.m_Revision;
		p_players->player_count = static_cast<uint32_t>(View.m_Players.size());
		p_players->complete = View.m_PlayersComplete ? 1 : 0;
		p_players->reserved = 0;
		const uint32_t CopyCount = (std::min)(p_players->capacity, p_players->player_count);
		for(uint32_t i = 0; i < CopyCount; i++)
		{
			QmSpectatorRconPlayer &Out = p_players->players[i];
			std::memset(&Out, 0, sizeof(Out));
			Out.id = View.m_Players[i].m_Id;
			Out.flags = View.m_Players[i].m_Flags;
			CopyString(Out.name, View.m_Players[i].m_Name);
			CopyString(Out.address, View.m_Players[i].m_Address);
			CopyString(Out.client, View.m_Players[i].m_Client);
		}
	}
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_connect(QmSpectator *p_self, const char *p_address, uint32_t timeout_ms, const char *p_username, const char *p_password)
{
	if(p_self == nullptr || p_address == nullptr || p_address[0] == '\0')
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(std::strlen(p_address) >= 256)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const char *pUsername = p_username != nullptr ? p_username : "";
	const char *pPassword = p_password != nullptr ? p_password : "";
	if(pPassword[0] == '\0' || std::strlen(pUsername) >= 256 || std::strlen(pPassword) >= 256)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(timeout_ms == 0)
	{
		timeout_ms = 5000;
	}
	else if(timeout_ms > 60000)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::string ServerAddress;
	if(!qm_spectator_api::NormalizeRconAddress(p_address, &ServerAddress))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_self->Rcon.Connect(ServerAddress, timeout_ms, pUsername, pPassword);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_execute(QmSpectator *p_self, const char *p_command)
{
	if(p_self == nullptr || p_command == nullptr || p_command[0] == '\0')
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(std::strlen(p_command) > 1024)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Rcon.Execute(p_command, false) ? QM_SPECTATOR_STATUS_OK : QM_SPECTATOR_STATUS_BUSY;
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_player_action(QmSpectator *p_self, int32_t player_id, const char *p_expected_name, uint32_t action, uint32_t duration, const char *p_reason)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::string Command;
	if(!BuildRconPlayerCommand(player_id, action, duration, p_reason, &Command))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const std::string ExpectedName = p_expected_name != nullptr ? p_expected_name : "";
	if(ExpectedName.size() >= 256)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	switch(p_self->Rcon.ExecutePlayerCommand(player_id, ExpectedName, Command))
	{
	case CQmRconSession::EExecuteResult::Ok:
		return QM_SPECTATOR_STATUS_OK;
	case CQmRconSession::EExecuteResult::PlayerUnavailable:
		return QM_SPECTATOR_STATUS_NOT_FOUND;
	case CQmRconSession::EExecuteResult::Busy:
	default:
		return QM_SPECTATOR_STATUS_BUSY;
	}
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_disconnect(QmSpectator *p_self)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_self->Rcon.Disconnect();
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_poll_log(QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length, uint32_t *p_dropped)
{
	if(p_self == nullptr || p_length == nullptr || (capacity != 0 && p_out == nullptr))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	*p_length = 0;
	if(p_dropped != nullptr)
	{
		*p_dropped = 0;
	}
	const size_t Written = p_self->Rcon.PollLog(p_out, capacity, p_dropped);
	*p_length = static_cast<uint32_t>(Written);
	return QM_SPECTATOR_STATUS_OK;
}
