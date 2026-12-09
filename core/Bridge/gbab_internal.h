/* Ligações internas entre gbab.c e gbab_ra.c (RetroAchievements). Não é exposto ao Swift. */
#ifndef GBAB_INTERNAL_H
#define GBAB_INTERNAL_H

#include "gbab.h"

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct mCore;

enum {
	GBAB_HOOK_FRAME = 1, /* um quadro de vídeo terminou */
	GBAB_HOOK_RESET = 2  /* a memória do jogo "pulou" desde o quadro anterior (reset ou save state) */
};

/* Chamado na thread do núcleo ao fim de cada quadro. */
typedef void (*gbab_hook_fn)(void* ctx, struct mCore* core, int flags);

/* Liga (fn != NULL) ou desliga (fn == NULL) o gancho por quadro. Ao retornar, o gancho antigo
 * não está mais rodando. Não chamar de dentro do próprio gancho. */
void gbab_internal_set_hook(GBAB* g, gbab_hook_fn fn, void* ctx);

struct mCore* gbab_internal_core(GBAB* g);

/* Lê memória no mapa de endereços do RetroAchievements para o GBA. Só na thread do núcleo (ou
 * com o jogo pausado). Devolve quantos bytes foram lidos (0 = endereço inválido). */
uint32_t gbab_internal_ra_read(struct mCore* core, uint32_t address, uint8_t* buffer, uint32_t count);

#ifdef __cplusplus
}
#endif

#endif
