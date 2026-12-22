#!/bin/sh
# Builds FAangband with its curses (GCU) frontend only: no X11, SDL, SDL2,
# sound or tiles. Linux: run inside alpine:3.22 for a fully static binary
# (musl, static ncursesw); macOS: run on the runner, with CC_ARCH set to
# x86_64 or arm64, linking the system ncurses. Elsewhere it links the
# host's ncursesw as configure finds it.
#   docker run --rm -v "$PWD":/src -w /src alpine:3.22 sh asciiverse/build.sh
# Leaves the program as ./faangband in the repository root. It reads its
# game data from the lib folder beside it when there is one (the av
# archive), else from /usr/share/faangband (system packages), and keeps
# the player's files in $XDG_STATE_HOME/faangband (PATCHES.md).
set -eu
# configure's ncurses check runs a program that starts curses, which needs
# a terminal type; CI and containers have none, and the check then fails
export TERM="${TERM:-xterm}"
# the upstream build this branch carries (its weekly pre-release tag)
UPSTREAM_VERSION=2.0.1-1103-gc4ee2ce24
if [ -n "${MSYSTEM:-}" ]; then
  # Windows (MSYS2): upstream's console edition (WIN32_CONSOLE_MODE, the
  # curses frontend against PDCurses, asciiverse/win-pdcurses.sh), which
  # upstream's makefiles do not build: the object lists of src/Makefile.src
  # plus main.c and main-gcu.c, linked statically.
  sh asciiverse/win-pdcurses.sh
  pdc=$(cygpath -m "$PWD/build/pdcurses")
  printf '%s\n' 'include Makefile.src' \
    'OBJS = $(ANGFILES) $(ZFILES) main.o main-gcu.o' \
    'faangband.exe: $(OBJS)' \
    '	$(CC) $(LDFLAGS) -o $@ $(OBJS) $(LIBS)' \
    '%.o: %.c' \
    '	$(CC) $(CFLAGS) -c -o $@ $<' > build/Makefile.win
  make -C src -f ../build/Makefile.win -j"$(nproc)" faangband.exe CC="${CC:-cc}" \
    CFLAGS="-O2 -std=gnu11 -I. -DWIN32_CONSOLE_MODE -DUSE_GCU -DUSE_PRIVATE_PATHS -DBUILD_ID=$UPSTREAM_VERSION -DPDC_WIDE -DPDC_FORCE_UTF8 -I$pdc" \
    LDFLAGS=-static LIBS="$pdc/pdcurses.a" >/dev/null
  cp src/faangband.exe faangband.exe
  strip faangband.exe
  exit 0
fi
if [ -f /etc/alpine-release ]; then
  apk add --no-cache build-base autoconf automake ncurses-dev ncurses-static >/dev/null
  ldflags="-static"
  ncurses_config=""
elif [ "$(uname -s)" = Darwin ]; then
  ldflags=""
  # macOS has no ncursesw6-config; this is upstream's own workaround from
  # .github/workflows/mac.yaml: the SDK's ncurses has the wide functions
  ncurses_config="$(mktemp -d)/ncursesw6-config"
  printf '%s\n' '#!/bin/sh' \
    'case "$1" in --cflags) echo "-D_DARWIN_C_SOURCE" ;; --libs) echo "-lncurses" ;; esac' \
    >"$ncurses_config"
  chmod +x "$ncurses_config"
else
  ldflags=""
  ncurses_config=""
fi
cc="cc${CC_ARCH:+ -arch $CC_ARCH}"
# building arm64 on an Intel Mac (or the reverse) is a cross build, so
# configure must not try to run what it compiles
host=""
if [ "$(uname -s)" = Darwin ] && [ -n "${CC_ARCH:-}" ] && [ "$CC_ARCH" != "$(uname -m)" ]; then
  case $CC_ARCH in arm64) host=--host=aarch64-apple-darwin ;; *) host=--host=$CC_ARCH-apple-darwin ;; esac
fi
./autogen.sh >/dev/null
# --with-private-dirs: no setgid, nothing shared between users;
# --sysconfdir=/usr/share puts gamedata and customize in
# /usr/share/faangband beside help, screens and ghost, so the whole
# read-only lib is one folder
./configure $host --prefix=/usr --bindir=/usr/bin --sysconfdir=/usr/share \
  --with-private-dirs --enable-release \
  --enable-curses --disable-x11 --disable-sdl --disable-sdl2 \
  --disable-sdl-mixer --disable-sdl2-mixer \
  CC="$cc" LDFLAGS="$ldflags" ${ncurses_config:+NCURSES_CONFIG="$ncurses_config"} >/dev/null
grep -q '#define USE_GCU 1' src/autoconf.h || { echo "curses frontend not found" >&2; exit 1; }
make clean >/dev/null 2>&1 || true
# without git, scripts/version.sh reads the version file, so the game
# shows upstream's build name instead of a git describe of our commits
printf '%s' "$UPSTREAM_VERSION" > version
GIT_DIR=/nonexistent make -C src -j"${JOBS:-$(getconf _NPROCESSORS_ONLN)}" >/dev/null
rm -f version
cp src/faangband faangband
strip faangband
