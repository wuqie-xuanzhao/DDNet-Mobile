#include "spectator_api.h"
#include "spectator_util.h"

#include <engine/external/json-parser/json.h>
#include <engine/shared/json.h>

#include <cstddef>
#include <cstring>
#include <memory>
#include <string>

QmSpectatorStatus qm_spectator_api::LookupFriendPlayerWithCa(const char *pName, char *pOut, uint32_t Capacity, const char *pCaBundlePath)
{
	constexpr size_t MAX_NAME = 128;
	const size_t Length = qm_spectator_api::BoundedLength(pName, MAX_NAME + 1);
	if(Length == 0 || Length > MAX_NAME || pOut == nullptr || Capacity == 0)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	pOut[0] = '\0';

	std::string Url = "https://ddnet.org/players/?json2=";
	constexpr char HEX[] = "0123456789ABCDEF";
	for(size_t Index = 0; Index < Length; ++Index)
	{
		const auto Byte = static_cast<unsigned char>(pName[Index]);
		Url += '%';
		Url += HEX[Byte >> 4];
		Url += HEX[Byte & 15];
	}

	std::string Body, Error;
	if(!qm_spectator_api::FetchJson(Url.c_str(), 2 * 1024 * 1024, 5000, nullptr, pCaBundlePath, &Body, &Error))
		return QM_SPECTATOR_STATUS_NETWORK_ERROR;
	const std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(JsonParse(Body.data(), Body.size()), json_value_free);
	if(!pRoot || pRoot->type != json_object)
		return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
	const json_value &Player = (*pRoot)["player"];
	if(Player.type != json_string || Player.u.string.length == 0 || Player.u.string.length > MAX_NAME)
		return QM_SPECTATOR_STATUS_NOT_FOUND;
	if(Player.u.string.length >= Capacity)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	std::memcpy(pOut, Player.u.string.ptr, Player.u.string.length);
	pOut[Player.u.string.length] = '\0';
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" QmSpectatorStatus qm_spectator_friends_lookup_player(const char *pName, char *pOut, uint32_t Capacity)
{
	return qm_spectator_api::LookupFriendPlayerWithCa(pName, pOut, Capacity, nullptr);
}
