/* RetroAchievements (rcheevos rc_client) ligado ao núcleo do GBAB. Veja gbab_ra.h. */
#include "gbab_ra.h"
#include "gbab_internal.h"

#include <rc_client.h>
#include <rc_consoles.h>
#include <rc_error.h>

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_ROM_BYTES (64u * 1024u * 1024u)

struct Pending {
	uint32_t id;
	rc_client_server_callback_t callback;
	void* callbackData;
	struct Pending* next;
};

struct GBABRA {
	rc_client_t* client;
	gbab_ra_http_fn http;
	gbab_ra_event_fn event;
	gbab_ra_notify_fn notify;
	void* ctx;
	char userAgent[160];

	pthread_mutex_t mutex; /* guarda pending e nextId */
	struct Pending* pending;
	uint32_t nextId;

	/* Jogo ligado (só mexe a thread principal; o gancho roda na thread do núcleo). */
	GBAB* game;
	struct mCore* core; /* lido pela thread do núcleo e pela principal (jogo pausado) */
	uint32_t loginToken;
	uint32_t loadToken;
};

/* ---- ajuda ---- */

static int _category(int result) {
	switch (result) {
	case RC_OK:
		return GBAB_RA_OK;
	case RC_INVALID_CREDENTIALS:
	case RC_EXPIRED_TOKEN:
	case RC_ACCESS_DENIED:
	case RC_LOGIN_REQUIRED:
		return GBAB_RA_ERR_CREDENTIALS;
	case RC_NO_GAME_LOADED:
		return GBAB_RA_ERR_UNKNOWN_GAME;
	case RC_ABORTED:
		return GBAB_RA_ERR_ABORTED;
	default:
		return GBAB_RA_ERR_OTHER;
	}
}

static void _copy(char* dst, size_t size, const char* src) {
	if (!src) {
		dst[0] = '\0';
		return;
	}
	snprintf(dst, size, "%s", src);
}

static uint8_t* _readFile(const char* path, size_t* size) {
	FILE* file = fopen(path, "rb");
	if (!file) {
		return NULL;
	}
	if (fseek(file, 0, SEEK_END) != 0) {
		fclose(file);
		return NULL;
	}
	long length = ftell(file);
	if (length <= 0 || (unsigned long) length > MAX_ROM_BYTES || fseek(file, 0, SEEK_SET) != 0) {
		fclose(file);
		return NULL;
	}
	uint8_t* data = malloc((size_t) length);
	if (!data) {
		fclose(file);
		return NULL;
	}
	size_t got = fread(data, 1, (size_t) length, file);
	fclose(file);
	if (got != (size_t) length) {
		free(data);
		return NULL;
	}
	*size = (size_t) length;
	return data;
}

/* ---- callbacks do rc_client ---- */

/* Versão do mGBA (definida no próprio núcleo). */
extern const char* const projectVersion;

static uint32_t _readMemory(uint32_t address, uint8_t* buffer, uint32_t count, rc_client_t* client) {
	GBABRA* ra = rc_client_get_userdata(client);
	struct mCore* core = ra ? __atomic_load_n(&ra->core, __ATOMIC_ACQUIRE) : NULL;
	if (!core) {
		return 0;
	}
	return gbab_internal_ra_read(core, address, buffer, count);
}

static void _serverCall(const rc_api_request_t* request, rc_client_server_callback_t callback, void* callbackData,
                        rc_client_t* client) {
	GBABRA* ra = rc_client_get_userdata(client);
	struct Pending* pending = calloc(1, sizeof(*pending));
	if (!pending || !ra) {
		free(pending);
		rc_api_server_response_t response = {"Out of memory", 13, RC_API_SERVER_RESPONSE_CLIENT_ERROR};
		callback(&response, callbackData);
		return;
	}
	pending->callback = callback;
	pending->callbackData = callbackData;
	pthread_mutex_lock(&ra->mutex);
	pending->id = ++ra->nextId;
	if (pending->id == 0) {
		pending->id = ++ra->nextId;
	}
	pending->next = ra->pending;
	ra->pending = pending;
	uint32_t id = pending->id;
	pthread_mutex_unlock(&ra->mutex);

	if (ra->http) {
		ra->http(ra->ctx, id, request->url, request->post_data, request->content_type, ra->userAgent);
	}
}

static void _event(const rc_client_event_t* event, rc_client_t* client) {
	GBABRA* ra = rc_client_get_userdata(client);
	if (!ra || !ra->event || !event) {
		return;
	}
	GBABRAEvent out;
	char message[512];
	memset(&out, 0, sizeof(out));
	switch (event->type) {
	case RC_CLIENT_EVENT_ACHIEVEMENT_TRIGGERED:
		if (!event->achievement) {
			return;
		}
		out.type = GBAB_RA_EVENT_ACHIEVEMENT;
		out.id = event->achievement->id;
		out.points = event->achievement->points;
		out.achievementType = event->achievement->type;
		out.title = event->achievement->title;
		out.description = event->achievement->description;
		out.badgeUrl = event->achievement->badge_url;
		break;
	case RC_CLIENT_EVENT_GAME_COMPLETED: {
		const rc_client_game_t* game = rc_client_get_game_info(client);
		out.type = GBAB_RA_EVENT_GAME_COMPLETED;
		out.title = game ? game->title : NULL;
		break;
	}
	case RC_CLIENT_EVENT_SUBSET_COMPLETED:
		out.type = GBAB_RA_EVENT_SUBSET_COMPLETED;
		out.title = event->subset ? event->subset->title : NULL;
		break;
	case RC_CLIENT_EVENT_SERVER_ERROR:
		out.type = GBAB_RA_EVENT_SERVER_ERROR;
		if (event->server_error) {
			snprintf(message, sizeof(message), "%s: %s", event->server_error->api ? event->server_error->api : "?",
			         event->server_error->error_message ? event->server_error->error_message : "?");
			out.message = message;
		}
		break;
	case RC_CLIENT_EVENT_DISCONNECTED:
		out.type = GBAB_RA_EVENT_DISCONNECTED;
		break;
	case RC_CLIENT_EVENT_RECONNECTED:
		out.type = GBAB_RA_EVENT_RECONNECTED;
		break;
	default:
		return; /* indicadores, placares etc.: ainda não usados */
	}
	ra->event(ra->ctx, &out);
}

static void _log(const char* message, const rc_client_t* client) {
	(void) client;
	fprintf(stderr, "[rcheevos] %s\n", message);
}

static void _loginDone(int result, const char* errorMessage, rc_client_t* client, void* userdata) {
	(void) client;
	GBABRA* ra = userdata;
	if (ra->notify) {
		ra->notify(ra->ctx, GBAB_RA_NOTIFY_LOGIN, ra->loginToken, _category(result), errorMessage);
	}
}

static void _loadDone(int result, const char* errorMessage, rc_client_t* client, void* userdata) {
	(void) client;
	GBABRA* ra = userdata;
	if (ra->notify) {
		ra->notify(ra->ctx, GBAB_RA_NOTIFY_LOAD_GAME, ra->loadToken, _category(result), errorMessage);
	}
}

/* Roda na thread do núcleo ao fim de cada quadro. */
static void _hook(void* ctx, struct mCore* core, int flags) {
	(void) core;
	GBABRA* ra = ctx;
	if (flags & GBAB_HOOK_RESET) {
		rc_client_reset(ra->client);
	}
	rc_client_do_frame(ra->client);
}

/* ---- ciclo de vida ---- */

GBABRA* gbab_ra_create(const char* appUserAgent, gbab_ra_http_fn http, gbab_ra_event_fn event,
                       gbab_ra_notify_fn notify, void* ctx) {
	GBABRA* ra = calloc(1, sizeof(*ra));
	if (!ra) {
		return NULL;
	}
	pthread_mutex_init(&ra->mutex, NULL);
	ra->http = http;
	ra->event = event;
	ra->notify = notify;
	ra->ctx = ctx;
	ra->client = rc_client_create(_readMemory, _serverCall);
	if (!ra->client) {
		pthread_mutex_destroy(&ra->mutex);
		free(ra);
		return NULL;
	}
	rc_client_set_userdata(ra->client, ra);
	rc_client_set_event_handler(ra->client, _event);
	/* Modo "normal" (sem restrições): o modo hardcore fica para uma versão futura. */
	rc_client_set_hardcore_enabled(ra->client, 0);
	/* A memória só é lida dentro de do_frame/idle, nunca por uma thread de rede. */
	rc_client_set_allow_background_memory_reads(ra->client, 0);
	if (getenv("GBAB_LOG")) {
		rc_client_enable_logging(ra->client, RC_CLIENT_LOG_LEVEL_INFO, _log);
	}

	char clause[64] = "";
	rc_client_get_user_agent_clause(ra->client, clause, sizeof(clause));
	/* Formato pedido pelo RetroAchievements: "App/versão (sistema) núcleo/versão" + a cláusula do rcheevos. */
	char core[48];
	const char* version = projectVersion ? projectVersion : "0";
	size_t n = 0;
	for (; version[n] && n < sizeof(core) - 1; ++n) {
		char c = version[n];
		core[n] = ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '.' || c == '-' ||
		           c == '+') ? c : '_';
	}
	core[n] = '\0';
	snprintf(ra->userAgent, sizeof(ra->userAgent), "%s mGBA/%s %s", appUserAgent ? appUserAgent : "GBAEmu", core, clause);
	return ra;
}

void gbab_ra_destroy(GBABRA* ra) {
	if (!ra) {
		return;
	}
	gbab_ra_unload_game(ra);
	rc_client_destroy(ra->client);
	pthread_mutex_lock(&ra->mutex);
	struct Pending* pending = ra->pending;
	ra->pending = NULL;
	pthread_mutex_unlock(&ra->mutex);
	while (pending) {
		struct Pending* next = pending->next;
		free(pending);
		pending = next;
	}
	pthread_mutex_destroy(&ra->mutex);
	free(ra);
}

void gbab_ra_http_complete(GBABRA* ra, uint32_t requestId, int httpStatus, const char* body, size_t bodyLength) {
	if (!ra) {
		return;
	}
	struct Pending* found = NULL;
	pthread_mutex_lock(&ra->mutex);
	struct Pending** link = &ra->pending;
	while (*link) {
		if ((*link)->id == requestId) {
			found = *link;
			*link = found->next;
			break;
		}
		link = &(*link)->next;
	}
	pthread_mutex_unlock(&ra->mutex);
	if (!found) {
		return;
	}
	rc_api_server_response_t response;
	memset(&response, 0, sizeof(response));
	response.body = body;
	response.body_length = body ? bodyLength : 0;
	if (httpStatus <= 0) {
		/* Sem resposta (sem rede, tempo esgotado): o rcheevos tenta de novo os envios pendentes. */
		response.http_status_code = RC_API_SERVER_RESPONSE_RETRYABLE_CLIENT_ERROR;
	} else {
		response.http_status_code = httpStatus;
	}
	rc_client_server_callback_t callback = found->callback;
	void* data = found->callbackData;
	free(found);
	callback(&response, data);
}

/* ---- conta ---- */

void gbab_ra_login_password(GBABRA* ra, const char* user, const char* password, uint32_t token) {
	if (!ra || !user || !password) {
		return;
	}
	ra->loginToken = token;
	rc_client_begin_login_with_password(ra->client, user, password, _loginDone, ra);
}

void gbab_ra_login_token(GBABRA* ra, const char* user, const char* apiToken, uint32_t token) {
	if (!ra || !user || !apiToken) {
		return;
	}
	ra->loginToken = token;
	rc_client_begin_login_with_token(ra->client, user, apiToken, _loginDone, ra);
}

void gbab_ra_logout(GBABRA* ra) {
	if (!ra) {
		return;
	}
	gbab_ra_unload_game(ra);
	rc_client_logout(ra->client);
}

int gbab_ra_user_info(GBABRA* ra, GBABRAUser* out) {
	if (!ra || !out) {
		return 0;
	}
	const rc_client_user_t* user = rc_client_get_user_info(ra->client);
	if (!user) {
		return 0;
	}
	memset(out, 0, sizeof(*out));
	_copy(out->username, sizeof(out->username), user->username);
	_copy(out->displayName, sizeof(out->displayName), user->display_name);
	_copy(out->token, sizeof(out->token), user->token);
	_copy(out->avatarUrl, sizeof(out->avatarUrl), user->avatar_url);
	out->score = user->score;
	out->softcoreScore = user->score_softcore;
	return 1;
}

/* ---- jogo ---- */

int gbab_ra_load_game(GBABRA* ra, GBAB* g, const char* romPath, uint32_t token) {
	if (!ra || !g || !romPath) {
		return GBAB_RA_ERR_OTHER;
	}
	if (!rc_client_get_user_info(ra->client)) {
		return GBAB_RA_ERR_CREDENTIALS;
	}
	struct mCore* core = gbab_internal_core(g);
	if (!core) {
		return GBAB_RA_ERR_OTHER;
	}
	size_t size = 0;
	uint8_t* data = _readFile(romPath, &size);
	if (!data) {
		return GBAB_RA_ERR_OTHER;
	}
	gbab_ra_unload_game(ra);
	ra->game = g;
	__atomic_store_n(&ra->core, core, __ATOMIC_RELEASE);
	gbab_internal_set_hook(g, _hook, ra);
	ra->loadToken = token;
	/* O hash da ROM é calculado aqui mesmo, antes de a chamada voltar: os dados podem ser liberados. */
	rc_client_begin_identify_and_load_game(ra->client, RC_CONSOLE_GAMEBOY_ADVANCE, romPath, data, size, _loadDone, ra);
	free(data);
	return GBAB_RA_OK;
}

void gbab_ra_unload_game(GBABRA* ra) {
	if (!ra) {
		return;
	}
	if (ra->game) {
		gbab_internal_set_hook(ra->game, NULL, NULL);
		ra->game = NULL;
	}
	__atomic_store_n(&ra->core, NULL, __ATOMIC_RELEASE);
	rc_client_unload_game(ra->client);
}

void gbab_ra_idle(GBABRA* ra) {
	if (!ra) {
		return;
	}
	if (ra->game && !gbab_is_paused(ra->game)) {
		return;
	}
	rc_client_idle(ra->client);
}

int gbab_ra_game_info(GBABRA* ra, GBABRAGame* out) {
	if (!ra || !out) {
		return 0;
	}
	const rc_client_game_t* game = rc_client_get_game_info(ra->client);
	if (!game || game->id == 0) {
		return 0;
	}
	memset(out, 0, sizeof(*out));
	out->gameId = game->id;
	_copy(out->title, sizeof(out->title), game->title);
	_copy(out->badgeUrl, sizeof(out->badgeUrl), game->badge_url);
	rc_client_user_game_summary_t summary;
	memset(&summary, 0, sizeof(summary));
	rc_client_get_user_game_summary(ra->client, &summary);
	out->numAchievements = summary.num_core_achievements;
	out->numUnlocked = summary.num_unlocked_achievements;
	out->numUnsupported = summary.num_unsupported_achievements;
	out->pointsTotal = summary.points_core;
	out->pointsUnlocked = summary.points_unlocked;
	return 1;
}

int gbab_ra_rich_presence(GBABRA* ra, char* out, size_t outSize) {
	if (!ra || !out || outSize == 0) {
		return 0;
	}
	out[0] = '\0';
	if (!rc_client_has_rich_presence(ra->client)) {
		return 0;
	}
	rc_client_get_rich_presence_message(ra->client, out, outSize);
	out[outSize - 1] = '\0';
	return out[0] != '\0';
}

/* ---- lista de conquistas ---- */

struct GBABRAList {
	rc_client_achievement_list_t* list;
};

GBABRAList* gbab_ra_list_create(GBABRA* ra) {
	if (!ra) {
		return NULL;
	}
	rc_client_achievement_list_t* list = rc_client_create_achievement_list(
	    ra->client, RC_CLIENT_ACHIEVEMENT_CATEGORY_CORE, RC_CLIENT_ACHIEVEMENT_LIST_GROUPING_LOCK_STATE);
	if (!list) {
		return NULL;
	}
	GBABRAList* wrapper = calloc(1, sizeof(*wrapper));
	if (!wrapper) {
		rc_client_destroy_achievement_list(list);
		return NULL;
	}
	wrapper->list = list;
	return wrapper;
}

uint32_t gbab_ra_list_bucket_count(const GBABRAList* list) {
	return list && list->list ? list->list->num_buckets : 0;
}

int gbab_ra_list_bucket_type(const GBABRAList* list, uint32_t bucket) {
	if (!list || !list->list || bucket >= list->list->num_buckets) {
		return 0;
	}
	return list->list->buckets[bucket].bucket_type;
}

uint32_t gbab_ra_list_item_count(const GBABRAList* list, uint32_t bucket) {
	if (!list || !list->list || bucket >= list->list->num_buckets) {
		return 0;
	}
	return list->list->buckets[bucket].num_achievements;
}

int gbab_ra_list_get(const GBABRAList* list, uint32_t bucket, uint32_t index, GBABRAAchievement* out) {
	if (!list || !list->list || !out || bucket >= list->list->num_buckets) {
		return 0;
	}
	const rc_client_achievement_bucket_t* b = &list->list->buckets[bucket];
	if (index >= b->num_achievements) {
		return 0;
	}
	const rc_client_achievement_t* a = b->achievements[index];
	memset(out, 0, sizeof(*out));
	out->id = a->id;
	out->points = a->points;
	out->title = a->title;
	out->description = a->description;
	out->badgeUrl = a->badge_url;
	out->badgeLockedUrl = a->badge_locked_url;
	out->progress = a->measured_progress;
	out->percent = a->measured_percent;
	out->rarity = a->rarity;
	out->unlockTime = (int64_t) a->unlock_time;
	out->unlocked = a->unlocked != 0;
	out->type = a->type;
	return 1;
}

void gbab_ra_list_destroy(GBABRAList* list) {
	if (!list) {
		return;
	}
	if (list->list) {
		rc_client_destroy_achievement_list(list->list);
	}
	free(list);
}
