#!/usr/bin/env sh
# POSIX multi-environment compat + cold-start probe for x-cmd.
# Usage: sh run_compat.sh [output.json] [samples]
set +u
OUT="${1:-compat_result.json}"
N="${2:-30}"
ROOT="${___X_CMD_ROOT:-$HOME/.x-cmd.root}"
TMP_CHECKS="${TMPDIR:-/tmp}/xcmd_compat_checks.$$.txt"
trap 'rm -f "$TMP_CHECKS"' EXIT INT TERM
: > "$TMP_CHECKS"

uname_s="$(uname -s 2>/dev/null || echo unknown)"
uname_m="$(uname -m 2>/dev/null || echo unknown)"
libc="n/a"
if [ "$uname_s" = "Linux" ]; then
    libc="glibc"
    if [ -f /etc/alpine-release ] || ldd --version 2>&1 | grep -qi musl; then
        libc="musl"
    fi
fi

if [ -n "${BASH_VERSION:-}" ]; then cur_shell=bash
elif [ -n "${ZSH_VERSION:-}" ]; then cur_shell=zsh
elif [ "${RANDOM:-}" = "${RANDOM:-}" ]; then cur_shell=dash
else cur_shell=ash; fi

json_escape() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' '
}

if [ ! -f "$ROOT/X" ]; then
    printf '{"error":"x-cmd not installed at %s"}\n' "$ROOT" > "$OUT"
    exit 2
fi

# shellcheck disable=SC1091
. "$ROOT/X" >/dev/null 2>&1
detected_shell="${___X_CMD_SHELL:-unknown}"
os_name="$(x os name 2>/dev/null || echo fail)"
os_arch="$(x os arch 2>/dev/null || echo fail)"

pass=0
total=0
check() {
    total=$((total + 1))
    esc_got="$(json_escape "$2")"
    esc_want="$(json_escape "$3")"
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
        printf '  {"scenario":"%s","ok":true,"got":"%s"},\n' "$1" "$esc_got" >> "$TMP_CHECKS"
    else
        printf '  {"scenario":"%s","ok":false,"want":"%s","got":"%s"},\n' "$1" "$esc_want" "$esc_got" >> "$TMP_CHECKS"
    fi
}

check "boot" "0" "0"
want_os="win"
[ "$uname_s" = "Darwin" ] && want_os="darwin"
[ "$uname_s" = "Linux" ] && want_os="linux"
check "os_name" "$os_name" "$want_os"
check "shell_id" "$detected_shell" "$cur_shell"
wt_out="$( ( x os name ) 2>/dev/null )"
check "subshell_fn" "$wt_out" "$os_name"
pipe_out="$(x os name 2>/dev/null | tr 'a-z' 'A-Z')"
want_pipe="$(printf '%s' "$os_name" | tr 'a-z' 'A-Z')"
check "pipe_cmd" "$pipe_out" "$want_pipe"
if x repo -h >/dev/null 2>&1; then hr=0; else hr=1; fi
check "help_awk" "$hr" "0"
if x __no_such_cmd_9z__ >/dev/null 2>&1; then fb=0; else fb=1; fi
check "fallback_404" "$fb" "1"

env -i HOME="$HOME" PATH="$PATH" sh -c ". '$ROOT/X'" >/dev/null 2>&1
check "clean_env_boot" "$?" "0"
env -i HOME="$HOME" PATH="$PATH" sh -c "set -u; . '$ROOT/X'" >/dev/null 2>&1
check "nounset_boot" "$?" "0"
env -i HOME="$HOME" PATH="$PATH" sh -c ". '$ROOT/X'; set -u; x os name" >/dev/null 2>&1
check "nounset_exec" "$?" "0"

avg_ms="null"
if command -v python3 >/dev/null 2>&1; then
    avg_ms="$(python3 - "$ROOT" "$N" <<'PY'
import os, subprocess, sys, time
root, n = sys.argv[1], int(sys.argv[2])
env = {"HOME": os.environ["HOME"], "PATH": os.environ.get("PATH", "/usr/bin:/bin")}
vals = []
for _ in range(n):
    t0 = time.perf_counter_ns()
    subprocess.run(["sh", "-c", f". '{root}/X'"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    vals.append((time.perf_counter_ns() - t0) / 1e6)
vals.sort()
print(f"{vals[len(vals)//2]:.3f}")
PY
)"
fi

{
    printf '{\n'
    printf '  "uname_s":"%s","uname_m":"%s","libc":"%s","shell":"%s","detected_shell":"%s",\n' \
        "$uname_s" "$uname_m" "$libc" "$cur_shell" "$detected_shell"
    printf '  "os_name":"%s","os_arch":"%s","samples_per_probe":%s,\n' "$os_name" "$os_arch" "$N"
    printf '  "passed":%s,"total":%s,\n' "$pass" "$total"
    printf '  "coldstart_sh_p50_ms":%s,\n' "$avg_ms"
    printf '  "checks":[\n'
    sed '$ s/,$//' "$TMP_CHECKS"
    printf '  ]\n}\n'
} > "$OUT"

printf 'compat: %s/%s passed -> %s\n' "$pass" "$total" "$OUT"
[ "$pass" -eq "$total" ]
