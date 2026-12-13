#ifndef MOBILE_SPECTATOR_PING_CACHE_H
#define MOBILE_SPECTATOR_PING_CACHE_H

#include "server_list.h"

#include <engine/sqlite.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

namespace qm_spectator_api
{

	struct SPingCacheSnapshot
	{
		uint64_t m_Revision = 0;
		// Exact endpoint key ("ip:port" or bracketed "[ipv6]:port") -> >=0 latency ms, -1 timeout.
		std::unordered_map<std::string, int> m_Endpoints;
		// Bare host IP key (no port, no scheme) -> >=0 latency ms (shared across ports like desktop CServerBrowserPingCache).
		std::unordered_map<std::string, int> m_Hosts;

		int Lookup(const char *pAddress) const;
		bool Empty() const { return m_Endpoints.empty() && m_Hosts.empty(); }
	};

	// Extracts normalized bare IP (no port, no tw-0.x+udp://) and canonical endpoint string.
	bool NormalizePingKeys(const char *pAddress, std::string *pOutHost, std::string *pOutEndpoint = nullptr);

	// Blocking single-server ping supporting both 0.6 and tw-0.7+udp://. Returns >=0 ms, or -1 on error/timeout.
	int32_t MeasurePingLatency(const std::string &Address, uint32_t TimeoutMs, const std::atomic<bool> *pCancel);

	// Thread-safe SQLite-backed Ping cache + SWR background scheduler shared across Android, HarmonyOS and iOS.
	class CQmPingCache
	{
	public:
		CQmPingCache() = default;
		~CQmPingCache();

		CQmPingCache(const CQmPingCache &) = delete;
		CQmPingCache &operator=(const CQmPingCache &) = delete;

		bool OpenCacheDir(const char *pCacheDir, std::string *pError = nullptr);
		void PutCachedPing(const char *pAddress, int PingMs);
		void SetServerTargets(const std::shared_ptr<const QmServerListData> &pData);
		void SetPriorityTargets(std::vector<std::string> Addresses);
		// SWR: preserves existing cached latencies while allowing background re-probe.
		void InvalidateFreshness();
		void ClearAll();
		void Stop();

		SPingCacheSnapshot Snapshot() const;
		uint64_t Revision() const;
		std::string BuildPingsJson(const std::shared_ptr<const QmServerListData> &pData) const;

	private:
		struct SEndpointState
		{
			int m_PingMs = -1;
			int64_t m_ExpiresAtMs = 0;
		};

		struct STarget
		{
			std::string m_Key;
			std::string m_Endpoint;
			std::string m_Host;
		};

		void EnsureWorkerStartedLocked();
		void WorkerRun();
		void PersistHosts(const std::vector<std::pair<std::string, int>> &Hosts);
		void RecordBatchResults(const std::vector<std::pair<STarget, int>> &Results);

		mutable std::mutex m_Mutex;
		std::condition_variable m_Condition;
		std::atomic<bool> m_Shutdown{false};
		std::atomic<bool> m_Cancel{false};
		std::thread m_Worker;

		CSqlite m_pDisk;
		CSqliteStmt m_pLoadStmt;
		CSqliteStmt m_pStoreStmt;
		CSqliteStmt m_pClearStmt;
		std::string m_DbPath;

		uint64_t m_Revision = 1;
		uint64_t m_TargetVersion = 0;
		std::unordered_map<std::string, int> m_HostPings;
		std::unordered_map<std::string, int64_t> m_HostFreshUntilMs;
		std::unordered_map<std::string, SEndpointState> m_EndpointStates;
		std::vector<STarget> m_PriorityTargets;
		std::vector<STarget> m_ServerTargets;
	};

} // namespace qm_spectator_api

#endif
