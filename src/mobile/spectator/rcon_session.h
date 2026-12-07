#ifndef MOBILE_SPECTATOR_RCON_SESSION_H
#define MOBILE_SPECTATOR_RCON_SESSION_H

#include <cstddef>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

class CNetClient;

class CQmRconSession
{
public:
	enum class EState : uint32_t
	{
		Idle = 0,
		Connecting = 1,
		Joining = 2,
		Ready = 3,
		Authenticating = 4,
		Authenticated = 5,
		Disconnected = 6,
		AuthFailed = 7,
		Failed = 8,
		Timeout = 9,
	};

	struct SPlayer
	{
		int32_t m_Id = -1;
		uint32_t m_Flags = 0;
		std::string m_Name;
		std::string m_Address;
		std::string m_Client;
	};

	struct SSnapshot
	{
		EState m_State = EState::Idle;
		bool m_Connected = false;
		uint64_t m_Revision = 1;
		std::string m_ServerAddress;
		std::string m_LastError;
	};

	CQmRconSession();
	~CQmRconSession();

	CQmRconSession(const CQmRconSession &) = delete;
	CQmRconSession &operator=(const CQmRconSession &) = delete;

	void Connect(const std::string &Address, uint32_t TimeoutMs);
	bool Auth(const std::string &Username, const std::string &Password);
	bool Execute(const std::string &Command, bool CaptureStatus);
	void Disconnect();

	SSnapshot Snapshot() const;
	size_t PollLog(char *pOut, size_t Capacity, uint32_t *pDropped);
	size_t Players(std::vector<SPlayer> *pOut, bool *pComplete) const;

private:
	struct SPendingCommand
	{
		std::string m_Text;
		bool m_CaptureStatus;
	};

	void Run(std::string Address, uint32_t TimeoutMs);
	void RunInternal(std::string Address, uint32_t TimeoutMs);
	void JoinThread();
	bool ShouldStop() const;
	void SetState(EState State, const char *pError = nullptr);
	void HandlePacket(CNetClient *pClient, const unsigned char *pData, int Size);
	void HandleRconLine(const char *pLine);
	void FinalizeStatusCapture();
	void FinishStatusCaptureIfIdle(int64_t Now);
	void ClearCredentialsLocked();
	static bool ParseStatusLine(const char *pLine, SPlayer *pOut);

	mutable std::mutex m_Mutex;
	std::thread m_Thread;
	bool m_Stop = true;
	EState m_State = EState::Idle;
	bool m_Connected = false;
	uint64_t m_Revision = 1;
	std::string m_ServerAddress;
	std::string m_LastError;

	std::string m_Username;
	std::string m_Password;
	bool m_HasCredentials = false;
	bool m_AuthRequested = false;
	bool m_AuthSent = false;

	std::deque<SPendingCommand> m_PendingCommands;
	std::deque<std::string> m_LogLines;
	uint32_t m_DroppedLogLines = 0;

	std::vector<SPlayer> m_Players;
	std::vector<SPlayer> m_StatusPlayers;
	bool m_StatusComplete = false;
	bool m_StatusActive = false;
	int64_t m_StatusLastLineTime = 0;
};

#endif
