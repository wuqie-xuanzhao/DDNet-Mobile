#include "builtin_audio_files.h"
#include "resource_library.h"
#include "spectator_util.h"

#include <dirent.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <zlib.h>
#ifdef _WIN32
#include <direct.h>
#endif

extern "C" {
#include <wavpack.h>
}

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <memory>
#include <random>
#include <set>
#include <utility>

namespace
{

	constexpr size_t MAX_SOUND_ZIP_BYTES = 64 * 1024 * 1024;
	constexpr size_t MAX_SOUND_ENTRY_BYTES = 4 * 1024 * 1024;
	constexpr int64_t MAX_SOUND_TOTAL_BYTES = 32 * 1024 * 1024;
	constexpr int64_t MAX_SOUND_DECODED_SAMPLES = 16 * 1024 * 1024;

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

	bool IsDirectoryPath(const std::string &Path)
	{
		struct stat Statbuf{};
		return stat(Path.c_str(), &Statbuf) == 0 && S_ISDIR(Statbuf.st_mode);
	}

	bool IsRegularFile(const std::string &Path)
	{
		struct stat Statbuf{};
		return stat(Path.c_str(), &Statbuf) == 0 && S_ISREG(Statbuf.st_mode);
	}

	void RemoveTree(const std::string &Path)
	{
		DIR *pDir = opendir(Path.c_str());
		if(pDir == nullptr)
		{
			std::remove(Path.c_str());
			return;
		}
		struct dirent *pEntry = nullptr;
		while((pEntry = readdir(pDir)) != nullptr)
		{
			const std::string Name = pEntry->d_name;
			if(Name == "." || Name == "..")
			{
				continue;
			}
			RemoveTree(Path + "/" + Name);
		}
		closedir(pDir);
		rmdir(Path.c_str());
	}

	bool WriteAtomic(const std::string &Path, const std::string &Bytes)
	{
		const size_t Slash = Path.find_last_of('/');
		if(Slash != std::string::npos)
		{
			MakeDirs(Path.substr(0, Slash));
		}
		return qm_spectator_api::WriteFileAtomic(Path, Bytes);
	}

	bool IsUuidShape(const std::string &Value)
	{
		if(Value.size() != 36)
		{
			return false;
		}
		for(size_t i = 0; i < Value.size(); i++)
		{
			const char Ch = Value[i];
			if(i == 8 || i == 13 || i == 18 || i == 23)
			{
				if(Ch != '-')
				{
					return false;
				}
			}
			else if(!((Ch >= '0' && Ch <= '9') || (Ch >= 'a' && Ch <= 'f') || (Ch >= 'A' && Ch <= 'F')))
			{
				return false;
			}
		}
		return true;
	}

	std::string MakeUuid()
	{
		static std::mt19937_64 Generator([]() {
			std::random_device Device;
			const uint64_t Seed = (static_cast<uint64_t>(Device()) << 32) ^ Device() ^
					      static_cast<uint64_t>(std::chrono::steady_clock::now().time_since_epoch().count());
			return Seed;
		}());
		unsigned char aBytes[16];
		for(unsigned char &Byte : aBytes)
		{
			Byte = static_cast<unsigned char>(Generator() & 0xFF);
		}
		aBytes[6] = static_cast<unsigned char>((aBytes[6] & 0x0F) | 0x40);
		aBytes[8] = static_cast<unsigned char>((aBytes[8] & 0x3F) | 0x80);
		char aBuffer[40];
		std::snprintf(aBuffer, sizeof(aBuffer),
			"%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
			aBytes[0], aBytes[1], aBytes[2], aBytes[3], aBytes[4], aBytes[5], aBytes[6], aBytes[7],
			aBytes[8], aBytes[9], aBytes[10], aBytes[11], aBytes[12], aBytes[13], aBytes[14], aBytes[15]);
		return aBuffer;
	}

	struct SWavReader
	{
		const char *m_pBuffer;
		int m_Size;
		int m_Position = 0;

		SWavReader(const void *pBuffer, int Size) :
			m_pBuffer(static_cast<const char *>(pBuffer)),
			m_Size(Size)
		{
		}

		static int ReadData(void *pId, void *pBuffer, int Size)
		{
			SWavReader *pReader = static_cast<SWavReader *>(pId);
			int ChunkSize = std::min(Size, pReader->m_Size - pReader->m_Position);
			if(ChunkSize > 0)
			{
				std::memcpy(pBuffer, pReader->m_pBuffer + pReader->m_Position, ChunkSize);
				pReader->m_Position += ChunkSize;
			}
			return ChunkSize;
		}

		static int CanSeek(void *pId)
		{
			(void)pId;
			return 1;
		}

		static int SetPosAbs(void *pId, uint32_t Position)
		{
			SWavReader *pReader = static_cast<SWavReader *>(pId);
			if(Position > static_cast<uint32_t>(pReader->m_Size))
			{
				return -1;
			}
			pReader->m_Position = static_cast<int>(Position);
			return 0;
		}

		static int SetPosRel(void *pId, int32_t Delta, int Mode)
		{
			SWavReader *pReader = static_cast<SWavReader *>(pId);
			const int64_t Base = Mode == SEEK_SET ? 0 : (Mode == SEEK_CUR ? pReader->m_Position : pReader->m_Size);
			const int64_t Position = Base + Delta;
			if(Position < 0 || Position > pReader->m_Size)
			{
				return -1;
			}
			pReader->m_Position = static_cast<int>(Position);
			return 0;
		}

		static unsigned int GetPos(void *pId)
		{
			return static_cast<SWavReader *>(pId)->m_Position;
		}

		static unsigned int GetLength(void *pId)
		{
			return static_cast<SWavReader *>(pId)->m_Size;
		}

		static int PushBackByte(void *pId, int Char)
		{
			(void)Char;
			static_cast<SWavReader *>(pId)->m_Position -= 1;
			return 0;
		}
	};

	uint16_t ReadLe16(const unsigned char *pData)
	{
		return static_cast<uint16_t>(pData[0] | (pData[1] << 8));
	}

	uint32_t ReadLe32(const unsigned char *pData)
	{
		return static_cast<uint32_t>(pData[0]) | (static_cast<uint32_t>(pData[1]) << 8) |
		       (static_cast<uint32_t>(pData[2]) << 16) | (static_cast<uint32_t>(pData[3]) << 24);
	}

	bool InflateZipEntry(const unsigned char *pData, size_t Size, uint16_t Method, size_t Limit, std::string *pOut)
	{
		pOut->clear();
		if(Method == 0)
		{
			if(Size > Limit)
			{
				return false;
			}
			pOut->assign(reinterpret_cast<const char *>(pData), Size);
			return true;
		}
		if(Method != 8 || Size == 0)
		{
			return false;
		}
		z_stream Stream{};
		Stream.next_in = const_cast<Bytef *>(pData);
		Stream.avail_in = static_cast<uInt>(Size);
		if(inflateInit2(&Stream, -MAX_WBITS) != Z_OK)
		{
			return false;
		}
		bool Ok = false;
		unsigned char aChunk[64 * 1024];
		for(;;)
		{
			Stream.next_out = aChunk;
			Stream.avail_out = static_cast<uInt>(sizeof(aChunk));
			const int Result = inflate(&Stream, Z_NO_FLUSH);
			const size_t Produced = sizeof(aChunk) - Stream.avail_out;
			if(pOut->size() + Produced > Limit)
			{
				break;
			}
			pOut->append(reinterpret_cast<const char *>(aChunk), Produced);
			if(Result == Z_STREAM_END)
			{
				Ok = true;
				break;
			}
			if(Result != Z_OK && Result != Z_BUF_ERROR)
			{
				break;
			}
			if(Result == Z_BUF_ERROR && Produced == 0)
			{
				break;
			}
		}
		inflateEnd(&Stream);
		return Ok;
	}

	bool IsBuiltinAudioFile(const std::string &Name)
	{
		for(size_t i = 0; i < g_BuiltinAudioFileCount; i++)
		{
			if(Name == g_aBuiltinAudioFiles[i])
			{
				return true;
			}
		}
		return false;
	}

} // namespace

namespace qm_spectator_api
{

	int64_t ValidateWavPackSamples(const std::string &Bytes)
	{
		if(Bytes.empty() || Bytes.size() > MAX_SOUND_ENTRY_BYTES)
		{
			return -1;
		}
		char aError[100];
		SWavReader Reader(Bytes.data(), static_cast<int>(Bytes.size()));
		WavpackStreamReader Callback = {};
		Callback.can_seek = SWavReader::CanSeek;
		Callback.get_length = SWavReader::GetLength;
		Callback.get_pos = SWavReader::GetPos;
		Callback.push_back_byte = SWavReader::PushBackByte;
		Callback.read_bytes = SWavReader::ReadData;
		Callback.set_pos_abs = SWavReader::SetPosAbs;
		Callback.set_pos_rel = SWavReader::SetPosRel;
		const std::unique_ptr<WavpackContext, decltype(&WavpackCloseFile)> pContext(
			WavpackOpenFileInputEx(&Callback, &Reader, nullptr, aError, 0, 0), WavpackCloseFile);
		if(!pContext)
		{
			return -1;
		}
		const int Channels = WavpackGetNumChannels(pContext.get());
		const unsigned Rate = WavpackGetSampleRate(pContext.get());
		const int64_t Frames = WavpackGetNumSamples64(pContext.get());
		if(Channels < 1 || Channels > 2 || Rate < 8000 || Rate > 384000 || Frames <= 0 ||
			Frames * Channels > 4 * 1024 * 1024 || Frames > 60LL * static_cast<int64_t>(Rate) ||
			WavpackGetBitsPerSample(pContext.get()) != 16)
		{
			return -1;
		}
		const int64_t Values = Frames * Channels;
		int32_t aBuffer[4096 * 2];
		for(int64_t Offset = 0; Offset < Frames;)
		{
			const uint32_t Count = static_cast<uint32_t>(std::min<int64_t>(4096, Frames - Offset));
			if(WavpackUnpackSamples(pContext.get(), aBuffer, Count) != Count || WavpackGetNumErrors(pContext.get()) != 0)
			{
				return -1;
			}
			Offset += Count;
		}
		return Values;
	}

	QmSpectatorStatus CQmResourceService::ImportSoundPack(const char *pSourcePath)
	{
		std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_UserRoot.empty() || pSourcePath == nullptr || pSourcePath[0] == '\0')
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		std::string Zip;
		if(!ReadFileBounded(pSourcePath, MAX_SOUND_ZIP_BYTES, &Zip) || Zip.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const unsigned char *pZip = reinterpret_cast<const unsigned char *>(Zip.data());
		const size_t Size = Zip.size();
		// Locate the End Of Central Directory record.
		if(Size < 22)
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		size_t EocdOffset = std::string::npos;
		const size_t SearchStart = Size > 66000 ? Size - 66000 : 0;
		for(size_t Pos = Size - 22;; Pos--)
		{
			if(ReadLe32(pZip + Pos) == 0x06054b50)
			{
				EocdOffset = Pos;
				break;
			}
			if(Pos == SearchStart)
			{
				break;
			}
		}
		if(EocdOffset == std::string::npos)
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		const uint32_t EntryCount = ReadLe16(pZip + EocdOffset + 10);
		const uint32_t CentralOffset = ReadLe32(pZip + EocdOffset + 16);
		if(EntryCount == 0 || EntryCount > 1024 || CentralOffset >= Size)
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}

		std::vector<std::pair<std::string, std::string>> Accepted;
		std::set<std::string> Seen;
		int64_t TotalBytes = 0;
		int64_t DecodedSamples = 0;
		size_t CentralPos = CentralOffset;
		for(uint32_t EntryIndex = 0; EntryIndex < EntryCount; EntryIndex++)
		{
			if(CentralPos + 46 > Size || ReadLe32(pZip + CentralPos) != 0x02014b50)
			{
				return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			}
			const uint16_t Method = ReadLe16(pZip + CentralPos + 10);
			const uint32_t CompressedSize = ReadLe32(pZip + CentralPos + 20);
			const uint16_t NameLength = ReadLe16(pZip + CentralPos + 28);
			const uint16_t ExtraLength = ReadLe16(pZip + CentralPos + 30);
			const uint16_t CommentLength = ReadLe16(pZip + CentralPos + 32);
			const uint32_t LocalOffset = ReadLe32(pZip + CentralPos + 42);
			const size_t NameOffset = CentralPos + 46;
			if(NameOffset + NameLength > Size ||
				static_cast<uint64_t>(LocalOffset) + 30 > Size ||
				ReadLe32(pZip + LocalOffset) != 0x04034b50)
			{
				return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			}
			const std::string EntryName(reinterpret_cast<const char *>(pZip + NameOffset), NameLength);
			const uint16_t LocalNameLength = ReadLe16(pZip + LocalOffset + 26);
			const uint16_t LocalExtraLength = ReadLe16(pZip + LocalOffset + 28);
			const uint64_t DataOffset = static_cast<uint64_t>(LocalOffset) + 30 + LocalNameLength + LocalExtraLength;
			if(DataOffset > Size || CompressedSize > Size - DataOffset)
			{
				return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			}
			std::string Inflated;
			if(!InflateZipEntry(pZip + static_cast<size_t>(DataOffset), CompressedSize, Method, MAX_SOUND_ENTRY_BYTES, &Inflated))
			{
				return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			}
			TotalBytes += static_cast<int64_t>(Inflated.size());
			if(TotalBytes > MAX_SOUND_TOTAL_BYTES)
			{
				return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			}
			std::string Path = EntryName;
			if(Path.rfind("audio/", 0) == 0)
			{
				Path = Path.substr(6);
			}
			const bool IsDirectory = !EntryName.empty() && EntryName.back() == '/';
			if(!IsDirectory && Path.size() > 3 && Path.compare(Path.size() - 3, 3, ".wv") == 0 && IsBuiltinAudioFile(Path))
			{
				if(!Seen.insert(Path).second)
				{
					return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
				}
				const int64_t Samples = ValidateWavPackSamples(Inflated);
				if(Samples <= 0)
				{
					return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
				}
				DecodedSamples += Samples;
				if(DecodedSamples > MAX_SOUND_DECODED_SAMPLES)
				{
					return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
				}
				Accepted.emplace_back(Path, std::move(Inflated));
			}
			CentralPos = NameOffset + NameLength + ExtraLength + CommentLength;
		}
		if(Accepted.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}

		const std::string SoundDir = m_UserRoot + "/assets/mobile-audio";
		const std::string PackId = MakeUuid();
		const std::string PackDir = SoundDir + "/" + PackId;
		if(!MakeDirs(PackDir))
		{
			return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		}
		for(const auto &AcceptedEntry : Accepted)
		{
			if(!WriteAtomic(PackDir + "/" + AcceptedEntry.first, AcceptedEntry.second))
			{
				RemoveTree(PackDir);
				return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
			}
		}
		if(!WriteAtomic(SoundDir + "/active", PackId))
		{
			RemoveTree(PackDir);
			return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		}
		// Prune superseded packs (UUID-named sibling directories).
		DIR *pDir = opendir(SoundDir.c_str());
		if(pDir != nullptr)
		{
			std::vector<std::string> OldPacks;
			struct dirent *pEntry = nullptr;
			while((pEntry = readdir(pDir)) != nullptr)
			{
				const std::string Name = pEntry->d_name;
				if(Name != PackId && IsUuidShape(Name) && IsDirectoryPath(SoundDir + "/" + Name))
				{
					OldPacks.push_back(SoundDir + "/" + Name);
				}
			}
			closedir(pDir);
			for(const std::string &OldPack : OldPacks)
			{
				RemoveTree(OldPack);
			}
		}
		m_Revision++;
		return QM_SPECTATOR_STATUS_OK;
	}

	QmSpectatorStatus CQmResourceService::ClearSoundPack()
	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(m_UserRoot.empty())
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		std::remove((m_UserRoot + "/assets/mobile-audio/active").c_str());
		m_Revision++;
		return QM_SPECTATOR_STATUS_OK;
	}

	bool CQmResourceService::SoundPackActive() const
	{
		return !m_UserRoot.empty() && IsRegularFile(m_UserRoot + "/assets/mobile-audio/active");
	}

} // namespace qm_spectator_api
