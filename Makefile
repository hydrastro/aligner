# aligner — a C source formatter with strong opinions about column 80.
.DEFAULT_GOAL := all

CC         ?= cc
CFLAGS     ?= -std=c99 -Wall -Wextra -Wpedantic -O2 -g
CPPFLAGS   ?=
LDFLAGS    ?=
LDLIBS     ?=
PKG_CONFIG ?= pkg-config
BUILDDIR   ?= build
SRCDIR     := src
TESTDIR    := tests

# DSA is external: use an installed dsa.pc or a separately built checkout.
# Example: make DSADIR=../dsa
# The old DSDIR override is accepted, but must point to the current DSA layout.
DSADIR ?= $(DSDIR)
ifneq ($(strip $(DSADIR)),)
DSA_CFLAGS ?= -I$(abspath $(DSADIR))/include
DSA_LIBS   ?= $(abspath $(DSADIR))/build/libdsa.a -lm
else
DSA_CFLAGS ?= $(shell $(PKG_CONFIG) --cflags dsa 2>/dev/null)
DSA_LIBS   ?= $(shell $(PKG_CONFIG) --static --libs dsa 2>/dev/null || echo -ldsa -lm)
endif

export CC CFLAGS CPPFLAGS LDFLAGS LDLIBS DSA_CFLAGS DSA_LIBS BUILDDIR

ALN_SRCS := $(wildcard $(SRCDIR)/*.c)
ALN_OBJS := $(patsubst $(SRCDIR)/%.c,$(BUILDDIR)/%.o,$(ALN_SRCS))
ALN_BIN  := $(BUILDDIR)/aligner
HEADERS  := $(wildcard $(SRCDIR)/*.h)
TEST_BINS := $(BUILDDIR)/lossless_test $(BUILDDIR)/parser_test
SINGLE_SRC := $(BUILDDIR)/aligner.c
SINGLE_BIN := $(BUILDDIR)/aligner-amalgam
ALIGNED_SRC := aligner.c
ALIGNED_BIN := $(BUILDDIR)/aligner-self

.PHONY: all clean distclean test test-lexer test-binaries aligner-c self-host from-aligner-c repo-cleanup

all: $(ALN_BIN)

$(ALN_BIN): $(ALN_OBJS)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $^ $(LDLIBS) $(DSA_LIBS)

$(BUILDDIR)/%.o: $(SRCDIR)/%.c Makefile
	@mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(DSA_CFLAGS) -I$(SRCDIR) $(CFLAGS) -MMD -MP -c $< -o $@

$(BUILDDIR)/lossless_test: $(TESTDIR)/lossless_test.c $(BUILDDIR)/lexer.o $(HEADERS) Makefile
	$(CC) $(CPPFLAGS) $(DSA_CFLAGS) -I$(SRCDIR) $(CFLAGS) $(LDFLAGS) -o $@ $< $(BUILDDIR)/lexer.o $(LDLIBS) $(DSA_LIBS)

$(BUILDDIR)/parser_test: $(TESTDIR)/parser_test.c $(BUILDDIR)/lexer.o $(BUILDDIR)/ast.o $(BUILDDIR)/parser.o $(HEADERS) Makefile
	$(CC) $(CPPFLAGS) $(DSA_CFLAGS) -I$(SRCDIR) $(CFLAGS) $(LDFLAGS) -o $@ $< $(BUILDDIR)/lexer.o $(BUILDDIR)/ast.o $(BUILDDIR)/parser.o $(LDLIBS) $(DSA_LIBS)

test-binaries: $(TEST_BINS)

test: all test-binaries $(SINGLE_BIN)
	@bash $(TESTDIR)/runner.sh

test-lexer: all $(BUILDDIR)/lossless_test
	@bash $(TESTDIR)/runner.sh lexer

# Both standalone paths compile with libc only, without a DSA checkout.
aligner-c: $(SINGLE_BIN)

$(SINGLE_SRC): tools/build_single.sh tools/shim.c $(ALN_SRCS) $(HEADERS)
	@bash tools/build_single.sh $@

$(SINGLE_BIN): $(SINGLE_SRC) Makefile
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $< $(LDLIBS)

# Regeneration is explicit; normal builds/tests never rewrite tracked source.
self-host: $(ALN_BIN) $(SINGLE_SRC)
	./$(ALN_BIN) $(SINGLE_SRC) > $(BUILDDIR)/aligner-aligned.c.tmp
	mv $(BUILDDIR)/aligner-aligned.c.tmp $(ALIGNED_SRC)
	@echo "regenerated $(ALIGNED_SRC)"

from-aligner-c: $(ALIGNED_BIN)

$(ALIGNED_BIN): $(ALIGNED_SRC) Makefile
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $< $(LDLIBS)

clean:
	rm -rf $(BUILDDIR)

# Restrict cleanup to known outputs; never traverse dependency checkouts.
distclean: clean
	rm -f aligner a.out compile_commands.json $(TESTDIR)/runner.log
	rm -rf $(TESTDIR)/tmp
	@for path in result result-*; do if [ -L "$$path" ]; then rm -f "$$path"; fi; done

repo-cleanup: distclean

-include $(ALN_OBJS:.o=.d)
