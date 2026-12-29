# The randomizer's command line (goggles_cli) as a Linux container image, for making seeds without the window:
#
#     docker run --rm -v <romfs folder>:/game:ro -v <output folder>:/out \
#         ghcr.io/abyssdragonmodding/goggles-of-truth generate --game /game --out /out
#
# The image holds only the program: the game's files are the player's own and are mounted in (never copied into the
# image). Built for linux/amd64 and linux/arm64 (.github/workflows/build.yml, job "container"); on Windows and macOS
# it runs through Docker Desktop. The window, the launchers and the in-game overlay aren't in it: they need a desktop
# or the game.
#
# Build it yourself (from the project folder):
#
#     docker build -t goggles-of-truth .
#     docker buildx build --platform linux/amd64,linux/arm64 -t goggles-of-truth .
#
# c3c has no Linux arm64 download, so both builds run c3c on the build machine's own system (amd64) and the arm64
# one cross-compiles with GCC's aarch64 cross compiler; only the last stage is of the target's system.

ARG UBUNTU_VERSION=24.04

# ------------------------------------------------------------------------------------------------------ the build
FROM --platform=$BUILDPLATFORM ubuntu:${UBUNTU_VERSION} AS build
ARG TARGETARCH
ARG C3C_VERSION=0.8.7

RUN apt-get update \
	&& apt-get install -y --no-install-recommends ca-certificates curl gcc libc6-dev \
	&& if [ "$TARGETARCH" = "arm64" ]; then \
		apt-get install -y --no-install-recommends gcc-aarch64-linux-gnu libc6-dev-arm64-cross; fi \
	&& rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /tmp/c3.tar.gz "https://github.com/c3lang/c3c/releases/download/v${C3C_VERSION}/c3-linux.tar.gz" \
	&& mkdir -p /opt/c3 && tar -xzf /tmp/c3.tar.gz -C /opt/c3 && rm /tmp/c3.tar.gz \
	&& ln -s "$(find /opt/c3 -type f -name c3c | head -n 1)" /usr/local/bin/c3c \
	&& c3c --version

WORKDIR /src
COPY . .

# `cli-release` (project.json): the command line in Release, without Raven or the window. For arm64, c3c is told
# where the cross compiler's C runtime is (crt1.o, crtbegin.o), as scripts/build_all.c3 does for other platforms.
RUN case "$TARGETARCH" in \
		amd64) target_options="--cc gcc" ;; \
		arm64) target_options="--target linux-aarch64 --cc aarch64-linux-gnu-gcc \
			--linux-crt /usr/aarch64-linux-gnu/lib \
			--linux-crtbegin $(dirname "$(aarch64-linux-gnu-gcc -print-file-name=crtbegin.o)")" ;; \
		*) echo "No build for $TARGETARCH (amd64 and arm64 only)" >&2; exit 1 ;; \
	esac \
	&& c3c build cli-release $target_options --output-dir /out --build-dir /tmp/obj \
	&& ls -la /out/goggles_cli

# The image's /app, made here so the last stage has no RUN step (it would need the target's system, or QEMU, to run).
# The program keeps its cache (and user_settings.toml, crash logs) in its own folder, so /app is writable by any
# user: `docker run --user "$(id -u):$(id -g)"` then writes the seed as you. Mount a volume on /app/cache to keep the
# cache between runs.
RUN mkdir -p /image/app/cache && cp /out/goggles_cli /image/app/ && chmod 1777 /image/app /image/app/cache

# ---------------------------------------------------------------------------------------------- the image itself
FROM ubuntu:${UBUNTU_VERSION}
LABEL org.opencontainers.image.title="Goggles of Truth Randomizer (command line)" \
	org.opencontainers.image.description="Makes Ocarina of Time (Switch 2) randomizer seeds from your own game files" \
	org.opencontainers.image.source="https://github.com/AbyssDragonModding/Goggles-of-Truth" \
	org.opencontainers.image.licenses="Apache-2.0"

COPY --from=build /image/ /

WORKDIR /app
# with no command it prints its usage
ENTRYPOINT ["/app/goggles_cli"]
