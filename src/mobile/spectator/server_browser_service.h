#ifndef MOBILE_SPECTATOR_SERVER_BROWSER_SERVICE_H
#define MOBILE_SPECTATOR_SERVER_BROWSER_SERVICE_H

#include "server_list.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

class CQmServerBrowserService
{
public:
	using SClient = QmServerListClient;
	using SServer = QmServerListServer;
	using SData = QmServerListData;

	CQmServerBrowserService();
	~CQmServerBrowserService();

	CQmServerBrowserService(const CQmServerBrowserService &) = delete;
	CQmServerBrowserService &operator=(const CQmServerBrowserService &) = delete;

	void Refresh();
	void Stop();
	bool SetCacheDir(const char *pCacheDir);
	void SetOnDataUpdated(std::function<void(const std::shared_ptr<const SData> &)> Callback);

	std::shared_ptr<const SData> Data() const;
	bool Loading() const;
	uint64_t Revision() const;
	std::string LastError() const;
	void SnapshotState(std::shared_ptr<const SData> *ppData, bool *pLoading, uint64_t *pRevision) const;

private:
	void Run();
	bool Fetch(std::string *pBody, std::string *pError);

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
	std::string m_CacheFile;
	std::string m_CaBundlePath;
	std::function<void(const std::shared_ptr<const SData> &)> m_OnDataUpdated;
	std::thread m_Thread;
};

#endif
