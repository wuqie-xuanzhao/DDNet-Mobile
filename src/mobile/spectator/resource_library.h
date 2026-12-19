#ifndef MOBILE_SPECTATOR_RESOURCE_LIBRARY_H
#define MOBILE_SPECTATOR_RESOURCE_LIBRARY_H

#include "spectator_api.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace qm_spectator_api
{

	struct STextureSlotInfo
	{
		const char *m_pFolder;
		const char *m_pLabel;
		int32_t m_Columns;
		int32_t m_Rows;
		bool m_IsMap;
		const char *m_pCategory;
	};

	struct SWorkshopEntry
	{
		std::string m_Key;
		std::string m_Name;
		std::string m_Author;
		std::string m_Hash;
		std::string m_Category;
		std::string m_Original;
		std::string m_Preview;
		std::string m_Ext;
		int32_t m_Downloads = 0;
	};

	struct SLocalResourceEntry
	{
		std::string m_Id;
		std::string m_Name;
		std::string m_Author;
		std::string m_Source; // "workshop" or "local"
		std::string m_WorkshopHash;
		int64_t m_FileSize = 0;
		int64_t m_UpdatedAt = 0;
		bool m_Active = false;
		std::string m_FileRel;
		std::string m_PreviewRel;
	};

	const STextureSlotInfo *TextureSlots(size_t *pCount);
	size_t TextureSlotCount();
	int TextureSlotIndexByFolder(const std::string &Folder);
	int TextureSlotIndexByCategory(const std::string &Category);

	bool ParseWorkshopCatalogJson(const std::string &Body, std::vector<SWorkshopEntry> *pOut);
	bool ParseWorkshopDownloadsJson(const std::string &Body, std::vector<std::pair<std::string, int32_t>> *pOut);
	bool ValidateSlotBytes(int SlotIndex, const std::string &Bytes, std::string *pError);
	int64_t ValidateWavPackSamples(const std::string &Bytes);

	class CQmResourceService
	{
	public:
		CQmResourceService();
		~CQmResourceService();

		CQmResourceService(const CQmResourceService &) = delete;
		CQmResourceService &operator=(const CQmResourceService &) = delete;

		void SetCacheDir(const char *pCacheDir);
		void SetUserRoot(const char *pUserRoot);
		void Stop();

		void RefreshCatalog();
		QmSpectatorStatus Download(const char *pHash);
		std::string CatalogJson() const;
		// Filter by slot folder (empty = all) and name/author search; sort 0 default, 1 name asc, 2 name desc, 3 author, 4 downloads.
		std::string CatalogQueryJson(const std::string &Folder, const std::string &Search, int32_t Sort) const;
		std::string LibraryJson() const;

		QmSpectatorStatus Apply(int SlotIndex, const char *pId);
		QmSpectatorStatus ClearActive(int SlotIndex);
		QmSpectatorStatus ClearPointer(int SlotIndex);
		QmSpectatorStatus Delete(int SlotIndex, const char *pId);
		QmSpectatorStatus Import(int SlotIndex, const char *pSourcePath, const char *pDisplayName);
		QmSpectatorStatus PreviewPath(const char *pHash, const char *pUrl, std::string *pOutPath) const;
		// kind: 0 = 贴图文件本体，1 = WebP 预览图；无预览时 *pOutPath 为空。
		QmSpectatorStatus LocalPath(int SlotIndex, const char *pId, int Kind, std::string *pOutPath) const;
		void QueuePreview(const std::string &Hash, const std::string &Url);
		QmSpectatorStatus ImportSoundPack(const char *pSourcePath);
		QmSpectatorStatus ClearSoundPack();
		bool SoundPackActive() const;

	private:
		void Run();
		void FetchCatalog();
		void FetchDownload(std::string Hash);
		void FetchPreview(std::string Hash, std::string Url);
		std::string SlotDir(int SlotIndex) const;
		std::string ActiveFilePath(int SlotIndex) const;
		std::vector<SLocalResourceEntry> ListEntries(int SlotIndex) const;
		std::vector<SLocalResourceEntry> ListEntriesRaw(int SlotIndex) const;
		void EnsureMigrated(int SlotIndex) const;
		bool FindWorkshopEntry(int SlotIndex, const std::string &Hash, std::string *pId) const;
		bool SaveEntry(int SlotIndex, const std::string &Id, const std::string &Name, const std::string &Author, const std::string &Source, const std::string &WorkshopHash, const std::string &Bytes, const std::string *pPreviewBytes) const;
		bool StageActive(int SlotIndex, const std::string &Id);

		mutable std::mutex m_Mutex;
		std::condition_variable m_Condition;
		std::atomic<bool> m_Shutdown{false};
		std::atomic<bool> m_Cancel{false};
		bool m_HasJob = false;
		enum class EJob
		{
			NONE,
			CATALOG,
			DOWNLOAD,
			PREVIEW,
		};
		EJob m_Job = EJob::NONE;
		std::string m_JobHash;
		std::string m_JobUrl;
		bool m_Loading = false;
		std::string m_Error;
		uint64_t m_Revision = 1;
		std::vector<SWorkshopEntry> m_Entries;
		std::string m_CacheDir;
		std::string m_UserRoot;
		std::string m_WorkshopDir;
		std::string m_CaBundlePath;
		std::thread m_Thread;
	};

} // namespace qm_spectator_api

#endif
