# aligner

A C source formatter that aligns every line of code so alphanumeric tokens
hug the left margin and symbols hug column 80. Because string literals,
character literals, and comments can't survive that aesthetic intact, the
program also:

- replaces every string literal with a byte-by-byte declaration whose
  variable name is the FNV-1a hash of the content (`s2cdd8587`, `scfbe045a`,
  …)
- replaces every character literal with its numeric value (`'A'` → `65`)
- strips every comment (the source has none after; their visual weight
  would jar against alignment)
- deduplicates literals within each scope (same content → one declaration)
- concatenates adjacent string literals (`"foo" "bar"` is one literal)
- right-justifies `#include` paths to col 80 (the iconic look)
- leaves wide strings (`L"…"`, `u"…"`, `U"…"`, `u8"…"`) intact, treated as
  atomic blocks on the right side
- glues `(args)` to the name of function-like macros so alignment padding
  doesn't silently change `#define FOO(x)` into the object-like form

The test corpus checks that formatted programs compile and preserve stdout and
exit status. This is not a guarantee for arbitrary C; see [LIMITS.md](LIMITS.md).

## Self-hosted

`aligner.c` at the repo root **is** this program: the aligner's full source,
run through itself. The canonical aligned source compiles with libc only:

```sh
cc -std=c99 -O2 -o aligner aligner.c
./aligner some-file.c > formatted.c
```

That's the whole build. No Makefile required, no headers, no dependencies.
The source is its own demonstration. `aligner aligner.c == aligner.c`
(byte-identical) — the file is a fixed point. The test suite verifies that
the self-hosted binary produces output byte-identical to the regular build
on every corpus file.

```
$ ./build/aligner tests/corpus/01_hello.c | head -3
#include                                                               <stdio.h>
int main                                                                       (
void                                                                          ){
static const char scfbe045a                                                    [
15                                                                           ]={
104                                                                            ,
101                                                                            ,
108                                                                            ,
108                                                                            ,
111                                                                            ,
44                                                                             ,
32                                                                             ,
119                                                                            ,
111                                                                            ,
114                                                                            ,
108                                                                            ,
100                                                                            ,
33                                                                             ,
10                                                                             ,
0                                                                             };

printf                                                                         (
scfbe045a                                                                     );
return 0                                                                       ;
                                                                               }
```

## Build

### Self-hosted (no dependencies)

The committed `aligner.c` at the repo root is libc-only. Anywhere a C
compiler exists, this works:

```sh
cc -std=c99 -O2 -o aligner aligner.c
./aligner some-file.c
```

### From src/ (modular development build)

The modular build links to the external [DSA library](https://github.com/hydrastro/ds).
Headers use `<dsa/...>`, the library is `libdsa`, and C symbols retain the `ds_`
prefix. No dependency sources or build products are tracked in this repository.

**With Nix:**

```sh
nix build
./result/bin/aligner some-file.c
nix develop
make test
nix flake check
```

The flake provides DSA and exports `DSA_CFLAGS` / `DSA_LIBS`. It exposes the
systems supported by upstream's package (currently `x86_64-linux`). Package
builds run the full test suite.

**Without Nix**, use an installed DSA package via `pkg-config`, or build a
separate sibling checkout:

```sh
# Current repository URL; use /dsa after the upstream rename.
git clone https://github.com/hydrastro/ds ../dsa
make -C ../dsa -j4
make DSADIR=../dsa
make DSADIR=../dsa test
```

`DSADIR` locates an already built checkout; aligner does not build or modify that
checkout. The older `DSDIR` variable remains an alias. `make ds-fetch` has been
removed so development builds no longer create a dependency folder here.

For a DSA installation, ensure its `dsa.pc` is on `PKG_CONFIG_PATH` and run
`make`, or supply flags explicitly:

```sh
make DSA_CFLAGS=-I/usr/local/include DSA_LIBS='-L/usr/local/lib -ldsa -lm'
```

Nonstandard shared-library installations must also be on the runtime loader's
search path. For static linking, pass the full path to `libdsa.a` followed by
`-lm` in `DSA_LIBS`. The test corpus requires a compiler supporting C11; the
aligner itself and its standalone source compile as C99.

The flake pins DSA commit `909b4a462410b190db2488cb0fac7fca088af81c` at the current
`github:hydrastro/ds` URL. After the move to [hydrastro/dsa](https://github.com/hydrastro/dsa),
change `dsa.url` in `flake.nix` and run `nix flake update dsa`.

### Make targets

```sh
make                  # build build/aligner (modular)
make test             # seven-stage suite
make test-lexer        # lexer losslessness checks only
make aligner-c        # generate/build the libc-only build/aligner.c amalgam
make self-host        # explicitly regenerate canonical aligner.c at repo root
make from-aligner-c   # build committed aligner.c; no DSA required
make clean            # remove the selected build directory
make distclean        # also remove known root/test outputs and Nix result symlinks
make repo-cleanup     # alias for distclean
```

Outputs default to ignored `build/`. Override `BUILDDIR` for separate configurations,
and use a fresh directory when changing compiler flags. Cleanup never traverses
external dependencies or deletes arbitrary source files. Normal builds and tests
do not regenerate the tracked `aligner.c`; use `make self-host` after changing
modular sources or the standalone shim.

## Architecture

```
source bytes
    ↓
 lexer        → token stream  (lossless: every byte covered)
    ↓
 parser       → AST           (coarse: TU / PP / DECL / FUNC_DEF / BLOCK)
    ↓
 destring     → actions       (per-token replacement plan + per-scope
                               literal tables)
    ↓
 emitter      → unaligned text (applies actions; inserts declarations at
                                file scope and at each function-body open)
    ↓
 aligner      → final text     (brace-wrap pass; then 80-col right-justify
                                of every line)
```

The point of building an AST is that transformations become principled.
`char arr[] = "..."` becomes obvious from the parent node's shape.
Function-scope vs file-scope literals are an attribute of which AST node
owns them. K&R declarators, adjacent strings, struct initializers, arrays
of `char *` literals — each is a node-shape or token-window problem rather
than a tokenizer hack.

We do not run the preprocessor. Files with macro-heavy logic should be
piped through `gcc -E -P` first.

We do not type-check or resolve names. The AST is structural only. For
ambiguous cases (e.g. a struct with both `char[]` and `char *` fields), see
`LIMITS.md`.

## Tests

```
make test         # all 7 stages
```

| Stage | What it checks |
|-------|---|
| lexer        | Concatenating all token lexemes equals the original source (lossless) |
| parser       | Every non-EOF token is owned by exactly one deepest AST node; brace pairings are valid |
| integration  | format → compile → run → diff stdout against original |
| idempotence  | `aligner(aligner(x))` is byte-identical to `aligner(x)` |
| self-format  | Build aligner from its own self-formatted source; verify byte-identical output |
| amalgam      | Build the single-file `build/aligner.c`; verify byte-identical output to the regular build |
| self-hosted  | `aligner.c` at repo root is in sync with src/; builds with libc only; produces byte-identical output |

The suite checks all 10 corpus programs, source token coverage, formatting
idempotence, and equivalence between modular, self-formatted, amalgam and
self-hosted binaries. It also checks that the committed source matches
regeneration and is a formatting fixed point. Temporary files live under the
selected build directory and are removed on exit. Tests require no DSA source
checkout when linking to an installed package.

## Layout

```
aligner.c              the canonical aligned source (libc only)
flake.nix              Nix build + dev shell
Makefile               make / make test / make self-host / make repo-cleanup
src/                   modular development source
  lexer.h/.c           tokenizer
  ast.h/.c             AST node types
  parser.h/.c          token stream → AST
  pass.h               pass framework
  pass_destring.c      destringer / dechar pass
  emit.h/.c            AST + actions → unaligned text
  align.h/.c           token-based aligner
  main.c               CLI
tests/
  corpus/              input programs
  lossless_test.c      lexer coverage helper
  parser_test.c        structural AST invariant helper
  runner.sh            test driver
tools/
  shim.c               minimal DSA API shim for the amalgam build
  build_single.sh      generates build/aligner.c from src + shim
  repo-cleanup.sh      compatibility wrapper for make distclean

DSA is an external dependency; build/ is generated and ignored (see Build above).
```

## CLI

```
aligner FILE              full pipeline → stdout (default)
aligner --lex FILE        dump tokens
aligner --ast FILE        dump AST
aligner --destring FILE   show planned literal lift decisions
aligner --emit FILE       emit unaligned post-destring text (skip aligner)
```

## What works

See `LIMITS.md` for the full accounting. Highlights:

- Growable token and literal arrays within fixed arena capacities
- All C escape forms incl. `\uHHHH`, `\UHHHHHHHH`, `\xHH`, octal, simple
- All character prefixes (`L`, `u`, `U`, `u8`)
- C23 digit separators
- K&R-style function definitions
- Multi-line string literals (`\<newline>` continuation)
- Adjacent string concatenation
- Per-function and file-scope dedup
- Static-storage lifetime for lifted literals (no dangling pointers)
- Array-init vs pointer-init context detection via declarator inspection
- Self-formatting; idempotence
- 1300+-line production files (`hash_table.c`, `allocators.c`, …) format
  cleanly and recompile

## What doesn't

See `LIMITS.md`. The biggest still-open items: running `cpp` first,
handling mixed-type aggregate inits where some fields are `char[]` and
others `char *`, and teaching aligner about printf-family functions so
format-string warnings survive.


## Example output

Enjoy
```c
#include <stdio.h>
int main(void)
{
    for (int i = 1; i <= 100; ++i) {
        if (i % 3 == 0) printf("fizz");
        if (i % 5 == 0) printf("buzz");
        if (i * i * i * i % 15 == 1) printf("%d", i);
        puts("");
    }
}
```

becomes the glorious

```c
#include                                                               <stdio.h>
int main                                                                       (
void                                                                           )
                                                                               {
static const char sa7bec5ec                                                    [
5                                                                            ]={
102                                                                            ,
105                                                                            ,
122                                                                            ,
122                                                                            ,
0                                                                             };
static const char s660cb7cc                                                    [
5                                                                            ]={
98                                                                             ,
117                                                                            ,
122                                                                            ,
122                                                                            ,
0                                                                             };
static const char s37b9b98c                                                    [
3                                                                            ]={
37                                                                             ,
100                                                                            ,
0                                                                             };
static const char s811c9dc5                                                    [
1                                                                            ]={
0                                                                             };

for                                                                            (
int i                                                                          =
1                                                                              ;
i                                                                             <=
100                                                                          ;++
i                                                                             ){
if                                                                             (
i                                                                              %
3                                                                             ==
0                                                                              )
printf                                                                         (
sa7bec5ec                                                                     );
if                                                                             (
i                                                                              %
5                                                                             ==
0                                                                              )
printf                                                                         (
s660cb7cc                                                                     );
if                                                                             (
i                                                                              *
i                                                                              *
i                                                                              *
i                                                                              %
15                                                                            ==
1                                                                              )
printf                                                                         (
s37b9b98c                                                                      ,
i                                                                             );
puts                                                                           (
s811c9dc5                                                                     );
                                                                               }
                                                                               }
```
