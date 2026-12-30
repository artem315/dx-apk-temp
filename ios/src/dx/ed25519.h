// Проверка подписи Ed25519 (RFC 8032). Возвращает 1, если подпись верна.
#include <stddef.h>
#include <stdint.h>
int dx_ed25519_verify(const uint8_t key[32], const uint8_t *msg, size_t len, const uint8_t sig[64]);
