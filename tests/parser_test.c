/* Verifies parser invariants:
 *  - The translation unit covers [0, count-1] (excluding the EOF token).
 *  - The union of leaf node ranges spans [0, count-1] with no gaps and no
 *    overlaps. (Internal nodes' ranges are the union of their leaves.)
 *  - Every FUNC_DEF has open_brace_idx < close_brace_idx.
 */
#include "lexer.h"
#include "ast.h"
#include "parser.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int *coverage;        /* bitmap: 1 if token covered by a leaf */
static size_t coverage_len;

static int visit(cfmt_ast_t *n, void *u) {
    (void)u;
    /* Validate brace pairing on function defs. */
    if (n->kind == AST_FUNC_DEF) {
        if (n->open_brace_idx == (size_t)-1 || n->close_brace_idx == (size_t)-1
            || n->open_brace_idx >= n->close_brace_idx) {
            fprintf(stderr, "FUNC_DEF brace pairing wrong: %zu vs %zu\n",
                    n->open_brace_idx, n->close_brace_idx);
            return 1;
        }
    }
    /* For each token in this node's range, mark coverage iff no child
       of this node also contains it (i.e., this is the deepest cover). */
    for (size_t i = n->first_tok_idx; i < n->last_tok_idx; i++) {
        int by_child = 0;
        for (cfmt_ast_t *c = n->first_child; c; c = c->next_sibling) {
            if (i >= c->first_tok_idx && i < c->last_tok_idx) {
                by_child = 1;
                break;
            }
        }
        if (by_child) continue;
        if (i < coverage_len) {
            if (coverage[i]) {
                fprintf(stderr, "overlap at token %zu\n", i);
                return 1;
            }
            coverage[i] = 1;
        }
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    FILE *f = fopen(argv[1], "rb");
    if (!f) return 1;
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    char *src = malloc((size_t)n + 1);
    size_t got = fread(src, 1, (size_t)n, f); (void)got;
    src[n] = 0; fclose(f);

    ds_context_t backing, ctx; ds_arena_t arena;
    ds_context_init(&backing);
    ds_context_init(&ctx);
    if (ds_arena_create(&arena, 64u * 1024u * 1024u, &backing) != DS_OK) return 1;
    ds_context_use_arena(&ctx, &arena);

    cfmt_tok_stream_t s; memset(&s, 0, sizeof(s));
    if (cfmt_lex(src, (size_t)n, &ctx, &arena, &s) != DS_OK) return 1;
    cfmt_ast_t *root = cfmt_parse(&s, &ctx);
    if (!root) return 1;

    coverage_len = s.count;
    coverage = (int *)calloc(coverage_len, sizeof(int));

    if (cfmt_ast_walk(root, visit, NULL) != 0) return 1;

    /* Every non-EOF token must be covered. */
    for (size_t i = 0; i < coverage_len; i++) {
        if (s.tokens[i].kind == TOK_EOF) continue;
        if (!coverage[i]) {
            fprintf(stderr, "uncovered token %zu (%s)\n", i,
                    cfmt_tok_kind_name(s.tokens[i].kind));
            return 1;
        }
    }
    printf("PARSED OK: %zu tokens, %zu top-level entities\n",
           s.count - 1,
           (size_t)0 + (root->first_child ? 1 : 0));  /* coarse */

    free(coverage); free(s.tokens); free(src);
    ds_arena_destroy(&arena, &backing);
    return 0;
}
