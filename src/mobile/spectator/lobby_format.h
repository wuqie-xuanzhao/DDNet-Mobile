#ifndef MOBILE_SPECTATOR_LOBBY_FORMAT_H
#define MOBILE_SPECTATOR_LOBBY_FORMAT_H

#include <string>

namespace qm_spectator_api
{
	// Short server name for cards (DDNet CHN + Axiom rules), shared by all shells.
	std::string ServerDisplayName(const char *pName, const char *pGameType);
	// Normalized country/region code after the last ':' in location.
	std::string ServerRegionCode(const char *pLocation);
	// Chinese display label for a region code, or its uppercase code when unknown.
	std::string ServerRegionLabel(const std::string &Code);
	// True when the region code has a canonical label in the shared table.
	bool ServerRegionKnown(const std::string &Code);
	// Canonical "tw-0.6+udp://host:port" / "tw-0.7+udp://host:port"; empty when invalid.
	std::string NormalizeBookmarkAddress(const char *pInput);
} // namespace qm_spectator_api

#endif
