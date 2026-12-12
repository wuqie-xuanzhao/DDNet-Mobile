#include "spectator_api.h"

#include "friends_service.h"
#include "lobby_view.h"
#include "rcon_session.h"
#include "server_browser_service.h"
#include "snapshot_json.h"
#include "spectator_util.h"

#include <base/net.h>

#include <engine/shared/masterserver.h>
#include <engine/shared/network.h>
#include <engine/shared/packer.h>

#include <algorithm>
#include <atomic>
#include <charconv>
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
	mutable std::mutex Mutex;
	int32_t FrameRate = 0;
	bool AutoSpectate = true;
	bool HideHud = false;
	bool Vsync = false;
	uint64_t Revision = 1;
	CQmRconSession Rcon;
	CQmServerBrowserService ServerBrowser;
	CQmFriendsService Friends;
	mutable std::mutex LobbyQueryMutex;
	qm_spectator_api::SLobbyQuery LobbyQuery;

	uint32_t SpectateState = QM_SPECTATOR_SPECTATE_SESSION_STATE_IDLE;
	uint32_t SpectateFlags = 0;
	uint64_t SpectateRevision = 1;
	std::string SpectateServerAddress;
	std::string SpectateFollowName;
	std::string SpectateFollowClan;

	mutable std::shared_ptr<const CQmServerBrowserService::SData> PublishedServerData;
};

struct QmSpectatorPingRequest
{
	std::atomic<QmSpectatorPingState> State{QM_SPECTATOR_PING_STATE_PENDING};
	std::atomic<int32_t> LatencyMs{-1};
	std::atomic<bool> Cancel{false};
	uint32_t TimeoutMs = 1200;
	std::string Address;
	std::thread Thread;
};

static std::once_flag s_NetInitOnce;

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

static bool CommandIsValid(const QmSpectatorCommand *p_command)
{
	return p_command != nullptr && p_command->struct_size >= sizeof(QmSpectatorCommand);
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

static bool AddressIsNumericIpv6(const std::string &Address)
{
	return Address.find(':') != std::string::npos &&
	       Address.find('[') == std::string::npos &&
	       Address.find(']') == std::string::npos;
}

static bool ResolveAddress(const std::string &Address, NETADDR *p_address)
{
	if(Address.empty() || p_address == nullptr)
	{
		return false;
	}

	if(net_addr_from_str(p_address, Address.c_str()) == 0)
	{
		if(p_address->port == 0)
		{
			p_address->port = 8303;
		}
		return true;
	}

	if(AddressIsNumericIpv6(Address))
	{
		const std::string Bracketed = "[" + Address + "]";
		if(net_addr_from_str(p_address, Bracketed.c_str()) == 0)
		{
			if(p_address->port == 0)
			{
				p_address->port = 8303;
			}
			return true;
		}
	}

	if(net_host_lookup(Address.c_str(), p_address, NETTYPE_IPV4 | NETTYPE_IPV6) == 0)
	{
		if(p_address->port == 0)
		{
			p_address->port = 8303;
		}
		return true;
	}

	return false;
}

class CUdpSocket
{
public:
	explicit CUdpSocket(NETSOCKET Socket) :
		m_Socket(Socket)
	{
	}

	~CUdpSocket()
	{
		if(m_Socket != nullptr)
		{
			net_udp_close(m_Socket);
		}
	}

	CUdpSocket(const CUdpSocket &) = delete;
	CUdpSocket &operator=(const CUdpSocket &) = delete;

	NETSOCKET Get() const
	{
		return m_Socket;
	}

private:
	NETSOCKET m_Socket;
};

static bool ParsePingResponse(const unsigned char *p_data, int length, unsigned char token)
{
	constexpr int HEADER_SIZE = 6 + SERVERBROWSE_SIZE;
	if(p_data == nullptr || length <= HEADER_SIZE)
	{
		return false;
	}
	if(std::memcmp(p_data + 6, SERVERBROWSE_INFO, SERVERBROWSE_SIZE) != 0)
	{
		return false;
	}

	const char *p_begin = reinterpret_cast<const char *>(p_data + HEADER_SIZE);
	const char *p_end = p_begin + (length - HEADER_SIZE);
	int received_token = -1;
	const auto parsed = std::from_chars(p_begin, p_end, received_token);
	if(parsed.ec != std::errc{} || received_token != token)
	{
		return false;
	}
	if(parsed.ptr != p_end && *parsed.ptr != '\0')
	{
		return false;
	}

	return true;
}

static void RunSixupPing(QmSpectatorPingRequest *pRequest, NETADDR Address, NETADDR BindAddress)
{
	using namespace std::chrono;
	CNetClient Client;
	if(!Client.Open(BindAddress))
	{
		pRequest->State.store(QM_SPECTATOR_PING_STATE_FAILED, std::memory_order_release);
		return;
	}
	const auto Start = steady_clock::now();
	const auto Deadline = Start + milliseconds(pRequest->TimeoutMs);
	const int Token = Start.time_since_epoch().count() & 0xffffff;
	Address.type |= NETTYPE_TW7;
	CPacker Packer;
	Packer.Reset();
	Packer.AddRaw(SERVERBROWSE_GETINFO, SERVERBROWSE_SIZE);
	Packer.AddInt(Token);
	CNetChunk Request{};
	Request.m_ClientId = -1;
	Request.m_Address = Address;
	Request.m_Flags = NETSENDFLAG_CONNLESS;
	Request.m_DataSize = Packer.Size();
	Request.m_pData = Packer.Data();
	Client.Send(&Request);
	while(!pRequest->Cancel.load(std::memory_order_acquire) && steady_clock::now() < Deadline)
	{
		if(net_socket_read_wait(Client.m_Socket, milliseconds(5)) <= 0)
			continue;
		CNetChunk Reply;
		SECURITY_TOKEN ResponseToken;
		while(Client.Recv(&Reply, &ResponseToken, true) && steady_clock::now() < Deadline)
		{
			if(net_addr_comp(&Reply.m_Address, &Address) != 0 || Reply.m_DataSize <= SERVERBROWSE_SIZE ||
				std::memcmp(Reply.m_pData, SERVERBROWSE_INFO, SERVERBROWSE_SIZE) != 0)
				continue;
			CUnpacker Unpacker;
			Unpacker.Reset(static_cast<const unsigned char *>(Reply.m_pData) + SERVERBROWSE_SIZE, Reply.m_DataSize - SERVERBROWSE_SIZE);
			if(Unpacker.GetInt() != Token || Unpacker.Error())
				continue;
			pRequest->LatencyMs.store(duration_cast<milliseconds>(steady_clock::now() - Start).count(), std::memory_order_release);
			pRequest->State.store(QM_SPECTATOR_PING_STATE_READY, std::memory_order_release);
			Client.Close();
			return;
		}
	}
	Client.Close();
	pRequest->State.store(pRequest->Cancel.load(std::memory_order_acquire) ? QM_SPECTATOR_PING_STATE_CANCELLED : QM_SPECTATOR_PING_STATE_TIMEOUT, std::memory_order_release);
}

static void RunPing(QmSpectatorPingRequest *p_request)
{
	if(p_request == nullptr)
	{
		return;
	}
	if(p_request->Cancel.load(std::memory_order_acquire))
	{
		p_request->State.store(QM_SPECTATOR_PING_STATE_CANCELLED, std::memory_order_release);
		return;
	}

	std::call_once(s_NetInitOnce, []() { net_init(); });

	const bool Sixup = qm_spectator_api::HasPrefix(p_request->Address, "tw-0.7+udp://");
	std::string Endpoint = p_request->Address;
	const size_t Scheme = Endpoint.find("://");
	if(Scheme != std::string::npos)
		Endpoint.erase(0, Scheme + 3);
	NETADDR Address;
	if(!ResolveAddress(Endpoint, &Address))
	{
		p_request->State.store(QM_SPECTATOR_PING_STATE_FAILED, std::memory_order_release);
		return;
	}

	NETADDR BindAddress = NETADDR_ZEROED;
	BindAddress.type = (Address.type & NETTYPE_IPV6) != 0 ? NETTYPE_IPV6 : NETTYPE_IPV4;
	if(Sixup)
	{
		RunSixupPing(p_request, Address, BindAddress);
		return;
	}
	NETSOCKET Socket = net_udp_create(BindAddress);
	if(Socket == nullptr)
	{
		p_request->State.store(QM_SPECTATOR_PING_STATE_FAILED, std::memory_order_release);
		return;
	}
	CUdpSocket SocketGuard(Socket);

	using namespace std::chrono;
	const auto start = steady_clock::now();
	const auto token = static_cast<unsigned char>(start.time_since_epoch().count());
	constexpr int HEADER_SIZE = 6 + SERVERBROWSE_SIZE;

	unsigned char a_request[HEADER_SIZE + 1];
	std::memset(a_request, 0xff, 6);
	std::memcpy(a_request + 6, SERVERBROWSE_GETINFO, SERVERBROWSE_SIZE);
	a_request[HEADER_SIZE] = token;

	if(net_udp_send(Socket, &Address, a_request, sizeof(a_request)) != static_cast<int>(sizeof(a_request)))
	{
		p_request->State.store(QM_SPECTATOR_PING_STATE_FAILED, std::memory_order_release);
		return;
	}

	const auto timeout = milliseconds(p_request->TimeoutMs);
	const auto deadline = start + timeout;
	while(!p_request->Cancel.load(std::memory_order_acquire))
	{
		const auto now = steady_clock::now();
		if(now >= deadline)
		{
			break;
		}

		const auto remaining = duration_cast<nanoseconds>(deadline - now);
		const auto wait = (std::min)(remaining, duration_cast<nanoseconds>(milliseconds(10)));
		if(net_socket_read_wait(Socket, wait) <= 0)
		{
			continue;
		}

		while(true)
		{
			NETADDR From;
			unsigned char *p_data = nullptr;
			const int length = net_udp_recv(Socket, &From, &p_data);
			if(length <= 0)
			{
				break;
			}

			if(net_addr_comp(&From, &Address) == 0 && ParsePingResponse(p_data, length, token))
			{
				p_request->LatencyMs.store(static_cast<int32_t>(duration_cast<milliseconds>(steady_clock::now() - start).count()), std::memory_order_release);
				p_request->State.store(QM_SPECTATOR_PING_STATE_READY, std::memory_order_release);
				return;
			}
		}
	}

	if(p_request->Cancel.load(std::memory_order_acquire))
	{
		p_request->State.store(QM_SPECTATOR_PING_STATE_CANCELLED, std::memory_order_release);
	}
	else
	{
		p_request->State.store(QM_SPECTATOR_PING_STATE_TIMEOUT, std::memory_order_release);
	}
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
	*pp_out = new(std::nothrow) QmSpectator();
	return *pp_out != nullptr ? QM_SPECTATOR_STATUS_OK : QM_SPECTATOR_STATUS_INTERNAL_ERROR;
}

extern "C" void qm_spectator_destroy(QmSpectator *p_self)
{
	delete p_self;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_snapshot(const QmSpectator *p_self, QmSpectatorServerBrowserSnapshot *p_out)
{
	if(p_self == nullptr || p_out == nullptr || !BeginSnapshot(p_out))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	std::shared_ptr<const CQmServerBrowserService::SData> p_data;
	bool Loading = false;
	uint64_t Revision = 0;
	p_self->ServerBrowser.SnapshotState(&p_data, &Loading, &Revision);

	{
		const std::lock_guard<std::mutex> Lock(p_self->Mutex);
		p_self->PublishedServerData = p_data;
	}

	p_out->revision = Revision;
	p_out->server_count = p_data != nullptr ? static_cast<uint32_t>(p_data->m_PublicServers.size()) : 0;
	p_out->loading = Loading ? 1u : 0u;
	p_out->servers = p_data != nullptr && !p_data->m_PublicServers.empty() ? p_data->m_PublicServers.data() : nullptr;
	p_out->communities = p_data != nullptr && !p_data->m_PublicCommunities.empty() ? p_data->m_PublicCommunities.data() : nullptr;
	p_out->community_count = p_data != nullptr ? static_cast<uint32_t>(p_data->m_PublicCommunities.size()) : 0;
	p_out->reserved = 0;
	return QM_SPECTATOR_STATUS_OK;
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
	const std::string Json = qm_spectator_api::BuildServerSnapshotJson(p_data.get(), Loading, Revision);
	return CopyJsonToBuffer(Json, p_out, capacity, p_length);
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_command(QmSpectator *p_self, const QmSpectatorCommand *p_command)
{
	if(p_self == nullptr || !CommandIsValid(p_command))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_command->group != QM_SPECTATOR_COMMAND_GROUP_SERVER_BROWSER)
	{
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}

	switch(p_command->command)
	{
	case QM_SPECTATOR_SERVER_BROWSER_COMMAND_REFRESH:
		p_self->ServerBrowser.Refresh();
		return QM_SPECTATOR_STATUS_OK;
	default:
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_ping_start(QmSpectator *p_self, const char *p_address, uint32_t timeout_ms, QmSpectatorPingRequest **pp_out)
{
	if(p_self == nullptr || p_address == nullptr || p_address[0] == '\0' || pp_out == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(timeout_ms == 0 || timeout_ms > 60000)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	*pp_out = nullptr;

	QmSpectatorPingRequest *p_request = new(std::nothrow) QmSpectatorPingRequest();
	if(p_request == nullptr)
	{
		return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
	}
	p_request->Address = p_address;
	p_request->TimeoutMs = timeout_ms;
	p_request->Thread = std::thread(RunPing, p_request);

	*pp_out = p_request;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_ping_poll(const QmSpectatorPingRequest *p_request, QmSpectatorPingSnapshot *p_out)
{
	if(p_request == nullptr || p_out == nullptr || !BeginSnapshot(p_out))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	p_out->state = p_request->State.load(std::memory_order_acquire);
	p_out->latency_ms = p_out->state == QM_SPECTATOR_PING_STATE_READY ?
				    p_request->LatencyMs.load(std::memory_order_acquire) :
				    -1;
	std::memset(p_out->address, 0, sizeof(p_out->address));
	const size_t length = (std::min)(p_request->Address.size(), sizeof(p_out->address) - 1);
	std::memcpy(p_out->address, p_request->Address.data(), length);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_server_browser_ping_cancel(QmSpectatorPingRequest *p_request)
{
	if(p_request == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_request->Cancel.store(true, std::memory_order_release);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" void qm_spectator_server_browser_ping_destroy(QmSpectatorPingRequest *p_request)
{
	if(p_request == nullptr)
	{
		return;
	}
	p_request->Cancel.store(true, std::memory_order_release);
	if(p_request->Thread.joinable())
	{
		p_request->Thread.join();
	}
	delete p_request;
}

extern "C" QmSpectatorStatus qm_spectator_friends_snapshot(const QmSpectator *p_self, QmSpectatorFriendsSnapshot *p_out)
{
	if(p_self == nullptr || p_out == nullptr || !BeginSnapshot(p_out))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	std::shared_ptr<const CQmServerBrowserService::SData> p_data;
	bool Loading = false;
	p_self->ServerBrowser.SnapshotState(&p_data, &Loading, nullptr);
	return p_self->Friends.Snapshot(p_data, Loading, p_out);
}

extern "C" QmSpectatorStatus qm_spectator_friends_snapshot_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length)
{
	if(p_self == nullptr || p_length == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::shared_ptr<const CQmServerBrowserService::SData> p_data;
	bool Loading = false;
	p_self->ServerBrowser.SnapshotState(&p_data, &Loading, nullptr);

	QmSpectatorFriendsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	const QmSpectatorStatus Status = p_self->Friends.Snapshot(p_data, Loading, &Snapshot);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return Status;
	}
	const std::string Json = qm_spectator_api::BuildFriendsSnapshotJson(Snapshot.friends, Snapshot.friend_count, Loading, Snapshot.revision);
	return CopyJsonToBuffer(Json, p_out, capacity, p_length);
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

extern "C" QmSpectatorStatus qm_spectator_friends_command(QmSpectator *p_self, const QmSpectatorCommand *p_command)
{
	if(p_self == nullptr || !CommandIsValid(p_command))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_command->group != QM_SPECTATOR_COMMAND_GROUP_FRIENDS)
	{
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}

	switch(p_command->command)
	{
	case QM_SPECTATOR_FRIENDS_COMMAND_REFRESH:
		p_self->Friends.Refresh();
		p_self->ServerBrowser.Refresh();
		return QM_SPECTATOR_STATUS_OK;
	case QM_SPECTATOR_FRIENDS_COMMAND_ADD:
	{
		if(!StringFits(p_command->utf8_value, 128))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const bool Pinned = (p_command->flags & QM_SPECTATOR_FRIEND_FLAG_PINNED) != 0 || p_command->int_value != 0;
		return p_self->Friends.Add(p_command->utf8_value, "", Pinned);
	}
	case QM_SPECTATOR_FRIENDS_COMMAND_REMOVE:
		if(!StringFits(p_command->utf8_value, 128))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		return p_self->Friends.Remove(p_command->utf8_value, "");
	case QM_SPECTATOR_FRIENDS_COMMAND_SET_PINNED:
	{
		if(!StringFits(p_command->utf8_value, 128))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const bool Pinned = (p_command->flags & QM_SPECTATOR_FRIEND_FLAG_PINNED) != 0 || p_command->int_value != 0;
		return p_self->Friends.SetPinned(p_command->utf8_value, "", Pinned);
	}
	default:
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}
}

extern "C" QmSpectatorStatus qm_spectator_lobby_query_set_json(QmSpectator *p_self, const char *p_json)
{
	if(p_self == nullptr || p_json == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const std::lock_guard<std::mutex> Lock(p_self->LobbyQueryMutex);
	std::string Error;
	return qm_spectator_api::ParseLobbyQueryJson(p_json, &p_self->LobbyQuery, &Error) ? QM_SPECTATOR_STATUS_OK : QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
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
	qm_spectator_api::SLobbyQuery Query;
	{
		const std::lock_guard<std::mutex> Lock(p_self->LobbyQueryMutex);
		Query = p_self->LobbyQuery;
	}
	const std::vector<qm_spectator_api::SLobbyFriend> Friends = p_self->Friends.CollectFriends(p_data);
	const std::string Json = qm_spectator_api::BuildLobbyViewJson(p_data.get(), Friends, Loading, Revision, Query);
	return CopyJsonToBuffer(Json, p_out, capacity, p_length);
}
extern "C" QmSpectatorStatus qm_spectator_friends_add(QmSpectator *p_self, const char *p_name, const char *p_clan, uint32_t pinned)
{
	if(p_self == nullptr || !OptionalStringFits(p_name, 128) || !OptionalStringFits(p_clan, 64))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Friends.Add(p_name != nullptr ? p_name : "", p_clan != nullptr ? p_clan : "", pinned != 0);
}

extern "C" QmSpectatorStatus qm_spectator_friends_remove(QmSpectator *p_self, const char *p_name, const char *p_clan)
{
	if(p_self == nullptr || !OptionalStringFits(p_name, 128) || !OptionalStringFits(p_clan, 64))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Friends.Remove(p_name != nullptr ? p_name : "", p_clan != nullptr ? p_clan : "");
}

extern "C" QmSpectatorStatus qm_spectator_friends_set_pinned(QmSpectator *p_self, const char *p_name, const char *p_clan, uint32_t pinned)
{
	if(p_self == nullptr || !OptionalStringFits(p_name, 128) || !OptionalStringFits(p_clan, 64))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Friends.SetPinned(p_name != nullptr ? p_name : "", p_clan != nullptr ? p_clan : "", pinned != 0);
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

extern "C" QmSpectatorStatus qm_spectator_spectate_session_command(QmSpectator *p_self, const QmSpectatorCommand *p_command)
{
	if(p_self == nullptr || !CommandIsValid(p_command))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_command->group != QM_SPECTATOR_COMMAND_GROUP_SPECTATE_SESSION)
	{
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}

	switch(p_command->command)
	{
	case QM_SPECTATOR_SPECTATE_SESSION_COMMAND_START:
		return qm_spectator_spectate_session_start(p_self, p_command->utf8_value, nullptr, nullptr);
	case QM_SPECTATOR_SPECTATE_SESSION_COMMAND_STOP:
		return qm_spectator_spectate_session_stop(p_self);
	default:
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}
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

extern "C" QmSpectatorStatus qm_spectator_spectate_session_stop(QmSpectator *p_self)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const std::lock_guard<std::mutex> Lock(p_self->Mutex);
	const bool Changed = p_self->SpectateState != QM_SPECTATOR_SPECTATE_SESSION_STATE_IDLE ||
			     p_self->SpectateFlags != 0 ||
			     !p_self->SpectateServerAddress.empty() ||
			     !p_self->SpectateFollowName.empty() ||
			     !p_self->SpectateFollowClan.empty();
	p_self->SpectateState = QM_SPECTATOR_SPECTATE_SESSION_STATE_IDLE;
	p_self->SpectateFlags = 0;
	p_self->SpectateServerAddress.clear();
	p_self->SpectateFollowName.clear();
	p_self->SpectateFollowClan.clear();
	if(Changed)
	{
		p_self->SpectateRevision++;
	}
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
	p_out->vsync = p_self->Vsync ? 1 : 0;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_settings_command(QmSpectator *p_self, const QmSpectatorCommand *p_command)
{
	if(p_self == nullptr || !CommandIsValid(p_command))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_command->group != QM_SPECTATOR_COMMAND_GROUP_SETTINGS)
	{
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}

	const std::lock_guard<std::mutex> Lock(p_self->Mutex);
	switch(p_command->command)
	{
	case QM_SPECTATOR_SETTINGS_COMMAND_SET_FRAME_RATE:
		if(p_command->int_value < 0 || p_command->int_value > 1000)
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		p_self->FrameRate = static_cast<int32_t>(p_command->int_value);
		break;
	case QM_SPECTATOR_SETTINGS_COMMAND_SET_AUTO_SPECTATE:
		p_self->AutoSpectate = p_command->int_value != 0;
		break;
	case QM_SPECTATOR_SETTINGS_COMMAND_SET_HIDE_HUD:
		p_self->HideHud = p_command->int_value != 0;
		break;
	case QM_SPECTATOR_SETTINGS_COMMAND_SET_VSYNC:
		p_self->Vsync = p_command->int_value != 0;
		break;
	default:
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}
	p_self->Revision++;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_snapshot(const QmSpectator *p_self, QmSpectatorRconSessionSnapshot *p_out)
{
	if(p_self == nullptr || p_out == nullptr || !BeginSnapshot(p_out))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const CQmRconSession::SSnapshot Snapshot = p_self->Rcon.Snapshot();
	p_out->revision = Snapshot.m_Revision;
	p_out->state = static_cast<uint32_t>(Snapshot.m_State);
	p_out->connected = Snapshot.m_Connected ? 1 : 0;
	CopyString(p_out->server_address, Snapshot.m_ServerAddress);
	CopyString(p_out->last_error, Snapshot.m_LastError);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_command(QmSpectator *p_self, const QmSpectatorCommand *p_command)
{
	if(p_self == nullptr || !CommandIsValid(p_command))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_command->group != QM_SPECTATOR_COMMAND_GROUP_RCON_SESSION)
	{
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}

	uint32_t TimeoutMs = 0;
	if(p_command->int_value > 0)
	{
		TimeoutMs = p_command->int_value > 60000 ? 60001u : static_cast<uint32_t>(p_command->int_value);
	}
	switch(p_command->command)
	{
	case QM_SPECTATOR_RCON_SESSION_COMMAND_CONNECT:
		return qm_spectator_rcon_session_connect(p_self, p_command->utf8_value, TimeoutMs);
	case QM_SPECTATOR_RCON_SESSION_COMMAND_DISCONNECT:
		return qm_spectator_rcon_session_disconnect(p_self);
	case QM_SPECTATOR_RCON_SESSION_COMMAND_EXECUTE:
		return qm_spectator_rcon_session_execute(p_self, p_command->utf8_value);
	case QM_SPECTATOR_RCON_SESSION_COMMAND_AUTH:
		return qm_spectator_rcon_session_auth(p_self, "", p_command->utf8_value);
	case QM_SPECTATOR_RCON_SESSION_COMMAND_STATUS:
		return qm_spectator_rcon_session_status(p_self);
	default:
		return QM_SPECTATOR_STATUS_UNSUPPORTED;
	}
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_connect(QmSpectator *p_self, const char *p_address, uint32_t timeout_ms)
{
	if(p_self == nullptr || p_address == nullptr || p_address[0] == '\0')
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(std::strlen(p_address) >= 256)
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
	if(!qm_spectator_api::NormalizeServerAddress(p_address, &ServerAddress))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	p_self->Rcon.Connect(ServerAddress, timeout_ms);
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_rcon_session_auth(QmSpectator *p_self, const char *p_username, const char *p_password)
{
	if(p_self == nullptr || p_password == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const char *pUsername = p_username != nullptr ? p_username : "";
	if(std::strlen(pUsername) >= 256 || std::strlen(p_password) >= 256)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Rcon.Auth(pUsername, p_password) ? QM_SPECTATOR_STATUS_OK : QM_SPECTATOR_STATUS_BUSY;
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

extern "C" QmSpectatorStatus qm_spectator_rcon_session_status(QmSpectator *p_self)
{
	if(p_self == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return p_self->Rcon.Execute("status", true) ? QM_SPECTATOR_STATUS_OK : QM_SPECTATOR_STATUS_BUSY;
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

extern "C" QmSpectatorStatus qm_spectator_rcon_session_players_snapshot(const QmSpectator *p_self, QmSpectatorRconPlayersSnapshot *p_out)
{
	if(p_self == nullptr || p_out == nullptr || !BeginSnapshot(p_out))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	if(p_out->capacity != 0 && p_out->players == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	std::vector<CQmRconSession::SPlayer> Players;
	bool Complete = false;
	p_self->Rcon.Players(&Players, &Complete);

	const CQmRconSession::SSnapshot SessionSnapshot = p_self->Rcon.Snapshot();
	p_out->revision = SessionSnapshot.m_Revision;
	p_out->player_count = static_cast<uint32_t>(Players.size());
	p_out->complete = Complete ? 1 : 0;
	p_out->reserved = 0;

	const uint32_t CopyCount = (std::min)(p_out->capacity, p_out->player_count);
	for(uint32_t i = 0; i < CopyCount; i++)
	{
		QmSpectatorRconPlayer &Out = p_out->players[i];
		std::memset(&Out, 0, sizeof(Out));
		Out.id = Players[i].m_Id;
		Out.flags = Players[i].m_Flags;
		CopyString(Out.name, Players[i].m_Name);
		CopyString(Out.address, Players[i].m_Address);
		CopyString(Out.client, Players[i].m_Client);
	}
	return QM_SPECTATOR_STATUS_OK;
}
