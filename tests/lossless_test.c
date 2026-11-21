#include "lexer.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 1; }
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    char *src = malloc((size_t)n + 1);
    size_t got = fread(src, 1, (size_t)n, f); (void)got;
    src[n] = 0; fclose(f);

    ds_context_t backing, ctx; ds_arena_t arena;
    ds_context_init(&backing);
    ds_context_init(&ctx);
    if (ds_arena_create(&arena, 16u * 1024u * 1024u, &backing) != DS_OK) return 1;
    ds_context_use_arena(&ctx, &arena);

    cfmt_tok_stream_t s; memset(&s, 0, sizeof(s));
    if (cfmt_lex(src, (size_t)n, &ctx, &arena, &s) != DS_OK) {
        fprintf(stderr, "lex failed\n"); return 1;
    }

    size_t total = 0;
    for (size_t i = 0; i < s.count; i++) total += s.tokens[i].lexeme_len;
    if (total != (size_t)n) {
        fprintf(stderr, "lossless: sum=%zu vs file=%ld\n", total, n);
        return 1;
    }
    char *r = malloc(total);
    size_t off = 0;
    for (size_t i = 0; i < s.count; i++) {
        memcpy(r + off, s.tokens[i].lexeme, s.tokens[i].lexeme_len);
        off += s.tokens[i].lexeme_len;
    }
    int eq = memcmp(r, src, total) == 0;
    free(r); free(s.tokens); free(src);
    ds_arena_destroy(&arena, &backing);
    return eq ? 0 : 1;
}
