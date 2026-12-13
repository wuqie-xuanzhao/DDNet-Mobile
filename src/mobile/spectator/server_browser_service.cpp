#include "server_browser_service.h"

#include "spectator_util.h"

#include <base/detect.h>
#include <base/log.h>
#include <base/net.h>
#include <base/str.h>

#if !defined(CONF_PLATFORM_EMSCRIPTEN)
#include <curl/curl.h>
#endif

#include <algorithm>
#include <chrono>
#include <memory>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace
{

	constexpr const char *SERVER_LIST_URLS[] = {
		"https://master1.ddnet.org/ddnet/15/servers.json",
		"https://master2.ddnet.org/ddnet/15/servers.json",
		"https://master3.ddnet.org/ddnet/15/servers.json",
		"https://master4.ddnet.org/ddnet/15/servers.json",
	};
	constexpr size_t MAX_RESPONSE_SIZE = 32U * 1024U * 1024U;
	constexpr int MAX_ATTEMPTS = 2;
	constexpr int RETRY_DELAY_MS = 500;

#if !defined(CONF_PLATFORM_EMSCRIPTEN)
	std::once_flag s_CurlInitOnce;
	CURLcode s_CurlInitResult = CURLE_OK;

	bool EnsureCurlInit()
	{
		std::call_once(s_CurlInitOnce, []() {
			s_CurlInitResult = curl_global_init(CURL_GLOBAL_DEFAULT);
		});
		// Never call curl_global_cleanup here: the engine process may still be
		// using its own IEngineHttp/CHttpCurl instance.
		return s_CurlInitResult == CURLE_OK;
	}

	struct SCurlBody
	{
		std::string m_Data;
		size_t m_Limit;
		bool m_TooLarge = false;
	};

	struct SCurlTransferState
	{
		const std::atomic<bool> *m_pCancel;
	};

	size_t CurlWriteCallback(char *pData, size_t Size, size_t Count, void *pUser)
	{
		SCurlBody *pBody = static_cast<SCurlBody *>(pUser);
		const size_t Total = Size * Count;
		if(Total > pBody->m_Limit || pBody->m_Data.size() > pBody->m_Limit - Total)
		{
			pBody->m_TooLarge = true;
			return 0;
		}
		pBody->m_Data.append(pData, Total);
		return Total;
	}

	int CurlProgressCallback(void *pUser, curl_off_t, curl_off_t, curl_off_t, curl_off_t)
	{
		const SCurlTransferState *pState = static_cast<const SCurlTransferState *>(pUser);
		return pState->m_pCancel && pState->m_pCancel->load(std::memory_order_acquire) ? 1 : 0;
	}
#endif

} // namespace

CQmServerBrowserService::CQmServerBrowserService() = default;

CQmServerBrowserService::~CQmServerBrowserService()
{
	Stop();
	if(m_Thread.joinable())
	{
		m_Thread.join();
	}
}

void CQmServerBrowserService::Refresh()
{
	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_Shutdown.load(std::memory_order_acquire))
		{
			return;
		}
		if(!m_Thread.joinable())
		{
			m_Thread = std::thread(&CQmServerBrowserService::Run, this);
		}
		m_RefreshRequested = true;
		m_Loading = true;
		m_StateRevision++;
	}
	m_Condition.notify_one();
}

void CQmServerBrowserService::Stop()
{
	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_Shutdown.load(std::memory_order_acquire))
		{
			return;
		}
		m_Shutdown.store(true, std::memory_order_release);
		m_Cancel.store(true, std::memory_order_release);
	}
	m_Condition.notify_all();
}

std::shared_ptr<const CQmServerBrowserService::SData> CQmServerBrowserService::Data() const
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	return m_Data;
}

bool CQmServerBrowserService::Loading() const
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	return m_Loading;
}

uint64_t CQmServerBrowserService::Revision() const
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	return m_StateRevision;
}

std::string CQmServerBrowserService::LastError() const
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	return m_LastError;
}

void CQmServerBrowserService::SnapshotState(std::shared_ptr<const SData> *ppData, bool *pLoading, uint64_t *pRevision) const
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	if(ppData != nullptr)
	{
		*ppData = m_Data;
	}
	if(pLoading != nullptr)
	{
		*pLoading = m_Loading;
	}
	if(pRevision != nullptr)
	{
		*pRevision = m_StateRevision;
	}
}

void CQmServerBrowserService::SetOnDataUpdated(std::function<void(const std::shared_ptr<const SData> &)> Callback)
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	m_OnDataUpdated = std::move(Callback);
}

bool CQmServerBrowserService::SetCacheDir(const char *pCacheDir)
{
	if(pCacheDir == nullptr || pCacheDir[0] == '\0')
	{
		return false;
	}
	std::string Path(pCacheDir);
	while(Path.size() > 1 && (Path.back() == '/' || Path.back() == '\\'))
	{
		Path.pop_back();
	}
	const std::string CaBundlePath = qm_spectator_api::CaBundlePathForCacheDir(Path);
	Path.append("/server-list-cache.json");

	std::string Body;
	std::shared_ptr<SData> CachedData;
	std::string Ignored;
	if(qm_spectator_api::ReadFileBounded(Path, MAX_RESPONSE_SIZE, &Body))
	{
		qm_spectator_api::ParseServerList(Body, &CachedData, &Ignored);
	}

	std::shared_ptr<const SData> Published;
	std::function<void(const std::shared_ptr<const SData> &)> Callback;
	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		m_CacheFile = Path;
		m_CaBundlePath = CaBundlePath;
		if(CachedData && !m_Data)
		{
			CachedData->m_Revision = ++m_DataRevision;
			m_Data = CachedData;
			m_StateRevision++;
			Published = m_Data;
			Callback = m_OnDataUpdated;
		}
	}
	if(Callback && Published)
	{
		Callback(Published);
	}
	return true;
}

void CQmServerBrowserService::Run()
{
	for(;;)
	{
		{
			std::unique_lock<std::mutex> Lock(m_Mutex);
			m_Condition.wait(Lock, [this]() { return m_Shutdown.load(std::memory_order_acquire) || m_RefreshRequested; });
			if(m_Shutdown.load(std::memory_order_acquire))
			{
				break;
			}
			m_RefreshRequested = false;
			m_Loading = true;
			m_StateRevision++;
			m_Cancel.store(false, std::memory_order_release);
		}

		bool Success = false;
		std::shared_ptr<SData> NewData;
		std::string SuccessBody;
		std::string Error;
		for(int Attempt = 0; Attempt < MAX_ATTEMPTS && !m_Shutdown.load(std::memory_order_acquire); Attempt++)
		{
			std::string Body;
			if(Fetch(&Body, &Error))
			{
				if(qm_spectator_api::ParseServerList(Body, &NewData, &Error))
				{
					SuccessBody = std::move(Body);
					Success = true;
					break;
				}
			}

			if(Attempt + 1 < MAX_ATTEMPTS && !m_Shutdown.load(std::memory_order_acquire))
			{
				for(int Waited = 0; Waited < RETRY_DELAY_MS && !m_Shutdown.load(std::memory_order_acquire); Waited += 100)
				{
					std::this_thread::sleep_for(std::chrono::milliseconds(100));
				}
			}
		}

		std::shared_ptr<const SData> UpdatedData;
		std::function<void(const std::shared_ptr<const SData> &)> Callback;
		std::string CacheFile;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_Shutdown.load(std::memory_order_acquire))
			{
				break;
			}
			m_Loading = false;
			if(Success && NewData)
			{
				NewData->m_Revision = ++m_DataRevision;
				m_Data = std::move(NewData);
				UpdatedData = m_Data;
				Callback = m_OnDataUpdated;
				CacheFile = m_CacheFile;
				m_LastError.clear();
			}
			else
			{
				if(Error.empty())
				{
					Error = "server list refresh failed";
				}
				m_LastError = Error;
				log_error("qm_spectator", "server list refresh failed: %s", m_LastError.c_str());
			}
			m_StateRevision++;
		}
		if(!CacheFile.empty() && !SuccessBody.empty())
		{
			qm_spectator_api::WriteFileAtomic(CacheFile, SuccessBody);
		}
		if(Callback && UpdatedData)
		{
			Callback(UpdatedData);
		}
	}
}

bool CQmServerBrowserService::Fetch(std::string *pBody, std::string *pError)
{
	return qm_spectator_api::FetchServerList(&m_Cancel, m_CaBundlePath.c_str(), pBody, pError);
}

bool qm_spectator_api::FetchServerList(const std::atomic<bool> *pCancel, const char *pCaBundlePath, std::string *pBody, std::string *pError)
{
	for(const char *pUrl : SERVER_LIST_URLS)
	{
		if(pCancel && pCancel->load(std::memory_order_acquire))
			break;
		if(FetchJson(pUrl, MAX_RESPONSE_SIZE, 5000, pCancel, pCaBundlePath, pBody, pError))
			return true;
	}
	return false;
}

bool qm_spectator_api::FetchJson(const char *pUrl, size_t Limit, long TimeoutMs, const std::atomic<bool> *pCancel, const char *pCaBundlePath, std::string *pBody, std::string *pError)
{
	pBody->clear();
#if defined(CONF_PLATFORM_EMSCRIPTEN)
	*pError = "spectator HTTP is not available on this platform";
	return false;
#else
	if(!EnsureCurlInit())
	{
		*pError = "libcurl initialization failed";
		return false;
	}

	CURL *pCurl = curl_easy_init();
	if(pCurl == nullptr)
	{
		*pError = "libcurl request initialization failed";
		return false;
	}

	SCurlBody Body{{}, Limit};
	SCurlTransferState TransferState{pCancel};
	char aError[CURL_ERROR_SIZE] = "";

	curl_slist *pHeaders = curl_slist_append(nullptr, "Accept: application/json");

	curl_easy_setopt(pCurl, CURLOPT_URL, pUrl);
	curl_easy_setopt(pCurl, CURLOPT_USERAGENT, "DDNet-Mobile/1.0 (spectator-api)");
	curl_easy_setopt(pCurl, CURLOPT_ACCEPT_ENCODING, "");
	curl_easy_setopt(pCurl, CURLOPT_FOLLOWLOCATION, 1L);
	curl_easy_setopt(pCurl, CURLOPT_MAXREDIRS, 3L);
	curl_easy_setopt(pCurl, CURLOPT_CONNECTTIMEOUT_MS, std::min(10000L, TimeoutMs));
	curl_easy_setopt(pCurl, CURLOPT_TIMEOUT_MS, TimeoutMs);
	curl_easy_setopt(pCurl, CURLOPT_LOW_SPEED_LIMIT, 1L);
	curl_easy_setopt(pCurl, CURLOPT_LOW_SPEED_TIME, 10L);
	curl_easy_setopt(pCurl, CURLOPT_MAXFILESIZE_LARGE, static_cast<curl_off_t>(Limit));
	curl_easy_setopt(pCurl, CURLOPT_NOSIGNAL, 1L);
	curl_easy_setopt(pCurl, CURLOPT_SSL_VERIFYPEER, 1L);
	curl_easy_setopt(pCurl, CURLOPT_SSL_VERIFYHOST, 2L);
#if defined(CONF_PLATFORM_ANDROID)
	curl_easy_setopt(pCurl, CURLOPT_CAPATH, "/system/etc/security/cacerts");
#endif
	const std::string EffectiveCaBundlePath = (pCaBundlePath != nullptr && pCaBundlePath[0] != '\0') ? pCaBundlePath : qm_spectator_api::GlobalCaBundlePath();
	if(!EffectiveCaBundlePath.empty())
	{
		curl_easy_setopt(pCurl, CURLOPT_CAINFO, EffectiveCaBundlePath.c_str());
	}
#if defined(CONF_PLATFORM_IOS)
	else
	{
		// No cache-derived bundle on iOS: the process cwd is the app
		// bundle (InitIos), where the synced engine data lives.
		curl_easy_setopt(pCurl, CURLOPT_CAINFO, "data/cacert.pem");
	}
#endif
	curl_easy_setopt(pCurl, CURLOPT_WRITEFUNCTION, CurlWriteCallback);
	curl_easy_setopt(pCurl, CURLOPT_WRITEDATA, &Body);
	curl_easy_setopt(pCurl, CURLOPT_NOPROGRESS, 0L);
	curl_easy_setopt(pCurl, CURLOPT_XFERINFOFUNCTION, CurlProgressCallback);
	curl_easy_setopt(pCurl, CURLOPT_XFERINFODATA, &TransferState);
	curl_easy_setopt(pCurl, CURLOPT_ERRORBUFFER, aError);
	if(pHeaders != nullptr)
	{
		curl_easy_setopt(pCurl, CURLOPT_HTTPHEADER, pHeaders);
	}
#if LIBCURL_VERSION_NUM >= 0x075500
	curl_easy_setopt(pCurl, CURLOPT_PROTOCOLS_STR, "https");
	curl_easy_setopt(pCurl, CURLOPT_REDIR_PROTOCOLS_STR, "https");
#else
	curl_easy_setopt(pCurl, CURLOPT_PROTOCOLS, CURLPROTO_HTTPS);
	curl_easy_setopt(pCurl, CURLOPT_REDIR_PROTOCOLS, CURLPROTO_HTTPS);
#endif

	const CURLcode Result = curl_easy_perform(pCurl);
	long StatusCode = 0;
	curl_easy_getinfo(pCurl, CURLINFO_RESPONSE_CODE, &StatusCode);

	if(pHeaders != nullptr)
	{
		curl_slist_free_all(pHeaders);
	}
	curl_easy_cleanup(pCurl);

	if(Result == CURLE_ABORTED_BY_CALLBACK && pCancel && pCancel->load(std::memory_order_acquire))
	{
		*pError = "request cancelled";
		return false;
	}
	if(Body.m_TooLarge)
	{
		*pError = "HTTP response too large";
		return false;
	}
	if(Result != CURLE_OK)
	{
		*pError = aError[0] != '\0' ? aError : curl_easy_strerror(Result);
		return false;
	}
	if(StatusCode != 200)
	{
		*pError = "unexpected HTTP status " + std::to_string(StatusCode);
		return false;
	}

	*pBody = std::move(Body.m_Data);
	return true;
#endif
}
