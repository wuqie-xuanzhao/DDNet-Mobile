#include "resource_library.h"
#include "spectator_util.h"

#include <algorithm>
#include <cstdio>
#include <set>

namespace
{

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

} // namespace

namespace qm_spectator_api
{

	std::string CQmResourceService::CatalogJson() const
	{
		std::vector<SWorkshopEntry> Entries;
		std::string Error;
		bool Loading = false;
		uint64_t Revision = 0;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			Entries = m_Entries;
			Error = m_Error;
			Loading = m_Loading;
			Revision = m_Revision;
		}
		// Downloaded/active flags are computed from disk per slot once.
		std::set<std::string> DownloadedIds;
		std::set<std::string> ActiveIds;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(!m_UserRoot.empty())
			{
				for(size_t Slot = 0; Slot < TextureSlotCount(); Slot++)
				{
					const int SlotIndex = static_cast<int>(Slot);
					for(const SLocalResourceEntry &Local : ListEntries(SlotIndex))
					{
						DownloadedIds.insert(LowerAscii(Local.m_WorkshopHash) + "@" + TextureSlots(nullptr)[Slot].m_pFolder);
						if(Local.m_Active)
						{
							ActiveIds.insert(Local.m_WorkshopHash);
						}
					}
				}
			}
		}
		std::string Out = "{\"revision\": ";
		Out.append(std::to_string(Revision));
		Out.append(", \"loading\": ");
		Out.append(Loading ? "true" : "false");
		Out.append(", \"error\": ");
		AppendJsonString(&Out, Error);
		Out.append(", \"entries\": [");
		bool First = true;
		for(const SWorkshopEntry &Entry : Entries)
		{
			if(!First)
			{
				Out.append(", ");
			}
			First = false;
			const int SlotIndex = TextureSlotIndexByCategory(Entry.m_Category);
			const std::string Folder = SlotIndex >= 0 ? TextureSlots(nullptr)[SlotIndex].m_pFolder : "";
			const bool Downloaded = DownloadedIds.count(LowerAscii(Entry.m_Hash) + "@" + Folder) > 0;
			const bool Active = ActiveIds.count(Entry.m_Hash) > 0;
			Out.append("{");
			AppendJsonField(&Out, "key", Entry.m_Key);
			Out.append(", ");
			AppendJsonField(&Out, "name", Entry.m_Name);
			Out.append(", ");
			AppendJsonField(&Out, "author", Entry.m_Author);
			Out.append(", ");
			AppendJsonField(&Out, "hash", Entry.m_Hash);
			Out.append(", ");
			AppendJsonField(&Out, "category", Entry.m_Category);
			Out.append(", ");
			AppendJsonField(&Out, "folder", Folder);
			Out.append(", ");
			AppendJsonField(&Out, "original", Entry.m_Original);
			Out.append(", ");
			AppendJsonField(&Out, "preview", Entry.m_Preview);
			Out.append(", ");
			AppendJsonField(&Out, "ext", Entry.m_Ext);
			char aBuffer[64];
			std::snprintf(aBuffer, sizeof(aBuffer), ", \"downloads\": %d, \"downloaded\": %s, \"active\": %s}",
				Entry.m_Downloads, Downloaded ? "true" : "false", Active ? "true" : "false");
			Out.append(aBuffer);
		}
		Out.append("]}");
		return Out;
	}

	std::string CQmResourceService::LibraryJson() const
	{
		std::lock_guard<std::mutex> Lock(m_Mutex);
		std::string Out = "{\"slots\": [";
		bool FirstSlot = true;
		for(size_t Slot = 0; Slot < TextureSlotCount(); Slot++)
		{
			if(!FirstSlot)
			{
				Out.append(", ");
			}
			FirstSlot = false;
			const int SlotIndex = static_cast<int>(Slot);
			const std::vector<SLocalResourceEntry> Entries = m_UserRoot.empty() ? std::vector<SLocalResourceEntry>() : ListEntries(SlotIndex);
			Out.append("{");
			AppendJsonField(&Out, "folder", TextureSlots(nullptr)[Slot].m_pFolder);
			Out.append(", ");
			AppendJsonField(&Out, "label", TextureSlots(nullptr)[Slot].m_pLabel);
			char aBuffer[64];
			std::snprintf(aBuffer, sizeof(aBuffer), ", \"index\": %d, \"isMap\": %s, \"entries\": [",
				SlotIndex, TextureSlots(nullptr)[Slot].m_IsMap ? "true" : "false");
			Out.append(aBuffer);
			bool First = true;
			for(const SLocalResourceEntry &Entry : Entries)
			{
				if(!First)
				{
					Out.append(", ");
				}
				First = false;
				Out.append("{");
				AppendJsonField(&Out, "id", Entry.m_Id);
				Out.append(", ");
				AppendJsonField(&Out, "name", Entry.m_Name);
				Out.append(", ");
				AppendJsonField(&Out, "author", Entry.m_Author);
				Out.append(", ");
				AppendJsonField(&Out, "source", Entry.m_Source);
				Out.append(", ");
				AppendJsonField(&Out, "hash", Entry.m_WorkshopHash);
				Out.append(", ");
				AppendJsonField(&Out, "file", Entry.m_FileRel);
				Out.append(", ");
				AppendJsonField(&Out, "preview", Entry.m_PreviewRel);
				std::snprintf(aBuffer, sizeof(aBuffer), ", \"size\": %lld, \"updatedAt\": %lld, \"active\": %s}",
					static_cast<long long>(Entry.m_FileSize), static_cast<long long>(Entry.m_UpdatedAt), Entry.m_Active ? "true" : "false");
				Out.append(aBuffer);
			}
			Out.append("]}");
		}
		Out.append("]}");
		return Out;
	}

} // namespace qm_spectator_api
