/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Lusko
 *
 * crypto_box_seal as libsodium defines it:
 *   epk, esk = fresh X25519 pair
 *   nonce    = BLAKE2b-24(epk || recipient_pk)
 *   output   = epk || crypto_box(m, nonce, recipient_pk, esk)
 * crypto_box is TweetNaCl's curve25519xsalsa20poly1305; the nonce hash is the BLAKE2 reference code. */
#define __STDC_WANT_LIB_EXT1__ 1
#include "lusko_sealedbox.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "blake2.h"
#include "tweetnacl.h"

/* TweetNaCl wants this symbol from its host. */
void randombytes(unsigned char *buf, unsigned long long n) {
    arc4random_buf(buf, (size_t)n);
}

static void wipe(void *p, size_t n) { memset_s(p, n, 0, n); }

static int nonce_for(unsigned char nonce[24], const unsigned char epk[32], const unsigned char pk[32]) {
    unsigned char both[64];
    memcpy(both, epk, 32);
    memcpy(both + 32, pk, 32);
    return blake2b(nonce, 24, both, 64, NULL, 0);
}

int lusko_box_public_from_secret(unsigned char pk[32], const unsigned char sk[32]) {
    return crypto_scalarmult_base(pk, sk);
}

int lusko_box_seal_with_secret(unsigned char *out, const unsigned char *m, size_t mlen,
                               const unsigned char pk[32], const unsigned char esk[32]) {
    unsigned char epk[32], nonce[24];
    if (crypto_scalarmult_base(epk, esk) != 0) return -1;
    if (nonce_for(nonce, epk, pk) != 0) return -1;
    /* TweetNaCl's box takes 32 zero bytes before the message and returns 16 zero bytes before the MAC. */
    size_t n = mlen + 32;
    unsigned char *in = calloc(1, n), *c = calloc(1, n);
    if (!in || !c) { free(in); free(c); return -1; }
    if (mlen) memcpy(in + 32, m, mlen);
    int rc = crypto_box(c, in, (unsigned long long)n, nonce, pk, esk);
    if (rc == 0) {
        memcpy(out, epk, 32);
        memcpy(out + 32, c + 16, mlen + 16);
    }
    wipe(in, n);
    wipe(c, n);
    free(in);
    free(c);
    wipe(nonce, sizeof nonce);
    return rc == 0 ? 0 : -1;
}

int lusko_box_seal(unsigned char *out, const unsigned char *m, size_t mlen, const unsigned char pk[32]) {
    unsigned char esk[32];
    randombytes(esk, 32);
    int rc = lusko_box_seal_with_secret(out, m, mlen, pk, esk);
    wipe(esk, sizeof esk);
    return rc;
}

int lusko_box_seal_open(unsigned char *out, const unsigned char *c, size_t clen,
                        const unsigned char pk[32], const unsigned char sk[32]) {
    if (clen < LUSKO_SEAL_OVERHEAD) return -1;
    unsigned char nonce[24];
    if (nonce_for(nonce, c, pk) != 0) return -1;
    size_t mlen = clen - LUSKO_SEAL_OVERHEAD;
    size_t n = mlen + 32;
    unsigned char *in = calloc(1, n), *m = calloc(1, n);
    if (!in || !m) { free(in); free(m); return -1; }
    memcpy(in + 16, c + 32, mlen + 16);
    int rc = crypto_box_open(m, in, (unsigned long long)n, nonce, c, sk);
    if (rc == 0 && mlen) memcpy(out, m + 32, mlen);
    wipe(m, n);
    free(in);
    free(m);
    return rc == 0 ? 0 : -1;
}
