# sealedbox

libsodium-compatible `crypto_box_seal` for the report sender (`Sources/Vorssaint/Lusko/Features/Report`).
The wire format is fixed by report-intake `docs/CONTRACT.md`: X25519 + XSalsa20-Poly1305 with
`nonce = BLAKE2b-24(epk || recipient_pk)`, output `epk || MAC || ciphertext`. CryptoKit has X25519 and ChaCha20-Poly1305
but no XSalsa20 or BLAKE2b, so it cannot produce this on its own.

## Why these two pieces

No primitive is written in this repo. `lusko_sealedbox.c` is about 80 lines of glue that frames the output the way
libsodium does; the cryptography is in two small, widely reviewed public-domain implementations, vendored unmodified
(no package manager, no new dependency, GPL-3.0 compatible):

| Files | What | Source | Licence |
|---|---|---|---|
| `tweetnacl.c`, `tweetnacl.h` | `crypto_box` (curve25519xsalsa20poly1305), `crypto_scalarmult` | TweetNaCl 20140427, https://tweetnacl.cr.yp.to/ (Bernstein, Lange, Schwabe et al.; the "NaCl in 100 tweets" library, formally reviewed) | Public domain |
| `blake2b-ref.c`, `blake2.h`, `blake2-impl.h` | BLAKE2b (24-byte output for the nonce) | BLAKE2 reference implementation, `ref/` of the BLAKE2 project (the authors' own code) | CC0 1.0 (`COPYING-BLAKE2`), also OpenSSL / Apache 2.0 at your option |

SHA-256 of the vendored files as taken:

```
02e65bc3013ff2168983365e55906bc783c4c7e0a60d8100f17bb303a17175c4  tweetnacl.c
43f29ad721d9927b747b0100ab4160c119e7bb180c7c98a66e4bf79d31244287  tweetnacl.h
e2bf9872a8f0a51711b765936d420a7f8c34797db4d938948c24f2ddbc1dc588  blake2b-ref.c
389bc87a83cdd9e25569a294d01a3347970d117237a66eee9df8edd6058736a4  blake2.h
bc0ead7f3259a415325fa40ddebb1876f903d5062d888fc5994e8b2d9e616ec4  blake2-impl.h
```

TweetNaCl is slower than libsodium and that does not matter here: a report is a few hundred KB sealed once.
It needs a `randombytes` from its host; `lusko_sealedbox.c` supplies it from `arc4random_buf`.

## Build

`build.sh` compiles the three `.c` files with clang into `build/objects/sealedbox/` and passes the objects and
`-I Vendor/sealedbox` (this folder's `module.modulemap`, module `LuskoSealedBox`) to `swiftc`, for both the app and the
test binary. The vendored files build with `-w`; our glue builds with `-Wall -Wextra -Werror`.

## Proof it matches libsodium

`Tests/LuskoReportTests.swift` (`./build.sh --test-suite=lusko-report`): a fixed-ephemeral-key vector composed by libsodium
(and opened by libsodium's own `crypto_box_seal_open`), real `crypto_box_seal` output that our code opens, and a live
run in which our envelope is opened by libsodium-wrappers through `Tests/Fixtures/report-seal-open.ts`.
