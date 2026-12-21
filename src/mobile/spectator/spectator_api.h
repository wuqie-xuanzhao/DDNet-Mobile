#ifndef MOBILE_SPECTATOR_SPECTATOR_API_H
#define MOBILE_SPECTATOR_SPECTATOR_API_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define QM_SPECTATOR_ABI_VERSION 6u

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

#define QM_SPECTATOR_RCON_ACTION_KICK 1u
#define QM_SPECTATOR_RCON_ACTION_BAN 2u
#define QM_SPECTATOR_RCON_ACTION_MUTE 3u
#define QM_SPECTATOR_RCON_ACTION_UNMUTE 4u
#define QM_SPECTATOR_RCON_ACTION_MOVE_SPECTATORS 5u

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
	/* Tail fields (ABI v3, additive): the full settings inventory the
	 * engine needs at session start. Defaults match the engine config
	 * defaults, so a shell that never seeds a field changes nothing.
	 * Ranges are validated by qm_spectator_settings_apply. */
	int32_t skin_source; /* 0 official, 1 community, 2 off, 3 custom URL, 4 ddstats */
	int32_t show_fps;
	int32_t nameplates;
	int32_t nameplates_clan;
	int32_t show_guide; /* other players' hook collision line */
	int32_t show_others; /* engine cl_show_others: 0 = off, 1 = on, 2 = own team only */
	int32_t show_others_alpha; /* 0..100, cl_show_others_alpha */
	int32_t show_chat;
	int32_t show_killfeed;
	int32_t high_detail;
	int32_t show_motd;
	int32_t auto_demo_record;
	int32_t auto_demo_max;
	int32_t snd_volume;
	int32_t snd_volume_ambient;
	int32_t snd_volume_effect;
	int32_t snd_volume_ui;
	char player_name[64];
	char player_clan[64];
	char skin_url[256];
	char language_file[128];
	char backend[32]; /* empty = leave the engine backend untouched */
	/* Tail field (additive): mobile free-view center crosshair, 1 = show (default). */
	int32_t show_center_crosshair;
	/* Tail field (additive): DDNet score HUD (cl_showhud_score), 1 = show; mobile default off. */
	int32_t show_hud_score;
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
	/* Internal snapshot storage owned by CQmFriendsService; valid until
	 * the next Snapshot() call on the same service. */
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
/* Configures SQLite persistence directory (<cache_dir>/ddnet-cache.sqlite3) for
 * desktop-compatible cross-session ping caching across Android, HarmonyOS and iOS. */
QmSpectatorStatus qm_spectator_set_cache_dir(QmSpectator *p_self, const char *p_cache_dir);

/* ServerBrowser */
QmSpectatorStatus qm_spectator_server_browser_refresh(QmSpectator *p_self);
/* Cheap revision/loading probe: reads the same state revision the JSON
 * snapshot carries, without building the JSON. Equal revision plus
 * loading==0 means the shell may skip fetching and rebuilding. */
typedef struct QmSpectatorPingResultsSnapshot
{
	uint32_t struct_size;
	uint32_t abi_version;
	int32_t *latencies_ms;
	uint32_t capacity;
	uint32_t count;
} QmSpectatorPingResultsSnapshot;

QmSpectatorStatus qm_spectator_server_browser_revision(const QmSpectator *p_self, uint64_t *p_revision, uint32_t *p_loading);
/* Combined lightweight revision probe covering server list, C++ Ping cache, and loading flag. */
QmSpectatorStatus qm_spectator_lobby_revision(const QmSpectator *p_self, uint64_t *p_server_revision, uint64_t *p_ping_revision, uint32_t *p_loading);
/* Updates priority endpoints (visible rows, bookmarks, friend servers) for C++ SWR ping scheduling. */
QmSpectatorStatus qm_spectator_server_browser_set_ping_targets(QmSpectator *p_self, const char *const *p_addresses, uint32_t count);
/* Clears both SQLite and in-memory Ping caches and triggers fresh measurement. */
QmSpectatorStatus qm_spectator_server_browser_clear_pings(QmSpectator *p_self);
/* Snapshots the latest C++ Ping cache for server sorting in lobby_view_json. */
QmSpectatorStatus qm_spectator_server_browser_resort(QmSpectator *p_self);
/* Returns compact {"revision":N,"pings":{"ip:port":ms}} from C++ Ping cache. */
QmSpectatorStatus qm_spectator_server_browser_pings_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length);
/* Serializes the same snapshot as compact UTF-8 JSON for native shells.
 * Pass capacity 0 and a null buffer to query the required length. */
QmSpectatorStatus qm_spectator_server_browser_snapshot_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length);
/* Blocking batch ping: measures every address (at most 12 in flight),
 * fills p_out->latencies_ms[i] with the measured ms or -1 (no response /
 * failed / invalid entry). Caller presets capacity and the buffer. */
QmSpectatorStatus qm_spectator_server_browser_ping_measure(const QmSpectator *p_self, const char *const *p_addresses, uint32_t count, uint32_t timeout_ms, QmSpectatorPingResultsSnapshot *p_out);

/* Friends */
/* Blocking exact-ID lookup against the official public DDNet player directory. Use a worker thread. */
QmSpectatorStatus qm_spectator_friends_lookup_player(const char *p_name, char *p_out, uint32_t capacity);
/* Handle-scoped variants that use the handle's installed CA bundle (HarmonyOS/iOS). */
QmSpectatorStatus qm_spectator_friends_lookup_player_ex(const QmSpectator *p_self, const char *p_name, char *p_out, uint32_t capacity);
/* Shared bookmark/connect address normalization; writes "" on invalid input. */
QmSpectatorStatus qm_spectator_normalize_server_address(const char *p_input, char *p_out, uint32_t capacity);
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
QmSpectatorStatus qm_spectator_friends_fetch_profile_ex(const QmSpectator *p_self, const char *p_name, QmSpectatorFriendProfile *p_out);
/* Replaces the whole friend list with a JSON array of
 * {"name":"...","clan":"...","pinned":true} entries. */
QmSpectatorStatus qm_spectator_friends_replace(QmSpectator *p_self, const char *p_json);
/* Unified lobby view: shells send the current query (search/community/sort/pings/friend filter)
 * as JSON; the returned snapshot applies filtering, sorting, friend grouping and measured
 * ping values in C++. Shells only render it. Keys: server_search, server_community,
 * only_non_empty, server_sort (players|ping|population_latency), server_reverse, pings
 * ({address: ms}, -1 = measured no-response), friend_search, friend_filter
 * (all|online|offline), presence_known, friend_last_seen ({lowercase name: date}).
 * Missing keys keep their previous values (partial update). */
QmSpectatorStatus qm_spectator_lobby_query_set_json(QmSpectator *p_self, const char *p_json);
QmSpectatorStatus qm_spectator_lobby_view_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length);
/* Online player name search over loaded server clients; returns lobby-view-shaped JSON (servers with one matched client each, max 40). */
QmSpectatorStatus qm_spectator_player_search_json(const QmSpectator *p_self, const char *p_query, char *p_out, uint32_t capacity, uint32_t *p_length);
/* SpectateSession */
/* Spectate session: shells must go through these functions as the single source of truth and must not keep their own authoritative copy in the shell (see ABI evolution decision doc, section 3). */
QmSpectatorStatus qm_spectator_spectate_session_snapshot(const QmSpectator *p_self, QmSpectatorSpectateSessionSnapshot *p_out);
QmSpectatorStatus qm_spectator_spectate_session_start(QmSpectator *p_self, const char *p_server_address, const char *p_follow_name, const char *p_follow_clan);
/* Settings */
/* Settings: shells must go through these functions as the single source of truth and must not keep their own authoritative copy in the shell (see ABI evolution decision doc, section 3). */
QmSpectatorStatus qm_spectator_settings_snapshot(const QmSpectator *p_self, QmSpectatorSettingsSnapshot *p_out);
/* Replaces the whole settings snapshot at once; struct_size must cover
 * the current snapshot size (tail fields included). Out-of-range values
 * reject the whole call without changes. Bumps revision once per call.
 * The revision field of the input is ignored. */
QmSpectatorStatus qm_spectator_settings_apply(QmSpectator *p_self, const QmSpectatorSettingsSnapshot *p_settings);

/* ResourceWorkshop: ddrace.cn texture catalog + on-disk local library
 * under the engine save directory. Catalog refresh and downloads run on a
 * C++ worker thread; shells poll the JSON snapshots. Slot indices follow
 * TextureSlotInfo order (game, entities, entity_bg, hud, particles,
 * emoticons, extras). */
QmSpectatorStatus qm_spectator_set_user_root(QmSpectator *p_self, const char *p_user_root);
QmSpectatorStatus qm_spectator_resource_refresh(QmSpectator *p_self);
QmSpectatorStatus qm_spectator_resource_catalog_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length);
/* Filtered/sorted catalog; folder "" = all, sort 0 default, 1 name asc, 2 name desc, 3 author, 4 downloads. */
QmSpectatorStatus qm_spectator_resource_catalog_query_json(const QmSpectator *p_self, const char *p_folder, const char *p_search, int32_t sort, char *p_out, uint32_t capacity, uint32_t *p_length);
QmSpectatorStatus qm_spectator_resource_library_json(const QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length);
QmSpectatorStatus qm_spectator_resource_download(QmSpectator *p_self, const char *p_hash);
QmSpectatorStatus qm_spectator_resource_apply(QmSpectator *p_self, int32_t slot_index, const char *p_id);
QmSpectatorStatus qm_spectator_resource_clear_active(QmSpectator *p_self, int32_t slot_index);
QmSpectatorStatus qm_spectator_resource_clear_pointer(QmSpectator *p_self, int32_t slot_index);
QmSpectatorStatus qm_spectator_resource_delete(QmSpectator *p_self, int32_t slot_index, const char *p_id);
QmSpectatorStatus qm_spectator_resource_import(QmSpectator *p_self, int32_t slot_index, const char *p_source_path, const char *p_display_name);
QmSpectatorStatus qm_spectator_resource_preview_path(const QmSpectator *p_self, const char *p_hash, const char *p_url, char *p_out, uint32_t capacity, uint32_t *p_length);
/* kind 0 = 本地贴图文件本体，1 = 本地 WebP 预览图（无预览时输出空串）。 */
QmSpectatorStatus qm_spectator_resource_local_path(const QmSpectator *p_self, int32_t slot_index, const char *p_id, int32_t kind, char *p_out, uint32_t capacity, uint32_t *p_length);
QmSpectatorStatus qm_spectator_sound_pack_import(QmSpectator *p_self, const char *p_source_path);
QmSpectatorStatus qm_spectator_sound_pack_clear(QmSpectator *p_self);
QmSpectatorStatus qm_spectator_sound_pack_active(const QmSpectator *p_self, int32_t *p_active);

/* Import validation shared by all shells: PNG bytes must decode and
 * divide evenly by columns/rows (and be RGBA when require_rgba);
 * demo paths must carry a readable header/map blob. On OK,
 * *p_out_valid is 1/0; validation failure is not an error status. */
QmSpectatorStatus qm_spectator_validate_texture(const void *p_data, uint32_t size, int32_t columns, int32_t rows, int32_t require_rgba, int32_t *p_out_valid);
QmSpectatorStatus qm_spectator_validate_demo(const char *p_path, int32_t *p_out_valid);

/* RconSession */
/* Normalizes an RCON endpoint (host[:port], tw-0.6/0.7+udp://, ddnet://, udp://)
 * to bare host:port; omitted port defaults to 8303. Shells must use this
 * instead of duplicating address parsing. */
QmSpectatorStatus qm_spectator_rcon_normalize_address(const char *p_input, char *p_out, uint32_t capacity);
/* Connect starts the session thread. Password is required. Username is optional:
 * official DDNet servers require admin/mod/helper; community servers generally
 * authenticate with an empty username. The session authenticates itself once
 * Ready and refreshes status once per second. */
QmSpectatorStatus qm_spectator_rcon_session_connect(QmSpectator *p_self, const char *p_address, uint32_t timeout_ms, const char *p_username, const char *p_password);
/* One consistent read: session snapshot + players + complete, taken
 * under a single lock. Either out-param may be null; at least one must
 * be non-null. For players, the caller presets capacity/players as with
 * the historical players snapshot. */
QmSpectatorStatus qm_spectator_rcon_session_admin_snapshot(const QmSpectator *p_self, QmSpectatorRconSessionSnapshot *p_session, QmSpectatorRconPlayersSnapshot *p_players);
QmSpectatorStatus qm_spectator_rcon_session_execute(QmSpectator *p_self, const char *p_command);
/* Validates the target still exists in the latest status snapshot (when
 * p_expected_name is non-empty), builds and enqueues the standard DDNet
 * command for action. duration is ban minutes (0..525600) or mute seconds
 * (1..86400); p_reason is sanitized/escaped and defaults when empty. */
QmSpectatorStatus qm_spectator_rcon_session_player_action(QmSpectator *p_self, int32_t player_id, const char *p_expected_name, uint32_t action, uint32_t duration, const char *p_reason);
QmSpectatorStatus qm_spectator_rcon_session_disconnect(QmSpectator *p_self);
QmSpectatorStatus qm_spectator_rcon_session_poll_log(QmSpectator *p_self, char *p_out, uint32_t capacity, uint32_t *p_length, uint32_t *p_dropped);

#ifdef __cplusplus
}
#endif

#endif
