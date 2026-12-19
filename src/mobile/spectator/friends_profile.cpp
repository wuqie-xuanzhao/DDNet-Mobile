#include "friends_profile.h"

#include "spectator_util.h"

#include <cstring>
#include <string>

QmSpectatorStatus qm_spectator_api::FetchFriendProfileWithCa(const char *p_name, QmSpectatorFriendProfile *p_out, const char *pCaBundlePath)
{
	constexpr size_t MAX_NAME = 128;
	const size_t Length = qm_spectator_api::BoundedLength(p_name, MAX_NAME + 1);
	if(Length == 0 || Length > MAX_NAME || p_out == nullptr || p_out->struct_size < sizeof(QmSpectatorFriendProfile))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::memset(p_out, 0, sizeof(*p_out));
	p_out->struct_size = sizeof(QmSpectatorFriendProfile);
	p_out->abi_version = QM_SPECTATOR_ABI_VERSION;
	std::string Name(p_name, Length);

	std::string Url = "https://ddstats.tw/player/json?player=";
	constexpr char HEX[] = "0123456789ABCDEF";
	for(size_t Index = 0; Index < Length; ++Index)
	{
		const auto Byte = static_cast<unsigned char>(p_name[Index]);
		Url += '%';
		Url += HEX[Byte >> 4];
		Url += HEX[Byte & 15];
	}

	std::string Body, Error;
	if(!qm_spectator_api::FetchJson(Url.c_str(), 2 * 1024 * 1024, 15000, nullptr, pCaBundlePath, &Body, &Error))
	{
		return QM_SPECTATOR_STATUS_NETWORK_ERROR;
	}
	// ParseFriendProfileBody leaves *p_out untouched unless it succeeds, so a
	// NOT_FOUND (or any parse failure) keeps the zeroed, backfilled output.
	return qm_spectator_api::ParseFriendProfileBody(Body, Name, p_out);
}

extern "C" QmSpectatorStatus qm_spectator_friends_fetch_profile(const char *p_name, QmSpectatorFriendProfile *p_out)
{
	return qm_spectator_api::FetchFriendProfileWithCa(p_name, p_out, nullptr);
}
