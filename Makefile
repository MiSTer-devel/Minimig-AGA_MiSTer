QUARTUS_ROOT ?= $(HOME)/altera_lite/25.1std/quartus
QUARTUS_SH := $(QUARTUS_ROOT)/bin/quartus_sh
QUARTUS_MAP := $(QUARTUS_ROOT)/bin/quartus_map
QUARTUS_FIT := $(QUARTUS_ROOT)/bin/quartus_fit
QUARTUS_ASM := $(QUARTUS_ROOT)/bin/quartus_asm
QUARTUS_STA := $(QUARTUS_ROOT)/bin/quartus_sta
PROJECT ?= Minimig
JOBS ?= $(shell cores=$$(lscpu -p=CORE,SOCKET 2>/dev/null | grep -v '^#' | sort -u | wc -l); test "$$cores" -gt 0 || cores=$$(nproc); echo "$$cores")
QUARTUS_ENV = QUARTUS_ROOTDIR="$(QUARTUS_ROOT)" PATH="$(QUARTUS_ROOT)/bin:$$PATH"

.PHONY: all build fast synth fit asm timing clean

all: build

build: check-quartus
	$(QUARTUS_ENV) "$(QUARTUS_SH)" --flow compile "$(PROJECT)"

fast: check-quartus
	$(QUARTUS_ENV) "$(QUARTUS_MAP)" --effort=fast --parallel=$(JOBS) --write_settings_files=off "$(PROJECT)"
	$(QUARTUS_ENV) "$(QUARTUS_FIT)" --effort=fast --parallel=$(JOBS) --write_settings_files=off "$(PROJECT)"
	$(QUARTUS_ENV) "$(QUARTUS_ASM)" --write_settings_files=off "$(PROJECT)"
	$(QUARTUS_ENV) "$(QUARTUS_STA)" --parallel=$(JOBS) "$(PROJECT)"


synth: check-quartus
	$(QUARTUS_ENV) "$(QUARTUS_MAP)" --parallel=$(JOBS) --write_settings_files=off "$(PROJECT)"

fit: check-quartus
	$(QUARTUS_ENV) "$(QUARTUS_FIT)" --parallel=$(JOBS) --write_settings_files=off "$(PROJECT)"

asm: check-quartus
	$(QUARTUS_ENV) "$(QUARTUS_ASM)" --write_settings_files=off "$(PROJECT)"

timing: check-quartus
	$(QUARTUS_ENV) "$(QUARTUS_STA)" --parallel=$(JOBS) "$(PROJECT)"

clean: check-quartus
	$(QUARTUS_ENV) "$(QUARTUS_SH)" --clean "$(PROJECT)"

.PHONY: check-quartus
check-quartus:
	@for tool in "$(QUARTUS_SH)" "$(QUARTUS_MAP)" "$(QUARTUS_FIT)" "$(QUARTUS_ASM)" "$(QUARTUS_STA)"; do \
		test -x "$$tool" || { \
			echo "Quartus Prime tool not found at $$tool. Set QUARTUS_ROOT to the quartus directory." >&2; \
			exit 1; \
		}; \
	done
