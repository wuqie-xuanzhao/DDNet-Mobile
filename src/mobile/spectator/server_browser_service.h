#ifndef MOBILE_SPECTATOR_SERVER_BROWSER_SERVICE_H
#define MOBILE_SPECTATOR_SERVER_BROWSER_SERVICE_H

#include "spectator_api.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

class CQmServerBrowserService
{
public:
	struct SClient
	{
		std::string m_Name;
		std::string m_Clan;
	};

	struct SServer
	{
		QmSpectatorServerInfo m_Info{};
		std::vector<SClient> m_Clients;
	};

	struct SData
	{
		uint64_t m_Revision = 0;
		std::vector<SServer> m_Servers;
		std::vector<QmSpectatorServerInfo> m_PublicServers;
	};

	CQmServerBrowserService();
	~CQmServerBrowserService();

	CQmServerBrowserService(const CQmServerBrowserService &) = delete;
	CQmServerBrowserService &operator=(const CQmServerBrowserService &) = delete;

	void Refresh();
	void Stop();

	std::shared_ptr<const SData> Data() const;
	bool Loading() const;
	uint64_t Revision() const;
	std::string LastError() const;
	void SnapshotState(std::shared_ptr<const SData> *ppData, bool *pLoading, uint64_t *pRevision) const;

private:
	void Run();
	bool Fetch(std::string *pBody, std::string *pError);
	static bool Parse(const std::string &Body, std::shared_ptr<SData> *ppData, std::string *pError);

	mutable std::mutex m_Mutex;
	std::condition_variable m_Condition;
	std::atomic<bool> m_Shutdown{false};
	bool m_RefreshRequested = false;
	bool m_Loading = false;
	std::atomic<bool> m_Cancel{false};
	uint64_t m_StateRevision = 1;
	uint64_t m_DataRevision = 0;
	std::shared_ptr<const SData> m_Data;
	std::string m_LastError;
	std::thread m_Thread;
};

#endif
