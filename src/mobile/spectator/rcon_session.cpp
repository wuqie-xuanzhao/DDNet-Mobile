#include "rcon_session.h"

#include <base/mem.h>
#include <base/net.h>
#include <base/str.h>
#include <base/time.h>

#include <engine/message.h>
#include <engine/shared/config.h>
#include <engine/shared/network.h>
#include <engine/shared/protocol.h>
#include <engine/shared/protocol_ex.h>
#include <engine/shared/uuid_manager.h>

#include <game/version.h>

#include <algorithm>
#include <charconv>
#include <chrono>
#include <cstring>
#include <utility>

namespace
{
	constexpr size_t MAX_COMMAND_LENGTH = 1024;
	constexpr size_t MAX_PENDING_COMMANDS = 64;
	constexpr size_t MAX_LOG_LINES = 1024;
	constexpr size_t MAX_STATUS_PLAYERS = 256;
	constexpr int64_t STATUS_IDLE_TICKS = time_freq() * 600 / 1000;
	constexpr int64_t STATUS_FIRST_LINE_TICKS = time_freq() * 3;

	void EnsureNetworkInitialized()
	{
		static std::once_flag s_InitOnce;
		std::call_once(s_InitOnce, []() {
			net_init();
			if(g_Config.m_ConnTimeout <= 0)
			{
				// The lobby process does not create an engine or config manager.
				// CNetConnection reads these globals, so give it usable defaults.
				g_Config.m_ConnTimeout = 100;
				g_Config.m_ConnTimeoutProtection = 1000;
				CNetBase::Init();
			}
		});
	}

	void ClearString(std::string &Value)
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

	std::string SanitizeLine(const char *pLine)
	{
		char aBuffer[1024];
		str_copy(aBuffer, pLine, sizeof(aBuffer));
		str_sanitize_cc(aBuffer);
		if(!str_utf8_check(aBuffer))
		{
			str_copy(aBuffer, "(invalid text)", sizeof(aBuffer));
		}
		return aBuffer;
	}

	int64_t MsToTicks(uint32_t Milliseconds)
	{
		return static_cast<int64_t>(Milliseconds) * time_freq() / 1000;
	}

	bool ParsePort(const std::string &Text, int *pPort)
	{
		if(Text.empty() || pPort == nullptr)
		{
			return false;
		}
		int Value = 0;
		const auto Result = std::from_chars(Text.data(), Text.data() + Text.size(), Value);
		if(Result.ec != std::errc{} || Result.ptr != Text.data() + Text.size() || Value <= 0 || Value > 65535)
		{
			return false;
		}
		*pPort = Value;
		return true;
	}

	bool SplitHostPort(const std::string &Address, std::string *pHost, int *pPort)
	{
		if(Address.empty() || pHost == nullptr || pPort == nullptr)
		{
			return false;
		}
		if(Address[0] == '[')
		{
			const size_t Close = Address.find(']');
			if(Close == std::string::npos || Close == 1)
			{
				return false;
			}
			*pHost = Address.substr(1, Close - 1);
			*pPort = 0;
			if(Close + 1 < Address.size())
			{
				if(Address[Close + 1] != ':' || Close + 2 >= Address.size())
				{
					return false;
				}
				return ParsePort(Address.substr(Close + 2), pPort);
			}
			return true;
		}

		const size_t FirstColon = Address.find(':');
		const size_t LastColon = Address.rfind(':');
		if(FirstColon == std::string::npos)
		{
			*pHost = Address;
			*pPort = 0;
			return true;
		}
		if(FirstColon != LastColon)
		{
			// Bare IPv6 address without a port.
			*pHost = Address;
			*pPort = 0;
			return true;
		}

		*pHost = Address.substr(0, FirstColon);
		if(pHost->empty() || FirstColon + 1 >= Address.size())
		{
			return false;
		}
		return ParsePort(Address.substr(FirstColon + 1), pPort);
	}

	bool ResolveAddress(const std::string &Address, NETADDR *pOut)
	{
		if(Address.empty() || pOut == nullptr)
		{
			return false;
		}
		if(net_addr_from_str(pOut, Address.c_str()) == 0)
		{
			if(pOut->port == 0)
			{
				pOut->port = 8303;
			}
			return true;
		}

		std::string Host;
		int Port = 0;
		if(!SplitHostPort(Address, &Host, &Port))
		{
			return false;
		}
		if(net_host_lookup(Host.c_str(), pOut, NETTYPE_IPV4 | NETTYPE_IPV6) != 0)
		{
			return false;
		}
		pOut->port = Port != 0 ? Port : 8303;
		return true;
	}

	void SendMessage(CNetClient *pClient, CMsgPacker *pMessage, bool Flush)
	{
		CPacker Packer;
		Packer.Reset();
		if(pMessage->m_MsgId >= OFFSET_UUID)
		{
			Packer.AddInt(1); // NETMSG_EX, system message
			g_UuidManager.PackUuid(pMessage->m_MsgId, &Packer);
		}
		else
		{
			Packer.AddInt((pMessage->m_MsgId << 1) | (pMessage->m_System ? 1 : 0));
		}
		Packer.AddRaw(pMessage->Data(), pMessage->Size());

		CNetChunk Chunk = {};
		Chunk.m_ClientId = 0;
		Chunk.m_pData = Packer.Data();
		Chunk.m_DataSize = Packer.Size();
		Chunk.m_Flags = NETSENDFLAG_VITAL | (Flush ? NETSENDFLAG_FLUSH : 0);
		pClient->Send(&Chunk);

		// CNetClient copies the chunk into its resend buffer.
		std::memset(const_cast<unsigned char *>(Packer.Data()), 0, Packer.Size());
	}

	void SendInfo(CNetClient *pClient)
	{
#if defined(CONF_PLATFORM_ANDROID)
		const CUuid ConnectionId = RandomUuid();
		CMsgPacker Version(NETMSG_CLIENTVER, true);
		Version.AddRaw(&ConnectionId, sizeof(ConnectionId));
		Version.AddInt(DDNET_VERSION_NUMBER);
		Version.AddString(GAME_VERSION);
		SendMessage(pClient, &Version, true);
#endif
		CMsgPacker Msg(NETMSG_INFO, true);
		Msg.AddString(GAME_NETVERSION);
		Msg.AddString("");
		SendMessage(pClient, &Msg, true);
	}

	void SendReady(CNetClient *pClient)
	{
		CMsgPacker Msg(NETMSG_READY, true);
		SendMessage(pClient, &Msg, true);
	}

	void SendRconAuth(CNetClient *pClient, const std::string &Username, const std::string &Password)
	{
		CMsgPacker Msg(NETMSG_RCON_AUTH, true);
		Msg.AddString(Username.c_str());
		Msg.AddString(Password.c_str());
		Msg.AddInt(0); // Do not request the whole command list.
		SendMessage(pClient, &Msg, true);
		std::memset(const_cast<unsigned char *>(Msg.Data()), 0, Msg.Size());
	}

	void SendRconCommand(CNetClient *pClient, const std::string &Command)
	{
		CMsgPacker Msg(NETMSG_RCON_CMD, true);
		Msg.AddString(Command.c_str());
		SendMessage(pClient, &Msg, true);
	}

	class CRconNetClientGuard
	{
	public:
		explicit CRconNetClientGuard(CNetClient *pClient) :
			m_pClient(pClient)
		{
		}

		~CRconNetClientGuard()
		{
			m_pClient->Disconnect("");
			m_pClient->Close();
		}

		CRconNetClientGuard(const CRconNetClientGuard &) = delete;
		CRconNetClientGuard &operator=(const CRconNetClientGuard &) = delete;

	private:
		CNetClient *m_pClient;
	};
}

CQmRconSession::CQmRconSession() = default;

CQmRconSession::~CQmRconSession()
{
	Disconnect();
	JoinThread();
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	ClearCredentialsLocked();
	m_PendingCommands.clear();
	m_LogLines.clear();
	m_StatusPlayers.clear();
	m_Players.clear();
}

void CQmRconSession::SetCredentialsLocked(const std::string &Username, const std::string &Password)
{
	ClearString(m_Username);
	ClearString(m_Password);
	m_Username = Username;
	m_Password = Password;
	m_HasCredentials = true;
	m_AuthRequested = true;
}

void CQmRconSession::Connect(const std::string &Address, uint32_t TimeoutMs, const std::string &Username, const std::string &Password)
{
	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		m_Stop = true;
	}
	JoinThread();

	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		m_Stop = false;
		m_State = EState::Connecting;
		m_Connected = false;
		m_Revision++;
		m_ServerAddress = Address;
		m_LastError.clear();
		m_LogLines.clear();
		m_DroppedLogLines = 0;
		m_Players.clear();
		m_StatusPlayers.clear();
		m_StatusComplete = false;
		m_StatusActive = false;
		m_StatusLastLineTime = 0;
		m_LastStatusRequestTime = 0;
		m_PendingCommands.clear();
		ClearCredentialsLocked();
		m_AuthRequested = false;
		m_AuthSent = false;
		if(Password.empty())
		{
			m_State = EState::Failed;
			m_LastError = "password required";
			m_Stop = true;
			return;
		}
		SetCredentialsLocked(Username, Password);
	}

	m_Thread = std::thread(&CQmRconSession::Run, this, Address, TimeoutMs);
}

bool CQmRconSession::EnqueueLocked(const std::string &Command, bool CaptureStatus)
{
	if(m_State != EState::Authenticated || Command.empty() || Command.size() > MAX_COMMAND_LENGTH)
	{
		return false;
	}
	if(m_PendingCommands.size() >= MAX_PENDING_COMMANDS)
	{
		return false;
	}
	if(CaptureStatus)
	{
		if(m_StatusActive || std::any_of(m_PendingCommands.begin(), m_PendingCommands.end(), [](const SPendingCommand &Pending) {
			   return Pending.m_CaptureStatus;
		   }))
			return true;
		m_StatusComplete = false;
		m_StatusPlayers.clear();
	}
	m_PendingCommands.push_back({Command, CaptureStatus});
	return true;
}

bool CQmRconSession::Execute(const std::string &Command, bool CaptureStatus)
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	return EnqueueLocked(Command, CaptureStatus);
}

CQmRconSession::EExecuteResult CQmRconSession::ExecutePlayerCommand(int32_t PlayerId, const std::string &ExpectedName, const std::string &Command)
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	if(m_State != EState::Authenticated)
	{
		return EExecuteResult::Busy;
	}
	if(!ExpectedName.empty())
	{
		const bool Present = std::any_of(m_Players.begin(), m_Players.end(), [&](const SPlayer &Player) {
			return Player.m_Id == PlayerId && Player.m_Name == ExpectedName;
		});
		if(!Present)
		{
			return EExecuteResult::PlayerUnavailable;
		}
	}
	if(!EnqueueLocked(Command, false))
	{
		return EExecuteResult::Busy;
	}
	return EExecuteResult::Ok;
}

void CQmRconSession::Disconnect()
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	m_Stop = true;
	m_Connected = false;
	if(m_State != EState::AuthFailed && m_State != EState::Timeout && m_State != EState::Failed)
	{
		m_State = EState::Disconnected;
		m_Revision++;
	}
	m_PendingCommands.clear();
	m_Players.clear();
	m_StatusPlayers.clear();
	m_StatusActive = false;
	m_StatusComplete = false;
	m_AuthRequested = false;
	ClearCredentialsLocked();
}

CQmRconSession::SAdminView CQmRconSession::AdminView() const
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	SAdminView View;
	View.m_Snapshot.m_State = m_State;
	View.m_Snapshot.m_Connected = m_Connected;
	View.m_Snapshot.m_Revision = m_Revision;
	View.m_Snapshot.m_ServerAddress = m_ServerAddress;
	View.m_Snapshot.m_LastError = m_LastError;
	View.m_Players = m_Players;
	View.m_PlayersComplete = m_StatusComplete;
	return View;
}

size_t CQmRconSession::PollLog(char *pOut, size_t Capacity, uint32_t *pDropped)
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	if(pDropped != nullptr)
	{
		*pDropped = m_DroppedLogLines;
		m_DroppedLogLines = 0;
	}
	if(pOut == nullptr || Capacity == 0)
	{
		return 0;
	}

	size_t Used = 0;
	while(!m_LogLines.empty())
	{
		const std::string &Line = m_LogLines.front();
		const size_t Separator = Used != 0 ? 1 : 0;
		if(Used + Separator + Line.size() > Capacity)
		{
			if(Used == 0)
			{
				const size_t Take = (std::min)(Line.size(), Capacity);
				std::memcpy(pOut, Line.data(), Take);
				Used = Take;
				m_LogLines.pop_front();
			}
			break;
		}
		if(Separator != 0)
		{
			pOut[Used++] = '\n';
		}
		std::memcpy(pOut + Used, Line.data(), Line.size());
		Used += Line.size();
		m_LogLines.pop_front();
	}
	return Used;
}

void CQmRconSession::Run(std::string Address, uint32_t TimeoutMs)
{
	RunInternal(std::move(Address), TimeoutMs);
}

void CQmRconSession::RunInternal(std::string Address, uint32_t TimeoutMs)
{
	EnsureNetworkInitialized();

	NETADDR ServerAddress;
	if(!ResolveAddress(Address, &ServerAddress))
	{
		SetState(EState::Failed, "invalid server address");
		return;
	}

	NETADDR BindAddress = NETADDR_ZEROED;
	BindAddress.type = (ServerAddress.type & NETTYPE_IPV6) != 0 ? NETTYPE_IPV6 : NETTYPE_IPV4;

	CNetClient Client;
	if(!Client.Open(BindAddress))
	{
		SetState(EState::Failed, "could not open network socket");
		return;
	}
	CRconNetClientGuard ClientGuard(&Client);
	Client.Connect(&ServerAddress, 1);

	const int64_t JoinDeadline = time_get() + MsToTicks(TimeoutMs);
	int64_t AuthDeadline = 0;
	bool Online = false;

	while(!ShouldStop())
	{
		Client.Update();

		while(true)
		{
			CNetChunk Chunk;
			SECURITY_TOKEN Token = 0;
			if(Client.Recv(&Chunk, &Token, false) == 0)
			{
				break;
			}
			if((Chunk.m_Flags & NETSENDFLAG_CONNLESS) != 0)
			{
				continue;
			}
			HandlePacket(&Client, static_cast<const unsigned char *>(Chunk.m_pData), Chunk.m_DataSize);
		}

		if(Client.State() == NETSTATE_OFFLINE)
		{
			const char *pError = Client.ErrorString();
			if(!ShouldStop())
			{
				SetState(EState::Failed, pError[0] != '\0' ? pError : "connection closed");
			}
			break;
		}

		if(!Online && Client.State() == NETSTATE_ONLINE)
		{
			Online = true;
			{
				const std::lock_guard<std::mutex> Lock(m_Mutex);
				m_State = EState::Joining;
				m_Revision++;
			}
			SendInfo(&Client);
		}

		bool SendAuth = false;
		std::string Username;
		std::string Password;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_AuthRequested && !m_AuthSent && m_State == EState::Ready && m_HasCredentials)
			{
				m_AuthRequested = false;
				m_AuthSent = true;
				m_State = EState::Authenticating;
				m_Revision++;
				Username = m_Username;
				Password = m_Password;
				SendAuth = true;
				AuthDeadline = time_get() + MsToTicks(TimeoutMs);
			}
		}
		if(SendAuth)
		{
			SendRconAuth(&Client, Username, Password);
			ClearString(Username);
			ClearString(Password);
		}

		// 已鉴权后会话自己定时请求 status，玩家列表自动刷新，壳不用管节奏。
		// 在途 status 期间不重发；发送点仍是下面同一条队列 drain。
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_State == EState::Authenticated && !m_StatusActive)
			{
				const int64_t Now = time_get();
				if(Now - m_LastStatusRequestTime >= time_freq())
				{
					m_LastStatusRequestTime = Now;
					m_PendingCommands.push_back({"status", true});
				}
			}
		}

		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			while(!m_Stop && m_State == EState::Authenticated && !m_PendingCommands.empty())
			{
				const SPendingCommand &Command = m_PendingCommands.front();
				if(Command.m_CaptureStatus)
				{
					m_StatusPlayers.clear();
					m_StatusActive = true;
					m_StatusComplete = false;
					m_StatusLastLineTime = time_get();
					m_Revision++;
				}
				SendRconCommand(&Client, Command.m_Text);
				m_PendingCommands.pop_front();
			}
		}

		FinishStatusCaptureIfIdle(time_get());

		bool JoinTimeout = false;
		bool AuthTimeout = false;
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if((m_State == EState::Connecting || m_State == EState::Joining) && time_get() > JoinDeadline)
			{
				JoinTimeout = true;
			}
			if(m_State == EState::Authenticating && AuthDeadline != 0 && time_get() > AuthDeadline)
			{
				AuthTimeout = true;
			}
		}
		if(JoinTimeout)
		{
			SetState(EState::Timeout, "connection timed out");
			{
				const std::lock_guard<std::mutex> Lock(m_Mutex);
				m_Stop = true;
			}
			break;
		}
		if(AuthTimeout)
		{
			SetState(EState::Timeout, "rcon authentication timed out");
			{
				const std::lock_guard<std::mutex> Lock(m_Mutex);
				m_Stop = true;
			}
			break;
		}

		net_socket_read_wait(Client.m_Socket, std::chrono::milliseconds(10));
	}

	const std::lock_guard<std::mutex> Lock(m_Mutex);
	m_Connected = false;
	if(m_State != EState::AuthFailed && m_State != EState::Timeout && m_State != EState::Failed && m_State != EState::Disconnected)
	{
		m_State = EState::Disconnected;
		m_Revision++;
	}
}

void CQmRconSession::JoinThread()
{
	if(m_Thread.joinable())
	{
		m_Thread.join();
	}
}

bool CQmRconSession::ShouldStop() const
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	return m_Stop;
}

void CQmRconSession::SetState(EState State, const char *pError)
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	m_State = State;
	m_Connected = State == EState::Authenticated;
	if(pError != nullptr)
	{
		m_LastError = SanitizeLine(pError);
	}
	else if(State == EState::Authenticated)
	{
		m_LastError.clear();
	}
	m_Revision++;
}

void CQmRconSession::HandlePacket(CNetClient *pClient, const unsigned char *pData, int Size)
{
	CUnpacker Unpacker;
	Unpacker.Reset(pData, Size);
	const int MsgId = Unpacker.GetInt();
	if(Unpacker.Error() || MsgId < 0)
	{
		return;
	}

	const bool System = (MsgId & 1) != 0;
	const int Message = MsgId >> 1;
	if(Message == 0 || !System)
	{
		// Extended UUID messages and game messages are not needed here.
		return;
	}

	switch(Message)
	{
	case NETMSG_MAP_CHANGE:
	{
		Unpacker.GetString(CUnpacker::SANITIZE_CC | CUnpacker::SKIP_START_WHITESPACES);
		Unpacker.GetInt();
		Unpacker.GetInt();
		if(Unpacker.Error())
		{
			return;
		}

		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_Stop)
				return;
			m_AuthSent = false;
			m_State = EState::Ready;
			m_Connected = false;
			m_AuthRequested = m_HasCredentials;
			m_PendingCommands.clear();
			m_StatusPlayers.clear();
			m_StatusActive = false;
			m_StatusComplete = false;
			m_Players.clear();
			m_Revision++;
		}
		SendReady(pClient);
		break;
	}
	case NETMSG_RCON_AUTH_STATUS:
	{
		const int Authed = Unpacker.GetInt();
		const int CommandList = Unpacker.GetInt();
		(void)CommandList;
		if(Unpacker.Error())
		{
			return;
		}
		if(Authed != 0)
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			m_State = EState::Authenticated;
			m_Connected = true;
			m_LastError.clear();
			m_Revision++;
		}
		else
		{
			const std::lock_guard<std::mutex> Lock(m_Mutex);
			if(m_State == EState::Authenticating || m_State == EState::Authenticated)
			{
				const bool Revoked = m_State == EState::Authenticated;
				m_State = EState::AuthFailed;
				m_Connected = false;
				m_LastError = Revoked ? "rcon authorization revoked" : "rcon authentication rejected";
				m_PendingCommands.clear();
				m_Players.clear();
				m_StatusPlayers.clear();
				m_StatusActive = false;
				m_StatusComplete = false;
				ClearCredentialsLocked();
				m_Revision++;
				m_Stop = true;
			}
		}
		break;
	}
	case NETMSG_RCON_LINE:
	{
		const char *pLine = Unpacker.GetString();
		if(!Unpacker.Error())
		{
			HandleRconLine(pLine);
		}
		break;
	}
	case NETMSG_PING:
	{
		CMsgPacker Msg(NETMSG_PING_REPLY, true);
		SendMessage(pClient, &Msg, true);
		break;
	}
	default:
		break;
	}
}

void CQmRconSession::HandleRconLine(const char *pLine)
{
	if(pLine == nullptr)
	{
		return;
	}

	const std::string Line = SanitizeLine(pLine);
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	if(m_LogLines.size() >= MAX_LOG_LINES)
	{
		m_LogLines.pop_front();
		m_DroppedLogLines++;
	}
	m_LogLines.push_back(Line);

	SPlayer Player;
	if(m_StatusActive && QmRconParseStatusLine(Line.c_str(), &Player))
	{
		const auto Existing = std::find_if(m_StatusPlayers.begin(), m_StatusPlayers.end(), [&](const SPlayer &Entry) {
			return Entry.m_Id == Player.m_Id;
		});
		if(Existing != m_StatusPlayers.end())
			*Existing = std::move(Player);
		else if(m_StatusPlayers.size() < MAX_STATUS_PLAYERS)
			m_StatusPlayers.push_back(std::move(Player));
		m_StatusLastLineTime = time_get();
	}

	if(str_startswith(pLine, "Wrong password"))
	{
		if(m_State == EState::Authenticating)
		{
			m_State = EState::AuthFailed;
			m_Connected = false;
			m_LastError = Line;
			ClearCredentialsLocked();
			m_Revision++;
			m_Stop = true;
		}
	}
	else if(str_find_nocase(pLine, "authentication successful") != nullptr)
	{
		if(m_State == EState::Authenticating)
		{
			m_State = EState::Authenticated;
			m_Connected = true;
			m_LastError.clear();
			m_Revision++;
		}
	}
}

void CQmRconSession::FinalizeStatusCapture()
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	if(!m_StatusActive)
	{
		return;
	}
	std::sort(m_StatusPlayers.begin(), m_StatusPlayers.end(), [](const SPlayer &Left, const SPlayer &Right) {
		return Left.m_Id < Right.m_Id;
	});
	m_Players = std::move(m_StatusPlayers);
	m_StatusPlayers.clear();
	m_StatusActive = false;
	m_StatusComplete = true;
	m_Revision++;
}

void CQmRconSession::FinishStatusCaptureIfIdle(int64_t Now)
{
	constexpr int64_t STATUS_EMPTY_TIMEOUT_TICKS = STATUS_FIRST_LINE_TICKS;
	bool Finish = false;
	{
		const std::lock_guard<std::mutex> Lock(m_Mutex);
		if(!m_StatusActive)
			return;
		// `status` prints nothing on an empty server, so an idle capture with
		// zero parsed players is still a complete (empty) player list.
		const int64_t Timeout = m_StatusPlayers.empty() ? STATUS_EMPTY_TIMEOUT_TICKS : STATUS_IDLE_TICKS;
		if(Now - m_StatusLastLineTime > Timeout)
		{
			Finish = true;
		}
	}
	if(Finish)
	{
		FinalizeStatusCapture();
	}
}

void CQmRconSession::ClearCredentialsLocked()
{
	ClearString(m_Username);
	ClearString(m_Password);
	m_HasCredentials = false;
}
