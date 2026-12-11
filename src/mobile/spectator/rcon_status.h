#ifndef MOBILE_SPECTATOR_RCON_STATUS_H
#define MOBILE_SPECTATOR_RCON_STATUS_H

#include <cstdint>
#include <string>

struct SQmRconStatusPlayer
{
	int32_t m_Id = -1;
	uint32_t m_Flags = 0;
	std::string m_Name;
	std::string m_Address;
	std::string m_Client;
};

bool QmRconParseStatusLine(const char *pLine, SQmRconStatusPlayer *pOut);

#endif
