// Проверка подписи Ed25519. Арифметика поля и группы — из TweetNaCl (общественное достояние:
// Bernstein, van Gastel, Janssen, Lange, Schwabe, Smetsers), SHA-512 — системный.
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#define SHA(p, n, out) CC_SHA512(p, (CC_LONG)(n), out)
#else
#include <openssl/sha.h>
#define SHA(p, n, out) SHA512(p, n, out)
#endif
#include "ed25519.h"

typedef int64_t gf[16];
static const gf gf0, gf1 = {1},
    D = {0x78a3, 0x1359, 0x4dca, 0x75eb, 0xd8ab, 0x4141, 0x0a4d, 0x0070, 0xe898, 0x7779, 0x4079, 0x8cc7, 0xfe73, 0x2b6f, 0x6cee, 0x5203},
    D2 = {0xf159, 0x26b2, 0x9b94, 0xebd6, 0xb156, 0x8283, 0x149a, 0x00e0, 0xd130, 0xeef3, 0x80f2, 0x198e, 0xfce7, 0x56df, 0xd9dc, 0x2406},
    X = {0xd51a, 0x8f25, 0x2d60, 0xc956, 0xa7b2, 0x9525, 0xc760, 0x692c, 0xdc5c, 0xfdd6, 0xe231, 0xc0a4, 0x53fe, 0xcd6e, 0x36d3, 0x2169},
    Y = {0x6658, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666},
    I = {0xa0b0, 0x4a0e, 0x1b27, 0xc4ee, 0xe478, 0xad2f, 0x1806, 0x2f43, 0xd7a7, 0x3dfb, 0x0099, 0x2b4d, 0xdf0b, 0x4fc1, 0x2480, 0x2b83};
static const uint8_t L[32] = {0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10};

static void set(gf r, const gf a) { memcpy(r, a, sizeof(gf)); }
static void car(gf o) {
    for (int i = 0; i < 16; i++) {
        o[i] += 1LL << 16;
        int64_t c = o[i] >> 16;
        o[(i + 1) * (i < 15)] += c - 1 + 37 * (c - 1) * (i == 15);
        o[i] -= c * 65536;
    }
}
static void sel(gf p, gf q, int b) {
    int64_t c = ~((int64_t)b - 1);
    for (int i = 0; i < 16; i++) {
        int64_t t = c & (p[i] ^ q[i]);
        p[i] ^= t;
        q[i] ^= t;
    }
}
static void pack(uint8_t *o, const gf n) {
    gf m, t;
    set(t, n);
    car(t); car(t); car(t);
    for (int j = 0; j < 2; j++) {
        m[0] = t[0] - 0xffed;
        for (int i = 1; i < 15; i++) {
            m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xffff;
        }
        m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
        int b = (m[15] >> 16) & 1;
        m[14] &= 0xffff;
        sel(t, m, 1 - b);
    }
    for (int i = 0; i < 16; i++) {
        o[2 * i] = t[i] & 0xff;
        o[2 * i + 1] = (t[i] >> 8) & 0xff;
    }
}
static int neq(const gf a, const gf b) {
    uint8_t c[32], d[32];
    pack(c, a);
    pack(d, b);
    return memcmp(c, d, 32) != 0;
}
static uint8_t par(const gf a) {
    uint8_t d[32];
    pack(d, a);
    return d[0] & 1;
}
static void unpack(gf o, const uint8_t *n) {
    for (int i = 0; i < 16; i++) o[i] = n[2 * i] + ((int64_t)n[2 * i + 1] << 8);
    o[15] &= 0x7fff;
}
static void A(gf o, const gf a, const gf b) { for (int i = 0; i < 16; i++) o[i] = a[i] + b[i]; }
static void Z(gf o, const gf a, const gf b) { for (int i = 0; i < 16; i++) o[i] = a[i] - b[i]; }
static void M(gf o, const gf a, const gf b) {
    int64_t t[31] = {0};
    for (int i = 0; i < 16; i++) for (int j = 0; j < 16; j++) t[i + j] += a[i] * b[j];
    for (int i = 0; i < 15; i++) t[i] += 38 * t[i + 16];
    for (int i = 0; i < 16; i++) o[i] = t[i];
    car(o);
    car(o);
}
static void inv(gf o, const gf i) {
    gf c;
    set(c, i);
    for (int a = 253; a >= 0; a--) {
        M(c, c, c);
        if (a != 2 && a != 4) M(c, c, i);
    }
    set(o, c);
}
static void pow2523(gf o, const gf i) {
    gf c;
    set(c, i);
    for (int a = 250; a >= 0; a--) {
        M(c, c, c);
        if (a != 1) M(c, c, i);
    }
    set(o, c);
}
static void add(gf p[4], gf q[4]) {
    gf a, b, c, d, t, e, f, g, h;
    Z(a, p[1], p[0]); Z(t, q[1], q[0]); M(a, a, t);
    A(b, p[0], p[1]); A(t, q[0], q[1]); M(b, b, t);
    M(c, p[3], q[3]); M(c, c, D2);
    M(d, p[2], q[2]); A(d, d, d);
    Z(e, b, a); Z(f, d, c); A(g, d, c); A(h, b, a);
    M(p[0], e, f); M(p[1], h, g); M(p[2], g, f); M(p[3], e, h);
}
static void scalarmult(gf p[4], gf q[4], const uint8_t *s) {
    set(p[0], gf0); set(p[1], gf1); set(p[2], gf1); set(p[3], gf0);
    for (int i = 255; i >= 0; i--) {
        int b = (s[i / 8] >> (i & 7)) & 1;
        for (int k = 0; k < 4; k++) sel(p[k], q[k], b);
        add(q, p);
        add(p, p);
        for (int k = 0; k < 4; k++) sel(p[k], q[k], b);
    }
}
static int unpackneg(gf r[4], const uint8_t p[32]) {
    gf t, chk, num, den, den2, den4, den6;
    set(r[2], gf1);
    unpack(r[1], p);
    M(num, r[1], r[1]); M(den, num, D); Z(num, num, r[2]); A(den, r[2], den);
    M(den2, den, den); M(den4, den2, den2); M(den6, den4, den2);
    M(t, den6, num); M(t, t, den);
    pow2523(t, t);
    M(t, t, num); M(t, t, den); M(t, t, den); M(r[0], t, den);
    M(chk, r[0], r[0]); M(chk, chk, den);
    if (neq(chk, num)) M(r[0], r[0], I);
    M(chk, r[0], r[0]); M(chk, chk, den);
    if (neq(chk, num)) return 0;
    if (par(r[0]) == (p[31] >> 7)) Z(r[0], gf0, r[0]);
    M(r[3], r[0], r[1]);
    return 1;
}
static void modl(uint8_t *r, int64_t x[64]) {
    int64_t carry;
    int i, j;
    for (i = 63; i >= 32; i--) {
        carry = 0;
        for (j = i - 32; j < i - 12; j++) {
            x[j] += carry - 16 * x[i] * L[j - (i - 32)];
            carry = (x[j] + 128) >> 8;
            x[j] -= carry * 256;
        }
        x[j] += carry;
        x[i] = 0;
    }
    carry = 0;
    for (j = 0; j < 32; j++) {
        x[j] += carry - (x[31] >> 4) * L[j];
        carry = x[j] >> 8;
        x[j] &= 255;
    }
    for (j = 0; j < 32; j++) x[j] -= carry * L[j];
    for (i = 0; i < 32; i++) {
        x[i + 1] += x[i] >> 8;
        r[i] = x[i] & 255;
    }
}

int dx_ed25519_verify(const uint8_t key[32], const uint8_t *msg, size_t len, const uint8_t sig[64]) {
    // S меньше порядка группы, иначе одну подпись можно записать несколькими способами.
    int less = 0;
    for (int i = 31; i >= 0 && !less; i--) {
        if (sig[32 + i] > L[i]) return 0;
        less = sig[32 + i] < L[i];
    }
    gf q[4], p[4], b[4];
    if (!less || !unpackneg(q, key)) return 0;
    uint8_t *all = malloc(len + 64), hash[64], h[32], t[32];
    if (!all) return 0;
    memcpy(all, sig, 32);
    memcpy(all + 32, key, 32);
    if (len) memcpy(all + 64, msg, len);
    SHA(all, len + 64, hash);
    free(all);
    int64_t x[64];
    for (int i = 0; i < 64; i++) x[i] = hash[i];
    modl(h, x);
    scalarmult(p, q, h);
    set(b[0], X); set(b[1], Y); set(b[2], gf1); M(b[3], X, Y);
    scalarmult(q, b, sig + 32);
    add(p, q);
    gf tx, ty, zi;
    inv(zi, p[2]);
    M(tx, p[0], zi);
    M(ty, p[1], zi);
    pack(t, ty);
    t[31] ^= par(tx) << 7;
    return memcmp(t, sig, 32) == 0;
}
