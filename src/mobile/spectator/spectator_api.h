#ifndef MOBILE_SPECTATOR_SPECTATOR_API_H
#define MOBILE_SPECTATOR_SPECTATOR_API_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define QM_SPECTATOR_ABI_VERSION 2u

typedef struct QmSpectator QmSpectator;
typedef struct QmSpectatorPingRequest QmSpectatorPingRequest;

typedef int32_t QmSpectatorStatus;

#define QM_SPECTATOR_STATUS_OK ((QmSpectatorStatus)0)
#define QM_SPECTATOR_STATUS_INVALID_ARGUMENT ((QmSpectatorStatus)1)
#define QM_SPECTATOR_STATUS_UNSUPPORTED ((QmSpectatorStatus)2)
#define QM_SPECTATOR_STATUS_NOT_FOUND ((QmSpectatorStatus)3)
#define QM_SPECTATOR_STATUS_BUSY ((QmSpectatorStatus)4)
#define QM_SPECTATOR_STATUS_TIMEOUT ((QmSpectatorStatus)5)
#define QM_SPECTATOR_STATUS_CANCELLED ((QmSpectatorStatus)6)
#define QM_SPECTATOR_STATUS_NETWORK_ERROR ((QmSpectatorStatus)7)
#define QM_SPECTATOR_STATUS_INTERNAL_ERROR ((QmSpectatorStatus)8)

#define QM_SPECTATOR_COMMAND_GROUP_SERVER_BROWSER 1u
#define QM_SPECTATOR_COMMAND_GROUP_FRIENDS 2u
#define QM_SPECTATOR_COMMAND_GROUP_SPECTATE_SESSION 3u
#define QM_SPECTATOR_COMMAND_GROUP_SETTINGS 4u
#define QM_SPECTATOR_COMMAND_GROUP_RCON_SESSION 5u

#define QM_SPECTATOR_SERVER_BROWSER_COMMAND_REFRESH 1u
#define QM_SPECTATOR_FRIENDS_COMMAND_REFRESH 1u
#define QM_SPECTATOR_FRIENDS_COMMAND_ADD 2u
#define QM_SPECTATOR_FRIENDS_COMMAND_REMOVE 3u
#define QM_SPECTATOR_FRIENDS_COMMAND_SET_PINNED 4u
#define QM_SPECTATOR_SPECTATE_SESSION_COMMAND_START 1u
#define QM_SPECTATOR_SPECTATE_SESSION_COMMAND_STOP 2u
#define QM_SPECTATOR_SETTINGS_COMMAND_SET_FRAME_RATE 1u
#define QM_SPECTATOR_SETTINGS_COMMAND_SET_AUTO_SPECTATE 2u
#define QM_SPECTATOR_SETTINGS_COMMAND_SET_HIDE_HUD 3u
#define QM_SPECTATOR_SETTINGS_COMMAND_SET_VSYNC 4u
#define QM_SPECTATOR_RCON_SESSION_COMMAND_CONNECT 1u
#define QM_SPECTATOR_RCON_SESSION_COMMAND_DISCONNECT 2u
#define QM_SPECTATOR_RCON_SESSION_COMMAND_EXECUTE 3u
#define QM_SPECTATOR_RCON_SESSION_COMMAND_AUTH 4u
#define QM_SPECTATOR_RCON_SESSION_COMMAND_STATUS 5u

#define QM_SPECTATOR_RCON_STATE_IDLE 0u
#define QM_SPECTATOR_RCON_STATE_CONNECTING 1u
#define QM_SPECTATOR_RCON_STATE_JOINING 2u
#define QM_SPECTATOR_RCON_STATE_READY 3u
#define QM_SPECTATOR_RCON_STATE_AUTHENTICATING 4u
#define QM_SPECTATOR_RCON_STATE_AUTHENTICATED 5u
#define QM_SPECTATOR_RCON_STATE_DISCONNECTED 6u
#define QM_SPECTATOR_RCON_STATE_AUTH_FAILED 7u
#define QM_SPECTATOR_RCON_STATE_FAILED 8u
#define QM_SPECTATOR_RCON_STATE_TIMEOUT 9u

#define QM_SPECTATOR_SERVER_FLAG_PASSWORD (1u << 0)

#define QM_SPECTATOR_SERVER_CLIENT_FLAG_AFK (1u << 0)

#define QM_SPECTATOR_FRIEND_FLAG_PINNED (1u << 0)

#define QM_SPECTATOR_SPECTATE_SESSION_STATE_IDLE 0u
#define QM_SPECTATOR_SPECTATE_SESSION_STATE_CONNECTING 1u
#define QM_SPECTATOR_SPECTATE_SESSION_STATE_PLAYING 2u
#define QM_SPECTATOR_SPECTATE_SESSION_STATE_FAILED 3u

#define QM_SPECTATOR_SPECTATE_SESSION_FLAG_FOLLOW (1u << 0)
#define QM_SPECTATOR_SPECTATE_SESSION_FLAG_FOLLOW_CLAN (1u << 1)

typedef uint32_t QmSpectatorPingState;

#define QM_SPECTATOR_PING_STATE_PENDING 0u
#define QM_SPECTATOR_PING_STATE_READY 1u
#define QM_SPECTATOR_PING_STATE_TIMEOUT 2u
#define QM_SPECTATOR_PING_STATE_CANCELLED 3u
#define QM_SPECTATOR_PING_STATE_FAILED 4u

typedef struct QmSpectatorVersion
{
	uint32_t struct_size;
	uint32_t abi_version;
} QmSpectatorVersion;

typedef struct QmSpectatorCommand
{
	uint32_t struct_size;
	uint32_t group;
	uint32_t command;
	uint32_t flags;
	int64_t int_value;
	const char *utf8_value;
} QmSpectatorCommand;

typedef struct QmSpectatorPingSnapshot
{
	uint32_t struct_size;
	uint32_t abi_version;
	QmSpectatorPingState state;
	int32_t latency_ms;
	char address[256];
} QmSpectatorPingSnapshot;

typedef struct QmSpectatorSettingsSnapshot
{
	uint32_t struct_size;
	uint32_t abi_version;
	/* Equal to the previous snapshot's revision means no observable change
	 * (data or state) since then; the shell may skip parsing/rebuilding. */
	uint64_t revision;
	int32_t frame_rate;
	uint32_t auto_spectate;
	uint32_t hide_hud;
	uint32_t vsync;
} QmSpectatorSettingsSnapshot;

typedef struct QmSpectatorServerClient
{
	char name[128];
	char clan[64];
	char skin_name[64];
	int32_t country;
	int32_t score;
	uint32_t flags;
	uint32_t has_color_body;
	uint32_t has_color_feet;
	uint32_t color_body;
	uint32_t color_feet;
} QmSpectatorServerClient;

typedef struct QmSpectatorServerInfo
{
	char address[256];
	char connect_address[256];
	char name[256];
	char map_name[256];
	char game_type[128];
	char community[64];
	char location[128];
	uint32_t num_players;
	uint32_t max_players;
	/* -2 = unmeasured, -1 = measured no-response, >= 0 = measured latency. */
	int32_t ping_ms;
	uint32_t flags;
	/* Points into the handle's immutable snapshot storage and stays valid for
	 * the same lifetime as the snapshot server array. */
	const QmSpectatorServerClient *clients;
	uint32_t client_count;
	uint32_t reserved;
} QmSpectatorServerInfo;

typedef struct QmSpectatorCommunityInfo
{
	char id[64];
	char name[64];
	uint32_t server_count;
	uint32_t num_players;
} QmSpectatorCommunityInfo;

typedef struct QmSpectatorServerBrowserSnapshot
{
	uint32_t struct_size;
	uint32_t abi_version;
	/* Equal to the previous snapshot's revision means no observable change
	 * (data or state) since then; the shell may skip parsing/rebuilding but
	 * must still read `loading` to exit polling. Current producer note: the
	 * exposed revision is the state counter (loading/completion transitions,
	 * CQmServerBrowserService::m_StateRevision), while an internal data
	 * counter (m_DataRevision) tracks payload replacements separately. */
	uint64_t revision;
	/* Points into the handle's immutable snapshot storage. The pointer is
	 * valid until the next call to qm_spectator_server_browser_snapshot. */
	const QmSpectatorServerInfo *servers;
	uint32_t server_count;
	uint32_t loading;
	const QmSpectatorCommunityInfo *communities;
	uint32_t community_count;
	uint32_t reserved;
} QmSpectatorServerBrowserSnapshot;

typedef struct QmSpectatorFriendInfo
{
	char name[128];
	char clan[64];
	char server_address[256];
	char client_name[128];
	char client_clan[64];
	uint32_t online;
	uint32_t pinned;
} QmSpectatorFriendInfo;

typedef struct QmSpectatorFriendsSnapshot
{
	uint32_t struct_size;
	uint32_t abi_version;
	/* Equal to the previous snapshot's revision means no observable change
	 * (data or state) since then; the shell may skip parsing/rebuilding but
	 * must still read `loading` to exit polling. */
	uint64_t revision;
	/* Points into the handle's immutable snapshot storage. The pointer is
	 * valid until the next call to qm_spectator_friends_snapshot. */
	const QmSpectatorFriendInfo *friends;
	uint32_t friend_count;
	uint32_t loading;
} QmSpectatorFriendsSnapshot;

typedef struct QmSpectatorSpectateSessionSnapshot
{
	uint32_t struct_size;
	uint32_t abi_version;
	/* Equal to the previous snapshot's revision means no observable change
	 * (data or state) since then; the shell may skip parsing/rebuilding. */
	uint64_t revision;
	uint32_t state;
	uint32_t flags;
	char server_address[256];
	char follow_name[128];
	char follow_clan[64];
} QmSpectatorSpectateSessionSnapshot;

typedef struct QmSpectatorRconSessionSnapshot
{
	uint32_t struct_size;
	uint32_t abi_version;
	/* Equal to the previous snapshot's revision means no observable change
	 * (data or state) since then; the shell may skip parsing/rebuilding. */
	uint64_t revision;
	uint32_t state;
	uint32_t connected;
	char server_address[256];
	char last_error[256];
} QmSpectatorRconSessionSnapshot;

typedef struct QmSpectatorRconPlayer
{
	int32_t id;
	uint32_t flags;
	char name[128];
	char address[64];
	char client[32];
	uint32_t reserved;
} QmSpectatorRconPlayer;

typedef struct QmSpectatorRconPlayersSnapshot
{
	uint32_t struct_size;
	uint32_t abi_version;
	/* Equal to the previous snapshot's revision means no observable change
	 * (data or state) since then; the shell may skip parsing/rebuilding. */
	uint64_t revision;
	QmSpectatorRconPlayer *players;
	uint32_t capacity;
	uint32_t player_count;
	uint32_t complete;
	uint32_t reserved;
} QmSpectatorRconPlayersSnapshot;

/* Version handshake: shells must call this, verify abi_version, and reject mismatches; never keep a separate authoritative version copy in the shell (see ABI evolution decision doc, section 3). */
QmSpectatorStatus qm_spectator_get_version(QmSpectatorVersion *p_out);
QmSpectatorStatus qm_spectator_create(QmSpectator **pp_out);
void qm_spectator_destroy(QmSpectator *p_self);

/* ServerBrowser */
QmSpectatorStatus qm_spectator_server_browser_snapshot(const QmSpectator *p_self, QmSpectatorServerBrowserSnapshot *p_out);
/* Serializes the same snapshot as compact UTF-8 JSON for native shells.
 * Pass capacity 0 and a null buffer to query the required length. */
QmSpectatorStatus qm_spectator_server_browser_snapshot_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length);
QmSpectatorStatus qm_spectator_server_browser_command(QmSpectator *p_self, const QmSpectatorCommand *p_command);
QmSpectatorStatus qm_spectator_server_browser_ping_start(QmSpectator *p_self, const char *p_address, uint32_t timeout_ms, QmSpectatorPingRequest **pp_out);
QmSpectatorStatus qm_spectator_server_browser_ping_poll(const QmSpectatorPingRequest *p_request, QmSpectatorPingSnapshot *p_out);
QmSpectatorStatus qm_spectator_server_browser_ping_cancel(QmSpectatorPingRequest *p_request);
void qm_spectator_server_browser_ping_destroy(QmSpectatorPingRequest *p_request);

/* Friends */
/* Blocking exact-ID lookup against the official public DDNet player directory. Use a worker thread. */
QmSpectatorStatus qm_spectator_friends_lookup_player(const char *p_name, char *p_out, uint32_t capacity);
/* DDStats offline profile for one player (skin/clan/country/colors/last seen).
 * Blocking; use a worker thread. flags bit0: has color_body; bit1: has color_feet. */
typedef struct QmSpectatorFriendProfile
{
	uint32_t struct_size;
	uint32_t abi_version;
	uint32_t flags;
	int32_t country; /* -1 unknown */
	int32_t color_body;
	int32_t color_feet;
	char last_seen[16]; /* YYYY-MM-DD or empty */
	char skin_name[256];
	char clan[256];
} QmSpectatorFriendProfile;

QmSpectatorStatus qm_spectator_friends_fetch_profile(const char *p_name, QmSpectatorFriendProfile *p_out);
QmSpectatorStatus qm_spectator_friends_snapshot(const QmSpectator *p_self, QmSpectatorFriendsSnapshot *p_out);
QmSpectatorStatus qm_spectator_friends_snapshot_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length);
/* Replaces the whole friend list with a JSON array of
 * {"name":"...","clan":"...","pinned":true} entries. */
QmSpectatorStatus qm_spectator_friends_replace(QmSpectator *p_self, const char *p_json);
/* Command payloads:
 * ADD: utf8_value = name, flags bit QM_SPECTATOR_FRIEND_FLAG_PINNED.
 * REMOVE: utf8_value = name.
 * SET_PINNED: utf8_value = name, int_value != 0 or the pinned flag sets it.
 * Use the explicit functions below for clan-qualified entries. */
QmSpectatorStatus qm_spectator_friends_command(QmSpectator *p_self, const QmSpectatorCommand *p_command);
/* Unified lobby view: shells send the current query (search/community/sort/pings/friend filter)
 * as JSON; the returned snapshot applies filtering, sorting, friend grouping and measured
 * ping values in C++. Shells only render it. Keys: server_search, server_community,
 * only_non_empty, server_sort (players|ping|population_latency), server_reverse, pings
 * ({address: ms}, -1 = measured no-response), friend_search, friend_filter
 * (all|online|offline), presence_known, friend_last_seen ({lowercase name: date}).
 * Missing keys keep their previous values (partial update). */
QmSpectatorStatus qm_spectator_lobby_query_set_json(QmSpectator *p_self, const char *p_json);
QmSpectatorStatus qm_spectator_lobby_view_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length);
QmSpectatorStatus qm_spectator_friends_add(QmSpectator *p_self, const char *p_name, const char *p_clan, uint32_t pinned);
QmSpectatorStatus qm_spectator_friends_remove(QmSpectator *p_self, const char *p_name, const char *p_clan);
QmSpectatorStatus qm_spectator_friends_set_pinned(QmSpectator *p_self, const char *p_name, const char *p_clan, uint32_t pinned);

/* SpectateSession */
/* Spectate session: shells must go through these functions as the single source of truth and must not keep their own authoritative copy in the shell (see ABI evolution decision doc, section 3). */
QmSpectatorStatus qm_spectator_spectate_session_snapshot(const QmSpectator *p_self, QmSpectatorSpectateSessionSnapshot *p_out);
/* START accepts the server address in utf8_value. Use the explicit start
 * function when a follow target is needed. STOP is idempotent. */
QmSpectatorStatus qm_spectator_spectate_session_command(QmSpectator *p_self, const QmSpectatorCommand *p_command);
QmSpectatorStatus qm_spectator_spectate_session_start(QmSpectator *p_self, const char *p_server_address, const char *p_follow_name, const char *p_follow_clan);
QmSpectatorStatus qm_spectator_spectate_session_stop(QmSpectator *p_self);

/* Settings */
/* Settings: shells must go through these functions as the single source of truth and must not keep their own authoritative copy in the shell (see ABI evolution decision doc, section 3). */
QmSpectatorStatus qm_spectator_settings_snapshot(const QmSpectator *p_self, QmSpectatorSettingsSnapshot *p_out);
QmSpectatorStatus qm_spectator_settings_command(QmSpectator *p_self, const QmSpectatorCommand *p_command);

/* RconSession */
QmSpectatorStatus qm_spectator_rcon_session_snapshot(const QmSpectator *p_self, QmSpectatorRconSessionSnapshot *p_out);
QmSpectatorStatus qm_spectator_rcon_session_command(QmSpectator *p_self, const QmSpectatorCommand *p_command);
QmSpectatorStatus qm_spectator_rcon_session_connect(QmSpectator *p_self, const char *p_address, uint32_t timeout_ms);
QmSpectatorStatus qm_spectator_rcon_session_auth(QmSpectator *p_self, const char *p_username, const char *p_password);
QmSpectatorStatus qm_spectator_rcon_session_execute(QmSpectator *p_self, const char *p_command);
QmSpectatorStatus qm_spectator_rcon_session_status(QmSpectator *p_self);
QmSpectatorStatus qm_spectator_rcon_session_disconnect(QmSpectator *p_self);
QmSpectatorStatus qm_spectator_rcon_session_poll_log(QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length, uint32_t *p_dropped);
QmSpectatorStatus qm_spectator_rcon_session_players_snapshot(const QmSpectator *p_self, QmSpectatorRconPlayersSnapshot *p_out);

#ifdef __cplusplus
}
#endif

#endif
