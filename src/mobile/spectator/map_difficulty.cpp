#include "map_difficulty.h"

#include "spectator_util.h"

#include <base/str.h>

#include <engine/external/json-parser/json.h>
#include <engine/shared/json.h>

#include <algorithm>
#include <chrono>
#include <utility>

namespace qm_spectator_api
{

	namespace
	{

		constexpr const char *MAPS_JSON_URL = "https://ddnet.org/releases/maps.json";
		constexpr size_t MAX_MAPS_JSON_BYTES = 8U * 1024U * 1024U;
		constexpr int64_t REFRESH_TTL_SEC = 24 * 60 * 60;

		struct SCategoriesEntry
		{
			const char *m_pCategory;
			const char *m_pLabel;
		};

		constexpr SCategoriesEntry CATEGORIES[] = {
			{"DDmaX Pro", "古典专业"},
			{"DDmaX Next", "古典进阶"},
			{"DDmaX Easy", "古典简单"},
			{"DDmaX Nut", "古典极难"},
			{"Novice", "简单"},
			{"Moderate", "中阶"},
			{"Brutal", "高阶"},
			{"Insane", "疯狂"},
			{"Dummy", "分身"},
			{"Solo", "单人"},
			{"Oldschool", "经典"},
			{"Race", "竞速"},
			{"Fun", "娱乐"},
			{"Event", "活动"},
		};

		const char *CategoryLabelZh(const std::string &Category)
		{
			for(const SCategoriesEntry &Entry : CATEGORIES)
			{
				if(Category == Entry.m_pCategory)
				{
					return Entry.m_pLabel;
				}
			}
			return nullptr;
		}

		std::string NormalizeDdamx(std::string Value)
		{
			size_t Pos = 0;
			while((Pos = Value.find("DDmaX.", Pos)) != std::string::npos ||
				(Pos = Value.find("ddmax.", Pos)) != std::string::npos ||
				(Pos = Value.find("DDMAX.", Pos)) != std::string::npos)
			{
				Value[Pos + 5] = ' ';
				Pos += 6;
			}
			return Value;
		}

		bool ContainsWordHintNoCase(const std::string &ServerName, const char *pCategory)
		{
			const std::string Pattern1 = std::string(" ") + pCategory + " ";
			if(str_utf8_find_nocase(ServerName.c_str(), Pattern1.c_str(), nullptr) != nullptr)
			{
				return true;
			}
			const std::string Pattern2 = std::string(" ") + pCategory;
			const size_t ServerLen = ServerName.size();
			const size_t PatLen = Pattern2.size();
			if(ServerLen >= PatLen && str_comp_nocase(ServerName.c_str() + (ServerLen - PatLen), Pattern2.c_str()) == 0)
			{
				return true;
			}
			return false;
		}

		bool ParseMapsCatalogJson(const char *pJson, size_t Length, SQmMapDifficultySnapshot *pOut)
		{
			if(pJson == nullptr || Length == 0 || pOut == nullptr)
			{
				return false;
			}
			std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
				JsonParse(reinterpret_cast<const json_char *>(pJson), Length),
				json_value_free);
			if(pRoot == nullptr || pRoot->type != json_array)
			{
				return false;
			}

			SQmMapDifficultySnapshot Entries;
			for(unsigned int i = 0; i < pRoot->u.array.length; i++)
			{
				const json_value &Item = (*pRoot)[i];
				if(Item.type != json_object)
				{
					continue;
				}
				const json_value &Name = Item["name"];
				const json_value &Type = Item["type"];
				const json_value &Diff = Item["difficulty"];
				if(Name.type != json_string || Type.type != json_string || Diff.type != json_integer)
				{
					continue;
				}
				const std::string MapName = json_string_get(&Name);
				const std::string Category = NormalizeDdamx(json_string_get(&Type));
				const int Stars = static_cast<int>(Diff.u.integer);
				if(MapName.empty() || CategoryLabelZh(Category) == nullptr || Stars < 0 || Stars > 5)
				{
					continue;
				}
				std::vector<SQmMapDifficultyEntry> &List = Entries[MapName];
				const bool Duplicate = std::any_of(List.begin(), List.end(), [&](const SQmMapDifficultyEntry &Existing) {
					return Existing.m_Category == Category && Existing.m_Stars == Stars;
				});
				if(!Duplicate)
				{
					List.push_back({Category, Stars, FormatMapDifficultyLabel(Category, Stars)});
				}
			}
			if(Entries.empty())
			{
				return false;
			}
			*pOut = std::move(Entries);
			return true;
		}

		int64_t EpochSeconds()
		{
			return std::chrono::duration_cast<std::chrono::seconds>(
				std::chrono::system_clock::now().time_since_epoch())
				.count();
		}

	} // namespace

	std::string FormatMapDifficultyLabel(const std::string &Category, int Stars)
	{
		const int Clamped = std::clamp(Stars, 0, 5);
		const char *pZh = CategoryLabelZh(Category);
		std::string Out = pZh != nullptr ? pZh : Category;
		Out.push_back(' ');
		for(int i = 0; i < Clamped; i++)
		{
			Out.append("★");
		}
		for(int i = Clamped; i < 5; i++)
		{
			Out.append("☆");
		}
		return Out;
	}

	std::string ResolveMapDifficultyLabel(const SQmMapDifficultySnapshot &Map, const char *pMapName, const char *pServerName)
	{
		if(pMapName == nullptr || pMapName[0] == '\0')
		{
			return "";
		}
		const auto It = Map.find(pMapName);
		if(It == Map.end() || It->second.empty())
		{
			return "";
		}
		const std::string NormalizedServer = pServerName != nullptr ? NormalizeDdamx(pServerName) : "";
		for(const SCategoriesEntry &Cat : CATEGORIES)
		{
			if(ContainsWordHintNoCase(NormalizedServer, Cat.m_pCategory))
			{
				for(const SQmMapDifficultyEntry &Entry : It->second)
				{
					if(Entry.m_Category == Cat.m_pCategory)
					{
						return Entry.m_Label;
					}
				}
				return "";
			}
		}
		if(It->second.size() == 1)
		{
			return It->second.front().m_Label;
		}
		return "";
	}

	CQmMapDifficultyCatalog::~CQmMapDifficultyCatalog()
	{
		Stop();
	}

	void CQmMapDifficultyCatalog::Stop()
	{
		std::thread Worker;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			m_Shutdown.store(true, std::memory_order_release);
			m_Cancel.store(true, std::memory_order_release);
			Worker = std::move(m_Worker);
		}
		if(Worker.joinable())
		{
			Worker.join();
		}
	}

	bool CQmMapDifficultyCatalog::OpenCacheDir(const char *pCacheDir)
	{
		if(pCacheDir == nullptr || pCacheDir[0] == '\0')
		{
			return false;
		}
		std::string Path(pCacheDir);
		while(Path.size() > 1 && (Path.back() == '/' || Path.back() == '\\'))
		{
			Path.pop_back();
		}
		const std::string CaBundlePath = qm_spectator_api::CaBundlePathForCacheDir(Path);
		Path.append("/ddnet-maps.json");

		std::string Body;
		std::shared_ptr<SQmMapDifficultySnapshot> Parsed;
		if(ReadFileBounded(Path, MAX_MAPS_JSON_BYTES, &Body))
		{
			auto Snapshot = std::make_shared<SQmMapDifficultySnapshot>();
			if(ParseMapsCatalogJson(Body.data(), Body.size(), Snapshot.get()))
			{
				Parsed = std::move(Snapshot);
			}
		}

		const std::lock_guard<std::mutex> Lock(m_Mutex);
		m_CacheFile = Path;
		m_CaBundlePath = CaBundlePath;
		if(Parsed && !m_pCatalog)
		{
			m_pCatalog = std::move(Parsed);
		}
		return true;
	}

	bool CQmMapDifficultyCatalog::LoadFromJson(const char *pJson, size_t Length)
	{
		auto Snapshot = std::make_shared<SQmMapDifficultySnapshot>();
		if(!ParseMapsCatalogJson(pJson, Length, Snapshot.get()))
		{
			return false;
		}
		std::string CacheFile;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			m_pCatalog = std::move(Snapshot);
			m_LastSuccessEpochSec = EpochSeconds();
			CacheFile = m_CacheFile;
		}
		if(!CacheFile.empty())
		{
			WriteFileAtomic(CacheFile, std::string(pJson, Length));
		}
		return true;
	}

	void CQmMapDifficultyCatalog::MaybeRefreshAsync()
	{
		std::thread Previous;
		std::string CacheFile;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_Shutdown.load(std::memory_order_acquire) || m_Refreshing)
			{
				return;
			}
			const int64_t Now = EpochSeconds();
			if(m_pCatalog && m_LastSuccessEpochSec > 0 && Now - m_LastSuccessEpochSec < REFRESH_TTL_SEC)
			{
				return;
			}
			if(m_Worker.joinable())
			{
				Previous = std::move(m_Worker);
			}
			m_Refreshing = true;
			CacheFile = m_CacheFile;
			m_Cancel.store(false, std::memory_order_release);
			m_Worker = std::thread(&CQmMapDifficultyCatalog::RefreshWorker, this, std::move(CacheFile));
		}
		if(Previous.joinable())
		{
			Previous.join();
		}
	}

	void CQmMapDifficultyCatalog::RefreshWorker(std::string CacheFile)
	{
		std::string Body;
		std::string Error;
		std::shared_ptr<SQmMapDifficultySnapshot> Parsed;
		if(FetchJson(MAPS_JSON_URL, MAX_MAPS_JSON_BYTES, 6000, &m_Cancel, m_CaBundlePath.c_str(), &Body, &Error))
		{
			auto Snapshot = std::make_shared<SQmMapDifficultySnapshot>();
			if(ParseMapsCatalogJson(Body.data(), Body.size(), Snapshot.get()))
			{
				Parsed = std::move(Snapshot);
				if(!CacheFile.empty())
				{
					WriteFileAtomic(CacheFile, Body);
				}
			}
		}

		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(Parsed)
		{
			m_pCatalog = std::move(Parsed);
			m_LastSuccessEpochSec = EpochSeconds();
		}
		m_Refreshing = false;
	}

	std::shared_ptr<const SQmMapDifficultySnapshot> CQmMapDifficultyCatalog::Snapshot() const
	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		return m_pCatalog;
	}

} // namespace qm_spectator_api
