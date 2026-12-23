#include "resource_library.h"

#include "spectator_util.h"

#include <base/hash.h>
#include <base/io.h>

#include <engine/external/json-parser/json.h>
#include <engine/gfx/image_loader.h>
#include <engine/shared/json.h>

#include <dirent.h>
#include <sys/stat.h>
#include <sys/types.h>
#ifdef _WIN32
#include <direct.h>
#endif

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <set>
#include <utility>

namespace
{

	constexpr const char *WORKSHOP_BASE_URL = "https://ddrace.cn/api/community/v1";
	constexpr size_t MAX_TEXTURE_BYTES = 12 * 1024 * 1024;
	constexpr size_t MAX_MAP_BYTES = 32 * 1024 * 1024;
	constexpr size_t MAX_PREVIEW_BYTES = 2 * 1024 * 1024;
	constexpr size_t MAX_CATALOG_BYTES = 4 * 1024 * 1024;

	const qm_spectator_api::STextureSlotInfo g_aSlots[] = {
		{"game", "游戏", 32, 16, false, "游戏"},
		{"entities", "DDNet 实体层", 16, 16, false, "实体层"},
		{"entity_bg", "实体层背景图", 0, 0, true, "实体层背景图"},
		{"hud", "HUD", 16, 16, false, "HUD"},
		{"particles", "粒子", 8, 8, false, "粒子"},
		{"emoticons", "表情", 4, 4, false, "表情"},
		{"extras", "其他", 16, 16, false, "其他"},
	};

	bool IsSafeId(const std::string &Id)
	{
		if(Id.empty() || Id.size() > 80)
		{
			return false;
		}
		for(const char Ch : Id)
		{
			const bool Ok = (Ch >= 'A' && Ch <= 'Z') || (Ch >= 'a' && Ch <= 'z') || (Ch >= '0' && Ch <= '9') || Ch == '_' || Ch == '-';
			if(!Ok)
			{
				return false;
			}
		}
		return true;
	}

	bool IsWorkshopHash(const std::string &Hash)
	{
		if(Hash.size() < 12 || Hash.size() > 64)
		{
			return false;
		}
		for(const char Ch : Hash)
		{
			const bool Ok = (Ch >= '0' && Ch <= '9') || (Ch >= 'a' && Ch <= 'f');
			if(!Ok)
			{
				return false;
			}
		}
		return true;
	}

	std::string LowerAscii(std::string Value)
	{
		for(char &Ch : Value)
		{
			if(Ch >= 'A' && Ch <= 'Z')
			{
				Ch = static_cast<char>(Ch - 'A' + 'a');
			}
		}
		return Value;
	}

	std::string Trimmed(const std::string &Value)
	{
		size_t Begin = 0;
		size_t End = Value.size();
		while(Begin < End && (Value[Begin] == ' ' || Value[Begin] == '\t' || Value[Begin] == '\r' || Value[Begin] == '\n'))
		{
			Begin++;
		}
		while(End > Begin && (Value[End - 1] == ' ' || Value[End - 1] == '\t' || Value[End - 1] == '\r' || Value[End - 1] == '\n'))
		{
			End--;
		}
		return Value.substr(Begin, End - Begin);
	}

	bool MakeDirs(const std::string &Path)
	{
		if(Path.empty())
		{
			return false;
		}
		std::string Current;
		if(Path[0] == '/')
		{
			Current = "/";
		}
		size_t Index = 0;
		while(Index < Path.size())
		{
			const size_t Slash = Path.find('/', Index);
			const std::string Part = Path.substr(Index, Slash == std::string::npos ? std::string::npos : Slash - Index);
			if(!Part.empty() && Part != ".")
			{
				if(!Current.empty() && Current.back() != '/')
				{
					Current += "/";
				}
				Current += Part;
#ifdef _WIN32
				if(_mkdir(Current.c_str()) != 0)
#else
				if(mkdir(Current.c_str(), 0755) != 0)
#endif
				{
					struct stat Statbuf{};
					if(stat(Current.c_str(), &Statbuf) != 0 || !S_ISDIR(Statbuf.st_mode))
					{
						return false;
					}
				}
			}
			if(Slash == std::string::npos)
			{
				break;
			}
			Index = Slash + 1;
		}
		return true;
	}

	bool IsDirectory(const std::string &Path)
	{
		struct stat Statbuf{};
		return stat(Path.c_str(), &Statbuf) == 0 && S_ISDIR(Statbuf.st_mode);
	}

	bool IsFile(const std::string &Path)
	{
		struct stat Statbuf{};
		return stat(Path.c_str(), &Statbuf) == 0 && S_ISREG(Statbuf.st_mode);
	}

	int64_t FileSizeOf(const std::string &Path)
	{
		struct stat Statbuf{};
		if(stat(Path.c_str(), &Statbuf) != 0)
		{
			return 0;
		}
		return static_cast<int64_t>(Statbuf.st_size);
	}

	int64_t FileMtimeMs(const std::string &Path)
	{
		struct stat Statbuf{};
		if(stat(Path.c_str(), &Statbuf) != 0)
		{
			return 0;
		}
		return static_cast<int64_t>(Statbuf.st_mtime) * 1000;
	}

	int64_t NowMs()
	{
		return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::system_clock::now().time_since_epoch()).count();
	}

	std::string ReadWholeFile(const std::string &Path, size_t MaxBytes)
	{
		std::string Out;
		qm_spectator_api::ReadFileBounded(Path, MaxBytes, &Out);
		return Out;
	}

	bool WriteWholeFileAtomic(const std::string &Path, const std::string &Bytes)
	{
		const size_t Slash = Path.find_last_of('/');
		if(Slash != std::string::npos)
		{
			MakeDirs(Path.substr(0, Slash));
		}
		return qm_spectator_api::WriteFileAtomic(Path, Bytes);
	}

	std::string JsonGetString(const json_value &Value, const char *pKey)
	{
		const json_value &Member = Value[pKey];
		if(Member.type != json_string || Member.u.string.ptr == nullptr)
		{
			return std::string();
		}
		return std::string(Member.u.string.ptr, Member.u.string.length);
	}

	int64_t JsonGetInt64(const json_value &Value, const char *pKey, int64_t Fallback)
	{
		const json_value &Member = Value[pKey];
		if(Member.type == json_integer)
		{
			return static_cast<int64_t>(Member.u.integer);
		}
		if(Member.type == json_double)
		{
			return static_cast<int64_t>(Member.u.dbl);
		}
		return Fallback;
	}

	void AppendEscaped(std::string *pOut, const std::string &Value)
	{
		static constexpr char HEX[] = "0123456789abcdef";
		for(const unsigned char Ch : Value)
		{
			switch(Ch)
			{
			case '"': pOut->append("\\\""); break;
			case '\\': pOut->append("\\\\"); break;
			case '\n': pOut->append("\\n"); break;
			case '\r': pOut->append("\\r"); break;
			case '\t': pOut->append("\\t"); break;
			default:
				if(Ch < 0x20)
				{
					pOut->append("\\u00");
					pOut->push_back(HEX[Ch >> 4]);
					pOut->push_back(HEX[Ch & 15]);
				}
				else
				{
					pOut->push_back(static_cast<char>(Ch));
				}
				break;
			}
		}
	}

	void AppendJsonString(std::string *pOut, const std::string &Value)
	{
		pOut->push_back('"');
		AppendEscaped(pOut, Value);
		pOut->push_back('"');
	}

	void AppendJsonField(std::string *pOut, const char *pKey, const std::string &Value)
	{
		AppendJsonString(pOut, pKey);
		pOut->append(": ");
		AppendJsonString(pOut, Value);
	}

	std::string ExtensionOf(const std::string &Path)
	{
		const size_t Dot = Path.find_last_of('.');
		if(Dot == std::string::npos)
		{
			return std::string();
		}
		return LowerAscii(Path.substr(Dot + 1));
	}

} // namespace

namespace qm_spectator_api
{

	const STextureSlotInfo *TextureSlots(size_t *pCount)
	{
		if(pCount != nullptr)
		{
			*pCount = sizeof(g_aSlots) / sizeof(g_aSlots[0]);
		}
		return g_aSlots;
	}

	size_t TextureSlotCount()
	{
		return sizeof(g_aSlots) / sizeof(g_aSlots[0]);
	}

	int TextureSlotIndexByFolder(const std::string &Folder)
	{
		for(size_t i = 0; i < sizeof(g_aSlots) / sizeof(g_aSlots[0]); i++)
		{
			if(Folder == g_aSlots[i].m_pFolder)
			{
				return static_cast<int>(i);
			}
		}
		return -1;
	}

	int TextureSlotIndexByCategory(const std::string &Category)
	{
		for(size_t i = 0; i < sizeof(g_aSlots) / sizeof(g_aSlots[0]); i++)
		{
			if(Category == g_aSlots[i].m_pCategory)
			{
				return static_cast<int>(i);
			}
		}
		return -1;
	}

	bool ParseWorkshopCatalogJson(const std::string &Body, std::vector<SWorkshopEntry> *pOut)
	{
		if(pOut == nullptr)
		{
			return false;
		}
		pOut->clear();
		const std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
			JsonParse(reinterpret_cast<const json_char *>(Body.data()), Body.size()),
			json_value_free);
		if(!pRoot || pRoot->type != json_object)
		{
			return false;
		}
		const json_value &Data = (*pRoot)["data"];
		if(Data.type != json_object)
		{
			return false;
		}
		const std::string Base = JsonGetString(Data, "base");
		const std::string SuffixRaw = JsonGetString(Data, "suffix");
		const std::string Suffix = SuffixRaw.empty() ? "!/format/webp" : SuffixRaw;
		const json_value &Assets = Data["assets"];
		if(Assets.type != json_array)
		{
			return false;
		}
		std::set<std::string> SeenKeys;
		for(size_t i = 0; i < static_cast<size_t>(Assets.u.array.length); i++)
		{
			const json_value &Item = Assets[static_cast<int>(i)];
			if(Item.type != json_object)
			{
				continue;
			}
			const std::string Hash = JsonGetString(Item, "h");
			if(!IsWorkshopHash(Hash))
			{
				continue;
			}
			const std::string Category = JsonGetString(Item, "c");
			const int SlotIndex = TextureSlotIndexByCategory(Category);
			if(SlotIndex < 0)
			{
				continue;
			}
			const STextureSlotInfo &Slot = g_aSlots[SlotIndex];
			std::string Ext = LowerAscii(JsonGetString(Item, "x"));
			if(Ext.empty())
			{
				Ext = Slot.m_IsMap ? "map" : "png";
			}
			if(Ext != (Slot.m_IsMap ? "map" : "png"))
			{
				continue;
			}
			SWorkshopEntry Entry;
			Entry.m_Key = JsonGetString(Item, "id");
			if(Entry.m_Key.empty())
			{
				Entry.m_Key = Hash;
			}
			if(!SeenKeys.insert(Entry.m_Key).second)
			{
				continue;
			}
			Entry.m_Name = JsonGetString(Item, "n");
			if(Entry.m_Name.empty())
			{
				Entry.m_Name = Hash;
			}
			Entry.m_Author = JsonGetString(Item, "a");
			Entry.m_Hash = Hash;
			Entry.m_Category = Category;
			Entry.m_Original = JsonGetString(Item, "u");
			if(Entry.m_Original.empty())
			{
				Entry.m_Original = Base + Hash + "." + Ext;
			}
			const std::string ThumbHash = JsonGetString(Item, "w");
			Entry.m_Preview = JsonGetString(Item, "i");
			if(Entry.m_Preview.empty())
			{
				if(IsWorkshopHash(ThumbHash))
				{
					Entry.m_Preview = Base + ThumbHash + ".png" + Suffix;
				}
				else if(!Slot.m_IsMap)
				{
					Entry.m_Preview = Entry.m_Original + Suffix;
				}
			}
			Entry.m_Ext = Ext;
			pOut->push_back(std::move(Entry));
		}
		return true;
	}

	bool ParseWorkshopDownloadsJson(const std::string &Body, std::vector<std::pair<std::string, int32_t>> *pOut)
	{
		if(pOut == nullptr)
		{
			return false;
		}
		pOut->clear();
		const std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
			JsonParse(reinterpret_cast<const json_char *>(Body.data()), Body.size()),
			json_value_free);
		if(!pRoot || pRoot->type != json_object)
		{
			return false;
		}
		const json_value &Data = (*pRoot)["data"];
		if(Data.type != json_object)
		{
			return false;
		}
		const json_value &Assets = Data["assets"];
		if(Assets.type != json_array)
		{
			return false;
		}
		for(size_t i = 0; i < static_cast<size_t>(Assets.u.array.length); i++)
		{
			const json_value &Item = Assets[static_cast<int>(i)];
			if(Item.type != json_object)
			{
				continue;
			}
			const std::string Id = JsonGetString(Item, "id");
			if(Id.empty())
			{
				continue;
			}
			int64_t Downloads = JsonGetInt64(Item, "downloads", 0);
			if(Downloads < 0)
			{
				Downloads = 0;
			}
			if(Downloads > 2147483647LL)
			{
				Downloads = 2147483647LL;
			}
			pOut->emplace_back(Id, static_cast<int32_t>(Downloads));
		}
		return true;
	}

	bool ValidateSlotBytes(int SlotIndex, const std::string &Bytes, std::string *pError)
	{
		if(SlotIndex < 0 || SlotIndex >= static_cast<int>(sizeof(g_aSlots) / sizeof(g_aSlots[0])))
		{
			if(pError != nullptr)
			{
				*pError = "无效的资源槽位";
			}
			return false;
		}
		const STextureSlotInfo &Slot = g_aSlots[SlotIndex];
		if(Slot.m_IsMap)
		{
			if(Bytes.size() > MAX_MAP_BYTES)
			{
				if(pError != nullptr)
				{
					*pError = "地图文件超过 32 MB 限制";
				}
				return false;
			}
			const bool Magic = Bytes.size() >= 4 &&
					   ((Bytes[0] == 'D' && Bytes[1] == 'A' && Bytes[2] == 'T' && Bytes[3] == 'A') ||
						   (Bytes[0] == 'A' && Bytes[1] == 'T' && Bytes[2] == 'D' && Bytes[3] == 'A'));
			if(!Magic)
			{
				if(pError != nullptr)
				{
					*pError = "请选择有效的 DDNet .map 地图文件";
				}
				return false;
			}
			return true;
		}
		if(Bytes.size() > MAX_TEXTURE_BYTES)
		{
			if(pError != nullptr)
			{
				*pError = "贴图超过 12 MB 限制";
			}
			return false;
		}
		CImageInfo Image;
		CByteBufferReader Reader(reinterpret_cast<const uint8_t *>(Bytes.data()), Bytes.size());
		int PngliteIncompatible = 0;
		const bool Decoded = CImageLoader::LoadPng(Reader, "resource import", Image, PngliteIncompatible, 4096);
		const bool RequireRgba = SlotIndex != TextureSlotIndexByFolder("entities");
		const bool Valid = Decoded && Image.m_Width > 0 && Image.m_Height > 0 &&
				   Image.m_Width % Slot.m_Columns == 0 && Image.m_Height % Slot.m_Rows == 0 &&
				   Image.m_Width <= 4096 && Image.m_Height <= 4096 &&
				   (!RequireRgba || Image.m_Format == CImageInfo::FORMAT_RGBA);
		const int Width = Image.m_Width;
		const int Height = Image.m_Height;
		Image.Free();
		if(!Valid)
		{
			if(pError != nullptr)
			{
				if(Width > 0 && Height > 0)
				{
					char aBuffer[256];
					std::snprintf(aBuffer, sizeof(aBuffer), "%s贴图的宽高必须是 %d 和 %d 的倍数，且不超过 4096 像素", Slot.m_pLabel, Slot.m_Columns, Slot.m_Rows);
					*pError = aBuffer;
				}
				else
				{
					*pError = "请选择有效的 PNG 贴图";
				}
			}
			return false;
		}
		return true;
	}

	CQmResourceService::CQmResourceService() = default;

	CQmResourceService::~CQmResourceService()
	{
		Stop();
	}

	void CQmResourceService::Stop()
	{
		m_Shutdown.store(true, std::memory_order_release);
		m_Cancel.store(true, std::memory_order_release);
		std::thread Worker;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			m_Condition.notify_all();
			Worker = std::move(m_Thread);
		}
		if(Worker.joinable())
		{
			Worker.join();
		}
	}

	void CQmResourceService::SetCacheDir(const char *pCacheDir)
	{
		if(pCacheDir == nullptr || pCacheDir[0] == '\0')
		{
			return;
		}
		std::string Path(pCacheDir);
		while(Path.size() > 1 && (Path.back() == '/' || Path.back() == '\\'))
		{
			Path.pop_back();
		}
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		m_CacheDir = Path;
		m_WorkshopDir = Path + "/workshop";
		m_CaBundlePath = CaBundlePathForCacheDir(Path);
	}

	void CQmResourceService::SetUserRoot(const char *pUserRoot)
	{
		if(pUserRoot == nullptr || pUserRoot[0] == '\0')
		{
			return;
		}
		std::string Path(pUserRoot);
		while(Path.size() > 1 && (Path.back() == '/' || Path.back() == '\\'))
		{
			Path.pop_back();
		}
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		m_UserRoot = Path;
	}

	std::string CQmResourceService::SlotDir(int SlotIndex) const
	{
		return m_UserRoot + "/assets/library/" + g_aSlots[SlotIndex].m_pFolder;
	}

	std::string CQmResourceService::ActiveFilePath(int SlotIndex) const
	{
		if(g_aSlots[SlotIndex].m_IsMap)
		{
			return m_UserRoot + "/maps/mobile_entity_bg.map";
		}
		return m_UserRoot + "/assets/" + g_aSlots[SlotIndex].m_pFolder + "/mobile.png";
	}

	static std::string ActiveIdOf(const std::string &SlotDirPath, int SlotIndex)
	{
		const std::string PointerPath = SlotDirPath + "/.active";
		const std::string ActivePath = SlotDirPath + "/../../" + g_aSlots[SlotIndex].m_pFolder + "/mobile.png";
		if(g_aSlots[SlotIndex].m_IsMap)
		{
			// SlotDir is <user>/assets/library/entity_bg; the active map lives
			// at <user>/maps/mobile_entity_bg.map (two levels up).
			const std::string MapActivePath = SlotDirPath + "/../../../maps/mobile_entity_bg.map";
			if(!IsFile(MapActivePath))
			{
				return std::string();
			}
		}
		else if(!IsFile(ActivePath))
		{
			return std::string();
		}
		std::string Content;
		if(!ReadFileBounded(PointerPath, 4096, &Content))
		{
			return std::string();
		}
		Content = Trimmed(Content);
		return IsSafeId(Content) ? Content : std::string();
	}

	std::vector<SLocalResourceEntry> CQmResourceService::ListEntriesRaw(int SlotIndex) const
	{
		std::vector<SLocalResourceEntry> Result;
		const std::string Dir = SlotDir(SlotIndex);
		DIR *pDir = opendir(Dir.c_str());
		if(pDir == nullptr)
		{
			return Result;
		}
		const char *pExt = g_aSlots[SlotIndex].m_IsMap ? ".map" : ".png";
		const size_t ExtLength = std::strlen(pExt);
		const std::string ActiveId = ActiveIdOf(Dir, SlotIndex);
		struct dirent *pEntry = nullptr;
		while((pEntry = readdir(pDir)) != nullptr)
		{
			const std::string Name = pEntry->d_name;
			if(Name.size() <= ExtLength || LowerAscii(Name.substr(Name.size() - ExtLength)) != pExt)
			{
				continue;
			}
			const std::string Id = Name.substr(0, Name.size() - ExtLength);
			if(!IsSafeId(Id))
			{
				continue;
			}
			const std::string FilePath = Dir + "/" + Name;
			if(!IsFile(FilePath))
			{
				continue;
			}
			SLocalResourceEntry Entry;
			Entry.m_Id = Id;
			Entry.m_Name = Id;
			Entry.m_Source = "local";
			Entry.m_FileSize = FileSizeOf(FilePath);
			Entry.m_UpdatedAt = FileMtimeMs(FilePath);
			const std::string MetaPath = Dir + "/" + Id + ".meta.json";
			const std::string MetaText = ReadWholeFile(MetaPath, 64 * 1024);
			if(!MetaText.empty())
			{
				const std::unique_ptr<json_value, decltype(&json_value_free)> pMeta(
					JsonParse(reinterpret_cast<const json_char *>(MetaText.data()), MetaText.size()),
					json_value_free);
				if(pMeta && pMeta->type == json_object)
				{
					const std::string MetaName = JsonGetString(*pMeta, "name");
					if(!MetaName.empty())
					{
						Entry.m_Name = MetaName;
					}
					Entry.m_Author = JsonGetString(*pMeta, "author");
					const std::string Source = JsonGetString(*pMeta, "source");
					if(Source == "workshop" || Source == "local")
					{
						Entry.m_Source = Source;
					}
					Entry.m_WorkshopHash = JsonGetString(*pMeta, "workshopHash");
					const int64_t UpdatedAt = JsonGetInt64(*pMeta, "updatedAt", 0);
					if(UpdatedAt > 0)
					{
						Entry.m_UpdatedAt = UpdatedAt;
					}
				}
			}
			Entry.m_Active = Id == ActiveId;
			Entry.m_FileRel = std::string("assets/library/") + g_aSlots[SlotIndex].m_pFolder + "/" + Name;
			Entry.m_PreviewRel = IsFile(Dir + "/" + Id + ".webp") ? std::string("assets/library/") + g_aSlots[SlotIndex].m_pFolder + "/" + Id + ".webp" : std::string();
			Result.push_back(std::move(Entry));
		}
		closedir(pDir);
		std::sort(Result.begin(), Result.end(), [](const SLocalResourceEntry &A, const SLocalResourceEntry &B) {
			if(A.m_Active != B.m_Active)
			{
				return A.m_Active;
			}
			return A.m_UpdatedAt > B.m_UpdatedAt;
		});
		return Result;
	}

	std::vector<SLocalResourceEntry> CQmResourceService::ListEntries(int SlotIndex) const
	{
		EnsureMigrated(SlotIndex);
		return ListEntriesRaw(SlotIndex);
	}

	void CQmResourceService::EnsureMigrated(int SlotIndex) const
	{
		if(m_UserRoot.empty() || SlotIndex < 0 || SlotIndex >= static_cast<int>(sizeof(g_aSlots) / sizeof(g_aSlots[0])))
		{
			return;
		}
		const std::string ActivePath = ActiveFilePath(SlotIndex);
		if(!IsFile(ActivePath))
		{
			return;
		}
		const std::string Dir = SlotDir(SlotIndex);
		MakeDirs(Dir);
		const std::string Ext = g_aSlots[SlotIndex].m_IsMap ? "map" : "png";
		const std::string ExistingId = ActiveIdOf(Dir, SlotIndex);
		const std::vector<SLocalResourceEntry> Entries = ListEntriesRaw(SlotIndex);
		if(!ExistingId.empty() && IsFile(Dir + "/" + ExistingId + "." + Ext))
		{
			return;
		}
		std::string Bytes;
		const size_t Limit = g_aSlots[SlotIndex].m_IsMap ? MAX_MAP_BYTES : MAX_TEXTURE_BYTES;
		if(!ReadFileBounded(ActivePath, Limit, &Bytes) || Bytes.empty())
		{
			return;
		}
		const SHA256_DIGEST Digest = sha256(Bytes.data(), Bytes.size());
		char aSha[SHA256_MAXSTRSIZE];
		sha256_str(Digest, aSha, sizeof(aSha));
		const std::string ShaHex = aSha;
		for(const SLocalResourceEntry &Entry : Entries)
		{
			bool Match = !Entry.m_WorkshopHash.empty() && ShaHex.rfind(LowerAscii(Entry.m_WorkshopHash), 0) == 0;
			if(!Match)
			{
				std::string Candidate;
				if(ReadFileBounded(Dir + "/" + Entry.m_Id + "." + Ext, Limit, &Candidate) && Candidate.size() == Bytes.size())
				{
					const SHA256_DIGEST CandidateDigest = sha256(Candidate.data(), Candidate.size());
					char aCandidateSha[SHA256_MAXSTRSIZE];
					sha256_str(CandidateDigest, aCandidateSha, sizeof(aCandidateSha));
					Match = ShaHex == aCandidateSha;
				}
			}
			if(Match)
			{
				WriteWholeFileAtomic(Dir + "/.active", Entry.m_Id);
				return;
			}
		}
		const std::string MigratedId = "local-" + ShaHex.substr(0, 12);
		const std::string MigratedName = std::string("当前本地") + g_aSlots[SlotIndex].m_pLabel;
		if(SaveEntry(SlotIndex, MigratedId, MigratedName, "", "local", "", Bytes, nullptr))
		{
			WriteWholeFileAtomic(Dir + "/.active", MigratedId);
		}
	}

	bool CQmResourceService::FindWorkshopEntry(int SlotIndex, const std::string &Hash, std::string *pId) const
	{
		const std::vector<SLocalResourceEntry> Entries = ListEntries(SlotIndex);
		const std::string WantedId = "ws-" + LowerAscii(Hash);
		for(const SLocalResourceEntry &Entry : Entries)
		{
			if(Entry.m_Id == WantedId || LowerAscii(Entry.m_WorkshopHash) == LowerAscii(Hash))
			{
				if(pId != nullptr)
				{
					*pId = Entry.m_Id;
				}
				return true;
			}
		}
		return false;
	}

	bool CQmResourceService::SaveEntry(int SlotIndex, const std::string &Id, const std::string &Name, const std::string &Author, const std::string &Source, const std::string &WorkshopHash, const std::string &Bytes, const std::string *pPreviewBytes)
		const
	{
		if(!IsSafeId(Id) || m_UserRoot.empty())
		{
			return false;
		}
		const std::string Dir = SlotDir(SlotIndex);
		if(!MakeDirs(Dir))
		{
			return false;
		}
		const char *pExt = g_aSlots[SlotIndex].m_IsMap ? "map" : "png";
		if(!WriteWholeFileAtomic(Dir + "/" + Id + "." + pExt, Bytes))
		{
			return false;
		}
		if(pPreviewBytes != nullptr && !pPreviewBytes->empty())
		{
			WriteWholeFileAtomic(Dir + "/" + Id + ".webp", *pPreviewBytes);
		}
		std::string Meta = "{\"name\": ";
		AppendJsonString(&Meta, Name);
		Meta.append(", \"author\": ");
		AppendJsonString(&Meta, Author);
		Meta.append(", \"source\": ");
		AppendJsonString(&Meta, Source);
		Meta.append(", \"workshopHash\": ");
		AppendJsonString(&Meta, WorkshopHash);
		char aBuffer[64];
		std::snprintf(aBuffer, sizeof(aBuffer), ", \"updatedAt\": %lld}", static_cast<long long>(NowMs()));
		Meta.append(aBuffer);
		return WriteWholeFileAtomic(Dir + "/" + Id + ".meta.json", Meta);
	}

	bool CQmResourceService::StageActive(int SlotIndex, const std::string &Id)
	{
		const std::string Dir = SlotDir(SlotIndex);
		const char *pExt = g_aSlots[SlotIndex].m_IsMap ? "map" : "png";
		const std::string SourcePath = Dir + "/" + Id + "." + pExt;
		std::string Bytes;
		if(!ReadFileBounded(SourcePath, MAX_MAP_BYTES, &Bytes) || Bytes.empty())
		{
			return false;
		}
		const std::string TargetPath = ActiveFilePath(SlotIndex);
		if(!WriteWholeFileAtomic(TargetPath, Bytes))
		{
			return false;
		}
		return WriteWholeFileAtomic(Dir + "/.active", Id);
	}

	void CQmResourceService::RefreshCatalog()
	{
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_Job != EJob::NONE || m_Shutdown.load(std::memory_order_acquire))
			{
				return;
			}
			m_Job = EJob::CATALOG;
			m_HasJob = true;
			m_Loading = true;
			if(!m_Thread.joinable())
			{
				m_Thread = std::thread([this]() { Run(); });
			}
			m_Condition.notify_all();
		}
	}

	QmSpectatorStatus CQmResourceService::Download(const char *pHash)
	{
		if(pHash == nullptr || pHash[0] == '\0')
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_Job != EJob::NONE || m_Shutdown.load(std::memory_order_acquire))
			{
				return QM_SPECTATOR_STATUS_BUSY;
			}
			bool Found = false;
			for(const SWorkshopEntry &Entry : m_Entries)
			{
				if(LowerAscii(Entry.m_Hash) == LowerAscii(pHash))
				{
					Found = true;
					break;
				}
			}
			if(!Found)
			{
				return QM_SPECTATOR_STATUS_NOT_FOUND;
			}
			m_Job = EJob::DOWNLOAD;
			m_Loading = true;
			m_JobHash = pHash;
			m_HasJob = true;
			if(!m_Thread.joinable())
			{
				m_Thread = std::thread([this]() { Run(); });
			}
			m_Condition.notify_all();
		}
		return QM_SPECTATOR_STATUS_OK;
	}

	void CQmResourceService::Run()
	{
		for(;;)
		{
			EJob Job = EJob::NONE;
			std::string Hash;
			std::string Url;
			{
				std::unique_lock<std::mutex> Lock(m_Mutex);
				m_Condition.wait(Lock, [this]() { return m_Shutdown.load(std::memory_order_acquire) || m_HasJob; });
				if(m_Shutdown.load(std::memory_order_acquire))
				{
					return;
				}
				Job = m_Job;
				Hash = m_JobHash;
				Url = m_JobUrl;
				m_HasJob = false;
				m_Job = EJob::NONE;
				m_JobHash.clear();
				m_JobUrl.clear();
				m_Cancel.store(false, std::memory_order_release);
			}
			if(Job == EJob::CATALOG)
			{
				FetchCatalog();
			}
			else if(Job == EJob::DOWNLOAD)
			{
				FetchDownload(Hash);
			}
			else if(Job == EJob::PREVIEW)
			{
				FetchPreview(Hash, Url);
			}
			{
				const std::lock_guard<std::mutex> Lock(m_Mutex);
				m_Loading = false;
				m_Revision++;
			}
		}
	}

	void CQmResourceService::FetchCatalog()
	{
		std::string Error;
		std::vector<SWorkshopEntry> Entries;
		std::string WorkshopDir;
		std::string CacheDir;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			WorkshopDir = m_WorkshopDir;
			CacheDir = m_CacheDir;
		}
		bool HaveEntries = false;
		std::string CachedResponse;
		std::string CachedVersion;
		if(!WorkshopDir.empty())
		{
			const std::string CacheText = ReadWholeFile(WorkshopDir + "/catalog.json", MAX_CATALOG_BYTES + 1024 * 1024);
			if(!CacheText.empty())
			{
				const std::unique_ptr<json_value, decltype(&json_value_free)> pCache(
					JsonParse(reinterpret_cast<const json_char *>(CacheText.data()), CacheText.size()),
					json_value_free);
				if(pCache && pCache->type == json_object)
				{
					CachedVersion = JsonGetString(*pCache, "version");
					CachedResponse = JsonGetString(*pCache, "responseText");
				}
			}
		}

		// 先发布本地缓存目录，进页即可显示上次条目，后台刷新完成再替换。
		if(!CachedResponse.empty())
		{
			std::vector<SWorkshopEntry> CachedEntries;
			if(ParseWorkshopCatalogJson(CachedResponse, &CachedEntries))
			{
				const std::lock_guard<std::mutex> Lock(m_Mutex);
				m_Entries = std::move(CachedEntries);
				m_Revision++;
			}
		}

		std::string MetaVersion;
		{
			std::string Body;
			std::string FetchError;
			const std::string Url = std::string(WORKSHOP_BASE_URL) + "/meta";
			if(FetchJson(Url.c_str(), 128 * 1024, 8000, &m_Cancel, m_CaBundlePath.c_str(), &Body, &FetchError))
			{
				const std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
					JsonParse(reinterpret_cast<const json_char *>(Body.data()), Body.size()),
					json_value_free);
				if(pRoot && pRoot->type == json_object)
				{
					const json_value &Data = (*pRoot)["data"];
					if(Data.type == json_object)
					{
						MetaVersion = JsonGetString(Data, "version");
					}
				}
			}
			if(MetaVersion.empty())
			{
				Error = FetchError.empty() ? "无法获取工坊目录版本" : FetchError;
			}
		}

		std::string ResponseText;
		if(!MetaVersion.empty() && MetaVersion == CachedVersion && !CachedResponse.empty())
		{
			ResponseText = CachedResponse;
		}
		else if(!MetaVersion.empty())
		{
			std::string Body;
			std::string FetchError;
			const std::string Url = std::string(WORKSHOP_BASE_URL) + "/textures";
			if(FetchJson(Url.c_str(), MAX_CATALOG_BYTES, 12000, &m_Cancel, m_CaBundlePath.c_str(), &Body, &FetchError))
			{
				ResponseText = Body;
				if(!WorkshopDir.empty() && MakeDirs(WorkshopDir))
				{
					std::string CacheText = "{\"version\": ";
					AppendJsonString(&CacheText, MetaVersion);
					CacheText.append(", \"responseText\": ");
					AppendJsonString(&CacheText, ResponseText);
					CacheText.append("}");
					WriteWholeFileAtomic(WorkshopDir + "/catalog.json", CacheText);
				}
			}
			else
			{
				Error = FetchError;
			}
		}

		if(!ResponseText.empty() && ParseWorkshopCatalogJson(ResponseText, &Entries))
		{
			HaveEntries = true;
			if(Error.empty())
			{
				Error.clear();
			}
		}
		else if(!CachedResponse.empty() && ParseWorkshopCatalogJson(CachedResponse, &Entries))
		{
			HaveEntries = true;
			if(Error.empty())
			{
				Error = "使用本地缓存目录";
			}
		}

		if(HaveEntries)
		{
			// 先发布条目本身、下载量后补，避免 assets 请求拖住目录可见性。
			{
				const std::lock_guard<std::mutex> Lock(m_Mutex);
				m_Entries = Entries;
				m_Revision++;
			}
			std::string AssetsBody;
			std::string AssetsError;
			const std::string Url = std::string(WORKSHOP_BASE_URL) + "/assets";
			if(FetchJson(Url.c_str(), MAX_CATALOG_BYTES, 12000, &m_Cancel, m_CaBundlePath.c_str(), &AssetsBody, &AssetsError))
			{
				std::vector<std::pair<std::string, int32_t>> Downloads;
				if(ParseWorkshopDownloadsJson(AssetsBody, &Downloads) && !Downloads.empty())
				{
					for(const auto &Pair : Downloads)
					{
						for(SWorkshopEntry &Entry : Entries)
						{
							if(Entry.m_Key == Pair.first)
							{
								Entry.m_Downloads = Pair.second;
								break;
							}
						}
					}
				}
			}
		}

		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(HaveEntries)
			{
				m_Entries = std::move(Entries);
			}
			m_Error = Error;
			m_Revision++;
		}
	}

	void CQmResourceService::FetchDownload(std::string Hash)
	{
		SWorkshopEntry Entry;
		bool Found = false;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			for(const SWorkshopEntry &Candidate : m_Entries)
			{
				if(LowerAscii(Candidate.m_Hash) == LowerAscii(Hash))
				{
					Entry = Candidate;
					Found = true;
					break;
				}
			}
		}
		std::string Error;
		if(!Found)
		{
			Error = "工坊目录中未找到该资源";
		}
		const int SlotIndex = Found ? TextureSlotIndexByCategory(Entry.m_Category) : -1;
		std::string Bytes;
		if(Error.empty() && SlotIndex < 0)
		{
			Error = "未知资源分类";
		}
		if(Error.empty())
		{
			std::string FetchError;
			const size_t Limit = g_aSlots[SlotIndex].m_IsMap ? MAX_MAP_BYTES : MAX_TEXTURE_BYTES;
			if(!FetchJson(Entry.m_Original.c_str(), Limit, 15000, &m_Cancel, m_CaBundlePath.c_str(), &Bytes, &FetchError) || Bytes.empty())
			{
				Error = FetchError.empty() ? "下载失败" : FetchError;
			}
		}
		if(Error.empty())
		{
			const SHA256_DIGEST Digest = sha256(Bytes.data(), Bytes.size());
			char aSha[SHA256_MAXSTRSIZE];
			sha256_str(Digest, aSha, sizeof(aSha));
			if(std::string(aSha).rfind(LowerAscii(Entry.m_Hash), 0) != 0)
			{
				Error = "工坊资源校验失败";
			}
		}
		if(Error.empty())
		{
			ValidateSlotBytes(SlotIndex, Bytes, &Error);
		}
		if(Error.empty())
		{
			std::string PreviewBytes;
			const std::string *pPreview = nullptr;
			if(!Entry.m_Preview.empty())
			{
				std::string PreviewError;
				if(FetchJson(Entry.m_Preview.c_str(), MAX_PREVIEW_BYTES, 10000, &m_Cancel, m_CaBundlePath.c_str(), &PreviewBytes, &PreviewError) && !PreviewBytes.empty())
				{
					pPreview = &PreviewBytes;
				}
			}
			const std::string Id = "ws-" + LowerAscii(Entry.m_Hash);
			if(!SaveEntry(SlotIndex, Id, Entry.m_Name, Entry.m_Author, "workshop", Entry.m_Hash, Bytes, pPreview))
			{
				Error = "无法保存到本地资源库";
			}
		}
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			m_Error = Error;
			m_Revision++;
		}
	}

	QmSpectatorStatus CQmResourceService::Apply(int SlotIndex, const char *pId)
	{
		if(SlotIndex < 0 || SlotIndex >= static_cast<int>(sizeof(g_aSlots) / sizeof(g_aSlots[0])) || pId == nullptr || !IsSafeId(pId))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_UserRoot.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		{
			const char *pExt = g_aSlots[SlotIndex].m_IsMap ? "map" : "png";
			std::string Bytes;
			const size_t Limit = g_aSlots[SlotIndex].m_IsMap ? MAX_MAP_BYTES : MAX_TEXTURE_BYTES;
			if(!ReadFileBounded(SlotDir(SlotIndex) + "/" + pId + "." + pExt, Limit, &Bytes) || Bytes.empty())
			{
				return QM_SPECTATOR_STATUS_NOT_FOUND;
			}
			std::string ValidationError;
			if(!ValidateSlotBytes(SlotIndex, Bytes, &ValidationError))
			{
				return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			}
		}
		if(!StageActive(SlotIndex, pId))
		{
			return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		}
		m_Revision++;
		return QM_SPECTATOR_STATUS_OK;
	}

	QmSpectatorStatus CQmResourceService::ClearPointer(int SlotIndex)
	{
		if(SlotIndex < 0 || SlotIndex >= static_cast<int>(sizeof(g_aSlots) / sizeof(g_aSlots[0])))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_UserRoot.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		std::remove((SlotDir(SlotIndex) + "/.active").c_str());
		m_Revision++;
		return QM_SPECTATOR_STATUS_OK;
	}

	QmSpectatorStatus CQmResourceService::ClearActive(int SlotIndex)
	{
		if(SlotIndex < 0 || SlotIndex >= static_cast<int>(sizeof(g_aSlots) / sizeof(g_aSlots[0])))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_UserRoot.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::string TargetPath = ActiveFilePath(SlotIndex);
		if(IsFile(TargetPath))
		{
			std::remove(TargetPath.c_str());
		}
		std::remove((SlotDir(SlotIndex) + "/.active").c_str());
		m_Revision++;
		return QM_SPECTATOR_STATUS_OK;
	}

	QmSpectatorStatus CQmResourceService::Delete(int SlotIndex, const char *pId)
	{
		if(SlotIndex < 0 || SlotIndex >= static_cast<int>(sizeof(g_aSlots) / sizeof(g_aSlots[0])) || pId == nullptr || !IsSafeId(pId))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_UserRoot.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::string Dir = SlotDir(SlotIndex);
		const char *pExt = g_aSlots[SlotIndex].m_IsMap ? "map" : "png";
		const bool WasActive = ActiveIdOf(Dir, SlotIndex) == pId;
		std::remove((Dir + "/" + pId + "." + pExt).c_str());
		std::remove((Dir + "/" + pId + ".meta.json").c_str());
		std::remove((Dir + "/" + pId + ".webp").c_str());
		if(WasActive)
		{
			const std::string TargetPath = ActiveFilePath(SlotIndex);
			if(IsFile(TargetPath))
			{
				std::remove(TargetPath.c_str());
			}
			std::remove((Dir + "/.active").c_str());
		}
		m_Revision++;
		return QM_SPECTATOR_STATUS_OK;
	}

	QmSpectatorStatus CQmResourceService::LocalPath(int SlotIndex, const char *pId, int Kind, std::string *pOutPath) const
	{
		if(SlotIndex < 0 || SlotIndex >= static_cast<int>(sizeof(g_aSlots) / sizeof(g_aSlots[0])) ||
			pId == nullptr || pOutPath == nullptr || !IsSafeId(pId) || (Kind != 0 && Kind != 1))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		*pOutPath = "";
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_UserRoot.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		for(const SLocalResourceEntry &Entry : ListEntries(SlotIndex))
		{
			if(Entry.m_Id == pId)
			{
				const std::string Rel = Kind == 1 ? Entry.m_PreviewRel : Entry.m_FileRel;
				if(!Rel.empty())
				{
					const std::string Path = m_UserRoot + "/" + Rel;
					if(IsFile(Path))
					{
						*pOutPath = Path;
					}
				}
				return QM_SPECTATOR_STATUS_OK;
			}
		}
		return QM_SPECTATOR_STATUS_NOT_FOUND;
	}

	QmSpectatorStatus CQmResourceService::PreviewPath(const char *pHash, const char *pUrl, std::string *pOutPath) const
	{
		if(pHash == nullptr || pUrl == nullptr || pOutPath == nullptr || pHash[0] == '\0' || pUrl[0] == '\0')
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::string SafeHash = LowerAscii(pHash);
		if(!IsSafeId(SafeHash))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		std::string WorkshopDir;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			WorkshopDir = m_WorkshopDir;
		}
		if(WorkshopDir.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const std::string Path = WorkshopDir + "/preview/" + SafeHash + ".webp";
		if(!IsFile(Path))
		{
			const_cast<CQmResourceService *>(this)->QueuePreview(SafeHash, pUrl);
			*pOutPath = "";
			return QM_SPECTATOR_STATUS_OK;
		}
		*pOutPath = Path;
		return QM_SPECTATOR_STATUS_OK;
	}

	void CQmResourceService::QueuePreview(const std::string &Hash, const std::string &Url)
	{
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_Shutdown.load(std::memory_order_acquire))
			{
				return;
			}
			// Single-slot queue: previews are best-effort thumbnails and may be
			// dropped while a catalog/download job or another preview runs;
			// shells re-request on their next poll.
			if(m_Job != EJob::NONE)
			{
				return;
			}
			m_Job = EJob::PREVIEW;
			m_JobHash = Hash;
			m_JobUrl = Url;
			m_HasJob = true;
			if(!m_Thread.joinable())
			{
				m_Thread = std::thread([this]() { Run(); });
			}
			m_Condition.notify_all();
		}
	}

	void CQmResourceService::FetchPreview(std::string Hash, std::string Url)
	{
		std::string WorkshopDir;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			WorkshopDir = m_WorkshopDir;
		}
		if(WorkshopDir.empty())
		{
			return;
		}
		const std::string PreviewDir = WorkshopDir + "/preview";
		if(!MakeDirs(PreviewDir))
		{
			return;
		}
		const std::string Path = PreviewDir + "/" + Hash + ".webp";
		if(IsFile(Path))
		{
			return;
		}
		std::string Bytes;
		std::string Error;
		if(!FetchJson(Url.c_str(), MAX_PREVIEW_BYTES, 10000, &m_Cancel, m_CaBundlePath.c_str(), &Bytes, &Error) || Bytes.empty())
		{
			return;
		}
		if(!WriteWholeFileAtomic(Path, Bytes))
		{
			return;
		}
		DIR *pDir = opendir(PreviewDir.c_str());
		if(pDir != nullptr)
		{
			std::vector<std::pair<int64_t, std::string>> Files;
			struct dirent *pDirEntry = nullptr;
			while((pDirEntry = readdir(pDir)) != nullptr)
			{
				const std::string Name = pDirEntry->d_name;
				if(Name.size() > 5 && LowerAscii(Name.substr(Name.size() - 5)) == ".webp")
				{
					const std::string Candidate = PreviewDir + "/" + Name;
					Files.emplace_back(FileMtimeMs(Candidate), Candidate);
				}
			}
			closedir(pDir);
			std::sort(Files.begin(), Files.end(), [](const std::pair<int64_t, std::string> &A, const std::pair<int64_t, std::string> &B) { return A.first > B.first; });
			for(size_t i = 160; i < Files.size(); i++)
			{
				std::remove(Files[i].second.c_str());
			}
		}
	}

	QmSpectatorStatus CQmResourceService::Import(int SlotIndex, const char *pSourcePath, const char *pDisplayName)
	{
		if(SlotIndex < 0 || SlotIndex >= static_cast<int>(sizeof(g_aSlots) / sizeof(g_aSlots[0])) || pSourcePath == nullptr || pSourcePath[0] == '\0')
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		std::string Bytes;
		const size_t Limit = g_aSlots[SlotIndex].m_IsMap ? MAX_MAP_BYTES : MAX_TEXTURE_BYTES;
		if(!ReadFileBounded(pSourcePath, Limit, &Bytes) || Bytes.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		std::string Error;
		if(!ValidateSlotBytes(SlotIndex, Bytes, &Error))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const SHA256_DIGEST Digest = sha256(Bytes.data(), Bytes.size());
		char aSha[SHA256_MAXSTRSIZE];
		sha256_str(Digest, aSha, sizeof(aSha));
		char aId[96];
		std::snprintf(aId, sizeof(aId), "imp-%.*s-%04x", 12, aSha, static_cast<unsigned>(NowMs() & 0xFFFF));
		std::string Name = pDisplayName != nullptr ? Trimmed(pDisplayName) : std::string();
		if(Name.empty())
		{
			Name = "本地导入";
		}
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(!SaveEntry(SlotIndex, aId, Name, "", "local", "", Bytes, nullptr))
		{
			return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		}
		m_Revision++;
		return QM_SPECTATOR_STATUS_OK;
	}

} // namespace qm_spectator_api
