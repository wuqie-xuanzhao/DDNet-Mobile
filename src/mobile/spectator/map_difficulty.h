#ifndef MOBILE_SPECTATOR_MAP_DIFFICULTY_H
#define MOBILE_SPECTATOR_MAP_DIFFICULTY_H

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

namespace qm_spectator_api
{

	struct SQmMapDifficultyEntry
	{
		std::string m_Category;
		int m_Stars = 0;
		std::string m_Label;
	};

	using SQmMapDifficultySnapshot = std::unordered_map<std::string, std::vector<SQmMapDifficultyEntry>>;

	std::string FormatMapDifficultyLabel(const std::string &Category, int Stars);
	std::string ResolveMapDifficultyLabel(const SQmMapDifficultySnapshot &Map, const char *pMapName, const char *pServerName);

	class CQmMapDifficultyCatalog
	{
	public:
		CQmMapDifficultyCatalog() = default;
		~CQmMapDifficultyCatalog();

		CQmMapDifficultyCatalog(const CQmMapDifficultyCatalog &) = delete;
		CQmMapDifficultyCatalog &operator=(const CQmMapDifficultyCatalog &) = delete;

		bool OpenCacheDir(const char *pCacheDir);
		bool LoadFromJson(const char *pJson, size_t Length);
		void MaybeRefreshAsync();
		void Stop();

		std::shared_ptr<const SQmMapDifficultySnapshot> Snapshot() const;

	private:
		void RefreshWorker(std::string CacheFile);

		mutable std::mutex m_Mutex;
		std::atomic<bool> m_Shutdown{false};
		std::atomic<bool> m_Cancel{false};
		bool m_Refreshing = false;
		int64_t m_LastSuccessEpochSec = 0;
		std::string m_CacheFile;
		std::string m_CaBundlePath;
		std::shared_ptr<const SQmMapDifficultySnapshot> m_pCatalog;
		std::thread m_Worker;
	};

} // namespace qm_spectator_api

#endif
