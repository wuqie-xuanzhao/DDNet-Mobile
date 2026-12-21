#include "rcon_api.h"

#include "session_settings.h"

#include <arpa/inet.h>
#include <mobile/spectator/spectator_api.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cstdint>
#include <cstring>
#include <ctime>
#include <mutex>
#include <random>
#include <string>
#include <thread>
#include <vector>

namespace
{

	constexpr uint32_t MAX_PROXY_STRING = 65536;
	constexpr uint8_t PROXY_METHOD_SNAPSHOT = 1;
	constexpr uint8_t PROXY_METHOD_EXECUTE = 2;
	constexpr uint8_t PROXY_METHOD_POLL_LOG = 3;
	constexpr uint8_t PROXY_METHOD_PLAYER_ACTION = 4;

	struct SProxyState
	{
		std::mutex Mutex;
		bool Active = false;
		uint16_t Port = 0;
		std::string Token;
	};

	struct SLiveServer
	{
		std::mutex Mutex;
		int ListenFd = -1;
		uint16_t Port = 0;
		std::string Token;
		std::thread Thread;
		std::atomic<bool> Stop{false};
	};

	struct SSnapshotData
	{
		QmSpectatorStatus Status = QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		QmSpectatorRconSessionSnapshot Session{};
		std::vector<QmSpectatorRconPlayer> Players;
		bool Complete = false;
	};

	SProxyState gs_Proxy;
	SLiveServer gs_LiveServer;

	QmSpectatorStatus ReadLocalSnapshot(SSnapshotData &Data)
	{
		Data.Session = {};
		Data.Session.struct_size = sizeof(Data.Session);
		Data.Players.assign(256, {});
		QmSpectator *pHandle = HarmonySpectatorHandle();
		if(pHandle == nullptr)
		{
			Data.Players.clear();
			Data.Complete = false;
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
		QmSpectatorRconPlayersSnapshot Players{};
		Players.struct_size = sizeof(Players);
		Players.players = Data.Players.data();
		Players.capacity = static_cast<uint32_t>(Data.Players.size());
		QmSpectatorStatus Status = qm_spectator_rcon_session_admin_snapshot(pHandle, &Data.Session, &Players);
		if(Status == QM_SPECTATOR_STATUS_OK && Players.player_count > Players.capacity)
		{
			Data.Players.assign(Players.player_count, {});
			Players.players = Data.Players.data();
			Players.capacity = static_cast<uint32_t>(Data.Players.size());
			Players.struct_size = sizeof(Players);
			Status = qm_spectator_rcon_session_admin_snapshot(pHandle, &Data.Session, &Players);
		}
		if(Status == QM_SPECTATOR_STATUS_OK)
		{
			const uint32_t Count = (std::min)(Players.player_count, Players.capacity);
			Data.Players.resize(Count);
			Data.Complete = Players.complete != 0;
		}
		else
		{
			Data.Players.clear();
			Data.Complete = false;
		}
		return Status;
	}

	void SetSocketTimeouts(int Fd)
	{
		timeval Timeout{};
		Timeout.tv_sec = 2;
		Timeout.tv_usec = 0;
		setsockopt(Fd, SOL_SOCKET, SO_RCVTIMEO, &Timeout, sizeof(Timeout));
		setsockopt(Fd, SOL_SOCKET, SO_SNDTIMEO, &Timeout, sizeof(Timeout));
	}

	bool WriteAll(int Fd, const void *pData, size_t Size)
	{
		const char *pBytes = static_cast<const char *>(pData);
		size_t Written = 0;
		while(Written < Size)
		{
			const ssize_t Result = send(Fd, pBytes + Written, Size - Written, MSG_NOSIGNAL);
			if(Result <= 0)
			{
				if(Result < 0 && errno == EINTR)
					continue;
				return false;
			}
			Written += static_cast<size_t>(Result);
		}
		return true;
	}

	bool ReadAll(int Fd, void *pData, size_t Size)
	{
		char *pBytes = static_cast<char *>(pData);
		size_t Received = 0;
		while(Received < Size)
		{
			const ssize_t Result = recv(Fd, pBytes + Received, Size - Received, 0);
			if(Result <= 0)
			{
				if(Result < 0 && errno == EINTR)
					continue;
				return false;
			}
			Received += static_cast<size_t>(Result);
		}
		return true;
	}

	void AppendU32(std::string &Out, uint32_t Value)
	{
		char aBytes[4] = {
			static_cast<char>(Value & 0xff),
			static_cast<char>((Value >> 8) & 0xff),
			static_cast<char>((Value >> 16) & 0xff),
			static_cast<char>((Value >> 24) & 0xff),
		};
		Out.append(aBytes, 4);
	}

	void AppendU64(std::string &Out, uint64_t Value)
	{
		AppendU32(Out, static_cast<uint32_t>(Value & 0xffffffffu));
		AppendU32(Out, static_cast<uint32_t>(Value >> 32));
	}

	void AppendBytes(std::string &Out, const void *pData, size_t Size)
	{
		Out.append(static_cast<const char *>(pData), Size);
	}

	bool WriteU8(int Fd, uint8_t Value)
	{
		return WriteAll(Fd, &Value, sizeof(Value));
	}

	bool ReadU8(int Fd, uint8_t &Value)
	{
		return ReadAll(Fd, &Value, sizeof(Value));
	}

	bool WriteU32(int Fd, uint32_t Value)
	{
		std::string Bytes;
		AppendU32(Bytes, Value);
		return WriteAll(Fd, Bytes.data(), Bytes.size());
	}

	bool WriteI32(int Fd, int32_t Value)
	{
		return WriteU32(Fd, static_cast<uint32_t>(Value));
	}

	bool WriteU64(int Fd, uint64_t Value)
	{
		std::string Bytes;
		AppendU64(Bytes, Value);
		return WriteAll(Fd, Bytes.data(), Bytes.size());
	}

	bool ReadU32(int Fd, uint32_t &Value)
	{
		unsigned char aBytes[4];
		if(!ReadAll(Fd, aBytes, sizeof(aBytes)))
			return false;
		Value = static_cast<uint32_t>(aBytes[0]) |
			(static_cast<uint32_t>(aBytes[1]) << 8) |
			(static_cast<uint32_t>(aBytes[2]) << 16) |
			(static_cast<uint32_t>(aBytes[3]) << 24);
		return true;
	}

	bool ReadI32(int Fd, int32_t &Value)
	{
		uint32_t Raw = 0;
		if(!ReadU32(Fd, Raw))
			return false;
		Value = static_cast<int32_t>(Raw);
		return true;
	}

	bool ReadU64(int Fd, uint64_t &Value)
	{
		uint32_t Low = 0;
		uint32_t High = 0;
		if(!ReadU32(Fd, Low) || !ReadU32(Fd, High))
			return false;
		Value = static_cast<uint64_t>(Low) | (static_cast<uint64_t>(High) << 32);
		return true;
	}

	bool WriteString(int Fd, const std::string &Value)
	{
		if(Value.size() > MAX_PROXY_STRING)
			return false;
		return WriteU32(Fd, static_cast<uint32_t>(Value.size())) &&
		       (Value.empty() || WriteAll(Fd, Value.data(), Value.size()));
	}

	bool ReadString(int Fd, std::string &Out, uint32_t MaxLength = MAX_PROXY_STRING)
	{
		uint32_t Length = 0;
		if(!ReadU32(Fd, Length) || Length > MaxLength)
			return false;
		Out.resize(Length);
		return Length == 0 || ReadAll(Fd, Out.data(), Length);
	}

	std::string BoundedString(const char *pValue, size_t Capacity)
	{
		if(pValue == nullptr || Capacity == 0)
			return "";
		size_t Length = 0;
		while(Length < Capacity && pValue[Length] != '\0')
			Length++;
		return std::string(pValue, Length);
	}

	std::string RandomToken()
	{
		std::random_device Device;
		uint64_t State = (static_cast<uint64_t>(Device()) << 32) ^ static_cast<uint64_t>(Device()) ^
				 (static_cast<uint64_t>(std::time(nullptr)) << 17) ^ static_cast<uint64_t>(getpid());
		std::string Token;
		Token.reserve(32);
		static const char HEX[] = "0123456789abcdef";
		for(int i = 0; i < 32; i++)
		{
			State = State * 6364136223846793005ULL + 1442695040888963407ULL;
			Token.push_back(HEX[(State >> 60) & 0xf]);
		}
		return Token;
	}

	int ConnectProxy(uint16_t Port)
	{
		const int Fd = socket(AF_INET, SOCK_STREAM, 0);
		if(Fd < 0)
			return -1;
		SetSocketTimeouts(Fd);
		sockaddr_in Address{};
		Address.sin_family = AF_INET;
		Address.sin_port = htons(Port);
		Address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
		if(connect(Fd, reinterpret_cast<sockaddr *>(&Address), sizeof(Address)) != 0)
		{
			close(Fd);
			return -1;
		}
		return Fd;
	}

	bool ProxyTarget(uint16_t *pPort, std::string *pToken)
	{
		const std::lock_guard<std::mutex> Lock(gs_Proxy.Mutex);
		if(!gs_Proxy.Active || pPort == nullptr || pToken == nullptr)
			return false;
		*pPort = gs_Proxy.Port;
		*pToken = gs_Proxy.Token;
		return true;
	}

	int OpenProxyRequest(uint8_t Method, uint16_t *pPort = nullptr)
	{
		uint16_t Port = 0;
		std::string Token;
		if(!ProxyTarget(&Port, &Token))
			return -1;
		if(pPort != nullptr)
			*pPort = Port;
		const int Fd = ConnectProxy(Port);
		if(Fd < 0)
			return -1;
		if(!WriteString(Fd, Token) || !WriteU8(Fd, Method))
		{
			close(Fd);
			return -1;
		}
		return Fd;
	}

	bool ReadProxyStatus(int Fd, int32_t &Status)
	{
		return ReadI32(Fd, Status);
	}

	bool ProxySnapshot(SSnapshotData &Data)
	{
		uint16_t Port = 0;
		std::string Token;
		if(!ProxyTarget(&Port, &Token))
			return false;
		const int Fd = OpenProxyRequest(PROXY_METHOD_SNAPSHOT);
		if(Fd < 0)
		{
			Data.Status = QM_SPECTATOR_STATUS_NETWORK_ERROR;
			return true;
		}
		int32_t Status = QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		if(!ReadProxyStatus(Fd, Status))
		{
			close(Fd);
			Data.Status = QM_SPECTATOR_STATUS_NETWORK_ERROR;
			return true;
		}
		Data.Status = static_cast<QmSpectatorStatus>(Status);
		if(Status == QM_SPECTATOR_STATUS_OK)
		{
			uint32_t State = 0;
			uint32_t Connected = 0;
			uint32_t Complete = 0;
			uint32_t PlayerCount = 0;
			std::string Address;
			std::string LastError;
			if(!ReadU32(Fd, State) || !ReadU32(Fd, Connected) || !ReadU64(Fd, Data.Session.revision) ||
				!ReadString(Fd, Address, 256) || !ReadString(Fd, LastError, 256) ||
				!ReadU32(Fd, Complete) || !ReadU32(Fd, PlayerCount) || PlayerCount > 256)
			{
				close(Fd);
				Data.Status = QM_SPECTATOR_STATUS_NETWORK_ERROR;
				return true;
			}
			Data.Session.state = State;
			Data.Session.connected = Connected;
			Data.Session.struct_size = sizeof(Data.Session);
			Data.Session.abi_version = QM_SPECTATOR_ABI_VERSION;
			std::strncpy(Data.Session.server_address, Address.c_str(), sizeof(Data.Session.server_address) - 1);
			std::strncpy(Data.Session.last_error, LastError.c_str(), sizeof(Data.Session.last_error) - 1);
			Data.Complete = Complete != 0;
			Data.Players.assign(PlayerCount, {});
			for(uint32_t i = 0; i < PlayerCount; i++)
			{
				QmSpectatorRconPlayer &Player = Data.Players[i];
				int32_t Id = -1;
				uint32_t Flags = 0;
				std::string Name;
				std::string PlayerAddress;
				std::string Client;
				if(!ReadI32(Fd, Id) || !ReadU32(Fd, Flags) || !ReadString(Fd, Name, 128) ||
					!ReadString(Fd, PlayerAddress, 64) || !ReadString(Fd, Client, 32))
				{
					close(Fd);
					Data.Status = QM_SPECTATOR_STATUS_NETWORK_ERROR;
					Data.Players.clear();
					return true;
				}
				Player.id = Id;
				Player.flags = Flags;
				std::strncpy(Player.name, Name.c_str(), sizeof(Player.name) - 1);
				std::strncpy(Player.address, PlayerAddress.c_str(), sizeof(Player.address) - 1);
				std::strncpy(Player.client, Client.c_str(), sizeof(Player.client) - 1);
			}
		}
		close(Fd);
		return true;
	}

	int32_t ProxyExecute(const std::string &Command)
	{
		const int Fd = OpenProxyRequest(PROXY_METHOD_EXECUTE);
		if(Fd < 0)
			return QM_SPECTATOR_STATUS_NETWORK_ERROR;
		int32_t Status = QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		if(!WriteString(Fd, Command) || !ReadProxyStatus(Fd, Status))
			Status = QM_SPECTATOR_STATUS_NETWORK_ERROR;
		close(Fd);
		return Status;
	}

	int32_t ProxyPlayerAction(int32_t PlayerId, const std::string &Name, uint32_t Action, uint32_t Duration, const std::string &Reason)
	{
		const int Fd = OpenProxyRequest(PROXY_METHOD_PLAYER_ACTION);
		if(Fd < 0)
			return QM_SPECTATOR_STATUS_NETWORK_ERROR;
		int32_t Status = QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		if(!WriteU32(Fd, static_cast<uint32_t>(PlayerId)) || !WriteString(Fd, Name) ||
			!WriteU32(Fd, Action) || !WriteU32(Fd, Duration) || !WriteString(Fd, Reason) ||
			!ReadProxyStatus(Fd, Status))
		{
			Status = QM_SPECTATOR_STATUS_NETWORK_ERROR;
		}
		close(Fd);
		return Status;
	}

	std::string ProxyPollLog(uint32_t Capacity)
	{
		const int Fd = OpenProxyRequest(PROXY_METHOD_POLL_LOG);
		if(Fd < 0 || !WriteU32(Fd, Capacity))
		{
			if(Fd >= 0)
				close(Fd);
			return "";
		}
		int32_t Status = QM_SPECTATOR_STATUS_INTERNAL_ERROR;
		std::string Output;
		if(!ReadProxyStatus(Fd, Status))
		{
			close(Fd);
			return "";
		}
		if(Status == QM_SPECTATOR_STATUS_OK)
		{
			uint32_t Length = 0;
			if(!ReadU32(Fd, Length) || Length > Capacity)
			{
				close(Fd);
				return "";
			}
			Output.resize(Length);
			if(Length > 0 && !ReadAll(Fd, Output.data(), Length))
			{
				close(Fd);
				return "";
			}
		}
		close(Fd);
		return Output;
	}

	void HandleProxyClient(int Fd, const std::string &ExpectedToken)
	{
		SetSocketTimeouts(Fd);
		std::string Token;
		if(!ReadString(Fd, Token, 64) || Token != ExpectedToken)
			return;
		uint8_t Method = 0;
		if(!ReadU8(Fd, Method))
			return;
		QmSpectator *pHandle = HarmonySpectatorHandle();
		if(Method == PROXY_METHOD_SNAPSHOT)
		{
			SSnapshotData Data;
			const QmSpectatorStatus Status = ReadLocalSnapshot(Data);
			if(!WriteI32(Fd, static_cast<int32_t>(Status)))
				return;
			if(Status != QM_SPECTATOR_STATUS_OK)
				return;
			WriteU32(Fd, Data.Session.state);
			WriteU32(Fd, Data.Session.connected);
			WriteU64(Fd, Data.Session.revision);
			WriteString(Fd, BoundedString(Data.Session.server_address, sizeof(Data.Session.server_address)));
			WriteString(Fd, BoundedString(Data.Session.last_error, sizeof(Data.Session.last_error)));
			WriteU32(Fd, Data.Complete ? 1u : 0u);
			WriteU32(Fd, static_cast<uint32_t>(Data.Players.size()));
			for(const QmSpectatorRconPlayer &Player : Data.Players)
			{
				WriteU32(Fd, static_cast<uint32_t>(Player.id));
				WriteU32(Fd, Player.flags);
				WriteString(Fd, BoundedString(Player.name, sizeof(Player.name)));
				WriteString(Fd, BoundedString(Player.address, sizeof(Player.address)));
				WriteString(Fd, BoundedString(Player.client, sizeof(Player.client)));
			}
			return;
		}
		if(Method == PROXY_METHOD_EXECUTE)
		{
			std::string Command;
			if(!ReadString(Fd, Command, 1024))
				return;
			const QmSpectatorStatus Status = pHandle != nullptr ?
								 qm_spectator_rcon_session_execute(pHandle, Command.c_str()) :
								 QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			WriteI32(Fd, static_cast<int32_t>(Status));
			return;
		}
		if(Method == PROXY_METHOD_POLL_LOG)
		{
			uint32_t Capacity = 0;
			if(!ReadU32(Fd, Capacity) || Capacity > 65536)
				return;
			std::vector<char> Buffer(Capacity > 0 ? Capacity : 1);
			uint32_t Length = 0;
			QmSpectatorStatus Status = pHandle != nullptr ?
							   qm_spectator_rcon_session_poll_log(pHandle, Buffer.data(), Capacity, &Length, nullptr) :
							   QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			if(Status != QM_SPECTATOR_STATUS_OK)
				Length = 0;
			if(!WriteI32(Fd, static_cast<int32_t>(Status)) || !WriteU32(Fd, Length))
				return;
			if(Length > 0)
				WriteAll(Fd, Buffer.data(), Length);
			return;
		}
		if(Method == PROXY_METHOD_PLAYER_ACTION)
		{
			uint32_t RawId = 0;
			std::string Name;
			uint32_t Action = 0;
			uint32_t Duration = 0;
			std::string Reason;
			if(!ReadU32(Fd, RawId) || !ReadString(Fd, Name, 128) || !ReadU32(Fd, Action) ||
				!ReadU32(Fd, Duration) || !ReadString(Fd, Reason, 512))
				return;
			const QmSpectatorStatus Status = pHandle != nullptr ?
								 qm_spectator_rcon_session_player_action(pHandle, static_cast<int32_t>(RawId),
									 Name.c_str(), Action, Duration, Reason.c_str()) :
								 QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
			WriteI32(Fd, static_cast<int32_t>(Status));
			return;
		}
	}

	void ServerThread(int ListenFd, std::string Token)
	{
		while(!gs_LiveServer.Stop.load(std::memory_order_acquire))
		{
			pollfd Descriptor{};
			Descriptor.fd = ListenFd;
			Descriptor.events = POLLIN;
			const int Ready = poll(&Descriptor, 1, 200);
			if(Ready <= 0)
				continue;
			const int Client = accept(ListenFd, nullptr, nullptr);
			if(Client < 0)
				continue;
			HandleProxyClient(Client, Token);
			close(Client);
		}
	}

	void StopLiveShare()
	{
		std::thread OldThread;
		int ListenFd = -1;
		{
			const std::lock_guard<std::mutex> Lock(gs_LiveServer.Mutex);
			gs_LiveServer.Stop.store(true, std::memory_order_release);
			OldThread = std::move(gs_LiveServer.Thread);
			ListenFd = gs_LiveServer.ListenFd;
			gs_LiveServer.ListenFd = -1;
			gs_LiveServer.Port = 0;
			gs_LiveServer.Token.clear();
		}
		if(OldThread.joinable())
			OldThread.join();
		if(ListenFd >= 0)
			close(ListenFd);
	}

	std::string StartLiveShare()
	{
		SSnapshotData Data;
		if(ReadLocalSnapshot(Data) != QM_SPECTATOR_STATUS_OK ||
			Data.Session.state != QM_SPECTATOR_RCON_STATE_AUTHENTICATED)
			return "";
		StopLiveShare();
		const int Fd = socket(AF_INET, SOCK_STREAM, 0);
		if(Fd < 0)
			return "";
		int Reuse = 1;
		setsockopt(Fd, SOL_SOCKET, SO_REUSEADDR, &Reuse, sizeof(Reuse));
		sockaddr_in Address{};
		Address.sin_family = AF_INET;
		Address.sin_port = 0;
		Address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
		if(bind(Fd, reinterpret_cast<sockaddr *>(&Address), sizeof(Address)) != 0 || listen(Fd, 4) != 0)
		{
			close(Fd);
			return "";
		}
		socklen_t AddressLength = sizeof(Address);
		if(getsockname(Fd, reinterpret_cast<sockaddr *>(&Address), &AddressLength) != 0)
		{
			close(Fd);
			return "";
		}
		const uint16_t Port = ntohs(Address.sin_port);
		const std::string Token = RandomToken();
		{
			const std::lock_guard<std::mutex> Lock(gs_LiveServer.Mutex);
			gs_LiveServer.Stop.store(false, std::memory_order_release);
			gs_LiveServer.ListenFd = Fd;
			gs_LiveServer.Port = Port;
			gs_LiveServer.Token = Token;
			gs_LiveServer.Thread = std::thread(ServerThread, Fd, Token);
		}
		return std::to_string(Port) + ":" + Token;
	}

	bool ProxyActive()
	{
		const std::lock_guard<std::mutex> Lock(gs_Proxy.Mutex);
		return gs_Proxy.Active;
	}

	void ClearProxy()
	{
		const std::lock_guard<std::mutex> Lock(gs_Proxy.Mutex);
		gs_Proxy.Active = false;
		gs_Proxy.Port = 0;
		gs_Proxy.Token.clear();
	}

} // namespace

napi_value RconConnect(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[4];
	size_t Count = 4;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 4)
	{
		napi_throw_type_error(Env, nullptr, "Expected address, timeout, username and password");
		return nullptr;
	}
	std::string Address;
	std::string Username;
	std::string Password;
	int32_t Timeout = 0;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Address, 255) || Address.empty() ||
		napi_get_value_int32(Env, aArguments[1], &Timeout) != napi_ok || Timeout <= 0 || Timeout > 60000 ||
		!HarmonyGetStringArgument(Env, aArguments[2], &Username, 64) ||
		!HarmonyGetStringArgument(Env, aArguments[3], &Password, 256))
	{
		napi_throw_type_error(Env, nullptr, "Invalid RCON connection parameters");
		return nullptr;
	}
	ClearProxy();
	StopLiveShare();
	QmSpectator *pHandle = HarmonySpectatorHandle();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "RCON session unavailable");
		return nullptr;
	}
	const QmSpectatorStatus Status = qm_spectator_rcon_session_connect(
		pHandle, Address.c_str(), static_cast<uint32_t>(Timeout), Username.c_str(), Password.c_str());
	std::memset(Password.data(), 0, Password.size());
	return HarmonyMakeInt32(Env, static_cast<int32_t>(Status));
}

napi_value RconExecute(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "Expected a command");
		return nullptr;
	}
	std::string Command;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Command, 1024) || Command.empty())
	{
		napi_throw_type_error(Env, nullptr, "Invalid RCON command");
		return nullptr;
	}
	if(ProxyActive())
		return HarmonyMakeInt32(Env, ProxyExecute(Command));
	QmSpectator *pHandle = HarmonySpectatorHandle();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "RCON session unavailable");
		return nullptr;
	}
	return HarmonyMakeInt32(Env, static_cast<int32_t>(qm_spectator_rcon_session_execute(pHandle, Command.c_str())));
}

napi_value RconNormalizeAddress(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "Expected an address");
		return nullptr;
	}
	std::string Address;
	if(!HarmonyGetStringArgument(Env, aArguments[0], &Address, 255))
	{
		napi_throw_type_error(Env, nullptr, "Invalid address");
		return nullptr;
	}
	char aNormalized[256] = {};
	if(qm_spectator_rcon_normalize_address(Address.c_str(), aNormalized, sizeof(aNormalized)) != QM_SPECTATOR_STATUS_OK)
	{
		aNormalized[0] = '\0';
	}
	napi_value Result;
	napi_create_string_utf8(Env, aNormalized, NAPI_AUTO_LENGTH, &Result);
	return Result;
}

napi_value RconPlayerAction(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[5];
	size_t Count = 5;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 5)
	{
		napi_throw_type_error(Env, nullptr, "Expected player id, name, action, duration and reason");
		return nullptr;
	}
	int32_t PlayerId = 0;
	int32_t Action = 0;
	int32_t Duration = 0;
	std::string Name;
	std::string Reason;
	if(napi_get_value_int32(Env, aArguments[0], &PlayerId) != napi_ok ||
		!HarmonyGetStringArgument(Env, aArguments[1], &Name, 128) ||
		napi_get_value_int32(Env, aArguments[2], &Action) != napi_ok ||
		napi_get_value_int32(Env, aArguments[3], &Duration) != napi_ok || Duration < 0 ||
		!HarmonyGetStringArgument(Env, aArguments[4], &Reason, 512))
	{
		napi_throw_type_error(Env, nullptr, "Invalid RCON player action parameters");
		return nullptr;
	}
	if(ProxyActive())
		return HarmonyMakeInt32(Env, ProxyPlayerAction(PlayerId, Name, static_cast<uint32_t>(Action),
						     static_cast<uint32_t>(Duration), Reason));
	QmSpectator *pHandle = HarmonySpectatorHandle();
	if(pHandle == nullptr)
	{
		napi_throw_error(Env, nullptr, "RCON session unavailable");
		return nullptr;
	}
	const QmSpectatorStatus Status = qm_spectator_rcon_session_player_action(
		pHandle, PlayerId, Name.c_str(), static_cast<uint32_t>(Action), static_cast<uint32_t>(Duration), Reason.c_str());
	return HarmonyMakeInt32(Env, static_cast<int32_t>(Status));
}

napi_value RconDisconnect(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	if(ProxyActive())
	{
		ClearProxy();
		return HarmonyMakeInt32(Env, QM_SPECTATOR_STATUS_OK);
	}
	StopLiveShare();
	QmSpectator *pHandle = HarmonySpectatorHandle();
	if(pHandle == nullptr)
		return HarmonyMakeInt32(Env, QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	return HarmonyMakeInt32(Env, static_cast<int32_t>(qm_spectator_rcon_session_disconnect(pHandle)));
}

napi_value RconSnapshot(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	SSnapshotData Data;
	if(ProxyActive())
		ProxySnapshot(Data);
	else
		Data.Status = ReadLocalSnapshot(Data);
	napi_value Object;
	napi_create_object(Env, &Object);
	napi_value Value;
	napi_create_int32(Env, static_cast<int32_t>(Data.Status), &Value);
	napi_set_named_property(Env, Object, "status", Value);
	napi_create_uint32(Env, Data.Session.state, &Value);
	napi_set_named_property(Env, Object, "state", Value);
	napi_get_boolean(Env, Data.Session.connected != 0, &Value);
	napi_set_named_property(Env, Object, "connected", Value);
	napi_create_double(Env, static_cast<double>(Data.Session.revision), &Value);
	napi_set_named_property(Env, Object, "revision", Value);
	HarmonySetStringProperty(Env, Object, "address", Data.Session.server_address);
	HarmonySetStringProperty(Env, Object, "lastError", Data.Session.last_error);
	napi_get_boolean(Env, Data.Status == QM_SPECTATOR_STATUS_OK && Data.Complete, &Value);
	napi_set_named_property(Env, Object, "playersComplete", Value);
	napi_value Array;
	napi_create_array(Env, &Array);
	if(Data.Status == QM_SPECTATOR_STATUS_OK)
	{
		for(uint32_t i = 0; i < Data.Players.size(); i++)
		{
			const QmSpectatorRconPlayer &Player = Data.Players[i];
			napi_value PlayerObject;
			napi_create_object(Env, &PlayerObject);
			napi_create_int32(Env, Player.id, &Value);
			napi_set_named_property(Env, PlayerObject, "id", Value);
			napi_create_uint32(Env, Player.flags, &Value);
			napi_set_named_property(Env, PlayerObject, "flags", Value);
			HarmonySetStringProperty(Env, PlayerObject, "name", Player.name);
			HarmonySetStringProperty(Env, PlayerObject, "address", Player.address);
			HarmonySetStringProperty(Env, PlayerObject, "client", Player.client);
			napi_set_element(Env, Array, i, PlayerObject);
		}
	}
	napi_set_named_property(Env, Object, "players", Array);
	return Object;
}

napi_value RconPollLog(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[1];
	size_t Count = 1;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 1)
	{
		napi_throw_type_error(Env, nullptr, "Expected a byte limit");
		return nullptr;
	}
	int32_t MaxBytes = 0;
	if(napi_get_value_int32(Env, aArguments[0], &MaxBytes) != napi_ok || MaxBytes <= 0)
	{
		napi_throw_type_error(Env, nullptr, "Invalid byte limit");
		return nullptr;
	}
	const uint32_t Capacity = static_cast<uint32_t>(std::min(MaxBytes, 65536));
	std::string Output;
	if(ProxyActive())
	{
		Output = ProxyPollLog(Capacity);
	}
	else
	{
		QmSpectator *pHandle = HarmonySpectatorHandle();
		if(pHandle != nullptr)
		{
			std::vector<char> Buffer(Capacity + 1);
			uint32_t Length = 0;
			const QmSpectatorStatus Status = qm_spectator_rcon_session_poll_log(
				pHandle, Buffer.data(), Capacity, &Length, nullptr);
			if(Status == QM_SPECTATOR_STATUS_OK)
				Output.assign(Buffer.data(), Length);
			std::memset(Buffer.data(), 0, Buffer.size());
		}
	}
	napi_value Result;
	napi_create_string_utf8(Env, Output.data(), Output.size(), &Result);
	return Result;
}

napi_value RconStartLiveShare(napi_env Env, napi_callback_info Info)
{
	size_t Count = 0;
	if(napi_get_cb_info(Env, Info, &Count, nullptr, nullptr, nullptr) != napi_ok || Count != 0)
	{
		napi_throw_type_error(Env, nullptr, "Expected no arguments");
		return nullptr;
	}
	const std::string Share = StartLiveShare();
	napi_value Result;
	napi_create_string_utf8(Env, Share.c_str(), Share.size(), &Result);
	return Result;
}

napi_value RconAttachLiveShare(napi_env Env, napi_callback_info Info)
{
	napi_value aArguments[2];
	size_t Count = 2;
	if(napi_get_cb_info(Env, Info, &Count, aArguments, nullptr, nullptr) != napi_ok || Count != 2)
	{
		napi_throw_type_error(Env, nullptr, "Expected port and token");
		return nullptr;
	}
	int32_t Port = 0;
	std::string Token;
	if(napi_get_value_int32(Env, aArguments[0], &Port) != napi_ok || Port <= 0 || Port > 65535 ||
		!HarmonyGetStringArgument(Env, aArguments[1], &Token, 64) || Token.empty())
	{
		napi_throw_type_error(Env, nullptr, "Invalid live RCON share parameters");
		return nullptr;
	}
	{
		const std::lock_guard<std::mutex> Lock(gs_Proxy.Mutex);
		gs_Proxy.Active = true;
		gs_Proxy.Port = static_cast<uint16_t>(Port);
		gs_Proxy.Token = Token;
	}
	return HarmonyMakeInt32(Env, QM_SPECTATOR_STATUS_OK);
}
