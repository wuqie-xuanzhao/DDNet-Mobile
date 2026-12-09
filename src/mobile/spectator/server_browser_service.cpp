#include "server_browser_service.h"

#include "spectator_util.h"

#include <base/detect.h>
#include <base/log.h>
#include <base/net.h>
#include <base/str.h>

#include <engine/external/json-parser/json.h>
#include <engine/shared/json.h>
#include <engine/shared/serverinfo.h>

#if !defined(CONF_PLATFORM_EMSCRIPTEN)
#include <curl/curl.h>
#endif

#include <algorithm>
#include <chrono>
#include <cstring>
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
		std::string Error;
		for(int Attempt = 0; Attempt < MAX_ATTEMPTS && !m_Shutdown.load(std::memory_order_acquire); Attempt++)
		{
			std::string Body;
			if(Fetch(&Body, &Error))
			{
				if(Parse(Body, &NewData, &Error))
				{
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
	}
}

bool CQmServerBrowserService::Fetch(std::string *pBody, std::string *pError)
{
	return qm_spectator_api::FetchServerList(&m_Cancel, pBody, pError);
}

bool qm_spectator_api::FetchServerList(const std::atomic<bool> *pCancel, std::string *pBody, std::string *pError)
{
	for(const char *pUrl : SERVER_LIST_URLS)
	{
		if(pCancel && pCancel->load(std::memory_order_acquire))
			break;
		if(FetchJson(pUrl, MAX_RESPONSE_SIZE, 5000, pCancel, pBody, pError))
			return true;
	}
	return false;
}

bool qm_spectator_api::FetchJson(const char *pUrl, size_t Limit, long TimeoutMs, const std::atomic<bool> *pCancel, std::string *pBody, std::string *pError)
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

bool CQmServerBrowserService::Parse(const std::string &Body, std::shared_ptr<SData> *ppData, std::string *pError)
{
	std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
		JsonParse(reinterpret_cast<const json_char *>(Body.data()), Body.size()),
		json_value_free);
	if(pRoot == nullptr)
	{
		*pError = "server list is not valid JSON";
		return false;
	}
	if(pRoot->type != json_object)
	{
		*pError = "server list root is not an object";
		return false;
	}

	const json_value &Servers = (*pRoot)["servers"];
	if(Servers.type != json_array)
	{
		*pError = "server list is missing servers array";
		return false;
	}

	std::shared_ptr<SData> pData = std::make_shared<SData>();
	pData->m_Servers.reserve(Servers.u.array.length);
	pData->m_PublicServers.reserve(Servers.u.array.length);

	for(unsigned int ServerIndex = 0; ServerIndex < Servers.u.array.length; ServerIndex++)
	{
		const json_value &Server = Servers[ServerIndex];
		if(Server.type != json_object)
		{
			*pError = "server entry is not an object";
			return false;
		}

		const json_value &Addresses = Server["addresses"];
		const json_value &Info = Server["info"];
		if(Addresses.type != json_array)
		{
			*pError = "server entry is missing addresses array";
			return false;
		}

		CServerInfo2 ParsedInfo;
		if(CServerInfo2::FromJson(&ParsedInfo, &Info))
		{
			continue;
		}

		std::string Address6;
		std::string Address7;
		for(unsigned int AddressIndex = 0; AddressIndex < Addresses.u.array.length; AddressIndex++)
		{
			const json_value &Address = Addresses[AddressIndex];
			if(Address.type != json_string)
			{
				*pError = "server address is not a string";
				return false;
			}

			const char *pAddress = json_string_get(&Address);
			const bool IsVersion6 = str_startswith(pAddress, "tw-0.6+udp://") != nullptr;
			const bool IsVersion7 = str_startswith(pAddress, "tw-0.7+udp://") != nullptr;
			if(!IsVersion6 && !IsVersion7)
			{
				continue;
			}

			NETADDR NetAddress;
			if(net_addr_from_url(&NetAddress, pAddress, nullptr, 0) != 0 || NetAddress.port == 0)
			{
				continue;
			}

			char aAddress[NETADDR_MAXSTRSIZE];
			net_addr_str(&NetAddress, aAddress, sizeof(aAddress), true);
			if(IsVersion6 && Address6.empty())
			{
				Address6 = aAddress;
			}
			else if(IsVersion7 && Address7.empty())
			{
				Address7 = aAddress;
			}
		}

		const std::string &PreferredAddress = !Address6.empty() ? Address6 : Address7;
		if(PreferredAddress.empty())
		{
			continue;
		}

		SServer ParsedServer;
		QmSpectatorServerInfo &OutInfo = ParsedServer.m_Info;
		qm_spectator_api::CopyString(OutInfo.address, PreferredAddress);
		qm_spectator_api::CopyString(OutInfo.name, ParsedInfo.m_aName);
		qm_spectator_api::CopyString(OutInfo.map_name, ParsedInfo.m_aMapName);
		qm_spectator_api::CopyString(OutInfo.game_type, ParsedInfo.m_aGameType);
		OutInfo.num_players = static_cast<uint32_t>((std::max)(0, ParsedInfo.m_NumPlayers));
		OutInfo.max_players = static_cast<uint32_t>((std::max)(0, ParsedInfo.m_MaxPlayers));
		OutInfo.ping_ms = -1;
		OutInfo.flags = ParsedInfo.m_Passworded ? QM_SPECTATOR_SERVER_FLAG_PASSWORD : 0;

		const json_value &Community = Server["community"].type == json_string ? Server["community"] : Info["community"];
		if(Community.type == json_string)
		{
			qm_spectator_api::CopyString(OutInfo.community, json_string_get(&Community));
		}

		const int NumClients = (std::min)(ParsedInfo.m_NumClients, static_cast<int>(SERVERINFO_MAX_CLIENTS));
		ParsedServer.m_Clients.reserve(NumClients > 0 ? NumClients : 0);
		for(int ClientIndex = 0; ClientIndex < NumClients; ClientIndex++)
		{
			const CServerInfo2::CClient &Client = ParsedInfo.m_aClients[ClientIndex];
			ParsedServer.m_Clients.push_back({Client.m_aName, Client.m_aClan});
		}

		pData->m_PublicServers.push_back(OutInfo);
		pData->m_Servers.push_back(std::move(ParsedServer));
	}

	*ppData = std::move(pData);
	return true;
}
