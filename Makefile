## Makefile

all:

REPO_USER    := conao3
PACKAGE_NAME := lsp-server
REPO_NAME    := lsp-server.el

EMACS        ?= emacs
CORT_DIR     ?=
ELS          := $(wildcard lsp-server*.el)

GIT_HOOKS    := pre-commit

ifeq ($(strip $(CORT_DIR)),)
TEST_DEPS    := .cask
TEST_EMACS   := cask exec $(EMACS) -Q --batch
else
TEST_EMACS   := $(EMACS) -Q --batch --eval '(setq load-prefer-newer t)' -L "$(CORT_DIR)"
endif

##################################################

.PHONY: all git-hook help build lint test check clean

all: git-hook help

git-hook: $(GIT_HOOKS:%=.git/hooks/%)

.git/hooks/%: git-hooks/%
	cp -a $< $@

help:
	$(info )
	$(info Commands)
	$(info ========)
	$(info   - make          # Install git-hook to your local .git folder)
	$(info   - make build    # Compile Elisp files)
	$(info   - make test     # Compile Elisp files and test $(PACKAGE_NAME))
	$(info )
	$(info Cleaning)
	$(info ========)
	$(info   - make clean    # Clean compiled files)
	$(info )
	$(info Unit tests use Cask, or set CORT_DIR to a local cort checkout.)
	$(info See https://github.com/$(REPO_USER)/$(REPO_NAME)#contribution)
	$(info )

##############################

%.elc: %.el
	$(EMACS) -Q --batch -L . --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile $<

.cask: Cask
	cask install
	touch $@

##############################

build: $(ELS:%.el=%.elc)

lsp-server.elc: lsp-server-dispatch.elc lsp-server-io.elc lsp-server-position.elc

lint:
	$(EMACS) -Q --batch -l test/checkdoc.el $(ELS) maint/echo-server.el test/lsp-server-tests.el test/stdio.el

test: build $(TEST_DEPS)
	$(TEST_EMACS) -L . -l test/$(PACKAGE_NAME)-tests.el -f cort-test-run
	EMACS="$(EMACS)" $(EMACS) -Q --batch -L . -l test/stdio.el -f ert-run-tests-batch-and-exit

check: lint test

clean:
	rm -rf $(ELS:%.el=%.elc) .cask
