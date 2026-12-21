#ifndef MOBILE_SPECTATOR_RCON_SESSION_H
#define MOBILE_SPECTATOR_RCON_SESSION_H

#include "rcon_status.h"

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

	using SPlayer = SQmRconStatusPlayer;

	struct SSnapshot
	{
		EState m_State = EState::Idle;
		bool m_Connected = false;
		uint64_t m_Revision = 1;
		std::string m_ServerAddress;
		std::string m_LastError;
	};

	// 一次拿全的管理视图：状态 + 玩家列表 + 完整性。三端壳的轮询循环只调
	// 这一个接口，不再分别取 Snapshot()/Players()/PlayersComplete。
	struct SAdminView
	{
		SSnapshot m_Snapshot;
		std::vector<SPlayer> m_Players;
		bool m_PlayersComplete = false;
	};
	enum class EExecuteResult : uint32_t
	{
		Ok = 0,
		Busy = 1,
		PlayerUnavailable = 2,
	};

	SAdminView AdminView() const;

	CQmRconSession();
	~CQmRconSession();

	CQmRconSession(const CQmRconSession &) = delete;
	CQmRconSession &operator=(const CQmRconSession &) = delete;

	// 带凭据连接：同一调用内登记凭据并请求鉴权，会话线程在 Ready 后自动发送。
	// 官方服务器需要用户名（admin/mod/helper）；社区服务器通常用户名留空。
	// 密码必填，空密码由 ABI 层拒绝。
	void Connect(const std::string &Address, uint32_t TimeoutMs, const std::string &Username, const std::string &Password);
	EExecuteResult ExecutePlayerCommand(int32_t PlayerId, const std::string &ExpectedName, const std::string &Command);
	bool Execute(const std::string &Command, bool CaptureStatus);
	void Disconnect();

	size_t PollLog(char *pOut, size_t Capacity, uint32_t *pDropped);

private:
	void SetCredentialsLocked(const std::string &Username, const std::string &Password);
	bool EnqueueLocked(const std::string &Command, bool CaptureStatus);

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
	int64_t m_LastStatusRequestTime = 0;
};

#endif
