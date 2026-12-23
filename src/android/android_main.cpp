#include "android_main.h"

#include <base/fs.h>
#include <base/hash.h>
#include <base/io.h>
#include <base/log.h>
#include <base/str.h>

#include <engine/client/sound.h>
#include <engine/gfx/image_loader.h>
#include <engine/shared/demo.h>
#include <engine/shared/linereader.h>

#include <SDL3/SDL.h>
#include <jni.h>
#include <mobile/spectator/mobile_menu.h>
#include <mobile/spectator/spectator_api.h>
#include <mobile/spectator/spectator_util.h>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <iterator>
#include <mutex>
#include <string>
#include <vector>

static std::mutex gs_AndroidWindowInsetsMutex;
static CAndroidWindowInsets gs_AndroidWindowInsets;

CAndroidWindowInsets AndroidWindowInsets()
{
	const std::lock_guard Lock(gs_AndroidWindowInsetsMutex);
	return gs_AndroidWindowInsets;
}

static bool UnpackAsset(const char *pFilename)
{
	char aAssetFilename[IO_MAX_PATH_LENGTH] = "asset_integrity_files/";
	str_append(aAssetFilename, pFilename);

	// This uses SDL_IOFromFile because it can read Android assets,
	// which are files stored in the app's APK file. All data files
	// are stored as assets and unpacked to the external storage.
	SDL_IOStream *pAssetFile = SDL_IOFromFile(aAssetFilename, "rb");
	if(!pAssetFile)
	{
		log_error("android", "Failed to open asset '%s' for reading", pFilename);
		return false;
	}

	const long int FileLength = SDL_GetIOSize(pAssetFile);
	if(FileLength < 0)
	{
		SDL_CloseIO(pAssetFile);
		log_error("android", "Failed to determine length of asset '%s'", pFilename);
		return false;
	}

	char *pData = static_cast<char *>(malloc(FileLength));
	const size_t ReadLength = SDL_ReadIO(pAssetFile, pData, FileLength);
	SDL_CloseIO(pAssetFile);

	if(ReadLength != (size_t)FileLength)
	{
		free(pData);
		log_error("android", "Failed to read asset '%s' (read %" PRIzu ", wanted %ld)", pFilename, ReadLength, FileLength);
		return false;
	}

	IOHANDLE TargetFile = io_open(pFilename, IOFLAG_WRITE);
	if(!TargetFile)
	{
		free(pData);
		log_error("android", "Failed to open '%s' for writing", pFilename);
		return false;
	}

	const size_t WriteLength = io_write(TargetFile, pData, FileLength);
	io_close(TargetFile);
	free(pData);

	if(WriteLength != (size_t)FileLength)
	{
		log_error("android", "Failed to write data to '%s' (wrote %" PRIzu ", wanted %ld)", pFilename, WriteLength, FileLength);
		return false;
	}

	return true;
}

constexpr const char *INTEGRITY_INDEX = "integrity.txt";
constexpr const char *INTEGRITY_INDEX_SAVE = "integrity_save.txt";

// The first line of each integrity file contains the combined hash for all files,
// if the hashes match then we assume that the unpacked data folder is up-to-date.
static bool EqualIntegrityFiles(const char *pAssetFilename, const char *pStorageFilename)
{
	IOHANDLE StorageFile = io_open(pStorageFilename, IOFLAG_READ);
	if(!StorageFile)
	{
		return false;
	}

	char aStorageMainSha256[SHA256_MAXSTRSIZE];
	const size_t StorageReadLength = io_read(StorageFile, aStorageMainSha256, sizeof(aStorageMainSha256) - 1);
	io_close(StorageFile);
	if(StorageReadLength != sizeof(aStorageMainSha256) - 1)
	{
		return false;
	}
	aStorageMainSha256[sizeof(aStorageMainSha256) - 1] = '\0';

	char aAssetFilename[IO_MAX_PATH_LENGTH] = "asset_integrity_files/";
	str_append(aAssetFilename, pAssetFilename);

	SDL_IOStream *pAssetFile = SDL_IOFromFile(aAssetFilename, "rb");
	if(!pAssetFile)
	{
		return false;
	}

	char aAssetMainSha256[SHA256_MAXSTRSIZE];
	const size_t AssetReadLength = SDL_ReadIO(pAssetFile, aAssetMainSha256, sizeof(aAssetMainSha256) - 1);
	SDL_CloseIO(pAssetFile);
	if(AssetReadLength != sizeof(aAssetMainSha256) - 1)
	{
		return false;
	}
	aAssetMainSha256[sizeof(aAssetMainSha256) - 1] = '\0';

	return str_comp(aStorageMainSha256, aAssetMainSha256) == 0;
}

class CIntegrityFileLine
{
public:
	char m_aFilename[IO_MAX_PATH_LENGTH];
	SHA256_DIGEST m_Sha256;
};

static std::vector<CIntegrityFileLine> ReadIntegrityFile(const char *pFilename)
{
	CLineReader LineReader;
	if(!LineReader.OpenFile(io_open(pFilename, IOFLAG_READ)))
	{
		return {};
	}

	std::vector<CIntegrityFileLine> vLines;
	while(const char *pReadLine = LineReader.Get())
	{
		const char *pSpaceInLine = str_rchr(pReadLine, ' ');
		CIntegrityFileLine Line;
		char aSha256[SHA256_MAXSTRSIZE];
		if(pSpaceInLine == nullptr)
		{
			if(!vLines.empty())
			{
				// Only the first line is allowed to not contain a filename
				log_error("android", "Failed to parse line %" PRIzu " of '%s': line does not contain space", vLines.size() + 1, pFilename);
				return {};
			}
			Line.m_aFilename[0] = '\0';
			str_copy(aSha256, pReadLine);
		}
		else
		{
			str_truncate(Line.m_aFilename, sizeof(Line.m_aFilename), pReadLine, pSpaceInLine - pReadLine);
			str_copy(aSha256, pSpaceInLine + 1);
		}
		if(sha256_from_str(&Line.m_Sha256, aSha256) != 0)
		{
			log_error("android", "Failed to parse line %" PRIzu " of '%s': invalid SHA256 string", vLines.size() + 1, pFilename);
			return {};
		}
		vLines.emplace_back(std::move(Line));
	}

	return vLines;
}

const char *InitAndroid()
{
	// Change current working directory to our external storage location
	const char *pPath = SDL_GetAndroidExternalStoragePath();
	if(pPath == nullptr)
	{
		return "The external storage is not available.";
	}
	if(fs_chdir(pPath) != 0)
	{
		return "Failed to change current directory to external storage.";
	}
	log_info("android", "Changed current directory to '%s'", pPath);

	if(fs_makedir("data") != 0 || fs_makedir("user") != 0)
	{
		return "Failed to create 'data' and 'user' directories in external storage.";
	}

	const bool IntegrityIndexEqual = EqualIntegrityFiles(INTEGRITY_INDEX, INTEGRITY_INDEX_SAVE);
	if(IntegrityIndexEqual)
	{
		// The index can match while users or the system removed unpacked files.
		// Check existence only (stat, no SHA) so missing skins/mapres are restored.
		const std::vector<CIntegrityFileLine> vSavedLines = ReadIntegrityFile(INTEGRITY_INDEX_SAVE);
		bool AllFilesPresent = vSavedLines.size() > 1;
		for(size_t i = 1; i < vSavedLines.size(); ++i)
		{
			if(!fs_is_file(vSavedLines[i].m_aFilename))
			{
				AllFilesPresent = false;
			}
		}
		if(AllFilesPresent)
		{
			return nullptr;
		}
	}

	if(!UnpackAsset(INTEGRITY_INDEX))
	{
		return "Failed to unpack the integrity index file. Consider reinstalling the app.";
	}

	std::vector<CIntegrityFileLine> vIntegrityLines = ReadIntegrityFile(INTEGRITY_INDEX);
	if(vIntegrityLines.empty())
	{
		return "Failed to load the integrity index file. Consider reinstalling the app.";
	}

	std::vector<CIntegrityFileLine> vIntegritySaveLines = ReadIntegrityFile(INTEGRITY_INDEX_SAVE);

	// The remaining lines of each integrity file list all assets and their hashes
	for(size_t i = 1; i < vIntegrityLines.size(); ++i)
	{
		const CIntegrityFileLine &IntegrityLine = vIntegrityLines[i];

		// Check if the asset is unchanged from the last unpacking
		const auto IntegritySaveLine = std::find_if(vIntegritySaveLines.begin(), vIntegritySaveLines.end(), [&](const CIntegrityFileLine &Line) {
			return str_comp(Line.m_aFilename, IntegrityLine.m_aFilename) == 0;
		});
		const bool FileExists = fs_is_file(IntegrityLine.m_aFilename) != 0;
		if(IntegritySaveLine != vIntegritySaveLines.end() && IntegritySaveLine->m_Sha256 == IntegrityLine.m_Sha256 && FileExists)
		{
			continue;
		}
		if(IntegrityIndexEqual && !FileExists)
		{
			log_warn("android", "Missing game asset '%s', unpacking again", IntegrityLine.m_aFilename);
		}

		if(fs_makedir_rec_for(IntegrityLine.m_aFilename) != 0 || !UnpackAsset(IntegrityLine.m_aFilename))
		{
			return "Failed to unpack game assets, consider reinstalling the app.";
		}
	}

	for(size_t i = 1; i < vIntegritySaveLines.size(); ++i)
	{
		const CIntegrityFileLine &IntegritySaveLine = vIntegritySaveLines[i];

		// Check if the asset was deleted since the last unpacking
		const bool LineFound = std::any_of(vIntegrityLines.begin(), vIntegrityLines.end(), [&](const CIntegrityFileLine &Line) {
			return str_comp(Line.m_aFilename, IntegritySaveLine.m_aFilename) == 0;
		});
		if(LineFound)
		{
			continue;
		}

		if(fs_remove(IntegritySaveLine.m_aFilename) != 0)
		{
			log_warn("android", "Failed to delete unused asset '%s'", IntegritySaveLine.m_aFilename);
		}
	}

	// The integrity file will be unpacked every time when launching,
	// so we can simply rename it to update the saved integrity file.
	if(fs_remove(INTEGRITY_INDEX_SAVE) != 0 || fs_rename(INTEGRITY_INDEX, INTEGRITY_INDEX_SAVE) != 0)
	{
		return "Failed to update the saved integrity index file.";
	}

	return nullptr;
}

// See ClientActivity.java
constexpr uint32_t COMMAND_USER = 0x8000;
constexpr uint32_t COMMAND_RESTART_APP = COMMAND_USER + 1;

void RestartAndroidApp()
{
	SDL_SendAndroidMessage(COMMAND_RESTART_APP, 0);
}

static CAndroidSession gs_AndroidSession;

const CAndroidSession &AndroidSession()
{
	return gs_AndroidSession;
}

void QmAndroidShowSpectatorMenu()
{
	JNIEnv *pEnv = static_cast<JNIEnv *>(SDL_GetAndroidJNIEnv());
	jobject pActivity = (jobject)SDL_GetAndroidActivity();
	if(pEnv == nullptr || pActivity == nullptr)
	{
		return;
	}

	static jmethodID s_ShowSpectatorMenuMethod = nullptr;
	static bool s_ShowSpectatorMenuMethodMissing = false;
	if(s_ShowSpectatorMenuMethod == nullptr && !s_ShowSpectatorMenuMethodMissing)
	{
		jclass pActivityClass = pEnv->GetObjectClass(pActivity);
		if(pActivityClass != nullptr)
		{
			s_ShowSpectatorMenuMethod = pEnv->GetMethodID(pActivityClass, "showSpectatorMenu", "()V");
			pEnv->DeleteLocalRef(pActivityClass);
		}
		if(s_ShowSpectatorMenuMethod == nullptr)
		{
			s_ShowSpectatorMenuMethodMissing = true;
			pEnv->ExceptionClear();
			log_error("android", "Failed to find ClientActivity.showSpectatorMenu");
		}
	}

	if(s_ShowSpectatorMenuMethod != nullptr)
	{
		pEnv->CallVoidMethod(pActivity, s_ShowSpectatorMenuMethod);
		if(pEnv->ExceptionCheck())
		{
			pEnv->ExceptionDescribe();
			pEnv->ExceptionClear();
		}
	}
	pEnv->DeleteLocalRef(pActivity);
}

static constexpr jsize MAX_SESSION_STRING_BYTES = 4096;

static std::string CopyUtf8(JNIEnv *pEnv, jbyteArray Value, jsize MaxLength = MAX_SESSION_STRING_BYTES)
{
	if(pEnv == nullptr || Value == nullptr)
		return {};
	const jsize ArrayLength = pEnv->GetArrayLength(Value);
	if(ArrayLength <= 0)
		return {};
	const bool Truncated = ArrayLength > MaxLength;
	const jsize Length = std::min(ArrayLength, MaxLength);
	std::string Result(static_cast<size_t>(Length), '\0');
	pEnv->GetByteArrayRegion(Value, 0, Length, reinterpret_cast<jbyte *>(Result.data()));
	if(pEnv->ExceptionCheck())
	{
		pEnv->ExceptionClear();
		return {};
	}
	if(Truncated)
	{
		while(!Result.empty() && (static_cast<unsigned char>(Result.back()) & 0xC0) == 0x80)
			Result.pop_back();
		if(!Result.empty() && (static_cast<unsigned char>(Result.back()) & 0xC0) == 0xC0)
			Result.pop_back();
	}
	return Result;
}

#define DDNET_CLIENT_JNI_IMPL(Package, Method) Java_##Package##_ClientActivity_##Method
#define DDNET_CLIENT_JNI(Package, Method) DDNET_CLIENT_JNI_IMPL(Package, Method)

extern "C" JNIEXPORT void JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSetWindowInsets)(JNIEnv *pEnv, jclass cls, jfloat Left, jfloat Top, jfloat Right, jfloat Bottom)
{
	const std::lock_guard Lock(gs_AndroidWindowInsetsMutex);
	gs_AndroidWindowInsets = {Left, Top, Right, Bottom};
}
#define DDNET_SPECTATOR_JNI_IMPL(Package, Method) Java_##Package##_SpectatorNative_##Method
#define DDNET_SPECTATOR_JNI(Package, Method) DDNET_SPECTATOR_JNI_IMPL(Package, Method)

// GameOptions wire（[1, id, value, ...]，id 见 EAndroidGameOption）→ 设置快照字段。
// 客户端进程的意图解码与大厅进程的播种入口共用同一份映射；不在表里的项忽略
// （vector 仍保留原始项，给 FreeViewSmooth 等平台专属项用）。
static void ApplyGameOptionsToSettings(QmSpectatorSettingsSnapshot &Settings, const jint *pWords, jsize NumWords)
{
	qm_spectator_api::ApplyGameOptionsWire(Settings, reinterpret_cast<const int32_t *>(pWords), static_cast<size_t>(NumWords));
}

extern "C" JNIEXPORT void JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeConfigureSession)(
	JNIEnv *pEnv, jclass Class, jbyteArray Server, jbyteArray Name, jbyteArray Clan, jbyteArray Demo,
	jboolean AutoSpectate, jboolean HideHud,
	jbyteArray PlayerName, jbyteArray PlayerClan, jint SkinSource, jbyteArray SkinUrl, jboolean Vsync,
	jbyteArray LanguageFile, jbyteArray Backend, jintArray GameOptions)
{
	gs_AndroidSession = CAndroidSession{};
	gs_AndroidSession.m_Server = CopyUtf8(pEnv, Server);
	gs_AndroidSession.m_FollowName = CopyUtf8(pEnv, Name);
	gs_AndroidSession.m_FollowClan = CopyUtf8(pEnv, Clan);
	gs_AndroidSession.m_Demo = CopyUtf8(pEnv, Demo);
	QmSpectatorSettingsSnapshot &Settings = gs_AndroidSession.m_Settings;
	Settings = qm_spectator_api::DefaultSettingsSnapshot();
	qm_spectator_api::CopyString(Settings.player_name, CopyUtf8(pEnv, PlayerName));
	qm_spectator_api::CopyString(Settings.player_clan, CopyUtf8(pEnv, PlayerClan));
	qm_spectator_api::CopyString(Settings.skin_url, CopyUtf8(pEnv, SkinUrl));
	qm_spectator_api::CopyString(Settings.language_file, CopyUtf8(pEnv, LanguageFile, 127));
	qm_spectator_api::CopyString(Settings.backend, CopyUtf8(pEnv, Backend, 16));
	Settings.skin_source = SkinSource;
	Settings.auto_spectate = AutoSpectate == JNI_TRUE ? 1 : 0;
	Settings.hide_hud = HideHud == JNI_TRUE ? 1 : 0;
	Settings.vsync = Vsync == JNI_TRUE ? 1 : 0;
	if(!GameOptions)
		return;
	constexpr jsize MAX_WORDS = 129;
	const jsize NumWords = pEnv->GetArrayLength(GameOptions);
	if(NumWords < 1 || NumWords > MAX_WORDS || NumWords % 2 == 0)
		return;
	jint aWords[MAX_WORDS];
	pEnv->GetIntArrayRegion(GameOptions, 0, NumWords, aWords);
	if(pEnv->ExceptionCheck() || aWords[0] != 1)
		return;
	for(jsize i = 1; i < NumWords; i += 2)
		gs_AndroidSession.m_vGameOptions.emplace_back(static_cast<EAndroidGameOption>(aWords[i]), aWords[i + 1]);
	ApplyGameOptionsToSettings(Settings, aWords, NumWords);
}

static QmSpectator *SpectatorFromJlong(jlong Handle)
{
	return reinterpret_cast<QmSpectator *>(static_cast<intptr_t>(Handle));
}

static QmSpectatorStatus ApplySettings(QmSpectator *pHandle, int32_t FrameRate, bool AutoSpectate, bool HideHud, bool Vsync)
{
	QmSpectatorSettingsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	const QmSpectatorStatus Status = qm_spectator_settings_snapshot(pHandle, &Snapshot);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return Status;
	}
	Snapshot.frame_rate = FrameRate;
	Snapshot.auto_spectate = AutoSpectate ? 1u : 0u;
	Snapshot.hide_hud = HideHud ? 1u : 0u;
	Snapshot.vsync = Vsync ? 1u : 0u;
	return qm_spectator_settings_apply(pHandle, &Snapshot);
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSoundPackImport)(JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Path)
{
	const std::string SourcePath = CopyUtf8(pEnv, Path, 4096);
	return qm_spectator_sound_pack_import(SpectatorFromJlong(Handle), SourcePath.c_str());
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSoundPackClear)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return qm_spectator_sound_pack_clear(SpectatorFromJlong(Handle));
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSoundPackActive)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	int32_t Active = 0;
	if(qm_spectator_sound_pack_active(SpectatorFromJlong(Handle), &Active) != QM_SPECTATOR_STATUS_OK)
	{
		return 0;
	}
	return Active;
}

extern "C" JNIEXPORT jboolean JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeValidateTexture)(
	JNIEnv *pEnv, jobject Object, jbyteArray Data, jint Columns, jint Rows, jboolean RequireRgba)
{
	if(!Data || Columns <= 0 || Rows <= 0)
		return false;
	const jsize Size = pEnv->GetArrayLength(Data);
	if(Size <= 0 || Size > 12 * 1024 * 1024)
		return false;
	std::vector<uint8_t> vData(Size);
	pEnv->GetByteArrayRegion(Data, 0, Size, reinterpret_cast<jbyte *>(vData.data()));
	if(pEnv->ExceptionCheck())
		return false;
	int32_t Valid = 0;
	return qm_spectator_validate_texture(vData.data(), static_cast<uint32_t>(vData.size()), Columns, Rows, RequireRgba ? 1 : 0, &Valid) == QM_SPECTATOR_STATUS_OK && Valid != 0;
}

extern "C" JNIEXPORT jboolean JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeValidateDemo)(JNIEnv *pEnv, jobject Object, jbyteArray Path)
{
	const std::string Filename = CopyUtf8(pEnv, Path);
	int32_t Valid = 0;
	return qm_spectator_validate_demo(Filename.c_str(), &Valid) == QM_SPECTATOR_STATUS_OK && Valid != 0 ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorAbiVersion)(JNIEnv *pEnv, jobject Object)
{
	QmSpectatorVersion Version{};
	Version.struct_size = sizeof(Version);
	const QmSpectatorStatus Status = qm_spectator_get_version(&Version);
	return Status == QM_SPECTATOR_STATUS_OK ? static_cast<jint>(Version.abi_version) : 0;
}

extern "C" JNIEXPORT jlong JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorCreate)(JNIEnv *pEnv, jobject Object)
{
	QmSpectator *pHandle = nullptr;
	const QmSpectatorStatus Status = qm_spectator_create(&pHandle);
	return Status == QM_SPECTATOR_STATUS_OK ? static_cast<jlong>(reinterpret_cast<intptr_t>(pHandle)) : 0;
}

extern "C" JNIEXPORT void JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorDestroy)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	qm_spectator_destroy(SpectatorFromJlong(Handle));
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorSettingsInit)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jint FrameRate, jboolean AutoSpectate, jboolean HideHud,
	jboolean Vsync, jstring PlayerName, jstring PlayerClan, jint SkinSource, jstring SkinUrl,
	jstring LanguageFile, jstring Backend, jintArray GameOptions)
{
	QmSpectator *pHandle = SpectatorFromJlong(Handle);
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	QmSpectatorSettingsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	const QmSpectatorStatus Status = qm_spectator_settings_snapshot(pHandle, &Snapshot);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return Status;
	}
	Snapshot.frame_rate = FrameRate;
	Snapshot.auto_spectate = AutoSpectate == JNI_TRUE ? 1u : 0u;
	Snapshot.hide_hud = HideHud == JNI_TRUE ? 1u : 0u;
	Snapshot.vsync = Vsync == JNI_TRUE ? 1u : 0u;
	const auto CopyJString = [](JNIEnv *pEnvInner, jstring Value, char *pOut, size_t Capacity) {
		if(Value == nullptr || pEnvInner == nullptr)
		{
			return;
		}
		const jsize Length = pEnvInner->GetStringUTFLength(Value);
		if(Length <= 0)
		{
			return;
		}
		const jsize Copied = std::min(Length, static_cast<jsize>(Capacity - 1));
		pEnvInner->GetStringUTFRegion(Value, 0, Copied, pOut);
		pOut[Copied] = '\0';
	};
	CopyJString(pEnv, PlayerName, Snapshot.player_name, sizeof(Snapshot.player_name));
	CopyJString(pEnv, PlayerClan, Snapshot.player_clan, sizeof(Snapshot.player_clan));
	CopyJString(pEnv, SkinUrl, Snapshot.skin_url, sizeof(Snapshot.skin_url));
	CopyJString(pEnv, LanguageFile, Snapshot.language_file, sizeof(Snapshot.language_file));
	CopyJString(pEnv, Backend, Snapshot.backend, sizeof(Snapshot.backend));
	Snapshot.skin_source = SkinSource;
	if(GameOptions != nullptr)
	{
		constexpr jsize MaxWords = 129;
		const jsize NumWords = pEnv->GetArrayLength(GameOptions);
		if(NumWords >= 1 && NumWords <= MaxWords && NumWords % 2 != 0)
		{
			jint aWords[MaxWords];
			pEnv->GetIntArrayRegion(GameOptions, 0, NumWords, aWords);
			if(!pEnv->ExceptionCheck() && aWords[0] == 1)
			{
				ApplyGameOptionsToSettings(Snapshot, aWords, NumWords);
			}
		}
	}
	return qm_spectator_settings_apply(pHandle, &Snapshot);
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorSettingsApply)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jint FrameRate, jboolean AutoSpectate, jboolean HideHud,
	jboolean Vsync)
{
	QmSpectator *pHandle = SpectatorFromJlong(Handle);
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return ApplySettings(pHandle, FrameRate, AutoSpectate == JNI_TRUE, HideHud == JNI_TRUE, Vsync == JNI_TRUE);
}

extern "C" JNIEXPORT jlongArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorSettingsSnapshot)(
	JNIEnv *pEnv, jobject Object, jlong Handle)
{
	QmSpectatorSettingsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	const QmSpectatorStatus Status = qm_spectator_settings_snapshot(SpectatorFromJlong(Handle), &Snapshot);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return nullptr;
	}
	// LongArray: revision is uint64 and does not fit in a jint.
	// Indices 0..4 keep the historical order (frameRate, autoSpectate,
	// hideHud, vsync, revision); 5.. carry the tail settings fields.
	const jlong Values[] = {
		Snapshot.frame_rate,
		static_cast<jlong>(Snapshot.auto_spectate),
		static_cast<jlong>(Snapshot.hide_hud),
		static_cast<jlong>(Snapshot.vsync),
		static_cast<jlong>(Snapshot.revision),
		Snapshot.skin_source,
		Snapshot.show_fps,
		Snapshot.nameplates,
		Snapshot.nameplates_clan,
		Snapshot.show_guide,
		Snapshot.show_others,
		Snapshot.show_others_alpha,
		Snapshot.show_chat,
		Snapshot.show_killfeed,
		Snapshot.high_detail,
		Snapshot.show_motd,
		Snapshot.auto_demo_record,
		Snapshot.auto_demo_max,
		Snapshot.snd_volume,
		Snapshot.snd_volume_ambient,
		Snapshot.snd_volume_effect,
		Snapshot.snd_volume_ui,
		Snapshot.show_hud_score,
	};
	jlongArray Result = pEnv->NewLongArray(static_cast<jsize>(sizeof(Values) / sizeof(Values[0])));
	if(Result != nullptr)
	{
		pEnv->SetLongArrayRegion(Result, 0, static_cast<jsize>(sizeof(Values) / sizeof(Values[0])), Values);
	}
	return Result;
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorSetCacheDir)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray CacheDir)
{
	const std::string Path = CopyUtf8(pEnv, CacheDir, 4096);
	return qm_spectator_set_cache_dir(SpectatorFromJlong(Handle), Path.c_str());
}

extern "C" JNIEXPORT jlongArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorLobbyRevision)(
	JNIEnv *pEnv, jobject Object, jlong Handle)
{
	uint64_t ServerRev = 0;
	uint64_t PingRev = 0;
	uint32_t Loading = 0;
	if(qm_spectator_lobby_revision(SpectatorFromJlong(Handle), &ServerRev, &PingRev, &Loading) != QM_SPECTATOR_STATUS_OK)
	{
		return nullptr;
	}
	const jlong Values[3] = {
		static_cast<jlong>(ServerRev),
		static_cast<jlong>(PingRev),
		static_cast<jlong>(Loading),
	};
	jlongArray Result = pEnv->NewLongArray(3);
	if(Result != nullptr)
	{
		pEnv->SetLongArrayRegion(Result, 0, 3, Values);
	}
	return Result;
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorSetPingTargets)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jobjectArray Addresses)
{
	const jsize Count = Addresses != nullptr ? pEnv->GetArrayLength(Addresses) : 0;
	if(Count < 0 || Count > 2048)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	std::vector<std::string> AddressStrings(static_cast<size_t>(Count));
	std::vector<const char *> AddressPointers(static_cast<size_t>(Count));
	for(jsize i = 0; i < Count; i++)
	{
		auto *Element = static_cast<jbyteArray>(pEnv->GetObjectArrayElement(Addresses, i));
		AddressStrings[static_cast<size_t>(i)] = CopyUtf8(pEnv, Element);
		if(Element != nullptr)
		{
			pEnv->DeleteLocalRef(Element);
		}
		AddressPointers[static_cast<size_t>(i)] = AddressStrings[static_cast<size_t>(i)].c_str();
	}
	return qm_spectator_server_browser_set_ping_targets(
		SpectatorFromJlong(Handle), AddressPointers.data(), static_cast<uint32_t>(Count));
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorClearPings)(
	JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return qm_spectator_server_browser_clear_pings(SpectatorFromJlong(Handle));
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorResortServers)(
	JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return qm_spectator_server_browser_resort(SpectatorFromJlong(Handle));
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeServerBrowserRefresh)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return qm_spectator_server_browser_refresh(SpectatorFromJlong(Handle));
}

static jbyteArray BytesFromString(JNIEnv *pEnv, const std::string &Value)
{
	jbyteArray Result = pEnv->NewByteArray(static_cast<jsize>(Value.size()));
	if(Result != nullptr && !Value.empty())
	{
		pEnv->SetByteArrayRegion(Result, 0, static_cast<jsize>(Value.size()), reinterpret_cast<const jbyte *>(Value.data()));
	}
	return Result;
}

using FJsonSnapshot = QmSpectatorStatus (*)(const QmSpectator *, char *, uint32_t, uint32_t *);

static jbyteArray SpectatorJson(JNIEnv *pEnv, const QmSpectator *pHandle, FJsonSnapshot Function)
{
	if(pHandle == nullptr || Function == nullptr)
	{
		return nullptr;
	}
	// 两次调用之间快照可能变大（刷新完成/Ping 更新），失败时按新长度重试，避免偶发空结果。
	for(int Attempt = 0; Attempt < 4; Attempt++)
	{
		uint32_t Length = 0;
		if(Function(pHandle, nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
		{
			return nullptr;
		}
		std::string Json(Length, '\0');
		if(Function(pHandle, Json.data(), Length, &Length) == QM_SPECTATOR_STATUS_OK)
		{
			Json.resize(Length);
			return BytesFromString(pEnv, Json);
		}
	}
	return nullptr;
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeNormalizeServerAddress)(
	JNIEnv *pEnv, jobject Object, jbyteArray Input)
{
	const std::string Raw = CopyUtf8(pEnv, Input, 512);
	char aOut[512];
	if(qm_spectator_normalize_server_address(Raw.c_str(), aOut, sizeof(aOut)) != QM_SPECTATOR_STATUS_OK || aOut[0] == '\0')
	{
		return nullptr;
	}
	return BytesFromString(pEnv, aOut);
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeServerBrowserSnapshot)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return SpectatorJson(pEnv, SpectatorFromJlong(Handle), qm_spectator_server_browser_snapshot_json);
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeServerBrowserPings)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return SpectatorJson(pEnv, SpectatorFromJlong(Handle), qm_spectator_server_browser_pings_json);
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorLobbyView)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return SpectatorJson(pEnv, SpectatorFromJlong(Handle), qm_spectator_lobby_view_json);
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativePlayerSearch)(JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Query)
{
	const QmSpectator *pHandle = SpectatorFromJlong(Handle);
	if(pHandle == nullptr)
	{
		return nullptr;
	}
	const std::string QueryValue = CopyUtf8(pEnv, Query, 512);
	for(int Attempt = 0; Attempt < 4; Attempt++)
	{
		uint32_t Length = 0;
		if(qm_spectator_player_search_json(pHandle, QueryValue.c_str(), nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
		{
			return nullptr;
		}
		std::string Json(Length, '\0');
		if(qm_spectator_player_search_json(pHandle, QueryValue.c_str(), Json.data(), Length, &Length) == QM_SPECTATOR_STATUS_OK)
		{
			Json.resize(Length);
			return BytesFromString(pEnv, Json);
		}
	}
	return nullptr;
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorSetUserRoot)(JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray UserRoot)
{
	const std::string Path = CopyUtf8(pEnv, UserRoot, 4096);
	return qm_spectator_set_user_root(SpectatorFromJlong(Handle), Path.c_str());
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceRefresh)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return qm_spectator_resource_refresh(SpectatorFromJlong(Handle));
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceCatalog)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return SpectatorJson(pEnv, SpectatorFromJlong(Handle), qm_spectator_resource_catalog_json);
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceCatalogQuery)(JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Folder, jbyteArray Search, jint Sort)
{
	const QmSpectator *pHandle = SpectatorFromJlong(Handle);
	if(pHandle == nullptr)
	{
		return nullptr;
	}
	const std::string FolderValue = CopyUtf8(pEnv, Folder, 128);
	const std::string SearchValue = CopyUtf8(pEnv, Search, 512);
	for(int Attempt = 0; Attempt < 4; Attempt++)
	{
		uint32_t Length = 0;
		if(qm_spectator_resource_catalog_query_json(pHandle, FolderValue.c_str(), SearchValue.c_str(), Sort, nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
		{
			return nullptr;
		}
		std::string Json(Length, '\0');
		if(qm_spectator_resource_catalog_query_json(pHandle, FolderValue.c_str(), SearchValue.c_str(), Sort, Json.data(), Length, &Length) == QM_SPECTATOR_STATUS_OK)
		{
			Json.resize(Length);
			return BytesFromString(pEnv, Json);
		}
	}
	return nullptr;
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceLibrary)(JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return SpectatorJson(pEnv, SpectatorFromJlong(Handle), qm_spectator_resource_library_json);
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceDownload)(JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Hash)
{
	const std::string Value = CopyUtf8(pEnv, Hash, 128);
	return qm_spectator_resource_download(SpectatorFromJlong(Handle), Value.c_str());
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceApply)(JNIEnv *pEnv, jobject Object, jlong Handle, jint Slot, jbyteArray Id)
{
	const std::string Value = CopyUtf8(pEnv, Id, 256);
	return qm_spectator_resource_apply(SpectatorFromJlong(Handle), Slot, Value.c_str());
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceClearActive)(JNIEnv *pEnv, jobject Object, jlong Handle, jint Slot)
{
	return qm_spectator_resource_clear_active(SpectatorFromJlong(Handle), Slot);
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceClearPointer)(JNIEnv *pEnv, jobject Object, jlong Handle, jint Slot)
{
	return qm_spectator_resource_clear_pointer(SpectatorFromJlong(Handle), Slot);
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceDelete)(JNIEnv *pEnv, jobject Object, jlong Handle, jint Slot, jbyteArray Id)
{
	const std::string Value = CopyUtf8(pEnv, Id, 256);
	return qm_spectator_resource_delete(SpectatorFromJlong(Handle), Slot, Value.c_str());
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceImport)(JNIEnv *pEnv, jobject Object, jlong Handle, jint Slot, jbyteArray Path, jbyteArray Name)
{
	const std::string SourcePath = CopyUtf8(pEnv, Path, 4096);
	const std::string DisplayName = CopyUtf8(pEnv, Name, 512);
	return qm_spectator_resource_import(SpectatorFromJlong(Handle), Slot, SourcePath.c_str(), DisplayName.c_str());
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourcePreviewPath)(JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Hash, jbyteArray Url)
{
	const QmSpectator *pHandle = SpectatorFromJlong(Handle);
	if(pHandle == nullptr)
	{
		return nullptr;
	}
	const std::string HashValue = CopyUtf8(pEnv, Hash, 128);
	const std::string UrlValue = CopyUtf8(pEnv, Url, 4096);
	uint32_t Length = 0;
	if(qm_spectator_resource_preview_path(pHandle, HashValue.c_str(), UrlValue.c_str(), nullptr, 0, &Length) != QM_SPECTATOR_STATUS_OK || Length == 0)
	{
		return nullptr;
	}
	std::string Path(Length, '\0');
	if(qm_spectator_resource_preview_path(pHandle, HashValue.c_str(), UrlValue.c_str(), Path.data(), Length, &Length) != QM_SPECTATOR_STATUS_OK)
	{
		return nullptr;
	}
	Path.resize(Length);
	return BytesFromString(pEnv, Path);
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorLobbyQuerySet)(JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Json)
{
	const std::string Value = CopyUtf8(pEnv, Json, 1024 * 1024);
	return qm_spectator_lobby_query_set_json(SpectatorFromJlong(Handle), Value.c_str());
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeFriendsReplace)(JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Json)
{
	const std::string Value = CopyUtf8(pEnv, Json, 1024 * 1024);
	return qm_spectator_friends_replace(SpectatorFromJlong(Handle), Value.c_str());
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeLookupPlayer)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Name)
{
	const std::string Player = CopyUtf8(pEnv, Name, 129);
	char aResult[129];
	const auto Status = qm_spectator_friends_lookup_player_ex(SpectatorFromJlong(Handle), Player.c_str(), aResult, sizeof(aResult));
	if(Status == QM_SPECTATOR_STATUS_OK)
		return BytesFromString(pEnv, aResult);
	return Status == QM_SPECTATOR_STATUS_NOT_FOUND ? pEnv->NewByteArray(0) : nullptr;
}

static void AppendJsonString(std::string *pOut, const char *pValue, size_t MaxLength)
{
	pOut->append("\"");
	if(pValue != nullptr)
	{
		for(size_t i = 0; i < MaxLength && pValue[i] != '\0'; i++)
		{
			const unsigned char Ch = static_cast<unsigned char>(pValue[i]);
			if(Ch == '"' || Ch == '\\')
			{
				pOut->push_back('\\');
				pOut->push_back(static_cast<char>(Ch));
			}
			else if(Ch < 0x20)
			{
				char aEscape[7];
				snprintf(aEscape, sizeof(aEscape), "\\u%04x", Ch);
				pOut->append(aEscape);
			}
			else
			{
				pOut->push_back(static_cast<char>(Ch));
			}
		}
	}
	pOut->append("\"");
}

/* DDStats profile: C ABI owns HTTP + parsing. The JNI layer only frames the
 * result as JSON so status, flags and nullable colors survive the bridge:
 * status OK carries country/flags/colors/last_seen/skin_name/clan; for other
 * statuses only status is meaningful and the rest are neutral defaults. */
extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorFetchFriendProfile)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Name)
{
	QmSpectatorFriendProfile Profile{};
	Profile.struct_size = sizeof(Profile);
	const std::string Player = CopyUtf8(pEnv, Name);
	const QmSpectatorStatus Status = Player.empty() ? QM_SPECTATOR_STATUS_INVALID_ARGUMENT : qm_spectator_friends_fetch_profile_ex(SpectatorFromJlong(Handle), Player.c_str(), &Profile);
	char aJson[1024];
	if(Status == QM_SPECTATOR_STATUS_OK)
	{
		int32_t Written = snprintf(aJson, sizeof(aJson),
			"{\"status\":%d,\"flags\":%u,\"country\":%d,\"color_body\":%d,\"color_feet\":%d,\"last_seen\":",
			static_cast<int>(Status), static_cast<unsigned>(Profile.flags), Profile.country, Profile.color_body, Profile.color_feet);
		if(Written < 0 || static_cast<size_t>(Written) >= sizeof(aJson))
		{
			return nullptr;
		}
		std::string Json(aJson, static_cast<size_t>(Written));
		AppendJsonString(&Json, Profile.last_seen, sizeof(Profile.last_seen));
		Json.append(",\"skin_name\":");
		AppendJsonString(&Json, Profile.skin_name, sizeof(Profile.skin_name));
		Json.append(",\"clan\":");
		AppendJsonString(&Json, Profile.clan, sizeof(Profile.clan));
		Json.push_back('}');
		return BytesFromString(pEnv, Json);
	}
	const int32_t Written = snprintf(aJson, sizeof(aJson),
		"{\"status\":%d,\"flags\":0,\"country\":-1,\"color_body\":0,\"color_feet\":0,\"last_seen\":\"\",\"skin_name\":\"\",\"clan\":\"\"}",
		static_cast<int>(Status));
	if(Written < 0 || static_cast<size_t>(Written) >= sizeof(aJson))
	{
		return nullptr;
	}
	return BytesFromString(pEnv, std::string(aJson, static_cast<size_t>(Written)));
}

static void ClearString(std::string &Value)
{
	if(!Value.empty())
	{
		volatile char *pData = Value.data();
		for(size_t i = 0; i < Value.size(); i++)
		{
			pData[i] = '\0';
		}
	}
	Value.clear();
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativePlayerTeams)(JNIEnv *pEnv, jclass Class)
{
	return BytesFromString(pEnv, QmMobileRequestPlayerTeams());
}

extern "C" JNIEXPORT void JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorMenuAction)(
	JNIEnv *pEnv, jclass Class, jint Action)
{
	QmMobileMenuEnqueueAction(static_cast<int>(Action));
}

extern "C" JNIEXPORT jint JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeRenderFps)(JNIEnv *pEnv, jclass cls)
{
	return QmMobileRenderFps();
}

extern "C" JNIEXPORT void JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSetRenderFps)(JNIEnv *pEnv, jclass cls, jint Fps)
{
	QmMobileSetRenderFps(Fps);
}

extern "C" JNIEXPORT jlong JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeRequestResourceReload)(
	JNIEnv *pEnv, jclass Class, jint Action)
{
	return QmMobileRequestResourceReload(Action);
}

extern "C" JNIEXPORT jint JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeResourceReloadResult)(
	JNIEnv *pEnv, jclass Class, jlong Request)
{
	return QmMobileResourceReloadResult(Request);
}

extern "C" JNIEXPORT jboolean JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeCancelResourceReload)(
	JNIEnv *pEnv, jclass Clazz, jlong Request)
{
	return QmMobileCancelResourceReload(Request);
}

extern "C" JNIEXPORT jint JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeQuickSettings)(
	JNIEnv *pEnv, jclass Class)
{
	return QmMobileQuickSettingsSnapshot();
}

extern "C" JNIEXPORT void JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSetQuickSetting)(
	JNIEnv *pEnv, jclass Class, jint Flag, jboolean Enabled)
{
	QmMobileSetQuickSetting(Flag, Enabled == JNI_TRUE);
}

extern "C" JNIEXPORT jint JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativePanelOpacity)(
	JNIEnv *pEnv, jclass Class)
{
	return QmMobilePanelOpacity();
}

extern "C" JNIEXPORT void JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSetPanelOpacity)(
	JNIEnv *pEnv, jclass Class, jint Percent)
{
	QmMobileSetPanelOpacity(Percent);
}

extern "C" JNIEXPORT jint JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeDragSmooth)(
	JNIEnv *pEnv, jclass Class)
{
	return QmMobileDragSmooth();
}

extern "C" JNIEXPORT void JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSetDragSmooth)(
	JNIEnv *pEnv, jclass Class, jint Percent)
{
	QmMobileSetDragSmooth(Percent);
}

extern "C" JNIEXPORT jint JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeDragSpeed)(
	JNIEnv *pEnv, jclass Class)
{
	return QmMobileDragSpeed();
}

extern "C" JNIEXPORT void JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSetDragSpeed)(
	JNIEnv *pEnv, jclass Class, jint Percent)
{
	QmMobileSetDragSpeed(Percent);
}

// 第一行是服务器地址，其余是服务器信息全文（信息本身多行）。
extern "C" JNIEXPORT jbyteArray JNICALL DDNET_CLIENT_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorMenuSnapshot)(
	JNIEnv *pEnv, jclass Class)
{
	const SQmMobileMenuSnapshot Snapshot = QmMobileMenuSnapshot();
	return BytesFromString(pEnv, Snapshot.m_ServerAddress + "\n" + Snapshot.m_ServerInfo);
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorRconConnect)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Address, jint TimeoutMs, jbyteArray Username, jbyteArray Password)
{
	const std::string AddressString = CopyUtf8(pEnv, Address);
	const std::string UsernameString = CopyUtf8(pEnv, Username);
	std::string PasswordString = CopyUtf8(pEnv, Password);
	const QmSpectatorStatus Status = qm_spectator_rcon_session_connect(
		SpectatorFromJlong(Handle), AddressString.c_str(), static_cast<uint32_t>(TimeoutMs), UsernameString.c_str(), PasswordString.c_str());
	ClearString(PasswordString);
	return Status;
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorRconNormalizeAddress)(
	JNIEnv *pEnv, jobject Object, jbyteArray Input)
{
	const std::string Raw = CopyUtf8(pEnv, Input, 512);
	char aOut[256];
	if(qm_spectator_rcon_normalize_address(Raw.c_str(), aOut, sizeof(aOut)) != QM_SPECTATOR_STATUS_OK || aOut[0] == '\0')
	{
		return nullptr;
	}
	return BytesFromString(pEnv, aOut);
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorRconPlayerAction)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jint PlayerId, jbyteArray Name, jint Action, jint Duration, jbyteArray Reason)
{
	if(Action < 0 || Duration < 0)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	const std::string NameString = CopyUtf8(pEnv, Name);
	const std::string ReasonString = CopyUtf8(pEnv, Reason);
	return qm_spectator_rcon_session_player_action(
		SpectatorFromJlong(Handle), PlayerId, NameString.c_str(),
		static_cast<uint32_t>(Action), static_cast<uint32_t>(Duration), ReasonString.c_str());
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorRconExecute)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jbyteArray Command)
{
	const std::string CommandString = CopyUtf8(pEnv, Command);
	return qm_spectator_rcon_session_execute(SpectatorFromJlong(Handle), CommandString.c_str());
}

extern "C" JNIEXPORT jint JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorRconDisconnect)(
	JNIEnv *pEnv, jobject Object, jlong Handle)
{
	return qm_spectator_rcon_session_disconnect(SpectatorFromJlong(Handle));
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorRconAdminSnapshot)(
	JNIEnv *pEnv, jobject Object, jlong Handle)
{
	QmSpectatorRconSessionSnapshot Session{};
	Session.struct_size = sizeof(Session);
	std::vector<QmSpectatorRconPlayer> Players(256);
	QmSpectatorRconPlayersSnapshot PlayersSnapshot{};
	PlayersSnapshot.struct_size = sizeof(PlayersSnapshot);
	PlayersSnapshot.players = Players.data();
	PlayersSnapshot.capacity = static_cast<uint32_t>(Players.size());
	const QmSpectatorStatus Status = qm_spectator_rcon_session_admin_snapshot(
		SpectatorFromJlong(Handle), &Session, &PlayersSnapshot);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return nullptr;
	}
	std::string Output;
	Output.append(std::to_string(Status));
	Output.push_back('\t');
	Output.append(std::to_string(Session.state));
	Output.push_back('\t');
	Output.append(std::to_string(Session.connected));
	Output.push_back('\t');
	Output.append(std::to_string(Session.revision));
	Output.push_back('\t');
	Output.append(Session.server_address);
	Output.push_back('\t');
	Output.append(Session.last_error);
	Output.push_back('\t');
	Output.append(std::to_string(PlayersSnapshot.complete));
	Output.push_back('\n');
	const uint32_t Count = (std::min)(PlayersSnapshot.player_count, PlayersSnapshot.capacity);
	for(uint32_t i = 0; i < Count; i++)
	{
		const QmSpectatorRconPlayer &Player = Players[i];
		Output.append(std::to_string(Player.id));
		Output.push_back('\t');
		Output.append(std::to_string(Player.flags));
		Output.push_back('\t');
		Output.append(Player.name);
		Output.push_back('\t');
		Output.append(Player.address);
		Output.push_back('\t');
		Output.append(Player.client);
		Output.push_back('\n');
	}
	return BytesFromString(pEnv, Output);
}

extern "C" JNIEXPORT jbyteArray JNICALL DDNET_SPECTATOR_JNI(ANDROID_PACKAGE_NAME_JNI, nativeSpectatorRconPollLog)(
	JNIEnv *pEnv, jobject Object, jlong Handle, jint MaxBytes)
{
	const uint32_t Capacity = MaxBytes > 0 ? static_cast<uint32_t>(MaxBytes > 65536 ? 65536 : MaxBytes) : 0;
	if(Capacity == 0)
	{
		return pEnv->NewByteArray(0);
	}
	std::vector<char> Buffer(Capacity);
	uint32_t Length = 0;
	const QmSpectatorStatus Status = qm_spectator_rcon_session_poll_log(
		SpectatorFromJlong(Handle), Buffer.data(), Capacity, &Length, nullptr);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return nullptr;
	}
	jbyteArray Result = pEnv->NewByteArray(static_cast<jsize>(Length));
	if(Result != nullptr && Length != 0)
	{
		pEnv->SetByteArrayRegion(Result, 0, static_cast<jsize>(Length), reinterpret_cast<const jbyte *>(Buffer.data()));
	}
	std::memset(Buffer.data(), 0, Buffer.size());
	return Result;
}

static void NotifyAndroidActivity(const char *pMethod)
{
	JNIEnv *pEnv = static_cast<JNIEnv *>(SDL_GetAndroidJNIEnv());
	jobject Activity = static_cast<jobject>(SDL_GetAndroidActivity());
	if(pEnv == nullptr || Activity == nullptr || pMethod == nullptr)
		return;
	jclass ActivityClass = pEnv->GetObjectClass(Activity);
	if(ActivityClass == nullptr)
	{
		if(pEnv->ExceptionCheck())
			pEnv->ExceptionClear();
		pEnv->DeleteLocalRef(Activity);
		return;
	}
	jmethodID Method = pEnv->GetMethodID(ActivityClass, pMethod, "()V");
	if(Method == nullptr)
	{
		if(pEnv->ExceptionCheck())
			pEnv->ExceptionClear();
		pEnv->DeleteLocalRef(ActivityClass);
		pEnv->DeleteLocalRef(Activity);
		return;
	}
	pEnv->CallVoidMethod(Activity, Method);
	if(pEnv->ExceptionCheck())
		pEnv->ExceptionClear();
	pEnv->DeleteLocalRef(ActivityClass);
	pEnv->DeleteLocalRef(Activity);
}

void QmAndroidMarkSessionReady()
{
	NotifyAndroidActivity("markSessionReady");
}

void QmAndroidMarkConnectionProgress()
{
	NotifyAndroidActivity("markConnectionProgress");
}

void FinishAndroidApp(const char *pReason)
{
	JNIEnv *pEnv = static_cast<JNIEnv *>(SDL_GetAndroidJNIEnv());
	jobject Activity = (jobject)SDL_GetAndroidActivity();
	if(pEnv == nullptr || Activity == nullptr)
		return;
	jclass ActivityClass = pEnv->GetObjectClass(Activity);
	if(ActivityClass == nullptr)
	{
		if(pEnv->ExceptionCheck())
			pEnv->ExceptionClear();
		pEnv->DeleteLocalRef(Activity);
		return;
	}

	jmethodID MethodId = pEnv->GetMethodID(ActivityClass, "finishWithMessage", "([B)V");
	if(MethodId == nullptr)
	{
		if(pEnv->ExceptionCheck())
			pEnv->ExceptionClear();
		pEnv->DeleteLocalRef(ActivityClass);
		pEnv->DeleteLocalRef(Activity);
		return;
	}
	const int Length = pReason != nullptr ? str_length(pReason) : 0;
	jbyteArray Reason = pEnv->NewByteArray(Length);
	if(Reason == nullptr)
	{
		if(pEnv->ExceptionCheck())
			pEnv->ExceptionClear();
		pEnv->DeleteLocalRef(ActivityClass);
		pEnv->DeleteLocalRef(Activity);
		return;
	}
	if(Length != 0)
		pEnv->SetByteArrayRegion(Reason, 0, Length, reinterpret_cast<const jbyte *>(pReason));
	pEnv->CallVoidMethod(Activity, MethodId, Reason);
	if(pEnv->ExceptionCheck())
		pEnv->ExceptionClear();

	pEnv->DeleteLocalRef(Reason);
	pEnv->DeleteLocalRef(Activity);
	pEnv->DeleteLocalRef(ActivityClass);
}
