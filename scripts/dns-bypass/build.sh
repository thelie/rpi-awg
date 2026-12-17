#!/bin/bash
# Run from the configured and built Unbound 1.26.3 source directory.
set -euo pipefail
out=$(realpath "$1")
base=$(dirname "$(realpath "$0")")
grep -q 'reply_info_answer_encode' util/data/msgencode.c
test -x ./unbound
cc -O2 -Wall -Werror -I. -c "$base/answer.c" -o "$out/answer.o"
make -f Makefile -f - OUTPUT="$out" bypass-link <<'MAKE'
.PHONY: bypass-link
bypass-link:
	$(LINK) -o $(OUTPUT)/unbound $(DAEMON_OBJ_LINK) $(OUTPUT)/answer.o -Wl,--wrap=reply_info_answer_encode $(EXTRALINK) $(SSLLIB) $(LIBS) $(DYNLIBMOD_EXTRALIBS)
MAKE
nm "$out/unbound" | grep ' T __wrap_reply_info_answer_encode$'
