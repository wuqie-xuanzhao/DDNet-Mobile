#include "ping_cache.h"

#include "spectator_util.h"

#include <base/net.h>
#include <base/str.h>

#include <engine/shared/masterserver.h>
#include <engine/shared/network.h>
#include <engine/shared/packer.h>

#include <sqlite3.h>

#include <algorithm>
#include <charconv>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <unordered_set>

namespace qm_spectator_api
{

	namespace
	{

		constexpr int64_t PING_SUCCESS_TTL_MS = 180000;
		constexpr int64_t PING_FAILURE_TTL_MS = 30000;
		constexpr uint32_t DEFAULT_PING_TIMEOUT_MS = 1200;
		constexpr size_t PING_BATCH_SIZE = 12;

		std::once_flag s_NetInitOnce;

		int64_t SteadyNowMs()
		{
			return std::chrono::duration_cast<std::chrono::milliseconds>(
				std::chrono::steady_clock::now().time_since_epoch())
				.count();
		}

		bool AddressIsNumericIpv6(const std::string &Address)
		{
			return Address.find(':') != std::string::npos &&
			       Address.find('[') == std::string::npos &&
			       Address.find(']') == std::string::npos;
		}

		bool ResolveAddress(const std::string &Address, NETADDR *pAddress)
		{
			if(Address.empty() || pAddress == nullptr)
			{
				return false;
			}
			if(net_addr_from_str(pAddress, Address.c_str()) == 0)
			{
				if(pAddress->port == 0)
				{
					pAddress->port = 8303;
				}
				return true;
			}
			if(AddressIsNumericIpv6(Address))
			{
				const std::string Bracketed = "[" + Address + "]";
				if(net_addr_from_str(pAddress, Bracketed.c_str()) == 0)
				{
					if(pAddress->port == 0)
					{
						pAddress->port = 8303;
					}
					return true;
				}
			}
			if(net_host_lookup(Address.c_str(), pAddress, NETTYPE_IPV4 | NETTYPE_IPV6) == 0)
			{
				if(pAddress->port == 0)
				{
					pAddress->port = 8303;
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
			NETSOCKET Get() const { return m_Socket; }

		private:
			NETSOCKET m_Socket;
		};

		bool ParsePingResponse(const unsigned char *pData, int Length, unsigned char Token)
		{
			constexpr int HEADER_SIZE = 6 + SERVERBROWSE_SIZE;
			if(pData == nullptr || Length <= HEADER_SIZE)
			{
				return false;
			}
			for(int i = 0; i < 6; i++)
			{
				if(pData[i] != 0xff)
				{
					return false;
				}
			}
			if(std::memcmp(pData + 6, SERVERBROWSE_INFO, SERVERBROWSE_SIZE) != 0)
			{
				return false;
			}
			const char *pBegin = reinterpret_cast<const char *>(pData + HEADER_SIZE);
			const char *pEnd = pBegin + (Length - HEADER_SIZE);
			int ReceivedToken = -1;
			const auto Parsed = std::from_chars(pBegin, pEnd, ReceivedToken);
			if(Parsed.ec != std::errc{} || ReceivedToken != Token)
			{
				return false;
			}
			if(Parsed.ptr != pEnd && *Parsed.ptr != '\0')
			{
				return false;
			}
			return true;
		}

		int32_t MeasureSixupPing(const NETADDR &Address, NETADDR BindAddress, uint32_t TimeoutMs, const std::atomic<bool> *pCancel)
		{
			using namespace std::chrono;
			CNetClient Client;
			if(!Client.Open(BindAddress))
			{
				return -1;
			}
			const auto Start = steady_clock::now();
			const auto Deadline = Start + milliseconds(TimeoutMs);
			const int Token = Start.time_since_epoch().count() & 0xffffff;
			NETADDR Target = Address;
			Target.type |= NETTYPE_TW7;
			CPacker Packer;
			Packer.Reset();
			Packer.AddRaw(SERVERBROWSE_GETINFO, SERVERBROWSE_SIZE);
			Packer.AddInt(Token);
			CNetChunk Request{};
			Request.m_ClientId = -1;
			Request.m_Address = Target;
			Request.m_Flags = NETSENDFLAG_CONNLESS;
			Request.m_DataSize = Packer.Size();
			Request.m_pData = Packer.Data();
			Client.Send(&Request);
			while((pCancel == nullptr || !pCancel->load(std::memory_order_acquire)) && steady_clock::now() < Deadline)
			{
				if(net_socket_read_wait(Client.m_Socket, milliseconds(5)) <= 0)
				{
					continue;
				}
				CNetChunk Reply;
				SECURITY_TOKEN ResponseToken;
				while(Client.Recv(&Reply, &ResponseToken, true) && steady_clock::now() < Deadline)
				{
					if(net_addr_comp(&Reply.m_Address, &Target) != 0 || Reply.m_DataSize <= SERVERBROWSE_SIZE ||
						std::memcmp(Reply.m_pData, SERVERBROWSE_INFO, SERVERBROWSE_SIZE) != 0)
					{
						continue;
					}
					CUnpacker Unpacker;
					Unpacker.Reset(static_cast<const unsigned char *>(Reply.m_pData) + SERVERBROWSE_SIZE, Reply.m_DataSize - SERVERBROWSE_SIZE);
					if(Unpacker.GetInt() != Token || Unpacker.Error())
					{
						continue;
					}
					const int32_t Latency = static_cast<int32_t>(duration_cast<milliseconds>(steady_clock::now() - Start).count());
					Client.Close();
					return Latency;
				}
			}
			Client.Close();
			return -1;
		}

		void AppendEscapedJsonString(std::string *pOut, const std::string &Value)
		{
			pOut->push_back('"');
			for(const unsigned char Ch : Value)
			{
				if(Ch == '"' || Ch == '\\')
				{
					pOut->push_back('\\');
				}
				if(Ch >= 0x20)
				{
					pOut->push_back(static_cast<char>(Ch));
				}
			}
			pOut->push_back('"');
		}

		bool ParsePingAddress(const char *pAddress, std::string *pOutHost, std::string *pOutEndpoint)
		{
			if(pAddress == nullptr || pAddress[0] == '\0')
			{
				return false;
			}
			std::string Clean(pAddress);
			NETADDR Addr = NETADDR_ZEROED;
			bool Parsed = false;
			if(HasPrefix(Clean, "tw-0.6+udp://") || HasPrefix(Clean, "tw-0.7+udp://"))
			{
				Parsed = net_addr_from_url(&Addr, Clean.c_str(), nullptr, 0) == 0;
			}
			else
			{
				Parsed = net_addr_from_str(&Addr, Clean.c_str()) == 0;
			}
			if(!Parsed)
			{
				if(pOutHost != nullptr)
				{
					pOutHost->clear();
				}
				if(pOutEndpoint != nullptr)
				{
					*pOutEndpoint = Clean;
				}
				return false;
			}
			if(pOutEndpoint != nullptr)
			{
				char aEndpoint[NETADDR_MAXSTRSIZE];
				net_addr_str(&Addr, aEndpoint, sizeof(aEndpoint), Addr.port != 0);
				*pOutEndpoint = aEndpoint;
			}
			if(pOutHost != nullptr)
			{
				Addr.type &= ~NETTYPE_TW7;
				Addr.port = 0;
				char aHost[NETADDR_MAXSTRSIZE];
				net_addr_str(&Addr, aHost, sizeof(aHost), false);
				*pOutHost = aHost;
			}
			return true;
		}

	} // namespace

	bool NormalizePingKeys(const char *pAddress, std::string *pOutHost, std::string *pOutEndpoint)
	{
		return ParsePingAddress(pAddress, pOutHost, pOutEndpoint);
	}

	int SPingCacheSnapshot::Lookup(const char *pAddress) const
	{
		if(pAddress == nullptr || pAddress[0] == '\0')
		{
			return -2;
		}
		std::string Host;
		std::string Endpoint;
		ParsePingAddress(pAddress, &Host, &Endpoint);
		if(!Endpoint.empty())
		{
			const auto It = m_Endpoints.find(Endpoint);
			if(It != m_Endpoints.end())
			{
				return It->second;
			}
		}
		if(!Host.empty())
		{
			const auto HostIt = m_Hosts.find(Host);
			if(HostIt != m_Hosts.end())
			{
				return HostIt->second;
			}
		}
		return -2;
	}

	int32_t MeasurePingLatency(const std::string &Address, uint32_t TimeoutMs, const std::atomic<bool> *pCancel)
	{
		if(Address.empty())
		{
			return -1;
		}
		if(pCancel != nullptr && pCancel->load(std::memory_order_acquire))
		{
			return -1;
		}

		std::call_once(s_NetInitOnce, []() { net_init(); });

		const bool Sixup = HasPrefix(Address, "tw-0.7+udp://");
		std::string Endpoint = Address;
		const size_t Scheme = Endpoint.find("://");
		if(Scheme != std::string::npos)
		{
			Endpoint.erase(0, Scheme + 3);
		}
		NETADDR Target;
		if(!ResolveAddress(Endpoint, &Target))
		{
			return -1;
		}

		NETADDR BindAddress = NETADDR_ZEROED;
		BindAddress.type = (Target.type & NETTYPE_IPV6) != 0 ? NETTYPE_IPV6 : NETTYPE_IPV4;
		if(Sixup)
		{
			return MeasureSixupPing(Target, BindAddress, TimeoutMs, pCancel);
		}

		NETSOCKET Socket = net_udp_create(BindAddress);
		if(Socket == nullptr)
		{
			return -1;
		}
		CUdpSocket SocketGuard(Socket);

		using namespace std::chrono;
		const auto Start = steady_clock::now();
		const auto Token = static_cast<unsigned char>(Start.time_since_epoch().count());
		constexpr int HEADER_SIZE = 6 + SERVERBROWSE_SIZE;

		unsigned char aRequest[HEADER_SIZE + 1];
		std::memset(aRequest, 0xff, 6);
		std::memcpy(aRequest + 6, SERVERBROWSE_GETINFO, SERVERBROWSE_SIZE);
		aRequest[HEADER_SIZE] = Token;

		if(net_udp_send(Socket, &Target, aRequest, sizeof(aRequest)) != static_cast<int>(sizeof(aRequest)))
		{
			return -1;
		}

		const auto Deadline = Start + milliseconds(TimeoutMs);
		while(pCancel == nullptr || !pCancel->load(std::memory_order_acquire))
		{
			const auto Now = steady_clock::now();
			if(Now >= Deadline)
			{
				break;
			}
			const auto Wait = (std::min)(duration_cast<nanoseconds>(Deadline - Now), duration_cast<nanoseconds>(milliseconds(10)));
			if(net_socket_read_wait(Socket, Wait) <= 0)
			{
				continue;
			}
			while(true)
			{
				NETADDR From;
				unsigned char *pData = nullptr;
				const int Length = net_udp_recv(Socket, &From, &pData);
				if(Length <= 0)
				{
					break;
				}
				if(net_addr_comp(&From, &Target) == 0 && ParsePingResponse(pData, Length, Token))
				{
					return static_cast<int32_t>(duration_cast<milliseconds>(steady_clock::now() - Start).count());
				}
			}
		}
		return -1;
	}

	CQmPingCache::~CQmPingCache()
	{
		Stop();
	}

	void CQmPingCache::Stop()
	{
		std::thread Worker;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			m_Shutdown.store(true, std::memory_order_release);
			m_Cancel.store(true, std::memory_order_release);
			Worker = std::move(m_Worker);
		}
		m_Condition.notify_all();
		if(Worker.joinable())
		{
			Worker.join();
		}
	}

	bool CQmPingCache::OpenCacheDir(const char *pCacheDir, std::string *pError)
	{
		if(pCacheDir == nullptr || pCacheDir[0] == '\0')
		{
			if(pError != nullptr)
			{
				*pError = "empty cache directory";
			}
			return false;
		}
		std::string DbPath(pCacheDir);
		while(DbPath.size() > 1 && (DbPath.back() == '/' || DbPath.back() == '\\'))
		{
			DbPath.pop_back();
		}
		DbPath.append("/ddnet-cache.sqlite3");

		sqlite3 *pRaw = nullptr;
		if(sqlite3_open(DbPath.c_str(), &pRaw) != SQLITE_OK)
		{
			if(pError != nullptr)
			{
				*pError = pRaw != nullptr ? sqlite3_errmsg(pRaw) : "sqlite3_open failed";
			}
			if(pRaw != nullptr)
			{
				sqlite3_close(pRaw);
			}
			return false;
		}
		CSqlite Disk{pRaw};
		sqlite3 *pSqlite = Disk.get();
		static constexpr const char SCHEMA[] =
			"CREATE TABLE IF NOT EXISTS server_pings (ip_address TEXT PRIMARY KEY NOT NULL, ping INTEGER NOT NULL, utc_timestamp TEXT NOT NULL);";
		const bool SchemaOk =
			SQLITE_HANDLE_ERROR(sqlite3_exec(pSqlite, "PRAGMA journal_mode = WAL;", nullptr, nullptr, nullptr)) == SQLITE_OK &&
			SQLITE_HANDLE_ERROR(sqlite3_exec(pSqlite, "PRAGMA synchronous = NORMAL;", nullptr, nullptr, nullptr)) == SQLITE_OK &&
			SQLITE_HANDLE_ERROR(sqlite3_exec(pSqlite, SCHEMA, nullptr, nullptr, nullptr)) == SQLITE_OK;
		if(!SchemaOk)
		{
			if(pError != nullptr)
			{
				*pError = sqlite3_errmsg(pSqlite);
			}
			return false;
		}

		CSqliteStmt LoadStmt = SqlitePrepare(pSqlite, "SELECT ip_address, ping FROM server_pings");
		CSqliteStmt StoreStmt = SqlitePrepare(pSqlite, "INSERT OR REPLACE INTO server_pings (ip_address, ping, utc_timestamp) VALUES (?, ?, datetime('now'))");
		CSqliteStmt ClearStmt = SqlitePrepare(pSqlite, "DELETE FROM server_pings");
		if(!LoadStmt || !StoreStmt || !ClearStmt)
		{
			if(pError != nullptr)
			{
				*pError = "failed to prepare server_pings statements";
			}
			return false;
		}

		std::unordered_map<std::string, int> Loaded;
		while(true)
		{
			const int Rc = SQLITE_HANDLE_ERROR(sqlite3_step(LoadStmt.get()));
			if(Rc == SQLITE_DONE)
			{
				break;
			}
			if(Rc != SQLITE_ROW)
			{
				if(pError != nullptr)
				{
					*pError = "failed to load server_pings";
				}
				return false;
			}
			const char *pIp = reinterpret_cast<const char *>(sqlite3_column_text(LoadStmt.get(), 0));
			const int Ping = sqlite3_column_int(LoadStmt.get(), 1);
			if(pIp == nullptr || Ping < 0)
			{
				continue;
			}
			std::string Host;
			if(ParsePingAddress(pIp, &Host, nullptr) && !Host.empty())
			{
				Loaded[Host] = Ping;
			}
		}

		const std::lock_guard<std::mutex> Lock(m_Mutex);
		m_DbPath = DbPath;
		m_pDisk = std::move(Disk);
		m_pLoadStmt = std::move(LoadStmt);
		m_pStoreStmt = std::move(StoreStmt);
		m_pClearStmt = std::move(ClearStmt);
		for(const auto &[Host, Ping] : Loaded)
		{
			if(m_HostPings.find(Host) == m_HostPings.end())
			{
				m_HostPings[Host] = Ping;
			}
		}
		m_Revision++;
		return true;
	}

	void CQmPingCache::PutCachedPing(const char *pAddress, int PingMs)
	{
		if(pAddress == nullptr || pAddress[0] == '\0')
		{
			return;
		}
		std::string Host;
		std::string Key;
		ParsePingAddress(pAddress, &Host, &Key);
		if(Key.empty())
		{
			return;
		}
		RecordBatchResults({{STarget{std::move(Key), pAddress, std::move(Host)}, PingMs}});
	}

	void CQmPingCache::EnsureWorkerStartedLocked()
	{
		if(!m_Shutdown.load(std::memory_order_acquire) && !m_Worker.joinable())
		{
			m_Cancel.store(false, std::memory_order_release);
			m_Worker = std::thread(&CQmPingCache::WorkerRun, this);
		}
	}

	void CQmPingCache::SetServerTargets(const std::shared_ptr<const QmServerListData> &pData)
	{
		std::vector<STarget> Parsed;
		if(pData != nullptr)
		{
			Parsed.reserve(pData->m_Servers.size());
			for(const QmServerListServer &Server : pData->m_Servers)
			{
				const char *pKey = Server.m_Info.address;
				const char *pEndpoint = Server.m_Info.connect_address[0] != '\0' ? Server.m_Info.connect_address : pKey;
				std::string Host;
				std::string NormalizedKey;
				ParsePingAddress(pKey, &Host, &NormalizedKey);
				if(!NormalizedKey.empty() && !Host.empty())
				{
					Parsed.push_back({std::move(NormalizedKey), pEndpoint, std::move(Host)});
				}
			}
		}

		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			m_ServerTargets = std::move(Parsed);
			m_TargetVersion++;
			if(!m_ServerTargets.empty())
			{
				EnsureWorkerStartedLocked();
			}
		}
		m_Condition.notify_one();
	}

	void CQmPingCache::SetPriorityTargets(std::vector<std::string> Addresses)
	{
		std::vector<STarget> Parsed;
		Parsed.reserve(Addresses.size());
		std::unordered_set<std::string> Seen;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			std::unordered_map<std::string, std::string> ConnectByKey;
			ConnectByKey.reserve(m_ServerTargets.size());
			for(const STarget &Target : m_ServerTargets)
			{
				ConnectByKey[Target.m_Key] = Target.m_Endpoint;
			}
			for(const std::string &Raw : Addresses)
			{
				std::string Host;
				std::string Key;
				ParsePingAddress(Raw.c_str(), &Host, &Key);
				if(Key.empty() || !Seen.insert(Key).second)
				{
					continue;
				}
				const auto It = ConnectByKey.find(Key);
				const std::string Endpoint = It != ConnectByKey.end() ? It->second : Raw;
				Parsed.push_back({std::move(Key), Endpoint, std::move(Host)});
			}
			m_PriorityTargets = std::move(Parsed);
			m_TargetVersion++;
			if(!m_PriorityTargets.empty())
			{
				EnsureWorkerStartedLocked();
			}
		}
		m_Condition.notify_one();
	}

	void CQmPingCache::InvalidateFreshness()
	{
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			for(auto &[Key, State] : m_EndpointStates)
			{
				(void)Key;
				State.m_ExpiresAtMs = 0;
			}
			m_HostFreshUntilMs.clear();
			m_TargetVersion++;
		}
		m_Condition.notify_one();
	}

	void CQmPingCache::ClearAll()
	{
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			m_HostPings.clear();
			m_HostFreshUntilMs.clear();
			m_EndpointStates.clear();
			if(m_pDisk && m_pClearStmt)
			{
				sqlite3 *pSqlite = m_pDisk.get();
				SQLITE_HANDLE_ERROR(sqlite3_reset(m_pClearStmt.get()));
				SQLITE_HANDLE_ERROR(sqlite3_step(m_pClearStmt.get()));
			}
			m_Revision++;
			m_TargetVersion++;
			if(!m_PriorityTargets.empty() || !m_ServerTargets.empty())
			{
				EnsureWorkerStartedLocked();
			}
		}
		m_Condition.notify_one();
	}

	SPingCacheSnapshot CQmPingCache::Snapshot() const
	{
		SPingCacheSnapshot Snap;
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		Snap.m_Revision = m_Revision;
		Snap.m_Hosts = m_HostPings;
		Snap.m_Endpoints.reserve(m_EndpointStates.size());
		for(const auto &[Key, State] : m_EndpointStates)
		{
			Snap.m_Endpoints[Key] = State.m_PingMs;
		}
		return Snap;
	}

	uint64_t CQmPingCache::Revision() const
	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		return m_Revision;
	}

	std::string CQmPingCache::BuildPingsJson(const std::shared_ptr<const QmServerListData> &pData) const
	{
		const SPingCacheSnapshot Snap = Snapshot();
		std::unordered_map<std::string, int> Resolved;
		Resolved.reserve(Snap.m_Endpoints.size() + (pData != nullptr ? pData->m_Servers.size() : 0));
		for(const auto &[Key, PingMs] : Snap.m_Endpoints)
		{
			Resolved[Key] = PingMs;
		}
		if(pData != nullptr)
		{
			for(const QmServerListServer &Server : pData->m_Servers)
			{
				const int PingMs = Snap.Lookup(Server.m_Info.address);
				if(PingMs >= -1)
				{
					Resolved.try_emplace(Server.m_Info.address, PingMs);
				}
			}
		}

		std::string Out;
		Out.reserve(Resolved.size() * 28 + 48);
		char aRev[32];
		std::snprintf(aRev, sizeof(aRev), "%llu", static_cast<unsigned long long>(Snap.m_Revision));
		Out.append("{\"revision\":");
		Out.append(aRev);
		Out.append(",\"pings\":{");
		bool First = true;
		for(const auto &[Address, PingMs] : Resolved)
		{
			if(!First)
			{
				Out.push_back(',');
			}
			First = false;
			AppendEscapedJsonString(&Out, Address);
			Out.push_back(':');
			char aVal[16];
			std::snprintf(aVal, sizeof(aVal), "%d", PingMs);
			Out.append(aVal);
		}
		Out.append("}}");
		return Out;
	}

	void CQmPingCache::PersistHosts(const std::vector<std::pair<std::string, int>> &Hosts)
	{
		if(!m_pDisk || !m_pStoreStmt || Hosts.empty())
		{
			return;
		}
		sqlite3 *pSqlite = m_pDisk.get();
		if(SQLITE_HANDLE_ERROR(sqlite3_exec(pSqlite, "BEGIN IMMEDIATE;", nullptr, nullptr, nullptr)) != SQLITE_OK)
		{
			return;
		}
		for(const auto &[Host, Ping] : Hosts)
		{
			if(Ping < 0 || Host.empty())
			{
				continue;
			}
			SQLITE_HANDLE_ERROR(sqlite3_reset(m_pStoreStmt.get()));
			SQLITE_HANDLE_ERROR(sqlite3_bind_text(m_pStoreStmt.get(), 1, Host.c_str(), -1, SQLITE_TRANSIENT));
			SQLITE_HANDLE_ERROR(sqlite3_bind_int(m_pStoreStmt.get(), 2, Ping));
			SQLITE_HANDLE_ERROR(sqlite3_step(m_pStoreStmt.get()));
		}
		SQLITE_HANDLE_ERROR(sqlite3_exec(pSqlite, "COMMIT;", nullptr, nullptr, nullptr));
	}

	void CQmPingCache::RecordBatchResults(const std::vector<std::pair<STarget, int>> &Results)
	{
		if(Results.empty())
		{
			return;
		}
		const int64_t NowMs = SteadyNowMs();
		std::vector<std::pair<std::string, int>> ToPersist;
		ToPersist.reserve(Results.size());
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			for(const auto &[Target, PingMs] : Results)
			{
				const int64_t Ttl = PingMs >= 0 ? PING_SUCCESS_TTL_MS : PING_FAILURE_TTL_MS;
				m_EndpointStates[Target.m_Key] = SEndpointState{PingMs, NowMs + Ttl};
				if(!Target.m_Host.empty())
				{
					m_HostFreshUntilMs[Target.m_Host] = NowMs + Ttl;
					if(PingMs >= 0)
					{
						m_HostPings[Target.m_Host] = PingMs;
						ToPersist.emplace_back(Target.m_Host, PingMs);
					}
				}
			}
			PersistHosts(ToPersist);
			m_Revision++;
		}
	}

	void CQmPingCache::WorkerRun()
	{
		while(!m_Shutdown.load(std::memory_order_acquire))
		{
			std::vector<STarget> Batch;
			int64_t NextWakeMs = 5000;
			{
				std::unique_lock<std::mutex> Lock(m_Mutex);
				while(!m_Shutdown.load(std::memory_order_acquire))
				{
					Batch.clear();
					const int64_t NowMs = SteadyNowMs();
					NextWakeMs = NowMs + 30000;
					std::unordered_set<std::string> BatchKeys;
					std::unordered_set<std::string> BatchHosts;

					for(const STarget &Target : m_PriorityTargets)
					{
						if(Batch.size() >= PING_BATCH_SIZE)
						{
							break;
						}
						const auto It = m_EndpointStates.find(Target.m_Key);
						if(It != m_EndpointStates.end() && It->second.m_ExpiresAtMs > NowMs)
						{
							NextWakeMs = (std::min)(NextWakeMs, It->second.m_ExpiresAtMs);
							continue;
						}
						if(BatchKeys.insert(Target.m_Key).second)
						{
							if(!Target.m_Host.empty())
							{
								BatchHosts.insert(Target.m_Host);
							}
							Batch.push_back(Target);
						}
					}

					if(Batch.size() < PING_BATCH_SIZE)
					{
						for(const STarget &Target : m_ServerTargets)
						{
							if(Batch.size() >= PING_BATCH_SIZE)
							{
								break;
							}
							if(Target.m_Host.empty())
							{
								continue;
							}
							const auto HostIt = m_HostFreshUntilMs.find(Target.m_Host);
							if(HostIt != m_HostFreshUntilMs.end() && HostIt->second > NowMs)
							{
								NextWakeMs = (std::min)(NextWakeMs, HostIt->second);
								continue;
							}
							if(BatchKeys.count(Target.m_Key) == 0 && BatchHosts.insert(Target.m_Host).second)
							{
								BatchKeys.insert(Target.m_Key);
								Batch.push_back(Target);
							}
						}
					}

					if(!Batch.empty())
					{
						break;
					}
					const int64_t WaitMs = (std::max<int64_t>)(250, NextWakeMs - NowMs);
					const uint64_t SeenVersion = m_TargetVersion;
					m_Condition.wait_for(Lock, std::chrono::milliseconds(WaitMs), [this, SeenVersion]() {
						return m_Shutdown.load(std::memory_order_acquire) || m_TargetVersion != SeenVersion;
					});
				}
			}

			if(m_Shutdown.load(std::memory_order_acquire) || Batch.empty())
			{
				continue;
			}

			std::vector<int> Latencies(Batch.size(), -1);
			std::atomic<size_t> NextIndex{0};
			const size_t ThreadCount = (std::min)(Batch.size(), PING_BATCH_SIZE);
			std::vector<std::thread> Workers;
			Workers.reserve(ThreadCount);
			for(size_t t = 0; t < ThreadCount; t++)
			{
				Workers.emplace_back([&]() {
					while(!m_Cancel.load(std::memory_order_acquire))
					{
						const size_t Idx = NextIndex.fetch_add(1, std::memory_order_acq_rel);
						if(Idx >= Batch.size())
						{
							return;
						}
						Latencies[Idx] = MeasurePingLatency(Batch[Idx].m_Endpoint, DEFAULT_PING_TIMEOUT_MS, &m_Cancel);
					}
				});
			}
			for(std::thread &Thread : Workers)
			{
				Thread.join();
			}

			if(m_Shutdown.load(std::memory_order_acquire))
			{
				break;
			}

			std::vector<std::pair<STarget, int>> Results;
			Results.reserve(Batch.size());
			for(size_t i = 0; i < Batch.size(); i++)
			{
				Results.emplace_back(std::move(Batch[i]), Latencies[i]);
			}
			RecordBatchResults(Results);
		}
	}

} // namespace qm_spectator_api
