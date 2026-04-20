IMAGE ?= dtrace-debian11-repro
DIST_DIR ?= dist

DTRACE_REPO ?= https://github.com/oracle/dtrace.git
DTRACE_REF ?= 2.0.6
LIBBPF_REF ?= v1.4.0

.PHONY: build image extract verify clean

build:
	rm -rf "$(DIST_DIR)"
	mkdir -p "$(DIST_DIR)"
	docker build \
		--build-arg DTRACE_REPO="$(DTRACE_REPO)" \
		--build-arg DTRACE_REF="$(DTRACE_REF)" \
		--build-arg LIBBPF_REF="$(LIBBPF_REF)" \
		--target artifacts \
		--output "type=local,dest=$(DIST_DIR)" \
		.

image: Dockerfile
	docker build \
		--build-arg DTRACE_REPO="$(DTRACE_REPO)" \
		--build-arg DTRACE_REF="$(DTRACE_REF)" \
		--build-arg LIBBPF_REF="$(LIBBPF_REF)" \
		-t "$(IMAGE)" \
		.

extract: build

verify: build
	file "$(DIST_DIR)/bin/dtrace"
	ldd "$(DIST_DIR)/bin/dtrace" | tee "$(DIST_DIR)/ldd-host.txt"
	"$(PWD)/$(DIST_DIR)/dtrace" -V >/dev/null
	tmpdir="$$(mktemp -d)"; \
	trap 'rm -rf "$$tmpdir"' EXIT; \
	ln -s "$(PWD)/$(DIST_DIR)/dtrace" "$$tmpdir/dtrace"; \
	(cd / && "$$tmpdir/dtrace" -V >/dev/null); \
	rm -rf "$$tmpdir"; \
	trap - EXIT

clean:
	rm -rf "$(DIST_DIR)"
