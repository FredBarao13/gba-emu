/* Testes da integração com o RetroAchievements (Bridge/gbab_ra.c + rcheevos) no Linux.
 *
 * Um "servidor" falso responde às requisições (login, hash do jogo, conquistas, envio de
 * desbloqueio...) com JSON no formato real, e a ROM sintética dos testes (Tests/testrom.S)
 * serve de jogo: o contador de quadros em IWRAM e o "save" em SRAM disparam as conquistas.
 *
 * uso: test_ra rom.gba <md5 hexadecimal da rom>
 */
#include "gbab.h"
#include "gbab_internal.h"
#include "gbab_ra.h"

#include <mgba/core/core.h>
#include <mgba/internal/gba/gba.h>

#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define IW 0x03000000u
#define A_FRAME (IW + 0x00)
#define RA_FRAME 0x000000u /* mesmo contador, no endereço do RetroAchievements */

static int g_pass, g_fail;
static const char* g_rom;
static const char* g_md5;
static char g_tmp[256];

#define CHECK(cond, ...) \
	do { \
		if (cond) { \
			++g_pass; \
		} else { \
			++g_fail; \
			printf("  FAIL line %d: ", __LINE__); \
			printf(__VA_ARGS__); \
			printf("\n"); \
		} \
	} while (0)

static int64_t now_ms(void) {
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (int64_t) ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void sleep_ms(int ms) {
	struct timespec ts = {.tv_sec = ms / 1000, .tv_nsec = (long) (ms % 1000) * 1000000L};
	nanosleep(&ts, NULL);
}

static void* watchdog(void* arg) {
	(void) arg;
	sleep(180);
	printf("WATCHDOG: teste travou (deadlock?)\n");
	fflush(stdout);
	_exit(3);
	return NULL;
}

/* ---- servidor falso ---- */

static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_cv = PTHREAD_COND_INITIALIZER;
static GBABRA* g_ra;
static atomic_int g_inflight;

static int g_gameId = 777;        /* 0 = jogo desconhecido */
static int g_failAwards = 0;      /* quantos envios de conquista falham (sem rede) */
static int g_requests;
static char g_names[200][36];
static uint32_t g_awardIds[32];
static int g_awardHardcore[32];
static int g_awardCount;          /* requisições de envio recebidas (inclui as que falharam) */
static int g_awardOk;             /* enviadas com sucesso */
static char g_lastHash[64];
static char g_userAgent[256];
static int g_loginCount;
static int g_setsRequests;
static int g_sawNameless;

/* eventos e avisos recebidos */
static struct {
	int type;
	uint32_t id;
	char title[64];
	int type2;
} g_events[64];
static int g_eventCount;
static int g_notifyCount;
static struct {
	int kind;
	uint32_t token;
	int result;
	char message[128];
} g_lastNotify;

static bool param(const char* post, const char* key, char* out, size_t size) {
	size_t klen = strlen(key);
	const char* p = post;
	out[0] = '\0';
	while (p && *p) {
		if (strncmp(p, key, klen) == 0 && p[klen] == '=') {
			const char* v = p + klen + 1;
			size_t n = strcspn(v, "&");
			if (n >= size) {
				n = size - 1;
			}
			memcpy(out, v, n);
			out[n] = '\0';
			return true;
		}
		const char* amp = strchr(p, '&');
		p = amp ? amp + 1 : NULL;
	}
	return false;
}

struct Resp {
	uint32_t id;
	int status;
	char* body;
};

static void* resp_main(void* arg) {
	struct Resp* r = arg;
	sleep_ms(5); /* "latência de rede" */
	gbab_ra_http_complete(g_ra, r->id, r->status, r->body, r->body ? strlen(r->body) : 0);
	free(r->body);
	free(r);
	atomic_fetch_sub(&g_inflight, 1);
	return NULL;
}

static const char* ACHIEVEMENTS_JSON =
    "{\"Success\":true,\"GameId\":777,\"Title\":\"Test Game\",\"ConsoleId\":5,"
    "\"ImageIconUrl\":\"https://media.retroachievements.org/Images/000777.png\",\"RichPresenceGameId\":777,"
    "\"RichPresencePatch\":\"Format:F\\nFormatType=VALUE\\n\\nDisplay:\\nTeste no quadro @F(0xX000000)\",\"Sets\":[{\"AchievementSetId\":1,\"GameId\":777,\"Title\":\"Test Game\","
    "\"Type\":\"core\",\"ImageIconUrl\":\"https://media.retroachievements.org/Images/000777.png\","
    "\"Achievements\":["
    "{\"ID\":101,\"Title\":\"Frames\",\"Description\":\"Reach frame 120\",\"Flags\":3,\"Points\":5,"
    "\"MemAddr\":\"0xX000000>=120\",\"Author\":\"a\",\"BadgeName\":\"00101\",\"Created\":1,\"Modified\":1,"
    "\"Type\":\"\",\"Rarity\":50.0,\"RarityHardcore\":10.0},"
    "{\"ID\":102,\"Title\":\"Saved\",\"Description\":\"Write the save marker\",\"Flags\":3,\"Points\":10,"
    "\"MemAddr\":\"0xH048000=165\",\"Author\":\"a\",\"BadgeName\":\"00102\",\"Created\":1,\"Modified\":1,"
    "\"Type\":\"missable\",\"Rarity\":20.0,\"RarityHardcore\":5.0},"
    "{\"ID\":103,\"Title\":\"Timer\",\"Description\":\"Timer reaches 255\",\"Flags\":3,\"Points\":20,"
    "\"MemAddr\":\"0xH000010=255\",\"Author\":\"a\",\"BadgeName\":\"00103\",\"Created\":1,\"Modified\":1,"
    "\"Type\":\"\",\"Rarity\":1.0,\"RarityHardcore\":1.0}"
    "],\"Leaderboards\":[]}]}";

static void http_cb(void* ctx, uint32_t id, const char* url, const char* post, const char* contentType,
                    const char* userAgent) {
	(void) ctx;
	(void) url;
	(void) contentType;
	char name[32] = "";
	char value[96];
	int status = 200;
	char* body = NULL;
	if (!post || !param(post, "r", name, sizeof(name))) {
		snprintf(name, sizeof(name), "?");
	}
	pthread_mutex_lock(&g_mu);
	if (g_requests < 200) {
		snprintf(g_names[g_requests], sizeof(g_names[0]), "%s", name);
	}
	++g_requests;
	snprintf(g_userAgent, sizeof(g_userAgent), "%s", userAgent ? userAgent : "");
	if (strcmp(name, "login2") == 0) {
		++g_loginCount;
		char pw[96] = "";
		char tk[96] = "";
		param(post, "p", pw, sizeof(pw));
		param(post, "t", tk, sizeof(tk));
		if (pw[0] && strcmp(pw, "segredo") != 0) {
			status = 401;
			body = strdup("{\"Success\":false,\"Error\":\"Invalid user/password combination.\",\"Code\":\"invalid_credentials\"}");
		} else if (tk[0] && strcmp(tk, "TOK") != 0) {
			status = 401;
			body = strdup("{\"Success\":false,\"Error\":\"The token has expired.\",\"Code\":\"expired_token\"}");
		} else {
			body = strdup("{\"Success\":true,\"User\":\"Tester\",\"Token\":\"TOK\",\"Score\":123,"
			              "\"SoftcoreScore\":45,\"Messages\":0}");
		}
	} else if (strcmp(name, "achievementsets") == 0) {
		/* rcheevos 12.5 manda o hash direto: o servidor devolve o jogo (ou "não encontrado") */
		param(post, "m", g_lastHash, sizeof(g_lastHash));
		++g_setsRequests;
		if (g_gameId == 0) {
			status = 404;
			body = strdup("{\"Success\":false,\"Error\":\"Unknown game\",\"Code\":\"not_found\"}");
		} else {
			body = strdup(ACHIEVEMENTS_JSON);
		}
	} else if (strcmp(name, "startsession") == 0) {
		body = strdup("{\"Success\":true,\"Unlocks\":[{\"ID\":103,\"When\":1700000000}],"
		              "\"HardcoreUnlocks\":[],\"ServerNow\":1700000100}");
	} else if (strcmp(name, "awardachievement") == 0) {
		char a[32] = "", h[8] = "";
		param(post, "a", a, sizeof(a));
		param(post, "h", h, sizeof(h));
		if (g_awardCount < 32) {
			g_awardIds[g_awardCount] = (uint32_t) atoi(a);
			g_awardHardcore[g_awardCount] = atoi(h);
		}
		++g_awardCount;
		if (g_failAwards > 0) {
			--g_failAwards;
			status = 0; /* sem rede */
			body = strdup("Could not connect");
		} else {
			++g_awardOk;
			char text[200];
			snprintf(text, sizeof(text),
			         "{\"Success\":true,\"Score\":200,\"SoftcoreScore\":99,\"AchievementID\":%s,\"AchievementsRemaining\":1}",
			         a);
			body = strdup(text);
		}
	} else if (strcmp(name, "ping") == 0) {
		body = strdup("{\"Success\":true}");
	} else {
		g_sawNameless = 1;
		fprintf(stderr, "  (requisição inesperada: %s)\n", name);
		body = strdup("{\"Success\":true}");
	}
	(void) value;
	pthread_mutex_unlock(&g_mu);

	struct Resp* r = calloc(1, sizeof(*r));
	r->id = id;
	r->status = status;
	r->body = body;
	atomic_fetch_add(&g_inflight, 1);
	pthread_t th;
	pthread_create(&th, NULL, resp_main, r);
	pthread_detach(th);
}

static void event_cb(void* ctx, const GBABRAEvent* event) {
	(void) ctx;
	pthread_mutex_lock(&g_mu);
	if (g_eventCount < 64) {
		g_events[g_eventCount].type = event->type;
		g_events[g_eventCount].id = event->id;
		g_events[g_eventCount].type2 = event->achievementType;
		snprintf(g_events[g_eventCount].title, sizeof(g_events[0].title), "%s", event->title ? event->title : "");
		++g_eventCount;
	}
	pthread_cond_broadcast(&g_cv);
	pthread_mutex_unlock(&g_mu);
}

static void notify_cb(void* ctx, int kind, uint32_t token, int result, const char* message) {
	(void) ctx;
	pthread_mutex_lock(&g_mu);
	g_lastNotify.kind = kind;
	g_lastNotify.token = token;
	g_lastNotify.result = result;
	snprintf(g_lastNotify.message, sizeof(g_lastNotify.message), "%s", message ? message : "");
	++g_notifyCount;
	pthread_cond_broadcast(&g_cv);
	pthread_mutex_unlock(&g_mu);
}

/* ---- ajudas ---- */

static int count_events(int type, uint32_t id) {
	int n = 0, i;
	pthread_mutex_lock(&g_mu);
	for (i = 0; i < g_eventCount; ++i) {
		if (g_events[i].type == type && (id == 0 || g_events[i].id == id)) {
			++n;
		}
	}
	pthread_mutex_unlock(&g_mu);
	return n;
}

static bool wait_event(int type, uint32_t id, int timeoutMs, GBAB* idleGame) {
	int64_t end = now_ms() + timeoutMs;
	while (now_ms() < end) {
		if (count_events(type, id) > 0) {
			return true;
		}
		if (idleGame) {
			gbab_ra_idle(g_ra);
		}
		sleep_ms(5);
	}
	return false;
}

/* Espera o próximo aviso depois de `before` avisos; devolve false se estourar o tempo. */
static bool wait_notify(int before, int timeoutMs, bool idle) {
	int64_t end = now_ms() + timeoutMs;
	while (now_ms() < end) {
		pthread_mutex_lock(&g_mu);
		int n = g_notifyCount;
		pthread_mutex_unlock(&g_mu);
		if (n > before) {
			return true;
		}
		if (idle) {
			gbab_ra_idle(g_ra);
		}
		sleep_ms(5);
	}
	return false;
}

static int notify_count(void) {
	pthread_mutex_lock(&g_mu);
	int n = g_notifyCount;
	pthread_mutex_unlock(&g_mu);
	return n;
}

static bool wait_frame(GBAB* g, uint32_t min, int timeoutMs) {
	int64_t end = now_ms() + timeoutMs;
	while (now_ms() < end) {
		if (gbab_read32(g, A_FRAME) >= min) {
			return true;
		}
		sleep_ms(2);
	}
	return false;
}

static GBAB* make(const char* tag, const char* rom) {
	GBAB* g = gbab_create();
	char save[400];
	snprintf(save, sizeof(save), "%s/%s.sav", g_tmp, tag);
	int r = gbab_load_rom(g, rom, save, NULL);
	CHECK(r == GBAB_OK, "load_rom(%s) = %d", tag, r);
	gbab_set_audio_active(g, 0);
	return g;
}

static int count_requests(const char* name) {
	int n = 0, i;
	pthread_mutex_lock(&g_mu);
	for (i = 0; i < g_requests && i < 200; ++i) {
		if (strcmp(g_names[i], name) == 0) {
			++n;
		}
	}
	pthread_mutex_unlock(&g_mu);
	return n;
}

/* ---- testes ---- */

static void test_login(void) {
	printf("login\n");
	GBABRAUser user;
	CHECK(!gbab_ra_user_info(g_ra, &user), "sem login, sem usuário");

	int before = notify_count();
	gbab_ra_login_password(g_ra, "Tester", "errada", 11);
	CHECK(wait_notify(before, 5000, false), "aviso do login com senha errada");
	CHECK(g_lastNotify.kind == GBAB_RA_NOTIFY_LOGIN && g_lastNotify.token == 11, "kind/token do login");
	CHECK(g_lastNotify.result == GBAB_RA_ERR_CREDENTIALS, "senha errada = ERR_CREDENTIALS (%d, \"%s\")",
	      g_lastNotify.result, g_lastNotify.message);
	CHECK(!gbab_ra_user_info(g_ra, &user), "login recusado não deixa usuário");

	before = notify_count();
	gbab_ra_login_token(g_ra, "Tester", "VENCIDO", 12);
	CHECK(wait_notify(before, 5000, false), "aviso do login com token vencido");
	CHECK(g_lastNotify.result == GBAB_RA_ERR_CREDENTIALS && g_lastNotify.token == 12, "token vencido = ERR_CREDENTIALS (%d)",
	      g_lastNotify.result);

	before = notify_count();
	gbab_ra_login_password(g_ra, "Tester", "segredo", 13);
	CHECK(wait_notify(before, 5000, false), "aviso do login correto");
	CHECK(g_lastNotify.result == GBAB_RA_OK && g_lastNotify.token == 13, "login ok (%d, \"%s\")", g_lastNotify.result,
	      g_lastNotify.message);
	CHECK(gbab_ra_user_info(g_ra, &user), "usuário depois do login");
	CHECK(strcmp(user.username, "Tester") == 0, "usuário = %s", user.username);
	CHECK(strcmp(user.token, "TOK") == 0, "token = %s", user.token);
	CHECK(user.score == 123 && user.softcoreScore == 45, "pontuação %u / %u", user.score, user.softcoreScore);
	CHECK(strstr(g_userAgent, "GBAEmu-test") && strstr(g_userAgent, "rcheevos/") && strstr(g_userAgent, " mGBA/") && !strchr(strstr(g_userAgent, " mGBA/") + 6, '\n'), "user agent = \"%s\"", g_userAgent);
}

static void test_game(void) {
	printf("jogo: carregar, conquistas, envio, falta de rede\n");
	g_failAwards = 2; /* a 1ª conquista: duas tentativas sem rede, a 3ª passa */
	GBAB* g = make("game", g_rom);
	CHECK(gbab_start(g) == GBAB_OK, "start");
	gbab_set_speed(g, 6.0f);

	int before = notify_count();
	int r = gbab_ra_load_game(g_ra, g, g_rom, 21);
	CHECK(r == GBAB_RA_OK, "load_game = %d", r);
	CHECK(wait_notify(before, 8000, false), "aviso de carregar o jogo");
	CHECK(g_lastNotify.kind == GBAB_RA_NOTIFY_LOAD_GAME && g_lastNotify.token == 21, "kind/token");
	CHECK(g_lastNotify.result == GBAB_RA_OK, "carregou (%d, \"%s\")", g_lastNotify.result, g_lastNotify.message);
	CHECK(strcmp(g_lastHash, g_md5) == 0, "hash da ROM enviado = %s (esperado %s)", g_lastHash, g_md5);

	GBABRAGame info;
	CHECK(gbab_ra_game_info(g_ra, &info), "info do jogo");
	CHECK(info.gameId == 777 && strcmp(info.title, "Test Game") == 0, "jogo %u \"%s\"", info.gameId, info.title);
	CHECK(info.numAchievements == 3 && info.numUnlocked == 1, "conquistas %u, desbloqueadas %u", info.numAchievements,
	      info.numUnlocked);
	CHECK(info.pointsTotal == 35 && info.pointsUnlocked == 20, "pontos %u / %u", info.pointsTotal, info.pointsUnlocked);

	char presence[256];
	CHECK(gbab_ra_rich_presence(g_ra, presence, sizeof(presence)) == 1, "jogo tem presença rica");
	CHECK(strncmp(presence, "Teste no quadro ", 16) == 0, "texto da presença rica = \"%s\"", presence);
	char tiny[8];
	CHECK(gbab_ra_rich_presence(g_ra, tiny, sizeof(tiny)) == 1 && strlen(tiny) < sizeof(tiny), "buffer pequeno é respeitado");
	CHECK(gbab_ra_rich_presence(NULL, presence, sizeof(presence)) == 0 && gbab_ra_rich_presence(g_ra, NULL, 0) == 0, "argumentos inválidos");

	/* 101: contador de quadros em IWRAM (endereço 0 do RetroAchievements) */
	CHECK(wait_event(GBAB_RA_EVENT_ACHIEVEMENT, 101, 15000, NULL), "conquista 101 (quadro >= 120)");
	CHECK(gbab_read32(g, A_FRAME) >= 120, "o contador chegou a 120");
	/* sem rede nas duas primeiras tentativas: aviso de desconexão e depois de reconexão */
	CHECK(wait_event(GBAB_RA_EVENT_DISCONNECTED, 0, 10000, NULL), "aviso de desconexão");
	CHECK(wait_event(GBAB_RA_EVENT_RECONNECTED, 0, 15000, NULL), "aviso de reconexão (reenvio depois de 1 s)");
	pthread_mutex_lock(&g_mu);
	int awards101 = 0, i;
	for (i = 0; i < g_awardCount && i < 32; ++i) {
		if (g_awardIds[i] == 101) {
			++awards101;
			CHECK(g_awardHardcore[i] == 0, "envio da 101 no modo normal (h=%d)", g_awardHardcore[i]);
		}
	}
	int ok = g_awardOk;
	pthread_mutex_unlock(&g_mu);
	CHECK(awards101 == 3, "101 enviada 3 vezes (2 sem rede + 1 ok): %d", awards101);
	CHECK(ok == 1, "um envio concluído: %d", ok);
	CHECK(count_events(GBAB_RA_EVENT_ACHIEVEMENT, 101) == 1, "o aviso da 101 vem uma vez só");

	/* 102: o "save" em SRAM (endereço 0x048000 do RetroAchievements) */
	CHECK(count_events(GBAB_RA_EVENT_ACHIEVEMENT, 102) == 0, "102 ainda bloqueada");
	gbab_set_keys(g, GBAB_KEY_R); /* a ROM escreve 0xA5 no primeiro byte da SRAM */
	CHECK(wait_event(GBAB_RA_EVENT_ACHIEVEMENT, 102, 10000, NULL), "conquista 102 (SRAM)");
	gbab_set_keys(g, 0);
	sleep_ms(300);
	pthread_mutex_lock(&g_mu);
	int sent102 = 0;
	for (i = 0; i < g_awardCount && i < 32; ++i) {
		if (g_awardIds[i] == 102) {
			++sent102;
		}
	}
	pthread_mutex_unlock(&g_mu);
	CHECK(sent102 == 1, "102 enviada uma vez: %d", sent102);
	CHECK(count_events(GBAB_RA_EVENT_ACHIEVEMENT, 0) == 2, "dois avisos de conquista no total");

	/* 103 já estava desbloqueada no servidor: o timer chega a 255 e nada acontece */
	CHECK(wait_frame(g, 300, 20000), "o jogo passou do quadro 300");
	CHECK(count_events(GBAB_RA_EVENT_ACHIEVEMENT, 103) == 0, "103 não dispara de novo");
	pthread_mutex_lock(&g_mu);
	for (i = 0; i < g_awardCount && i < 32; ++i) {
		CHECK(g_awardIds[i] != 103, "103 não é reenviada");
	}
	pthread_mutex_unlock(&g_mu);

	/* lista */
	GBABRAList* list = gbab_ra_list_create(g_ra);
	CHECK(list != NULL, "lista de conquistas");
	if (list) {
		uint32_t buckets = gbab_ra_list_bucket_count(list), b;
		uint32_t unlocked = 0, locked = 0;
		bool foundFrames = false;
		for (b = 0; b < buckets; ++b) {
			int type = gbab_ra_list_bucket_type(list, b);
			uint32_t n = gbab_ra_list_item_count(list, b), k;
			if (type == 2) {
				unlocked += n;
			} else if (type == 1) {
				locked += n;
			}
			for (k = 0; k < n; ++k) {
				GBABRAAchievement a;
				CHECK(gbab_ra_list_get(list, b, k, &a), "item da lista");
				if (a.id == 101) {
					foundFrames = true;
					CHECK(type == 2 && a.unlocked, "101 está no grupo das desbloqueadas");
					CHECK(strcmp(a.title, "Frames") == 0 && a.points == 5, "título/pontos da 101");
					CHECK(strstr(a.badgeUrl, "00101") != NULL, "imagem da 101: %s", a.badgeUrl);
					CHECK(strstr(a.badgeLockedUrl, "00101") != NULL, "imagem em cinza da 101: %s", a.badgeLockedUrl);
					CHECK(a.unlockTime > 0, "hora do desbloqueio da 101");
				}
				if (a.id == 103) {
					CHECK(type == 2 && a.unlocked && a.unlockTime == 1700000000, "103 desbloqueada pelo servidor");
				}
			}
		}
		CHECK(foundFrames, "a 101 aparece na lista");
		CHECK(unlocked == 3 && locked == 0, "grupos: %u desbloqueadas, %u bloqueadas", unlocked, locked);
		GBABRAAchievement none;
		CHECK(!gbab_ra_list_get(list, 99, 0, &none), "grupo inexistente");
		gbab_ra_list_destroy(list);
	}

	/* desligar do jogo */
	gbab_ra_unload_game(g_ra);
	CHECK(!gbab_ra_game_info(g_ra, &info), "sem jogo depois de descarregar");
	CHECK(gbab_ra_rich_presence(g_ra, presence, sizeof(presence)) == 0, "sem presença rica sem jogo");
	GBABRAList* empty = gbab_ra_list_create(g_ra);
	CHECK(empty == NULL || gbab_ra_list_bucket_count(empty) == 0, "lista sem jogo é vazia");
	gbab_ra_list_destroy(empty);
	int awardsBefore;
	pthread_mutex_lock(&g_mu);
	awardsBefore = g_awardCount;
	pthread_mutex_unlock(&g_mu);
	gbab_set_keys(g, GBAB_KEY_R);
	sleep_ms(300);
	gbab_set_keys(g, 0);
	pthread_mutex_lock(&g_mu);
	CHECK(g_awardCount == awardsBefore, "nada é enviado depois de descarregar");
	pthread_mutex_unlock(&g_mu);
	gbab_destroy(g);
	CHECK(!g_sawNameless, "nenhuma requisição desconhecida");
	CHECK(count_requests("ping") >= 0, "contagem de pings");
}

static void test_paused_load(void) {
	printf("jogo: carregar com o jogo pausado (idle)\n");
	GBAB* g = make("paused", g_rom);
	CHECK(gbab_start(g) == GBAB_OK, "start");
	wait_frame(g, 5, 5000);
	gbab_set_paused(g, 1);
	sleep_ms(50);
	uint32_t frozen = gbab_read32(g, A_FRAME);
	int before = notify_count();
	CHECK(gbab_ra_load_game(g_ra, g, g_rom, 31) == GBAB_RA_OK, "load_game com pausa");
	/* pausado: a ativação das conquistas só anda com gbab_ra_idle */
	CHECK(wait_notify(before, 8000, true), "aviso chega com idle mesmo pausado");
	CHECK(g_lastNotify.result == GBAB_RA_OK && g_lastNotify.token == 31, "carregou pausado (%d \"%s\")",
	      g_lastNotify.result, g_lastNotify.message);
	GBABRAGame info;
	CHECK(gbab_ra_game_info(g_ra, &info) && info.numAchievements == 3, "conquistas disponíveis com o jogo pausado");
	CHECK(gbab_read32(g, A_FRAME) == frozen, "o jogo continuou pausado");
	gbab_ra_unload_game(g_ra);
	gbab_destroy(g);
}

static void test_unknown_game(void) {
	printf("jogo desconhecido\n");
	g_gameId = 0;
	GBAB* g = make("unknown", g_rom);
	CHECK(gbab_start(g) == GBAB_OK, "start");
	int before = notify_count();
	CHECK(gbab_ra_load_game(g_ra, g, g_rom, 41) == GBAB_RA_OK, "load_game");
	CHECK(wait_notify(before, 8000, false), "aviso");
	CHECK(g_lastNotify.result == GBAB_RA_ERR_UNKNOWN_GAME && g_lastNotify.token == 41,
	      "jogo fora do RetroAchievements = ERR_UNKNOWN_GAME (%d \"%s\")", g_lastNotify.result, g_lastNotify.message);
	GBABRAGame info;
	CHECK(!gbab_ra_game_info(g_ra, &info), "sem info de jogo desconhecido");
	uint32_t f = gbab_read32(g, A_FRAME);
	CHECK(wait_frame(g, f + 60, 10000), "o jogo segue rodando sem conquistas");
	gbab_ra_unload_game(g_ra);
	gbab_destroy(g);
	g_gameId = 777;

	/* arquivo que não existe / sem login: não começa nada */
	GBAB* h = make("nofile", g_rom);
	CHECK(gbab_ra_load_game(g_ra, h, "/nao/existe.gba", 42) != GBAB_RA_OK, "ROM inexistente é recusada");
	gbab_destroy(h);
}

/* Gancho por quadro: o aviso de "pulo" da memória depois de reset e de save state. */
struct HookLog {
	atomic_int frames;
	atomic_int resets;
};

static void hook_fn(void* ctx, struct mCore* core, int flags) {
	struct HookLog* log = ctx;
	(void) core;
	if (flags & GBAB_HOOK_FRAME) {
		atomic_fetch_add(&log->frames, 1);
	}
	if (flags & GBAB_HOOK_RESET) {
		atomic_fetch_add(&log->resets, 1);
	}
}

static void test_hook(void) {
	printf("gancho por quadro: reset e save state\n");
	GBAB* g = make("hook", g_rom);
	CHECK(gbab_start(g) == GBAB_OK, "start");
	struct HookLog log = {0, 0};
	gbab_internal_set_hook(g, hook_fn, &log);
	sleep_ms(300);
	CHECK(atomic_load(&log.frames) > 5, "o gancho roda a cada quadro (%d)", atomic_load(&log.frames));
	CHECK(atomic_load(&log.resets) == 0, "sem reset por enquanto");

	gbab_reset(g);
	sleep_ms(200);
	CHECK(atomic_load(&log.resets) == 1, "reset avisado uma vez (%d)", atomic_load(&log.resets));
	sleep_ms(200);
	CHECK(atomic_load(&log.resets) == 1, "e só uma vez (%d)", atomic_load(&log.resets));

	char path[400];
	snprintf(path, sizeof(path), "%s/hook.ss0", g_tmp);
	CHECK(gbab_state_save(g, path) == GBAB_OK, "salvar state");
	sleep_ms(100);
	CHECK(atomic_load(&log.resets) == 1, "salvar state não é um pulo (%d)", atomic_load(&log.resets));
	CHECK(gbab_state_load(g, path) == GBAB_OK, "carregar state");
	sleep_ms(200);
	CHECK(atomic_load(&log.resets) == 2, "carregar state avisado uma vez (%d)", atomic_load(&log.resets));

	gbab_internal_set_hook(g, NULL, NULL);
	int frames = atomic_load(&log.frames); /* depois de tirar: a troca para o núcleo antes de voltar */
	sleep_ms(200);
	CHECK(atomic_load(&log.frames) == frames, "depois de tirar, o gancho não roda mais");
	gbab_destroy(g);
}

/* Leitura de memória no mapa do RetroAchievements. */
static void test_memory(void) {
	printf("memória: mapa do RetroAchievements\n");
	GBAB* g = make("mem", g_rom);
	CHECK(gbab_start(g) == GBAB_OK, "start");
	CHECK(wait_frame(g, 20, 5000), "rodando");
	gbab_set_keys(g, GBAB_KEY_R);
	sleep_ms(200);
	gbab_set_keys(g, 0);
	gbab_set_paused(g, 1);
	sleep_ms(100);
	struct mCore* core = gbab_internal_core(g);
	uint8_t buf[8];

	/* IWRAM: o contador de quadros */
	uint32_t want = gbab_read32(g, A_FRAME);
	CHECK(gbab_internal_ra_read(core, RA_FRAME, buf, 4) == 4, "lê 4 bytes da IWRAM");
	uint32_t got = buf[0] | (buf[1] << 8) | (buf[2] << 16) | ((uint32_t) buf[3] << 24);
	CHECK(got == want, "IWRAM bate com o barramento: %u x %u", got, want);

	/* o timer (byte em +0x10) */
	CHECK(gbab_internal_ra_read(core, 0x10, buf, 1) == 1 && buf[0] == (uint8_t) gbab_read8(g, IW + 0x10), "byte da IWRAM");

	/* SRAM: o "save" que a ROM escreveu enquanto R estava apertado */
	CHECK(gbab_internal_ra_read(core, 0x048000, buf, 4) == 4, "lê 4 bytes da SRAM");
	CHECK(buf[0] == 0xA5 && buf[1] == 0x5A, "SRAM %02X %02X", buf[0], buf[1]);
	CHECK(buf[3] == gbab_read8(g, 0x0E000003), "SRAM[3] = contador de boot");

	/* passar de uma região para a outra, e o fim do mapa */
	CHECK(gbab_internal_ra_read(core, 0x7FFE, buf, 4) == 4, "cruza IWRAM -> EWRAM");
	CHECK(gbab_internal_ra_read(core, 0x47FFE, buf, 4) == 4, "cruza EWRAM -> SRAM");
	CHECK(gbab_internal_ra_read(core, 0x04FFFE, buf, 4) == 2, "a SRAM de 32 KB termina em 0x04FFFF");
	CHECK(gbab_internal_ra_read(core, 0x057FFE, buf, 4) == 0, "o resto da área do save não existe para esta ROM");
	CHECK(gbab_internal_ra_read(core, 0x058000, buf, 1) == 0, "fora do mapa não lê nada");
	CHECK(gbab_internal_ra_read(core, 0x0FFFFFFF, buf, 1) == 0, "endereço absurdo");
	CHECK(gbab_internal_ra_read(NULL, 0, buf, 1) == 0, "sem núcleo");
	gbab_destroy(g);
}

/* Ler a área do "save" antes de o jogo escolher o tipo NÃO pode fixar o tipo em SRAM
 * (quebraria jogos com Flash, como Pokémon). */
static void test_sram_autodetect(void) {
	printf("SRAM: ler antes de o tipo ser detectado não fixa o tipo\n");
	FILE* in = fopen(g_rom, "rb");
	CHECK(in != NULL, "abre a ROM");
	if (!in) {
		return;
	}
	fseek(in, 0, SEEK_END);
	long size = ftell(in);
	fseek(in, 0, SEEK_SET);
	unsigned char* data = malloc((size_t) size);
	size_t read = fread(data, 1, (size_t) size, in);
	fclose(in);
	CHECK(read == (size_t) size, "lê a ROM");
	/* troca o marcador "SRAM_V113" por outro nome: o tipo fica "a detectar" */
	long i;
	int patched = 0;
	for (i = 0; i + 9 <= size; ++i) {
		if (memcmp(data + i, "SRAM_V113", 9) == 0) {
			memcpy(data + i, "XXXX_V113", 9);
			++patched;
		}
	}
	CHECK(patched == 1, "marcador encontrado %d vez(es)", patched);
	char path[400];
	snprintf(path, sizeof(path), "%s/nosave.gba", g_tmp);
	FILE* out = fopen(path, "wb");
	fwrite(data, 1, (size_t) size, out);
	fclose(out);
	free(data);

	GBAB* g = make("auto", path);
	struct mCore* core = gbab_internal_core(g);
	struct GBA* gba = core->board;
	CHECK(gba->memory.savedata.type == GBA_SAVEDATA_AUTODETECT, "tipo a detectar (%d)", gba->memory.savedata.type);
	uint8_t buf[4];
	CHECK(gbab_internal_ra_read(core, 0x048000, buf, 4) == 0, "SRAM ainda não existe para o RetroAchievements");
	CHECK(gba->memory.savedata.type == GBA_SAVEDATA_AUTODETECT, "ler não mudou o tipo (%d)", gba->memory.savedata.type);
	/* IWRAM/EWRAM funcionam normalmente */
	CHECK(gbab_internal_ra_read(core, 0, buf, 4) == 4, "IWRAM lê mesmo sem tipo de save");
	CHECK(gba->memory.savedata.type == GBA_SAVEDATA_AUTODETECT, "ler a IWRAM também não");

	/* a ROM escreve na SRAM: quem decide o tipo é o jogo */
	CHECK(gbab_start(g) == GBAB_OK, "start");
	CHECK(wait_frame(g, 10, 5000), "rodando");
	gbab_set_paused(g, 1);
	sleep_ms(100);
	CHECK(gba->memory.savedata.type == GBA_SAVEDATA_SRAM, "o jogo definiu SRAM (%d)", gba->memory.savedata.type);
	CHECK(gbab_internal_ra_read(core, 0x048000, buf, 4) == 4, "agora a SRAM existe");
	gbab_destroy(g);
}

static void test_logout(void) {
	printf("logout\n");
	GBABRAUser user;
	CHECK(gbab_ra_user_info(g_ra, &user), "ainda logado");
	gbab_ra_logout(g_ra);
	CHECK(!gbab_ra_user_info(g_ra, &user), "sem usuário depois de sair");
	GBAB* g = make("logout", g_rom);
	CHECK(gbab_ra_load_game(g_ra, g, g_rom, 51) == GBAB_RA_ERR_CREDENTIALS, "sem login não carrega jogo");
	gbab_destroy(g);
}

int main(int argc, char** argv) {
	if (argc < 3) {
		fprintf(stderr, "uso: %s rom.gba md5\n", argv[0]);
		return 2;
	}
	g_rom = argv[1];
	g_md5 = argv[2];
	snprintf(g_tmp, sizeof(g_tmp), "/tmp/gbab_ra_test_XXXXXX");
	if (!mkdtemp(g_tmp)) {
		perror("mkdtemp");
		return 2;
	}
	pthread_t wd;
	pthread_create(&wd, NULL, watchdog, NULL);
	pthread_detach(wd);

	g_ra = gbab_ra_create("GBAEmu-test/1.0", http_cb, event_cb, notify_cb, NULL);
	CHECK(g_ra != NULL, "gbab_ra_create");
	if (!g_ra) {
		return 1;
	}
	test_memory();
	test_sram_autodetect();
	test_hook();
	test_login();
	test_game();
	test_paused_load();
	test_unknown_game();
	test_logout();

	/* espera as respostas que ainda estavam "na rede" antes de destruir */
	int64_t end = now_ms() + 3000;
	while (atomic_load(&g_inflight) > 0 && now_ms() < end) {
		sleep_ms(5);
	}
	sleep_ms(50);
	gbab_ra_destroy(g_ra);
	printf("\n%d checks passed, %d failed\n", g_pass, g_fail);
	char cmd[300];
	snprintf(cmd, sizeof(cmd), "rm -rf %s", g_tmp);
	if (system(cmd)) {
	}
	return g_fail ? 1 : 0;
}
