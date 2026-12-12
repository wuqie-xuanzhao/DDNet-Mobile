#ifndef MOBILE_SPECTATOR_FRIENDS_PROFILE_H
#define MOBILE_SPECTATOR_FRIENDS_PROFILE_H

#include "spectator_api.h"

#include <string>

namespace qm_spectator_api
{
	// Parses a DDStats player/json body and fills the best matching entry for
	// Name into *pOut (struct_size/abi_version are left untouched; callers
	// backfill them). Returns QM_SPECTATOR_STATUS_NOT_FOUND without touching
	// *pOut when no exact-name candidate exists.
	QmSpectatorStatus ParseFriendProfileBody(const std::string &Body, const std::string &Name, QmSpectatorFriendProfile *pOut);
} // namespace qm_spectator_api

#endif
