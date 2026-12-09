# Lista dos arquivos do rcheevos que entram no app e as definições de compilação.
# Usado por build_ios_core.sh e test_linux.sh (com "source"). Defina RC_DIR antes.
#
# Fora do build: discos, CHD/zip e jogos criptografados (o GBA só precisa do hash da ROM inteira),
# o cliente externo, a integração do Windows e o suporte ao libretro.
RC_SRC_FILES=(
	src/rc_client.c
	src/rc_compat.c
	src/rc_util.c
	src/rc_version.c
	src/rapi/rc_api_common.c
	src/rapi/rc_api_editor.c
	src/rapi/rc_api_info.c
	src/rapi/rc_api_runtime.c
	src/rapi/rc_api_user.c
	src/rcheevos/alloc.c
	src/rcheevos/condition.c
	src/rcheevos/condset.c
	src/rcheevos/consoleinfo.c
	src/rcheevos/format.c
	src/rcheevos/lboard.c
	src/rcheevos/memref.c
	src/rcheevos/operand.c
	src/rcheevos/rc_validate.c
	src/rcheevos/richpresence.c
	src/rcheevos/runtime.c
	src/rcheevos/runtime_progress.c
	src/rcheevos/trigger.c
	src/rcheevos/value.c
	src/rhash/hash.c
	src/rhash/hash_rom.c
	src/rhash/md5.c
)
RC_DEFINES=(-DRC_CLIENT_SUPPORTS_HASH -DRC_HASH_NO_DISC -DRC_HASH_NO_ENCRYPTED -DRC_HASH_NO_ZIP)
RC_INCLUDES=(-I"$RC_DIR/include" -I"$RC_DIR/src")
