# Basic settings for each Makefile

# Important Variables:

# - SOURCE
#   Source files to compile, ending in .el.
#
# - SUBS
#   Immediate subdirectories of the current file to recurse into.

# Don't load project settings in here; EMACS is exported from the top-level
# Makefile, and that's the only thing we need.

TARGET=$(patsubst %.el,%.elc,$(SOURCE))

.PHONY: clean install $(SUBS)

all: compile

compile: $(TARGET) $(SUBS)

%.elc: %.el
	@$(EMACS) \
	-f batch-byte-compile $<

clean:
	-rm -f *.elc
	$(foreach dir, $(SUBS), $(MAKE) -C $(dir) clean;)

$(SUBS):
	$(MAKE) -C $@

# Documentation isn't installed, since there's no way to know how the project
# will generate its documentation
install: compile
	install -D $(TARGET) -t $(call rel_install_path)
	$(foreach dir, $(SUBS), $(MAKE) -C $(dir) install)
