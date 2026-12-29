#!/bin/sh
# Runs in the image build (Dockerfile), so a broken wrapper fails `ci`. Needs the real gh at
# /usr/bin/gh: `gh auth token` prints the token gh would use, with no network. curl is a stub.
# usage: gh-wrapper-test.sh <wrapper>   (as root: it writes, then removes, a fake ServiceAccount)
set -eu
w="$1"; d="$(mktemp -d)"; sa=/var/run/secrets/kubernetes.io/serviceaccount
[ ! -e "$sa" ] || { echo "refusing: a real ServiceAccount is mounted at $sa" >&2; exit 1; }
trap 'rm -rf "$d" /var/run/secrets/kubernetes.io; rmdir /var/run/secrets 2>/dev/null || true' EXIT
mkdir -p "$sa" "$d/bin"; printf sa-bearer > "$sa/token"; printf x-agents > "$sa/namespace"
cat > "$d/bin/curl" <<'C'
#!/bin/sh
cat > "$STUB/stdin"; printf '%s\n' "$*" > "$STUB/args"
[ ! -e "$STUB/down" ] || exit 22
printf fresh
C
chmod +x "$d/bin/curl"
fail=0
t() { # name, expected token, expected broker calls (0|1), env…
  name="$1"; want="$2"; calls="$3"; shift 3; rm -f "$d/args"
  got="$(env -u GH_TOKEN -u GITHUB_TOKEN PATH="$d/bin:$PATH" STUB="$d" HOME="$d" GH_TOKEN_FILE="$d/none" "$@" sh "$w" auth token 2>/dev/null)" || got="<failed>"
  n=0; [ ! -e "$d/args" ] || n=1
  if [ "$got" = "$want" ] && [ "$n" = "$calls" ]; then echo "ok   $name"; else echo "FAIL $name: token=$got calls=$n"; fail=1; fi
}
printf filetok > "$d/file"
t "a mounted file wins, no broker call"      filetok 0 GH_TOKEN=start LOOP_GIT_ROLE=reviewer LOOP_GIT_START_TOKEN=start GH_TOKEN_FILE="$d/file"
touch "$d/empty"
t "an empty file is no file"                 fresh   1 GH_TOKEN=start LOOP_GIT_ROLE=reviewer LOOP_GIT_START_TOKEN=start GH_TOKEN_FILE="$d/empty"
t "the start token is renewed"               fresh   1 GH_TOKEN=start LOOP_GIT_ROLE=reviewer LOOP_GIT_START_TOKEN=start
grep -q 'ns=x-agents&role=reviewer$' "$d/args" || { echo "FAIL request: $(cat "$d/args")"; fail=1; }
[ "$(cat "$d/stdin")" = "Authorization: Bearer sa-bearer" ] || { echo "FAIL bearer header"; fail=1; }
! grep -q sa-bearer "$d/args" || { echo "FAIL bearer in argv"; fail=1; }
t "a token the caller chose is kept"         intake  0 GH_TOKEN=intake LOOP_GIT_ROLE=coordinator LOOP_GIT_START_TOKEN=start
t "no role from the launcher: no call"       start   0 GH_TOKEN=start LOOP_GIT_START_TOKEN=start
t "no start token from the launcher: no call" start  0 GH_TOKEN=start LOOP_GIT_ROLE=coordinator
# A process under gh sees a matching pair, so its own gh calls renew: a shell alias prints both.
HOME="$d" /usr/bin/gh alias set pair '!echo "$GH_TOKEN $LOOP_GIT_START_TOKEN"' >/dev/null 2>&1
pair="$(env -u GITHUB_TOKEN -u GH_CONFIG_DIR -u XDG_CONFIG_HOME PATH="$d/bin:$PATH" STUB="$d" HOME="$d" GH_TOKEN_FILE="$d/none" \
  GH_TOKEN=start LOOP_GIT_ROLE=reviewer LOOP_GIT_START_TOKEN=start sh "$w" pair 2>/dev/null)" || pair="<failed>"
if [ "$pair" = "fresh fresh" ]; then echo "ok   a child of gh can renew again"; else echo "FAIL a child of gh can renew again: $pair"; fail=1; fi
touch "$d/down"
t "broker down: the start token is used"     start   1 GH_TOKEN=start LOOP_GIT_ROLE=coordinator LOOP_GIT_START_TOKEN=start
exit "$fail"
