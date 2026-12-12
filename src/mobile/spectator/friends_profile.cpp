#include "friends_profile.h"

#include "spectator_util.h"

#include <engine/external/json-parser/json.h>
#include <engine/shared/json.h>

#include <charconv>
#include <cstdint>
#include <cstring>
#include <limits>
#include <memory>
#include <string>

namespace
{

	bool IsDigit(char C)
	{
		return C >= '0' && C <= '9';
	}

	bool IsValidLastSeen(const std::string &Value)
	{
		if(Value.size() != 10 || Value[4] != '-' || Value[7] != '-')
		{
			return false;
		}
		for(size_t Index = 0; Index < Value.size(); ++Index)
		{
			if(Index == 4 || Index == 7)
			{
				continue;
			}
			if(!IsDigit(Value[Index]))
			{
				return false;
			}
		}
		return true;
	}

	std::string Trimmed(const std::string &Value)
	{
		size_t Begin = 0;
		while(Begin < Value.size() && (Value[Begin] == ' ' || Value[Begin] == '\t' || Value[Begin] == '\n' || Value[Begin] == '\r' || Value[Begin] == '\f' || Value[Begin] == '\v'))
		{
			++Begin;
		}
		size_t End = Value.size();
		while(End > Begin && (Value[End - 1] == ' ' || Value[End - 1] == '\t' || Value[End - 1] == '\n' || Value[End - 1] == '\r' || Value[End - 1] == '\f' || Value[End - 1] == '\v'))
		{
			--End;
		}
		return Value.substr(Begin, End - Begin);
	}

	bool ParseInt64String(const std::string &Text, int64_t *pOut)
	{
		const std::string Value = Trimmed(Text);
		if(Value.empty())
		{
			return false;
		}
		int64_t Parsed = 0;
		const char *pBegin = Value.data();
		const char *pEnd = Value.data() + Value.size();
		const auto Result = std::from_chars(pBegin, pEnd, Parsed);
		if(Result.ec != std::errc() || Result.ptr != pEnd)
		{
			return false;
		}
		*pOut = Parsed;
		return true;
	}

	// Numeric fields may arrive as JSON numbers or numeric strings.
	bool GetInt64(const json_value &Value, int64_t *pOut)
	{
		switch(Value.type)
		{
		case json_integer:
			*pOut = static_cast<int64_t>(Value.u.integer);
			return true;
		case json_double:
			if(Value.u.dbl >= static_cast<double>((std::numeric_limits<int64_t>::min)()) && Value.u.dbl <= static_cast<double>((std::numeric_limits<int64_t>::max)()))
			{
				*pOut = static_cast<int64_t>(Value.u.dbl);
				return true;
			}
			return false;
		case json_string:
			return ParseInt64String(std::string(Value.u.string.ptr != nullptr ? Value.u.string.ptr : "", Value.u.string.length), pOut);
		default:
			return false;
		}
	}

	int64_t GetInt64Or(const json_value &Value, int64_t Fallback)
	{
		int64_t Parsed = 0;
		if(!GetInt64(Value, &Parsed))
		{
			return Fallback;
		}
		return Parsed;
	}

	bool GetInt32(const json_value &Value, int32_t *pOut)
	{
		int64_t Parsed = 0;
		if(!GetInt64(Value, &Parsed) || Parsed < (std::numeric_limits<int32_t>::min)() || Parsed > (std::numeric_limits<int32_t>::max)())
		{
			return false;
		}
		*pOut = static_cast<int32_t>(Parsed);
		return true;
	}

	std::string GetString(const json_value &Value)
	{
		if(Value.type != json_string || Value.u.string.ptr == nullptr)
		{
			return std::string();
		}
		return std::string(Value.u.string.ptr, Value.u.string.length);
	}

} // namespace

namespace qm_spectator_api
{

	QmSpectatorStatus ParseFriendProfileBody(const std::string &Body, const std::string &Name, QmSpectatorFriendProfile *pOut)
	{
		if(pOut == nullptr || Name.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
			JsonParse(reinterpret_cast<const json_char *>(Body.data()), Body.size()),
			json_value_free);
		if(!pRoot || pRoot->type != json_object)
		{
			return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		}
		const json_value &Info = (*pRoot)["recent_player_info"];
		if(Info.type != json_array)
		{
			return QM_SPECTATOR_STATUS_NOT_FOUND;
		}

		const json_value *pBest = nullptr;
		std::string BestDate;
		int64_t BestSeconds = -1;
		for(unsigned int Index = 0; Index < Info.u.array.length; ++Index)
		{
			const json_value &Entry = Info[static_cast<int>(Index)];
			if(Entry.type != json_object)
			{
				continue;
			}
			if(GetString(Entry["name"]) != Name)
			{
				continue;
			}
			const std::string RawDate = GetString(Entry["last_seen"]);
			const std::string Date = IsValidLastSeen(RawDate) ? RawDate : std::string();
			const int64_t Seconds = GetInt64Or(Entry["seconds_played"], 0);
			if(pBest == nullptr || Date > BestDate || (Date == BestDate && Seconds > BestSeconds))
			{
				pBest = &Entry;
				BestDate = Date;
				BestSeconds = Seconds;
			}
		}
		if(pBest == nullptr)
		{
			return QM_SPECTATOR_STATUS_NOT_FOUND;
		}

		QmSpectatorFriendProfile Result;
		std::memset(&Result, 0, sizeof(Result));
		Result.struct_size = pOut->struct_size;
		Result.abi_version = pOut->abi_version;
		int32_t Country = -1;
		if(!GetInt32((*pBest)["country"], &Country))
		{
			Country = -1;
		}
		Result.country = Country;
		const json_value &ColorBody = (*pBest)["skin_color_body"];
		int32_t Color = 0;
		if((*pBest)["skin_color_body"].type != json_null && GetInt32(ColorBody, &Color))
		{
			Result.flags |= 1u;
			Result.color_body = Color;
		}
		const json_value &ColorFeet = (*pBest)["skin_color_feet"];
		if((*pBest)["skin_color_feet"].type != json_null && GetInt32(ColorFeet, &Color))
		{
			Result.flags |= 2u;
			Result.color_feet = Color;
		}
		CopyString(Result.last_seen, BestDate);
		CopyString(Result.skin_name, Trimmed(GetString((*pBest)["skin_name"])));
		CopyString(Result.clan, Trimmed(GetString((*pBest)["clan"])));
		*pOut = Result;
		return QM_SPECTATOR_STATUS_OK;
	}

} // namespace qm_spectator_api

QmSpectatorStatus qm_spectator_friends_fetch_profile(const char *p_name, QmSpectatorFriendProfile *p_out)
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
	if(!qm_spectator_api::FetchJson(Url.c_str(), 2 * 1024 * 1024, 15000, nullptr, &Body, &Error))
	{
		return QM_SPECTATOR_STATUS_NETWORK_ERROR;
	}
	// ParseFriendProfileBody leaves *p_out untouched unless it succeeds, so a
	// NOT_FOUND (or any parse failure) keeps the zeroed, backfilled output.
	return qm_spectator_api::ParseFriendProfileBody(Body, Name, p_out);
}
