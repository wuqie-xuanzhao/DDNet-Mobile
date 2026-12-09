#ifndef MOBILE_SPECTATOR_SPECTATOR_UTIL_H
#define MOBILE_SPECTATOR_SPECTATOR_UTIL_H

#include <base/net.h>

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstring>
#include <string>
#include <utility>

namespace qm_spectator_api
{
	bool FetchJson(const char *pUrl, size_t Limit, long TimeoutMs, const std::atomic<bool> *pCancel, std::string *pBody, std::string *pError);
	bool FetchServerList(const std::atomic<bool> *pCancel, std::string *pBody, std::string *pError);

	template<size_t N>
	void CopyString(char (&Out)[N], const std::string &Value)
	{
		std::memset(Out, 0, sizeof(Out));
		const size_t Length = (std::min)(Value.size(), sizeof(Out) - 1);
		std::memcpy(Out, Value.data(), Length);
	}

	inline size_t BoundedLength(const char *pValue, size_t MaxLength)
	{
		if(pValue == nullptr)
		{
			return 0;
		}
		size_t Length = 0;
		while(Length < MaxLength && pValue[Length] != '\0')
		{
			Length++;
		}
		return Length;
	}

	inline bool HasPrefix(const std::string &Value, const char *pPrefix)
	{
		const size_t PrefixLength = std::strlen(pPrefix);
		return Value.size() >= PrefixLength && Value.compare(0, PrefixLength, pPrefix) == 0;
	}

	inline bool NormalizeServerAddress(const char *pValue, std::string *pOut)
	{
		if(pValue == nullptr || pValue[0] == '\0' || pOut == nullptr)
		{
			return false;
		}

		std::string Value(pValue);
		for(const char *pPrefix : {"tw-0.6+udp://", "tw-0.7+udp://"})
		{
			if(!HasPrefix(Value, pPrefix))
			{
				continue;
			}

			NETADDR Address;
			if(net_addr_from_url(&Address, Value.c_str(), nullptr, 0) == 0 && Address.port != 0)
			{
				char aAddress[NETADDR_MAXSTRSIZE];
				net_addr_str(&Address, aAddress, sizeof(aAddress), true);
				*pOut = aAddress;
				return true;
			}

			Value.erase(0, std::strlen(pPrefix));
			break;
		}

		if(HasPrefix(Value, "udp://"))
		{
			Value.erase(0, std::strlen("udp://"));
		}
		if(Value.empty() || Value.find("://") != std::string::npos)
		{
			return false;
		}

		*pOut = std::move(Value);
		return true;
	}

} // namespace qm_spectator_api

#endif
