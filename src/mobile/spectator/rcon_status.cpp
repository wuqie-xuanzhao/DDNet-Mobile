#include "rcon_status.h"

#include <charconv>
#include <cstring>

bool QmRconParseStatusLine(const char *pLine, SQmRconStatusPlayer *pOut)
{
	if(pLine == nullptr || pOut == nullptr)
	{
		return false;
	}

	const char *pIdTag = pLine;
	if(std::strncmp(pLine, "id=", 3) != 0)
	{
		// Some servers prefix status output with a timestamp/log level.
		pIdTag = std::strstr(pLine, " id=");
		if(pIdTag == nullptr)
		{
			return false;
		}
		pIdTag++;
	}

	int Id = -1;
	const char *pIdStart = pIdTag + 3;
	const auto IdResult = std::from_chars(pIdStart, pIdStart + std::strlen(pIdStart), Id);
	if(IdResult.ec != std::errc{} || IdResult.ptr == pIdStart)
	{
		return false;
	}

	const char *pNameTag = std::strstr(pIdTag, " name='");
	const char *pNameStart = pNameTag != nullptr ? pNameTag + 7 : nullptr;
	const char *pClientTag = std::strstr(pNameStart != nullptr ? pNameStart : pIdTag, "' client=");
	if(pClientTag == nullptr)
	{
		// Only list clients that are actually in the game.
		return false;
	}
	const char *pClient = pClientTag + 9;
	const char *pClientEnd = pClient;
	while(*pClientEnd != '\0' && *pClientEnd != ' ' && *pClientEnd != '\t')
	{
		pClientEnd++;
	}
	if(pClientEnd == pClient)
	{
		return false;
	}

	pOut->m_Id = Id;
	pOut->m_Client.assign(pClient, pClientEnd);

	const char *pAddress = std::strstr(pIdTag, "addr=<{");
	if(pAddress != nullptr)
	{
		pAddress += 7;
		const char *pAddressEnd = std::strstr(pAddress, "}>");
		if(pAddressEnd != nullptr)
		{
			pOut->m_Address.assign(pAddress, pAddressEnd);
		}
	}

	if(pNameStart != nullptr)
	{
		pOut->m_Name.assign(pNameStart, pClientTag);
	}

	const char *pFlags = std::strstr(pClientEnd, " flags=");
	if(pFlags != nullptr)
	{
		pFlags += 7;
		uint32_t Flags = 0;
		const auto FlagsResult = std::from_chars(pFlags, pFlags + std::strlen(pFlags), Flags);
		if(FlagsResult.ec == std::errc{} && FlagsResult.ptr != pFlags)
		{
			pOut->m_Flags = Flags;
		}
	}
	return true;
}
