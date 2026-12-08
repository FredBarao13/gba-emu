/* GBABRA - ponte C para o RetroAchievements (biblioteca oficial rcheevos, MIT), usada pelo app (Swift).
 *
 * O app faz todo o acesso à rede (URLSession): esta camada só entrega as requisições prontas
 * (gbab_ra_http_fn) e recebe as respostas (gbab_ra_http_complete). Nunca registre o corpo
 * (post_data) das requisições: o do login leva a senha.
 *
 * Threads: as funções gbab_ra_* podem ser chamadas da thread principal; os callbacks
 * (http / evento / aviso) podem chegar de QUALQUER thread (a do núcleo ou a da rede) e devem
 * voltar rápido, sem bloquear. gbab_ra_http_complete pode ser chamada de qualquer thread.
 * Ponteiros de texto recebidos nos callbacks só valem durante a chamada: copie.
 */
#ifndef GBAB_RA_H
#define GBAB_RA_H

#include "gbab.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct GBABRA GBABRA;

/* Resultado das operações assíncronas (login, carregar jogo). */
enum {
	GBAB_RA_OK = 0,
	GBAB_RA_ERR_CREDENTIALS = 1,  /* usuário/senha ou token inválido ou vencido */
	GBAB_RA_ERR_UNKNOWN_GAME = 2, /* a ROM não está no RetroAchievements */
	GBAB_RA_ERR_ABORTED = 3,
	GBAB_RA_ERR_OTHER = 4,        /* rede, servidor, ROM ilegível... (veja a mensagem) */
};

/* Tipos de aviso assíncrono (campo kind de gbab_ra_notify_fn). */
enum {
	GBAB_RA_NOTIFY_LOGIN = 1,
	GBAB_RA_NOTIFY_LOAD_GAME = 2,
};

/* Tipos de evento (campo type de GBABRAEvent). */
enum {
	GBAB_RA_EVENT_ACHIEVEMENT = 1,      /* conquista desbloqueada */
	GBAB_RA_EVENT_GAME_COMPLETED = 2,   /* todas as conquistas do jogo */
	GBAB_RA_EVENT_SUBSET_COMPLETED = 3, /* todas as conquistas de um subconjunto */
	GBAB_RA_EVENT_SERVER_ERROR = 4,     /* a resposta do servidor foi um erro (message) */
	GBAB_RA_EVENT_DISCONNECTED = 5,     /* desbloqueio pendente: sem conexão com o servidor */
	GBAB_RA_EVENT_RECONNECTED = 6,      /* tudo o que estava pendente foi enviado */
};

typedef struct GBABRAEvent {
	int type;
	uint32_t id;            /* id da conquista */
	uint32_t points;
	int achievementType;    /* 0 comum, 1 perdível, 2 progressão, 3 vitória */
	const char* title;      /* conquista; no fim de jogo/subconjunto, o título */
	const char* description;
	const char* badgeUrl;   /* imagem da conquista desbloqueada */
	const char* message;    /* erro do servidor */
} GBABRAEvent;

/* Pede à app para fazer uma requisição HTTP e depois chamar gbab_ra_http_complete com o mesmo
 * requestId. postData == NULL significa GET. url/postData/contentType só valem durante a
 * chamada. userAgent já traz o nome do app e a versão do rcheevos. */
typedef void (*gbab_ra_http_fn)(void* ctx, uint32_t requestId, const char* url, const char* postData,
                                const char* contentType, const char* userAgent);
typedef void (*gbab_ra_event_fn)(void* ctx, const GBABRAEvent* event);
/* result: GBAB_RA_OK ou GBAB_RA_ERR_*; message pode ser NULL. token é o valor passado ao pedir. */
typedef void (*gbab_ra_notify_fn)(void* ctx, int kind, uint32_t token, int result, const char* message);

/* appUserAgent: por exemplo "GBAEmu/1.7". O instance fica vivo durante todo o app. */
GBABRA* gbab_ra_create(const char* appUserAgent, gbab_ra_http_fn http, gbab_ra_event_fn event,
                       gbab_ra_notify_fn notify, void* ctx);
/* Descarrega o jogo e libera tudo. Nenhum callback chega depois do retorno. */
void gbab_ra_destroy(GBABRA* ra);

/* Entrega o resultado de uma requisição. httpStatus: o código HTTP, ou um valor <= 0 quando não
 * houve resposta (sem rede, tempo esgotado): body pode então ser uma mensagem curta. */
void gbab_ra_http_complete(GBABRA* ra, uint32_t requestId, int httpStatus, const char* body, size_t bodyLength);

/* ---- conta ---- */

/* A senha só passa por aqui (nunca é guardada); o app guarda o token que o servidor devolve. */
void gbab_ra_login_password(GBABRA* ra, const char* user, const char* password, uint32_t token);
void gbab_ra_login_token(GBABRA* ra, const char* user, const char* apiToken, uint32_t token);
void gbab_ra_logout(GBABRA* ra);

typedef struct GBABRAUser {
	char username[64];
	char displayName[64];
	char token[128];
	char avatarUrl[256];
	uint32_t score;
	uint32_t softcoreScore;
} GBABRAUser;
/* Devolve 1 e preenche out se houver usuário logado; senão 0. */
int gbab_ra_user_info(GBABRA* ra, GBABRAUser* out);

/* ---- jogo ---- */

/* Liga o jogo em execução g ao RetroAchievements: calcula o hash da ROM em romPath, busca as
 * conquistas e passa a avaliá-las a cada quadro. O resultado chega por notify (LOAD_GAME,
 * token). Precisa estar logado. Devolve GBAB_RA_OK se o pedido começou; se devolver outro valor,
 * notify NÃO será chamado. */
int gbab_ra_load_game(GBABRA* ra, GBAB* g, const char* romPath, uint32_t token);
/* Desliga do jogo. Chame ANTES de gbab_destroy do mesmo jogo. */
void gbab_ra_unload_game(GBABRA* ra);
/* Chame de tempos em tempos (cerca de 1 vez por segundo) pela thread principal: processa envios
 * pendentes enquanto o jogo está pausado. Sem efeito enquanto o jogo roda (o quadro já faz isso). */
void gbab_ra_idle(GBABRA* ra);

typedef struct GBABRAGame {
	uint32_t gameId;
	uint32_t numAchievements;
	uint32_t numUnlocked;
	uint32_t numUnsupported;
	uint32_t pointsTotal;
	uint32_t pointsUnlocked;
	char title[160];
	char badgeUrl[256];
} GBABRAGame;
/* Devolve 1 e preenche out se um jogo conhecido está carregado; senão 0. */
int gbab_ra_game_info(GBABRA* ra, GBABRAGame* out);

/* Texto da presença rica ("o que o jogador está fazendo") do jogo carregado, atualizado pelo
 * jogo em tempo real. Devolve 1 e preenche out (UTF-8, terminado em NUL) se o jogo tem presença
 * rica; senão 0. Pode ser chamada de qualquer thread. O RetroAchievements recebe o mesmo texto
 * automaticamente (a cada 2 minutos), sem que o app precise fazer nada. */
int gbab_ra_rich_presence(GBABRA* ra, char* out, size_t outSize);

/* ---- lista de conquistas ---- */

/* Grupos (bucketType): 1 bloqueadas, 2 desbloqueadas, 3 sem suporte nesta versão, 4 não oficiais. */
typedef struct GBABRAAchievement {
	uint32_t id;
	uint32_t points;
	const char* title;
	const char* description;
	const char* badgeUrl;       /* imagem colorida */
	const char* badgeLockedUrl; /* imagem em cinza */
	const char* progress;       /* texto de progresso ("3/10"), pode ser vazio */
	float percent;              /* progresso 0-100 */
	float rarity;               /* % dos jogadores que desbloquearam */
	int64_t unlockTime;         /* segundos desde 1970; 0 se bloqueada */
	int unlocked;               /* 1 = desbloqueada (de qualquer modo) */
	int type;                   /* 0 comum, 1 perdível, 2 progressão, 3 vitória */
} GBABRAAchievement;

typedef struct GBABRAList GBABRAList;
/* NULL se não há jogo/conquistas. Os textos valem até gbab_ra_list_destroy. */
GBABRAList* gbab_ra_list_create(GBABRA* ra);
uint32_t gbab_ra_list_bucket_count(const GBABRAList* list);
int gbab_ra_list_bucket_type(const GBABRAList* list, uint32_t bucket);
uint32_t gbab_ra_list_item_count(const GBABRAList* list, uint32_t bucket);
int gbab_ra_list_get(const GBABRAList* list, uint32_t bucket, uint32_t index, GBABRAAchievement* out);
void gbab_ra_list_destroy(GBABRAList* list);

#ifdef __cplusplus
}
#endif

#endif
