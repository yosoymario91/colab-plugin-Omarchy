#!/usr/bin/env python3
"""Colab CLI bridge for the yosoymario.colab Omarchy bar widget.

Never triggers interactive OAuth prompts during snapshot polling.
All remote VM data is strictly bounded and sanitized before JSON output.
"""

from __future__ import annotations

import datetime
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

SESSION_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
ALLOWED_GPUS = {"CPU", "T4", "L4", "G4", "A100", "H100"}
PROBE_MARKER = "__OMARCHY_COLAB_PROBE__"

# Self-contained read-only probe executed inside an active Colab VM via `colab exec`.
VM_PROBE_CODE = r"""
import json, os, re, subprocess, urllib.request

def clean(s, n=120):
    s = "".join(ch if 32 <= ord(ch) < 127 else " " for ch in str(s or ""))
    return " ".join(s.split())[:n]

def fnum(s):
    try:
        v = float(str(s).strip())
        return round(v, 1) if v == v else None
    except Exception:
        return None

def inum(s):
    v = fnum(s)
    return int(round(v)) if v is not None else None

def parse_prom(text):
    vals = {}
    for ln in text.splitlines():
        if not ln or ln.startswith("#"):
            continue
        m = re.match(r"^([a-zA-Z_:][a-zA-Z0-9_:]*)(?:\{[^}]*\})?\s+([0-9eE.+_-]+)", ln)
        if not m:
            continue
        key = m.group(1)
        try:
            v = float(m.group(2))
            if v == v:
                vals[key] = vals.get(key, 0.0) + v
        except Exception:
            pass
    return vals

def pick(prom, *keys):
    for k in keys:
        if k in prom:
            return prom[k]
    return None

out = {"gpus": [], "processes": [], "models": [], "ramTotalGb": None, "ramUsedGb": None}

try:
    r = subprocess.run(
        ["nvidia-smi", "--query-gpu=index,name,memory.total,memory.used,utilization.gpu,temperature.gpu,power.draw,power.limit",
         "--format=csv,noheader,nounits"],
        capture_output=True, text=True, timeout=4
    )
    if r.returncode == 0:
        for line in r.stdout.strip().splitlines()[:8]:
            parts = [p.strip() for p in line.split(",")]
            if len(parts) >= 8:
                out["gpus"].append({
                    "index": inum(parts[0]) or 0,
                    "name": clean(parts[1], 80),
                    "totalMiB": inum(parts[2]),
                    "usedMiB": inum(parts[3]),
                    "utilPct": inum(parts[4]),
                    "tempC": inum(parts[5]),
                    "powerW": fnum(parts[6]),
                    "powerLimitW": fnum(parts[7]),
                })
except Exception:
    pass

try:
    r = subprocess.run(
        ["nvidia-smi", "--query-compute-apps=pid,process_name,used_memory",
         "--format=csv,noheader,nounits"],
        capture_output=True, text=True, timeout=4
    )
    if r.returncode == 0:
        for line in r.stdout.strip().splitlines()[:12]:
            parts = [p.strip() for p in line.split(",")]
            if len(parts) >= 3:
                out["processes"].append({
                    "pid": inum(parts[0]) or 0,
                    "name": clean(os.path.basename(parts[1]), 64),
                    "usedMiB": inum(parts[2]),
                })
except Exception:
    pass

try:
    mem = {}
    with open("/proc/meminfo", "r", encoding="utf-8") as fh:
        for ln in fh:
            k, _, rest = ln.partition(":")
            if k in ("MemTotal", "MemAvailable"):
                mem[k] = int(rest.strip().split()[0])
    if "MemTotal" in mem and "MemAvailable" in mem:
        tot = mem["MemTotal"] / (1024 * 1024)
        used = max(0.0, (mem["MemTotal"] - mem["MemAvailable"]) / (1024 * 1024))
        out["ramTotalGb"] = round(tot, 1)
        out["ramUsedGb"] = round(used, 1)
except Exception:
    pass

ports = set([8000, 8001, 8080, 11434, 30000])
try:
    with open("/proc/net/tcp", "r", encoding="utf-8") as fh:
        next(fh, None)
        for ln in fh:
            cols = ln.split()
            if len(cols) >= 4 and cols[3] == "0A":
                p = int(cols[1].split(":")[1], 16)
                if 1024 <= p <= 65535 and p not in (6000, 8888, 9000):
                    ports.add(p)
except Exception:
    pass

seen_models = set()
for port in sorted(ports)[:24]:
    if len(out["models"]) >= 8:
        break
    if port == 11434:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/ps", timeout=0.6) as resp:
                data = json.loads(resp.read(65536).decode("utf-8", "ignore"))
                for m in (data.get("models") or [])[:4]:
                    mid = clean(m.get("name") or m.get("model"), 100)
                    if mid and (port, mid) not in seen_models:
                        seen_models.add((port, mid))
                        vram = m.get("size_vram")
                        out["models"].append({
                            "id": mid,
                            "engine": "ollama",
                            "port": port,
                            "vramMiB": int(vram / (1024 * 1024)) if isinstance(vram, (int, float)) and vram > 0 else None,
                        })
                if seen_models:
                    continue
        except Exception:
            pass
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/v1/models", timeout=0.6) as resp:
            if resp.status != 200:
                continue
            data = json.loads(resp.read(65536).decode("utf-8", "ignore"))
            items = data.get("data") if isinstance(data, dict) else None
            if not isinstance(items, list) or not items:
                continue
            mid = clean(items[0].get("id"), 100)
            if not mid or (port, mid) in seen_models or "/.ollama/models/blobs/" in mid:
                continue
            engine = "openai-api"
            max_len = items[0].get("max_model_len")
            prompt_tok = None
            gen_tok = None
            running_reqs = None
            kv_pct = None
            tok_sec = None
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{port}/metrics", timeout=0.6) as mr:
                    mt = mr.read(65536).decode("utf-8", "ignore")
                    if "vllm:" in mt or "vllm_" in mt:
                        engine = "vllm"
                    elif "sglang:" in mt or "sglang_" in mt:
                        engine = "sglang"
                    elif "llamacpp:" in mt or "llamacpp_" in mt:
                        engine = "llama.cpp"
                    prom = parse_prom(mt)
                    p_val = pick(prom, "vllm:prompt_tokens_total", "sglang:prompt_tokens_total", "llamacpp:prompt_tokens_total")
                    g_val = pick(prom, "vllm:generation_tokens_total", "sglang:generation_tokens_total", "llamacpp:tokens_predicted_total")
                    r_val = pick(prom, "vllm:num_requests_running", "sglang:num_running_reqs", "llamacpp:requests_processing")
                    kv_val = pick(prom, "vllm:kv_cache_usage_perc", "vllm:gpu_cache_usage_perc", "sglang:token_usage")
                    ts_val = pick(prom, "llamacpp:predicted_tokens_seconds", "sglang:gen_throughput")
                    if p_val is not None:
                        prompt_tok = int(p_val)
                    if g_val is not None:
                        gen_tok = int(g_val)
                    if r_val is not None:
                        running_reqs = int(r_val)
                    if kv_val is not None:
                        kv_pct = round(kv_val * 100.0 if kv_val <= 1.0 else kv_val, 1)
                    if ts_val is not None and ts_val > 0:
                        tok_sec = round(ts_val, 1)
            except Exception:
                pass
            seen_models.add((port, mid))
            out["models"].append({
                "id": mid,
                "engine": engine,
                "port": port,
                "contextLen": int(max_len) if isinstance(max_len, int) and max_len > 0 else None,
                "promptTokens": prompt_tok,
                "genTokens": gen_tok,
                "runningReqs": running_reqs,
                "kvCachePct": kv_pct,
                "tokPerSec": tok_sec,
            })
    except Exception:
        pass

print("__OMARCHY_COLAB_PROBE__" + json.dumps(out, separators=(",", ":")))
"""


def sanitize_text(val: Any, max_len: int = 120) -> str:
    s = "".join(ch if 32 <= ord(ch) < 127 else " " for ch in str(val or ""))
    # Neutralize angle brackets so even tooltip sinks cannot interpret markup.
    s = s.replace("<", "").replace(">", "")
    return " ".join(s.split())[:max_len]


def colab_bin() -> str | None:
    found = shutil.which("colab")
    if found:
        return found
    candidate = Path.home() / ".local/bin/colab"
    return str(candidate) if candidate.is_file() and os.access(candidate, os.X_OK) else None


def has_saved_credentials() -> tuple[bool, str]:
    """Check whether google-colab-cli already has credentials without prompting."""
    legacy = Path.home() / ".config/colab-cli/token.json"
    if legacy.is_file() and legacy.stat().st_size > 10:
        return True, ""
    try:
        from colab_cli.auth import KEYRING_SERVICE_NAME, KEYRING_USERNAME, _run_with_timeout
        import keyring

        token = _run_with_timeout(
            keyring.get_password, KEYRING_SERVICE_NAME, KEYRING_USERNAME, timeout=3.0
        )
        return (bool(token and token.strip()), "")
    except TimeoutError:
        return False, "Keyring timed out"
    except Exception as exc:
        return False, sanitize_text(exc, 120)


def probe_vm(colab_exe: str, session_name: str) -> dict[str, Any]:
    if not SESSION_NAME_RE.match(session_name):
        return {"error": "Invalid session name"}
    try:
        proc = subprocess.run(
            [colab_exe, "exec", "-s", session_name],
            input=VM_PROBE_CODE,
            capture_output=True,
            text=True,
            timeout=14,
        )
    except subprocess.TimeoutExpired:
        return {"error": "VM probe timed out"}
    except Exception as exc:
        return {"error": sanitize_text(exc, 120)}

    combined = (proc.stdout or "") + "\n" + (proc.stderr or "")
    for line in combined.splitlines():
        idx = line.find(PROBE_MARKER)
        if idx != -1:
            raw = line[idx + len(PROBE_MARKER) :].strip()
            if len(raw) > 65536:
                return {"error": "Probe output too large"}
            try:
                parsed = json.loads(raw)
                if isinstance(parsed, dict):
                    return sanitize_probe(parsed)
            except json.JSONDecodeError:
                return {"error": "Malformed probe output"}
    if proc.returncode != 0:
        err_line = next((ln.strip() for ln in (proc.stderr or "").splitlines() if ln.strip()), "")
        return {"error": sanitize_text(err_line or f"Probe exited {proc.returncode}", 120)}
    return {"error": "No probe telemetry returned"}


def clamp_int(val: Any, lo: int, hi: int) -> int | None:
    if isinstance(val, bool) or val is None:
        return None
    try:
        n = int(round(float(val)))
        return max(lo, min(hi, n))
    except Exception:
        return None


def clamp_float(val: Any, lo: float, hi: float) -> float | None:
    if isinstance(val, bool) or val is None:
        return None
    try:
        n = round(float(val), 1)
        if n != n:
            return None
        return max(lo, min(hi, n))
    except Exception:
        return None


def sanitize_probe(raw: dict[str, Any]) -> dict[str, Any]:
    gpus = []
    for g in (raw.get("gpus") or [])[:8]:
        if not isinstance(g, dict):
            continue
        gpus.append({
            "index": clamp_int(g.get("index"), 0, 16) or 0,
            "name": sanitize_text(g.get("name"), 80),
            "totalMiB": clamp_int(g.get("totalMiB"), 0, 1048576),
            "usedMiB": clamp_int(g.get("usedMiB"), 0, 1048576),
            "utilPct": clamp_int(g.get("utilPct"), 0, 100),
            "tempC": clamp_int(g.get("tempC"), 0, 150),
            "powerW": clamp_float(g.get("powerW"), 0.0, 2000.0),
            "powerLimitW": clamp_float(g.get("powerLimitW"), 0.0, 2000.0),
        })

    processes = []
    for p in (raw.get("processes") or [])[:12]:
        if not isinstance(p, dict):
            continue
        processes.append({
            "pid": clamp_int(p.get("pid"), 0, 4194304) or 0,
            "name": sanitize_text(p.get("name"), 64),
            "usedMiB": clamp_int(p.get("usedMiB"), 0, 1048576),
        })

    models = []
    for m in (raw.get("models") or [])[:8]:
        if not isinstance(m, dict):
            continue
        mid = sanitize_text(m.get("id"), 100)
        if not mid:
            continue
        models.append({
            "id": mid,
            "engine": sanitize_text(m.get("engine"), 32) or "openai-api",
            "port": clamp_int(m.get("port"), 1, 65535) or 0,
            "contextLen": clamp_int(m.get("contextLen"), 1, 10000000),
            "vramMiB": clamp_int(m.get("vramMiB"), 0, 1048576),
            "promptTokens": clamp_int(m.get("promptTokens"), 0, 10**12),
            "genTokens": clamp_int(m.get("genTokens"), 0, 10**12),
            "runningReqs": clamp_int(m.get("runningReqs"), 0, 100000),
            "kvCachePct": clamp_float(m.get("kvCachePct"), 0.0, 100.0),
            "tokPerSec": clamp_float(m.get("tokPerSec"), 0.0, 100000.0),
        })

    return {
        "gpus": gpus,
        "processes": processes,
        "models": models,
        "ramTotalGb": clamp_float(raw.get("ramTotalGb"), 0.0, 4096.0),
        "ramUsedGb": clamp_float(raw.get("ramUsedGb"), 0.0, 4096.0),
        "error": "",
    }


def cmd_snapshot(probe: bool) -> int:
    exe = colab_bin()
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    result: dict[str, Any] = {
        "installed": bool(exe),
        "signedIn": False,
        "usage": None,
        "sessions": [],
        "probed": False,
        "updatedAt": now,
        "error": "",
    }

    if not exe:
        result["error"] = "colab CLI not found in PATH"
        print(json.dumps(result))
        return 0

    signed_in, cred_err = has_saved_credentials()
    if cred_err:
        result["error"] = cred_err
        print(json.dumps(result))
        return 0
    if not signed_in:
        print(json.dumps(result))
        return 0

    result["signedIn"] = True

    try:
        from colab_cli.common import state

        # Refresh compute-unit balance & burn rate.
        try:
            u = state.client.get_consumption_user_info()
            result["usage"] = {
                "balance": clamp_float(u.paid_compute_units_balance, 0.0, 1e7),
                "rateHourly": clamp_float(u.consumption_rate_hourly, 0.0, 1e5),
                "assignmentsCount": clamp_int(u.assignments_count, 0, 100) or 0,
            }
        except Exception as exc:
            result["error"] = sanitize_text(exc, 140)

        # Sync sessions & server-side assignments.
        local_sessions, assignments = state.sync_sessions()
        by_endpoint = {s.endpoint: s for s in local_sessions.values()}
        sessions_out: list[dict[str, Any]] = []

        for a in assignments[:10]:
            local = by_endpoint.get(a.endpoint)
            name = sanitize_text(local.name if local else a.endpoint[:16], 64)
            tracked = bool(local and SESSION_NAME_RE.match(local.name))
            accel = sanitize_text(getattr(a.accelerator, "value", a.accelerator) or "CPU", 32)
            variant = sanitize_text(getattr(a.variant, "name", a.variant) or "DEFAULT", 16)
            shape = sanitize_text(getattr(a.machine_shape, "name", a.machine_shape) or "STANDARD", 24)
            status = (
                f"BUSY ({sanitize_text(local.running, 40)})"
                if (local and local.running)
                else ("IDLE" if tracked else "BROWSER")
            )
            entry: dict[str, Any] = {
                "name": name,
                "endpoint": sanitize_text(a.endpoint, 64),
                "accelerator": accel if accel and accel != "NONE" else "CPU",
                "variant": variant,
                "machineShape": shape,
                "status": status,
                "tracked": tracked,
                "gpus": [],
                "processes": [],
                "models": [],
                "ramTotalGb": None,
                "ramUsedGb": None,
                "probeError": "",
            }
            if probe and tracked and len(sessions_out) < 3:
                telemetry = probe_vm(exe, local.name)
                result["probed"] = True
                if telemetry.get("error"):
                    entry["probeError"] = telemetry["error"]
                else:
                    entry["gpus"] = telemetry["gpus"]
                    entry["processes"] = telemetry["processes"]
                    entry["models"] = telemetry["models"]
                    entry["ramTotalGb"] = telemetry["ramTotalGb"]
                    entry["ramUsedGb"] = telemetry["ramUsedGb"]
            sessions_out.append(entry)

        result["sessions"] = sessions_out
    except Exception as exc:
        msg = sanitize_text(exc, 160)
        if "invalid_grant" in msg.lower() or "expired" in msg.lower() or "revoked" in msg.lower():
            result["signedIn"] = False
            result["error"] = "Google sign-in expired — sign in again"
        else:
            result["error"] = msg

    print(json.dumps(result))
    return 0


def launch_tui(script: str) -> int:
    launcher = shutil.which("omarchy-launch-tui")
    if not launcher:
        print("omarchy-launch-tui not found", file=sys.stderr)
        return 1
    subprocess.Popen(
        [launcher, "--app-id=org.omarchy.colab-cli", "bash", "-lc", script],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return 0


def cmd_login() -> int:
    exe = colab_bin() or "colab"
    return launch_tui(
        f'echo "Google Colab CLI sign-in"; echo ""; "{exe}" usage; '
        'echo ""; echo "You can now close this window and refresh the Colab bar widget."; '
        'read -rp "Press Enter to close..."'
    )


def cmd_start(gpu: str) -> int:
    gpu_u = gpu.upper()
    if gpu_u not in ALLOWED_GPUS:
        print(f"Unsupported accelerator: {gpu}", file=sys.stderr)
        return 1
    exe = colab_bin() or "colab"
    flag = "" if gpu_u == "CPU" else f" --gpu {gpu_u}"
    return launch_tui(
        f'echo "Starting Google Colab session ({gpu_u})..."; echo ""; '
        f'"{exe}" new{flag} && "{exe}" status; '
        'echo ""; read -rp "Press Enter to close..."'
    )


def cmd_stop(session_name: str) -> int:
    if not SESSION_NAME_RE.match(session_name):
        print("Invalid session name", file=sys.stderr)
        return 1
    exe = colab_bin()
    if not exe:
        return 1
    proc = subprocess.run(
        [exe, "stop", "-s", session_name],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=20,
    )
    if proc.returncode != 0:
        print(sanitize_text(proc.stderr or proc.stdout, 160), file=sys.stderr)
    return proc.returncode


def cmd_open_browser(session_name: str) -> int:
    if not SESSION_NAME_RE.match(session_name):
        print("Invalid session name", file=sys.stderr)
        return 1
    exe = colab_bin()
    if not exe:
        return 1
    proc = subprocess.run(
        [exe, "url", "-s", session_name],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=15,
    )
    url = next((ln.strip() for ln in (proc.stdout or "").splitlines() if ln.strip().startswith("https://")), "")
    if not url:
        print("Could not resolve session URL", file=sys.stderr)
        return 1
    opener = shutil.which("xdg-open") or shutil.which("omarchy-launch-browser")
    if not opener:
        return 1
    subprocess.Popen(
        [opener, url],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return 0


def cmd_open_ssh(session_name: str) -> int:
    if not SESSION_NAME_RE.match(session_name):
        print("Invalid session name", file=sys.stderr)
        return 1
    exe = colab_bin() or "colab"
    return launch_tui(
        f'"{exe}" ssh -s "{session_name}"; rc=$?; '
        'if [ "$rc" -ne 0 ]; then echo ""; echo "colab ssh exited with status $rc"; '
        'read -rp "Press Enter to close..."; fi'
    )


def main() -> int:
    args = sys.argv[1:]
    if not args:
        print("Usage: omarchy-colab <snapshot [--probe]|login|start <GPU>|stop <name>|open-browser <name>|open-ssh <name>>", file=sys.stderr)
        return 2
    sub = args[0]
    if sub == "snapshot":
        return cmd_snapshot(probe="--probe" in args[1:])
    if sub == "login":
        return cmd_login()
    if sub == "start" and len(args) >= 2:
        return cmd_start(args[1])
    if sub == "stop" and len(args) >= 2:
        return cmd_stop(args[1])
    if sub == "open-browser" and len(args) >= 2:
        return cmd_open_browser(args[1])
    if sub == "open-ssh" and len(args) >= 2:
        return cmd_open_ssh(args[1])
    print(f"Unknown command: {' '.join(args)}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
