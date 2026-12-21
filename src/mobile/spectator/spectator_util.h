#ifndef MOBILE_SPECTATOR_SPECTATOR_UTIL_H
#define MOBILE_SPECTATOR_SPECTATOR_UTIL_H

#include "spectator_api.h"

#include <base/net.h>

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>
#include <utility>

namespace qm_spectator_api
{
	bool FetchJson(const char *pUrl, size_t Limit, long TimeoutMs, const std::atomic<bool> *pCancel, const char *pCaBundlePath, std::string *pBody, std::string *pError);
	bool FetchServerList(const std::atomic<bool> *pCancel, const char *pCaBundlePath, std::string *pBody, std::string *pError);
	QmSpectatorStatus LookupFriendPlayerWithCa(const char *pName, char *pOut, uint32_t Capacity, const char *pCaBundlePath);
	QmSpectatorStatus FetchFriendProfileWithCa(const char *pName, QmSpectatorFriendProfile *pOut, const char *pCaBundlePath);

	// The HarmonyOS/iOS curl builds ship without a default CA bundle, so
	// lobby HTTPS needs the engine data cacert.pem. Shells install engine
	// data next to the lobby cache dir (<files>/engine/data) on HarmonyOS;
	// return that path when present, empty otherwise (platform defaults
	// such as Android's system CAPATH then apply).
	inline std::string CaBundlePathForCacheDir(const std::string &CacheDir)
	{
		std::string Parent = CacheDir;
		while(Parent.size() > 1 && (Parent.back() == '/' || Parent.back() == '\\'))
		{
			Parent.pop_back();
		}
		const size_t Slash = Parent.find_last_of("/\\");
		if(Slash == std::string::npos)
		{
			return "";
		}
		const std::string Candidate = Parent.substr(0, Slash) + "/engine/data/cacert.pem";
		return std::ifstream(Candidate, std::ios::binary).good() ? Candidate : "";
	}

	inline bool ReadFileBounded(const std::string &Path, size_t MaxBytes, std::string *pOut)
	{
		if(pOut == nullptr || Path.empty())
		{
			return false;
		}
		std::ifstream File(Path, std::ios::binary | std::ios::ate);
		if(!File.is_open())
		{
			return false;
		}
		const std::streamoff Size = File.tellg();
		if(Size <= 0 || static_cast<size_t>(Size) > MaxBytes)
		{
			return false;
		}
		pOut->resize(static_cast<size_t>(Size));
		File.seekg(0);
		return File.read(pOut->data(), Size).good();
	}

	inline bool WriteFileAtomic(const std::string &Path, const std::string &Data)
	{
		if(Path.empty())
		{
			return false;
		}
		const std::string Tmp = Path + ".tmp";
		{
			std::ofstream File(Tmp, std::ios::binary | std::ios::trunc);
			if(!File.is_open() || !File.write(Data.data(), static_cast<std::streamsize>(Data.size())).good())
			{
				std::remove(Tmp.c_str());
				return false;
			}
		}
		std::remove(Path.c_str());
		if(std::rename(Tmp.c_str(), Path.c_str()) != 0)
		{
			std::remove(Tmp.c_str());
			return false;
		}
		return true;
	}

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

	// 引擎会话设置默认值：与引擎配置默认值保持一致（见 config_variables.h），
	// 客户端进程的 adapter 用它打底，只覆盖壳层传来的字段。
	// spectator_api.cpp 中 QmSpectator 句柄的字段默认值与此镜像同一组数。
	inline QmSpectatorSettingsSnapshot DefaultSettingsSnapshot()
	{
		QmSpectatorSettingsSnapshot Settings{};
		Settings.struct_size = sizeof(Settings);
		Settings.abi_version = QM_SPECTATOR_ABI_VERSION;
		Settings.revision = 1;
		Settings.frame_rate = 0;
		Settings.auto_spectate = 1;
		Settings.skin_source = 0;
		Settings.nameplates = 1;
		Settings.show_guide = 1;
		Settings.show_others = 0;
		Settings.show_others_alpha = 40;
		Settings.show_chat = 1;
		Settings.show_killfeed = 1;
		Settings.high_detail = 1;
		Settings.show_motd = 1;
		Settings.auto_demo_record = 1;
		// 三端统一默认保留 20 个自动回放（与 Android GamePreferences 口径一致）。
		Settings.auto_demo_max = 20;
		Settings.snd_volume = 30;
		Settings.snd_volume_ambient = 30;
		Settings.snd_volume_effect = 30;
		Settings.snd_volume_ui = 30;
		Settings.show_center_crosshair = 1;
		Settings.show_hud_score = 0;
		CopyString(Settings.skin_url, std::string("https://skins.ddnet.org/skin/"));
		return Settings;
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

	// GameOptions wire ([version=1, id, value, ...]; ids mirror
	// EAndroidGameOption in android_main.h and GamePreferences.kt on
	// Android) -> settings snapshot fields. Single mapping shared by every
	// shell so the observable settings are identical across platforms.
	// Ids 17/18 (free-view drag) have no snapshot field; see
	// ReadDragOptionsWire. Shells with explicit session parameters for
	// auto-demo / render fps should apply those after the wire so the
	// explicit values (including demo limit 0 = unlimited) win.
	inline void ApplyGameOptionsWire(QmSpectatorSettingsSnapshot &Settings, const int32_t *pWords, size_t NumWords)
	{
		if(pWords == nullptr || NumWords < 1 || NumWords % 2 == 0 || pWords[0] != 1)
		{
			return;
		}
		for(size_t i = 1; i + 1 < NumWords; i += 2)
		{
			const int32_t Id = pWords[i];
			const int32_t Value = pWords[i + 1];
			switch(Id)
			{
			case 1: Settings.show_fps = Value != 0 ? 1 : 0; break;
			case 2: Settings.nameplates = Value != 0 ? 1 : 0; break;
			case 3: Settings.nameplates_clan = Value != 0 ? 1 : 0; break;
			case 4: Settings.show_guide = Value != 0 ? 1 : 0; break;
			case 5:
				Settings.show_others = Value == 0 ? 2 : 1;
				Settings.show_others_alpha = Value == 0 ? 0 : Value == 1 ? 100 :
											   40;
				break;
			case 6: Settings.show_chat = Value != 0 ? 1 : 0; break;
			case 7: Settings.show_killfeed = Value != 0 ? 1 : 0; break;
			case 8: Settings.high_detail = Value != 0 ? 1 : 0; break;
			case 9: Settings.auto_demo_record = Value != 0 ? 1 : 0; break;
			case 10: Settings.auto_demo_max = std::clamp(Value, 0, 1000); break;
			case 11: Settings.snd_volume = std::clamp(Value, 0, 100); break;
			case 12: Settings.snd_volume_ambient = std::clamp(Value, 0, 100); break;
			case 13: Settings.snd_volume_effect = std::clamp(Value, 0, 100); break;
			case 14: Settings.snd_volume_ui = std::clamp(Value, 0, 100); break;
			case 15: Settings.show_motd = Value != 0 ? 1 : 0; break;
			case 16: Settings.frame_rate = std::clamp(Value, 0, 1000); break;
			case 20: Settings.show_hud_score = Value != 0 ? 1 : 0; break;
			default: break;
			}
		}
	}

	// Wire ids 17 (drag smooth 0..100), 18 (drag speed 50..300) and 19
	// (panel opacity 30..100) live in engine config, not the snapshot; shells
	// read them into their session struct (-1 = unset, keep the engine default).
	inline void ReadDragOptionsWire(const int32_t *pWords, size_t NumWords, int32_t *pSmooth, int32_t *pSpeed,
		int32_t *pPanelOpacity = nullptr)
	{
		if(pSmooth != nullptr)
		{
			*pSmooth = -1;
		}
		if(pSpeed != nullptr)
		{
			*pSpeed = -1;
		}
		if(pPanelOpacity != nullptr)
		{
			*pPanelOpacity = -1;
		}
		if(pWords == nullptr || NumWords < 1 || NumWords % 2 == 0 || pWords[0] != 1)
		{
			return;
		}
		for(size_t i = 1; i + 1 < NumWords; i += 2)
		{
			if(pWords[i] == 17 && pSmooth != nullptr)
			{
				*pSmooth = std::clamp(pWords[i + 1], 0, 100);
			}
			else if(pWords[i] == 18 && pSpeed != nullptr)
			{
				*pSpeed = std::clamp(pWords[i + 1], 50, 300);
			}
			else if(pWords[i] == 19 && pPanelOpacity != nullptr)
			{
				*pPanelOpacity = std::clamp(pWords[i + 1], 30, 100);
			}
		}
	}

} // namespace qm_spectator_api

#endif
