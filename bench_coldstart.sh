#!/usr/bin/env bash
# Measure x-cmd v0.11.1 cold-start wall time + per-phase breakdown on the CI runner.
# Usage: bash bench_coldstart.sh [output.json] [samples]
set -euo pipefail
OUT="${1:-bench_result.json}"
N="${2:-50}"
ROOT="${___X_CMD_ROOT:-$HOME/.x-cmd.root}"

if [ -n "${3:-}" ]; then cur_shell="$3"
elif [ -n "${BASH_VERSION:-}" ]; then cur_shell=bash
elif [ -n "${ZSH_VERSION:-}" ]; then cur_shell=zsh
elif [ "${RANDOM:-}" = "${RANDOM:-}" ]; then cur_shell=dash
else cur_shell=ash; fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/xcmd_bench.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM

python3 - "$OUT" "$N" "$ROOT" "$cur_shell" "$WORK" <<'PY'
import json, os, platform, subprocess, sys, time

out_path, n, root, cur_shell, work = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
clean_env = {"HOME": os.environ["HOME"], "PATH": os.environ.get("PATH", "/usr/bin:/bin"), "LC_ALL": "C.UTF-8"}
for k in ("SYSTEMROOT", "SystemRoot", "COMSPEC", "ComSpec", "MSYSTEM", "TEMP", "TMP", "USERPROFILE", "PROGRAMFILES", "ProgramFiles", "WINDIR", "windir"):
    if k in os.environ:
        clean_env[k] = os.environ[k]

def stats(vals):
    vals = sorted(vals)
    def pct(p):
        k = (len(vals) - 1) * p
        f, c = int(k), min(len(vals) - 1, int(k) + 1)
        return round(vals[f] + (vals[c] - vals[f]) * (k - f), 3)
    return {"n": len(vals), "p50_ms": pct(0.5), "p95_ms": pct(0.95), "min_ms": round(vals[0], 3), "max_ms": round(vals[-1], 3)}

def bench(cmd, parse=None):
    vals, phase_acc = [], {}
    for _ in range(n):
        t0 = time.perf_counter_ns()
        p = subprocess.run(cmd, env=clean_env, capture_output=True, text=True)
        dt = (time.perf_counter_ns() - t0) / 1e6
        if p.returncode != 0:
            raise RuntimeError(f"bench failed: {cmd} rc={p.returncode} err={p.stderr[:200]}")
        vals.append(dt)
        if parse:
            kv = dict(line.split("=", 1) for line in p.stdout.splitlines() if "=" in line)
            ts = {k: float(v) * 1000.0 for k, v in kv.items()}
            for pname, val in parse(ts).items():
                phase_acc.setdefault(pname, []).append(val)
    return stats(vals), {k: stats(v) for k, v in phase_acc.items()}

import shutil
def resolve_bin(name):
    p = shutil.which(name)
    if p and (os.name == "nt" or "MSYSTEM" in os.environ) and name in ("bash", "sh"):
        cp = subprocess.run(["cygpath", "-w", p], capture_output=True, text=True)
        if cp.returncode == 0 and cp.stdout.strip():
            return cp.stdout.strip()
    return p or name

BASH_BIN = resolve_bin("bash")

def sh_cmd_for(sh):
    if sh == "bash": return [BASH_BIN, "--noprofile", "--norc", "-c"]
    if sh == "zsh": return [resolve_bin("zsh"), "-f", "-c"]
    if sh == "ash":
        has_bb = subprocess.run(["sh", "-c", "command -v busybox"], capture_output=True).returncode == 0
        return ["busybox", "ash", "-c"] if has_bb else ["ash", "-c"]
    return [sh, "-c"]

sh_cmd = sh_cmd_for(cur_shell)
empty = bench(sh_cmd + [":"])
init = bench(sh_cmd + [f". '{root}/X'"])
nihao = bench(sh_cmd + [f". '{root}/X'; x nihao >/dev/null"])
repo_help = bench(sh_cmd + [f". '{root}/X'; x repo -h >/dev/null"])

phases = {}
probe_file = os.path.join(work, "xrc_probe")
vdir = os.path.join(root, "v")
cands = [os.path.join(vdir, d, "mod", "xrc", "latest") for d in sorted(os.listdir(vdir))] if os.path.isdir(vdir) else []
cands = [p for p in cands if os.path.isfile(p)]
code = cands[0] if cands else os.path.join(root, "mod", "xrc", "latest")
code_root = os.path.dirname(os.path.dirname(os.path.dirname(code))) if "/v/" in code else root
code_ver = os.path.basename(code_root)
if cur_shell in ("bash", "zsh") and os.path.isfile(code):
    markers = [("# Section 1: alias", "s1"), ("# Section 3: xrc: util", "s3"), ("# Section 5: main entrance", "s5")]
    lines = ["___pm(){ eval \"___P_$1=\\$EPOCHREALTIME\"; }", "___pm s0"]
    for line in open(code, encoding="utf-8", errors="replace").read().splitlines():
        for prefix, name in markers:
            if line.startswith(prefix):
                lines.append(f"___pm {name}")
        lines.append(line)
    lines.append("___pm s5done")
    open(probe_file, "w", encoding="utf-8").write("\n".join(lines) + "\n")
    pre = "zmodload zsh/datetime; " if cur_shell == "zsh" else ""
    keys = ["s0", "s1", "s3", "s5", "s5done"]
    echo_cmd = "; ".join(f'printf "{k}=%s\\n" "${{___P_{k}}}"' for k in keys)
    script = (
        f"{pre}___X_CMD_ROOT=\"{root}\"; ___X_CMD_VERSION={code_ver}; ___X_CMD_ROOT_CODE=\"{code_root}\"; "
        f"___pm() {{ eval \"___P_$1=\\$EPOCHREALTIME\"; }}; . '{probe_file}'; "
        f"___pm initdone; x repo -h >/dev/null; ___pm dispdone; {echo_cmd}; "
        'printf "initdone=%s\\ndispdone=%s\\n" "$___P_initdone" "$___P_dispdone"'
    )
    def parse_phases(ts):
        return {
            "s0_detect": ts["s1"] - ts["s0"],
            "s1_s2_paths": ts["s3"] - ts["s1"],
            "s3_s4_log_util": ts["s5"] - ts["s3"],
            "s5_core_boot": ts["s5done"] - ts["s5"],
            "repo_lazyload_help": ts["dispdone"] - ts["initdone"],
        }
    _, phases = bench(sh_cmd_for(cur_shell) + [script], parse=parse_phases)

cpu = ""
try:
    for line in open("/proc/cpuinfo", errors="replace"):
        if "model name" in line:
            cpu = line.split(":", 1)[1].strip()
            break
except OSError:
    pass

res = {
    "version": "v0.11.1",
    "shell": cur_shell,
    "method": "每次新起干净 shell 进程（页缓存预热后的稳态冷启动），N 次采样取 P50/P95；阶段耗时用 $EPOCHREALTIME 零 fork 探针",
    "runner": {
        "os": platform.platform(),
        "machine": platform.machine(),
        "cpus": os.cpu_count(),
        "cpu_model": cpu,
        "github_runner_os": os.environ.get("RUNNER_OS", "container"),
        "github_image": os.environ.get("ImageOS", "docker"),
        "xrc_code": code,
        "xrc_exists": os.path.isfile(code),
        "root_listing": os.listdir(root) if os.path.isdir(root) else [],
    },
    "empty_shell": empty[0],
    "init": init[0],
    "nihao": nihao[0],
    "repo_help": repo_help[0],
    "phases": phases,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(res, f, ensure_ascii=False, indent=2)
print(f"bench {cur_shell}: init P50={init[0]['p50_ms']} P95={init[0]['p95_ms']}ms | repo_help P50={repo_help[0]['p50_ms']} P95={repo_help[0]['p95_ms']}ms -> {out_path}")
PY
