#!/usr/bin/env sh
# Test the exact commands changed in x-cmd v0.11.1 (offline fixtures, no external API calls).
# Usage: sh test_v0111_changes.sh [output.json]
set +u
OUT="${1:-changes_result.json}"
ROOT="${___X_CMD_ROOT:-$HOME/.x-cmd.root}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/xcmd_v0111_test.XXXXXX")"
TMP_CHECKS="$WORK/checks.txt"
trap 'rm -rf "$WORK"' EXIT INT TERM
: > "$TMP_CHECKS"

if [ -n "${BASH_VERSION:-}" ]; then cur_shell=bash
elif [ -n "${ZSH_VERSION:-}" ]; then cur_shell=zsh
elif [ -z "${RANDOM+x}" ]; then cur_shell=dash
else cur_shell=ash; fi

# shellcheck disable=SC1091
. "$ROOT/X"
x repo -h >/dev/null 2>&1 || true
xrc:mod:lib claude other/_index
export GIT_AUTHOR_NAME=ci GIT_AUTHOR_EMAIL=ci@example.com
export GIT_COMMITTER_NAME=ci GIT_COMMITTER_EMAIL=ci@example.com
export GIT_TERMINAL_PROMPT=0
export ___X_CMD_REPO_ROOT="$WORK/xrepo"

pass=0
total=0
json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' '; }

record() {
    sid="$1"; ok="$2"; detail="$3"; ms="$4"
    total=$((total + 1))
    [ "$ok" = "true" ] && pass=$((pass + 1))
    esc="$(json_escape "$detail")"
    printf '  {"scenario":"%s","ok":%s,"detail":"%s","ms":%s},\n' "$sid" "$ok" "$esc" "$ms" >> "$TMP_CHECKS"
}

now_ms() {
    if command -v python3 >/dev/null 2>&1; then
        python3 -c 'import time; print(int(time.perf_counter()*1000))'
    else
        echo 0
    fi
}

# 1. repo init: missing remote -> local bare on demand, HEAD=main, tracking refspec, upstream
t0="$(now_ms)"
(
    ___x_cmd_repo_giturl_(){ return 1; }
    x repo init ci/init-probe >/dev/null 2>&1 || exit 1
    bare="$___X_CMD_REPO_ROOT/.bare/github.com/ci/init-probe.git"
    wt="$___X_CMD_REPO_ROOT/github.com/ci/init-probe"
    [ -d "$bare" ] || exit 2
    [ "$(git -C "$bare" symbolic-ref HEAD)" = "refs/heads/main" ] || exit 3
    [ "$(git -C "$bare" config --get-all remote.origin.fetch)" = "+refs/heads/*:refs/remotes/origin/*" ] || exit 4
    [ -f "$wt/README.md" ] || exit 5
    [ "$(git -C "$wt" branch --show-current)" = "main" ] || exit 6
)
rc=$?
t1="$(now_ms)"
[ $((t1 - t0)) -gt 0 ] 2>/dev/null && dms=$((t1 - t0)) || dms=0
if [ "$rc" -eq 0 ]; then record "repo_init" "true" "x repo init: 远端不可达时本地建裸库，HEAD=main、refspec 与 upstream 就绪" "$dms"
else record "repo_init" "false" "x repo init failed rc=$rc" "$dms"; fi

# 2. repo barefetch: refresh refs/remotes/origin/main in bare after new upstream commit
t0="$(now_ms)"
(
    git init -q -b main "$WORK/seed_bf_wt"
    echo v1 > "$WORK/seed_bf_wt/f.txt"
    git -C "$WORK/seed_bf_wt" add f.txt
    git -C "$WORK/seed_bf_wt" commit -q -m v1
    git clone -q --bare "$WORK/seed_bf_wt" "$WORK/seed_bf.git"
    git -C "$WORK/seed_bf_wt" remote add origin "$WORK/seed_bf.git"
    git -C "$WORK/seed_bf_wt" push -q -u origin main

    ___x_cmd_repo_giturl_(){ x_="file://$WORK/seed_bf.git"; return 0; }
    x repo prepare ci/bf-probe >/dev/null 2>&1 || exit 1
    echo v2 >> "$WORK/seed_bf_wt/f.txt"
    git -C "$WORK/seed_bf_wt" commit -q -am v2
    git -C "$WORK/seed_bf_wt" push -q origin main
    x repo barefetch ci/bf-probe >/dev/null 2>&1 || exit 2
    bare="$___X_CMD_REPO_ROOT/.bare/github.com/ci/bf-probe.git"
    want="$(git -C "$WORK/seed_bf_wt" rev-parse HEAD)"
    got="$(git -C "$bare" rev-parse refs/remotes/origin/main)"
    [ "$want" = "$got" ] || exit 3
)
rc=$?
t1="$(now_ms)"; dms=$((t1 - t0))
if [ "$rc" -eq 0 ]; then record "repo_barefetch" "true" "x repo barefetch: 裸库 refs/remotes/origin/main 更新到远端最新提交" "$dms"
else record "repo_barefetch" "false" "x repo barefetch failed rc=$rc" "$dms"; fi

# 3. repo update: fast-forward default worktree + push named worktree branch in non-interactive mode
t0="$(now_ms)"
(
    ___x_cmd_repo_giturl_(){ x_="file://$WORK/seed_bf.git"; return 0; }
    echo v3 >> "$WORK/seed_bf_wt/f.txt"
    git -C "$WORK/seed_bf_wt" commit -q -am v3
    git -C "$WORK/seed_bf_wt" push -q origin main

    bare="$___X_CMD_REPO_ROOT/.bare/github.com/ci/bf-probe.git"
    featwt="$___X_CMD_REPO_ROOT/github.com/ci/bf-probe@feat"
    git -C "$bare" worktree add -q -b feat "$featwt" >/dev/null 2>&1 || exit 1
    echo feat > "$featwt/feat.txt"
    git -C "$featwt" add feat.txt
    git -C "$featwt" commit -q -m feat-work
    feat_sha="$(git -C "$featwt" rev-parse HEAD)"

    x repo update ci/bf-probe </dev/null >/dev/null 2>&1 || exit 2
    main_wt="$___X_CMD_REPO_ROOT/github.com/ci/bf-probe"
    [ "$(git -C "$main_wt" rev-parse HEAD)" = "$(git -C "$WORK/seed_bf_wt" rev-parse HEAD)" ] || exit 3
    [ "$(git -C "$WORK/seed_bf.git" rev-parse refs/heads/feat)" = "$feat_sha" ] || exit 4
)
rc=$?
t1="$(now_ms)"; dms=$((t1 - t0))
if [ "$rc" -eq 0 ]; then record "repo_update" "true" "x repo update: 默认 worktree 快进到 v3，命名 worktree 新分支 feat 推送到远端" "$dms"
else record "repo_update" "false" "x repo update failed rc=$rc" "$dms"; fi

# 4. repo rm: remove all worktrees + bare, keep remote intact
t0="$(now_ms)"
(
    x repo rm ci/bf-probe >/dev/null 2>&1 || exit 1
    [ ! -e "$___X_CMD_REPO_ROOT/github.com/ci/bf-probe" ] || exit 2
    [ ! -e "$___X_CMD_REPO_ROOT/.bare/github.com/ci/bf-probe.git" ] || exit 3
    git -C "$WORK/seed_bf.git" rev-parse --verify refs/heads/feat >/dev/null 2>&1 || exit 4
)
rc=$?
t1="$(now_ms)"; dms=$((t1 - t0))
if [ "$rc" -eq 0 ]; then record "repo_rm" "true" "x repo rm: 本地 worktree 与裸库已清理，远端提交保留" "$dms"
else record "repo_rm" "false" "x repo rm failed rc=$rc" "$dms"; fi

# 5. claude minimax: Coding Plan and normal key both honor <endpoint>/anthropic
t0="$(now_ms)"
(
    x minimax --cfg codingplan_apikey=ci-coding-key apikey="" endpoint=http://127.0.0.1:9/v1 >/dev/null 2>&1 || exit 1
    ___x_cmd_claude_minimax___fetch_ || exit 2
    [ "$x_url" = "http://127.0.0.1:9/v1/anthropic" ] || { echo "codingplan url=$x_url" >&2; exit 3; }
    [ "$x_apikey" = "ci-coding-key" ] || exit 4
    x minimax --cfg codingplan_apikey="" apikey=ci-normal-key endpoint=http://127.0.0.1:9/v1/anthropic >/dev/null 2>&1 || exit 5
    ___x_cmd_claude_minimax___fetch_ || exit 6
    [ "$x_url" = "http://127.0.0.1:9/v1/anthropic" ] || { echo "normal url=$x_url" >&2; exit 7; }
    [ "$x_apikey" = "ci-normal-key" ] || exit 8
)
rc=$?
t1="$(now_ms)"; dms=$((t1 - t0))
if [ "$rc" -eq 0 ]; then record "claude_minimax" "true" "x claude minimax: Coding Plan 与普通 key 均走自定义 <endpoint>/anthropic" "$dms"
else record "claude_minimax" "false" "x claude minimax endpoint check failed rc=$rc" "$dms"; fi

# 6. claude setting: project root via .git / .x-cmd, never mistaking decoy $HOME/.claude
t0="$(now_ms)"
(
    export HOME="$WORK/fakehome"
    mkdir -p "$HOME/.claude" "$WORK/proj/.git" "$WORK/proj/sub/dir" "$WORK/xproj/.x-cmd" "$WORK/xproj/sub"
    echo '{"decoy":true}' > "$HOME/.claude/settings.local.json"
    cd "$WORK/proj/sub/dir" || exit 1
    x claude setting init >/dev/null 2>&1 || exit 2
    [ -f "$WORK/proj/.claude/settings.local.json" ] || exit 3
    [ "$(cat "$HOME/.claude/settings.local.json")" = '{"decoy":true}' ] || exit 4
    got="$(x claude setting path 2>/dev/null)" || exit 5
    # macOS /tmp is a symlink to /private/tmp: compare physically-resolved paths
    realpath_p() { (cd "$(dirname "$1")" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")"); }
    [ "$(realpath_p "$got")" = "$(realpath_p "$WORK/proj/.claude/settings.local.json")" ] || { echo "path=$got" >&2; exit 6; }
    cd "$WORK/xproj/sub" || exit 7
    x claude setting init >/dev/null 2>&1 || exit 8
    [ -f "$WORK/xproj/.claude/settings.local.json" ] || exit 9
)
rc=$?
t1="$(now_ms)"; dms=$((t1 - t0))
if [ "$rc" -eq 0 ]; then record "claude_setting" "true" "x claude setting: 按 .git/.x-cmd 定位项目根，未误用 \$HOME/.claude 用户目录" "$dms"
else record "claude_setting" "false" "x claude setting project-root check failed rc=$rc" "$dms"; fi

# 7. Windows Git Bash scoop probe (#529): simulate scoop layout and verify ___x_cmdexe.bat uses it
t0="$(now_ms)"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        probe_log="$WORK/win_probe.log"
        (
            bat="$___X_CMD_ROOT_CODE/mod/x-cmd/lib/bin/___x_cmdexe.bat"
            [ -f "$bat" ] || bat="$(dirname "$ROOT/X")/mod/x-cmd/lib/bin/___x_cmdexe.bat"
            [ -f "$bat" ] || { echo "bat not found under $___X_CMD_ROOT_CODE" >&2; exit 1; }
            sb="$WORK/winhome/scoop/apps/git/current/bin"
            mkdir -p "$sb" "$WORK/winhome/.x-cmd.root/bin" "$WORK/empty_pf" || exit 2
            bash_bin="$(command -v bash)"
            [ -f "$bash_bin.exe" ] && bash_bin="$bash_bin.exe"
            cp "$bash_bin" "$sb/bash.exe" || exit 3
            msys_dll="$(dirname "$bash_bin")/msys-2.0.dll"
            [ -f "$msys_dll" ] || msys_dll="/usr/bin/msys-2.0.dll"
            cp "$msys_dll" "$sb/msys-2.0.dll" || exit 4
            printf '#!/bin/sh\necho SCOOP_PROBE_OK\n' > "$WORK/winhome/.x-cmd.root/bin/___x_cmdexe"
            win_bat="$(cygpath -w "$bat")" || exit 5
            win_home="$(cygpath -w "$WORK/winhome")" || exit 6
            PROGRAMFILES='' LOCALAPPDATA='' SCOOP='' SCOOP_GLOBAL='' USERPROFILE="$win_home" cmd.exe //c "$win_bat" > "$probe_log" 2>&1 || exit 7
            grep -q 'SCOOP_PROBE_OK' "$probe_log" || { cat "$probe_log" >&2; exit 8; }
        ) 2> "$probe_log"
        rc=$?
        t1="$(now_ms)"; dms=$((t1 - t0))
        err_detail="$(tr '\n' ' ' < "$probe_log" | head -c 140)"
        if [ "$rc" -eq 0 ]; then record "win_gitbash_probe" "true" "___x_cmdexe.bat: 识别 %USERPROFILE%\\scoop Git Bash + msys-2.0.dll 并执行成功（#529）" "$dms"
        else record "win_gitbash_probe" "false" "scoop probe rc=$rc: $err_detail" "$dms"; fi
        ;;
    *)
        printf '  {"scenario":"win_gitbash_probe","ok":null,"skip":true,"detail":"Windows 专属场景，本 OS 不适用","ms":0},\n' >> "$TMP_CHECKS"
        ;;
esac

{
    printf '{\n'
    printf '  "version":"v0.11.1","shell":"%s","uname":"%s",\n' "$cur_shell" "$(uname -s)"
    printf '  "passed":%s,"total":%s,\n' "$pass" "$total"
    printf '  "checks":[\n'
    sed '$ s/,$//' "$TMP_CHECKS"
    printf '  ]\n}\n'
} > "$OUT"
rm -rf "$WORK"
trap - EXIT INT TERM
printf 'v0.11.1 changes: %s/%s passed -> %s\n' "$pass" "$total" "$OUT"
