# Limits of aligner

The seven-stage suite checks lexer losslessness, structural AST coverage,
compile/run equivalence on 10 corpus programs, formatting idempotence,
self-formatting, the standalone amalgam, and the committed self-hosted source.
Passing that suite does not establish correctness for arbitrary C programs.

## What the parser actually provides

`src/ast.h` defines six node kinds: translation unit, preprocessor directive,
declaration, function definition, block, and unknown. Statements and expressions
remain token ranges inside those regions. There are no expression, cast,
`sizeof`, initializer-list or individual statement nodes in this checkout.

The lexer recognizes C tokens, including literal prefixes, escape sequences,
hexadecimal floating-point forms and digit separators. Preprocessor directives
are opaque logical-line tokens. The parser classifies regions using punctuation
and brace nesting; it does not validate the complete C grammar, resolve names,
track typedefs or type-check. Unterminated blocks can be represented by a range
ending at EOF rather than rejected as syntax errors.

TPCAS's supplied logic-expression grammar cannot replace this C tokenizer and
structural parser. Full C expression/declarator/statement parsing would be a
separate front end, including scoped typedef-name tracking.

## Supported transformations

- Plain string literals are decoded and lifted into static byte arrays, or
  expanded into brace initializers where the declarator heuristic identifies
  array initialization.
- Adjacent strings with matching encoding prefixes are concatenated by the
  destring pass; this is not an AST string-literal node.
- Literal tables are scoped to each function and to file scope.
- Plain character literals become numeric values. Prefixed character/string
  literals are tokenized but are not transformed in the same way.
- Function-like macro names stay adjacent to their argument lists.
- The corpus and project sources exercise nested blocks, K&R-style definitions,
  arrays, pointer arrays, escaped literals and returning lifted literals.
- The canonical `aligner.c` builds with libc only, matches modular output on the
  corpus, and is a formatting fixed point.

## Remaining limitations

- **Type-dependent initialization.** Mixed aggregates such as
  `struct { char buf[8]; char *p; } s = {"hello", "world"};` require per-field
  type knowledge. The token/declarator heuristic cannot safely choose every
  replacement. Typedefs, casts and declarations need a real scoped C grammar
  before type-dependent transformations can be general.
- **Preprocessing.** Macros and conditional compilation are not evaluated.
  Preprocess separately when appropriate, understanding that expansion changes
  the source structure and include appearance. Macro replacement strings remain
  in directive tokens.
- **Wide strings.** `L`, `u`, `U` and `u8` strings remain intact. Lifting them
  requires target-aware element types and encoding rules.
- **Literal identity and naming.** Deduplication uses a 32-bit FNV-1a hash as
  the map key without verifying equal bytes on a hash match. Collisions can
  incorrectly merge different literals. Generated names can also collide with
  user identifiers. Deduplication can change observable literal pointer identity.
- **Compiler diagnostics.** Replacing a `printf` format literal with an array
  reference can weaken compile-time format checking. Rearranged lines also
  change source-level debugger locations.
- **Lexical edge cases.** Trigraph/digraph handling and target-specific literal
  semantics are not fully modeled. Token coverage does not prove C conformance.
- **Line width.** Tokens that already exceed the target width remain overlong.
  The formatter does not guarantee every line is exactly 80 columns.
- **Resource bounds and errors.** Token/literal arrays grow dynamically, but the
  modular CLI uses fixed arenas: 4 MiB for lexer/alignment stages, 16 MiB for AST
  and destring inspection, and 64 MiB for the format/emit pipeline. The standalone
  shim has different allocation behavior. Some allocation and output failures
  are not consistently propagated, particularly in the emit-only path. Input
  size and nesting therefore have practical limits.

A compiler front end with type and preprocessing information would be needed
for general semantic preservation. The current formatter is useful within its
covered subset, with compilation and behavior checks on the transformed result.
