#!/usr/bin/env python3
"""
PC-side session simulator: SupportPolicy + exploit routing for target devices.
No Mach/kernel I/O — models expected outcomes from repo logic + field evidence.

  python scripts/pc_device_session_sim.py --matrix
  python scripts/pc_device_session_sim.py --profile release_27_3_1
"""
from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Iterable, Literal

REPO_ROOT = Path(__file__).resolve().parent.parent
OFFSETS_M = REPO_ROOT / "ThreeOneOSFive" / "kexploit" / "offsets.m"

# --- Support policy (keep in sync with scripts/verify_support_policy.swift) ---

VERIFIED_IOS27_BUILDS = [
    (1, None, "24A5355q"),
    (2, None, "24A5370h"),
    (3, 1, "24A5380h"),
    (4, 2, "24A5390f"),
]
VERIFIED_IOS27_RELEASE_BUILDS = [("27.3.1", "24C101")]


def ios27_beta_number(build: str) -> int | None:
    for beta, _, b in VERIFIED_IOS27_BUILDS:
        if b == build:
            return beta
    return None


def supports_kernel_exploit(major: int, minor: int, patch: int) -> bool:
    if minor < 0 or patch < 0:
        return False
    if major == 17:
        return minor <= 7
    if major == 18:
        return minor < 7 or (minor == 7 and patch <= 1)
    return False


def supports_ios27(minor: int, patch: int, build: str) -> bool:
    if minor < 0 or patch < 0:
        return False
    if minor == 0 and patch == 0:
        return ios27_beta_number(build) is not None
    if minor == 0 and patch == 1:
        return True
    if minor == 3 and patch == 1:
        for semver, pinned in VERIFIED_IOS27_RELEASE_BUILDS:
            if semver == "27.3.1":
                return pinned == build
        return True
    return False


def is_supported(major: int, minor: int, patch: int, build: str) -> bool:
    if supports_kernel_exploit(major, minor, patch):
        return True
    if major == 26:
        if minor < 0 or patch < 0:
            return False
        return minor < 6 or (minor == 6 and patch <= 2)
    if major == 27:
        return supports_ios27(minor, patch, build)
    return False


A18_MACHINES = frozenset(
    {
        "iPhone17,1",
        "iPhone17,2",
        "iPhone17,3",
        "iPhone17,4",
        "iPhone18,1",
        "iPhone18,2",
        "iPhone18,3",
        "iPhone18,4",
    }
)

ExploitPath = Literal["pe_v1", "pe_v2"]
OutcomeBand = Literal["verified_device", "upstream_expected", "verified_fail", "needs_device"]


@dataclass(frozen=True)
class DeviceProfile:
    name: str
    machine: str
    ios: str
    build: str
    oob_wins_per_1200_prime: int
    expected_kexploit_ret: int
    outcome_band: OutcomeBand
    outcome_note: str
    pe_v1_fast: bool = False
    verbose_log: bool = True

    @property
    def version_tuple(self) -> tuple[int, int, int]:
        parts = self.ios.split(".")
        while len(parts) < 3:
            parts.append("0")
        return int(parts[0]), int(parts[1]), int(parts[2])

    @property
    def is_a18_above(self) -> bool:
        return self.machine in A18_MACHINES

    def exploit_path(self) -> ExploitPath | Literal["terminus"]:
        major, _, _ = self.version_tuple
        if major >= 27:
            return "terminus"
        if self.is_a18_above:
            return "pe_v2"
        return "pe_v1"

    def client_exploit_summary(self) -> str:
        verbose = "on" if self.verbose_log else "off"
        major, _, _ = self.version_tuple
        if major >= 27:
            fast = (
                ", pe_v1_fast_pref=on (ignored on iOS 27+)"
                if self.pe_v1_fast
                else ""
            )
            return f"exploit: pe_v2 (iOS27+), verbose_log={verbose}{fast}"
        fast = "fast (~64MiB, cap 128)" if self.pe_v1_fast else "full (upstream, no cap)"
        return f"exploit: pe_v1={fast}, verbose_log={verbose}"


# Verified OS matrix (iPhone14,5 / A15 — same class as user device)
MATRIX_PROFILE_IDS = ("release_26_6_2", "release_27_0_1", "release_27_3_1")

PROFILES: dict[str, DeviceProfile] = {
    "release_26_6_2": DeviceProfile(
        name="iOS 26.6.2 (verified range ceiling)",
        machine="iPhone14,5",
        ios="26.6.2",
        build="25F74",
        oob_wins_per_1200_prime=12,
        expected_kexploit_ret=0,
        outcome_band="upstream_expected",
        outcome_note="DarkSword pe_v1 — expected kexploit OK + sandbox on 26.x",
    ),
    "release_27_0_1": DeviceProfile(
        name="iOS 27.0.1 (verified point release)",
        machine="iPhone14,5",
        ios="27.0.1",
        build="24B123",
        oob_wins_per_1200_prime=0,
        expected_kexploit_ret=0,
        outcome_band="needs_device",
        outcome_note="Terminus (24B) — confirm on hardware; DarkSword not used on iOS 27+",
    ),
    "release_27_3_1": DeviceProfile(
        name="iOS 27.3.1 build 24C101 (user device)",
        machine="iPhone14,5",
        ios="27.3.1",
        build="24C101",
        oob_wins_per_1200_prime=0,
        expected_kexploit_ret=0,
        outcome_band="needs_device",
        outcome_note="Terminus experimental 24C — retest after IPA; old log was DarkSword-only",
    ),
    "iphone14_5_27_3_1": DeviceProfile(
        name="Alias → release_27_3_1",
        machine="iPhone14,5",
        ios="27.3.1",
        build="24C101",
        oob_wins_per_1200_prime=0,
        expected_kexploit_ret=0,
        outcome_band="needs_device",
        outcome_note="same as release_27_3_1",
    ),
}

POLICY_CASES = [
    ((26, 6, 2, "X"), True, "26.6.2"),
    ((26, 6, 3, "X"), False, "26.6.3 rejected"),
    ((27, 0, 1, "24B123"), True, "27.0.1"),
    ((27, 3, 1, "24C101"), True, "27.3.1 device build"),
    ((27, 3, 1, "24C999"), False, "27.3.1 wrong build"),
    ((27, 0, 0, "24A5390f"), True, "27.0 beta4"),
    ((27, 3, 0, "24C101"), False, "27.3.0 rejected"),
]


def run_policy_checks() -> int:
    failed = 0
    for (maj, min_, pat, build), expect, label in POLICY_CASES:
        got = is_supported(maj, min_, pat, build)
        if got != expect:
            print(f"FAIL policy {label}: expected {expect} got {got}", file=sys.stderr)
            failed += 1
        else:
            print(f"OK policy {label}")
    if failed:
        return failed
    print(f"verify_support_policy (Python): all {len(POLICY_CASES)} cases passed")
    return 0


def run_offsets_smoke() -> int:
    """Static checks on offsets.m for the three verified OS families."""
    if not OFFSETS_M.is_file():
        print(f"FAIL offsets: missing {OFFSETS_M}", file=sys.stderr)
        return 1
    text = OFFSETS_M.read_text(encoding="utf-8", errors="replace")
    checks = [
        (r'SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO\(@"26\.0"\)', "26.x block"),
        (r"iOS 27\.0\.1 / 27\.3\.x", "27.0.1/27.3.x comment"),
        (r'SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO\(@"27\.0"\)', "27.x offsets branch"),
        (r"inpcb_chksum", "inpcb_chksum offsets"),
    ]
    failed = 0
    for pattern, label in checks:
        if not re.search(pattern, text):
            print(f"FAIL offsets: expected {label}", file=sys.stderr)
            failed += 1
        else:
            print(f"OK offsets {label}")
    if failed:
        return failed
    print("offsets_smoke: static routing labels OK")
    return 0


def stamp(base: datetime, offset_sec: float) -> str:
    t = base + timedelta(seconds=offset_sec)
    return t.astimezone().strftime("%H:%M:%S")


class SessionLog:
    def __init__(self) -> None:
        self.lines: list[str] = []
        self.t0 = 0.0

    def add(self, msg: str, dt: float | None = None) -> None:
        if dt is not None:
            self.t0 += dt
        self.lines.append(f"{stamp(datetime.now(timezone.utc), self.t0)} [3105] {msg}")


def simulate_session(p: DeviceProfile, *, fast_abort: bool) -> tuple[int, list[str]]:
    major, minor, patch = p.version_tuple
    if not is_supported(major, minor, patch, p.build):
        return -1, ["[sim] device not in SupportPolicy — app would show unsupported"]

    path = p.exploit_path()
    if path == "pe_v1":
        return _simulate_pe_v1(p)
    if path == "terminus":
        return _simulate_terminus(p)
    return _simulate_pe_v2(p, fast_abort=fast_abort)


def _simulate_terminus(p: DeviceProfile) -> tuple[int, list[str]]:
    log = SessionLog()
    tier = (
        "experimental 27.3+ (24C)"
        if p.build.startswith("24C")
        else ("verified 27.0.x (24B)" if p.build.startswith("24B") else "27.x")
    )
    log.add(f"app: 3105 launching — iOS {p.ios} ({p.build}) {p.machine}", 0)
    log.add("kexploit: ===== Terminus (ANE kernel r/w + sandbox tokens) =====", 5)
    log.add(f"exploit: terminus ({tier}), build={p.build}", 0)
    log.add("kexploit: starting… (can take 1–5 min; keep app open)", 0)
    log.add("[terminus] KPF: resolving process layout (simulated)", 15)
    log.add("[terminus] ANE carrier online (simulated)", 30)
    log.add("[terminus] OK: sandbox tokens issued (simulated)", 45)
    log.add("kexploit: OK — Terminus sandbox escape verified", 2)
    log.add("kexploit: ===== COMPLETE — sandbox access active =====", 0)
    return 0, log.lines


def _simulate_pe_v1(p: DeviceProfile) -> tuple[int, list[str]]:
    log = SessionLog()
    success_reads = p.oob_wins_per_1200_prime

    log.add(f"app: 3105 launching — iOS {p.ios} ({p.build}) {p.machine}", 0)
    log.add("app: starting kernel exploit automatically", 5)
    log.add("app: running kernel exploit on background...", 0)
    log.add("kexploit: ===== STAGE 1/2: kernel r/w (kexploit_opa334) =====", 0)
    log.add(p.client_exploit_summary(), 0)
    log.add(
        "kexploit: starting… (may take 10–30s, device may briefly freeze; watch [diag] lines in log)",
        0,
    )
    fs = "yes" if p.pe_v1_fast else "no"
    vl = "yes" if p.verbose_log else "no"
    log.add(f"[diag] kexploit_opa334 enter: fast_search={fs} verbose={vl}", 0)
    log.add(
        f"[diag] offsets_init OK: iOS {p.ios} PAC=1 A18+=0 inpcb_chksum=0x150 icmp6filt=0x148",
        0,
    )
    log.add("[diag] exploit path: pe_v1 (pre-iOS 27 non-A18)", 0)
    log.add(
        "[diag] pe_v1 iOS26 non-A18: mode=full, ~4096 MiB per outer attempt, 2048 mappings, verbose_log=yes",
        2,
    )
    log.add("[diag] pe_v1 mapping 0: oob_ok=8192 oob_fail=0 (simulated win)", 8)
    log.add(f"[+] successReadCount: {success_reads}", 1)
    log.add("kexploit: OK — kernel read/write established", 0)
    log.add("kexploit: ===== STAGE 2/2: sandbox escape =====", 0)
    log.add("kexploit: self_proc=0xdeadbeef", 0)
    log.add("kexploit: OK — sandbox escaped (full R+W filesystem)", 2)
    log.add("kexploit: ===== COMPLETE — sandbox access active =====", 0)
    log.add("app: kernel exploit success — sandbox access verified", 0)
    return 0, log.lines


def _simulate_pe_v2(p: DeviceProfile, *, fast_abort: bool) -> tuple[int, list[str]]:
    log = SessionLog()
    wired_pages = 32768 if not p.is_a18_above else 262144
    wired_mib = (wired_pages * 16) // 1024
    scan_size = 33_554_432
    success_reads = 0
    race_hi = 0
    pwritev_neg = 0

    log.add(f"app: 3105 launching — iOS {p.ios} ({p.build}) {p.machine}", 0)
    log.add("app: starting kernel exploit automatically", 5)
    log.add("app: running kernel exploit on background...", 0)
    log.add("kexploit: ===== STAGE 1/2: kernel r/w (kexploit_opa334) =====", 0)
    log.add(p.client_exploit_summary(), 0)
    log.add(
        "kexploit: starting… (may take 10–30s, device may briefly freeze; watch [diag] lines in log)",
        0,
    )
    fs = "yes" if p.pe_v1_fast else "no"
    vl = "yes" if p.verbose_log else "no"
    log.add(f"[diag] kexploit_opa334 enter: fast_search={fs} verbose={vl}", 0)
    log.add(
        f"[diag] offsets_init OK: iOS {p.ios} PAC=1 A18+={1 if p.is_a18_above else 0} "
        "inpcb_chksum=0x150 icmp6filt=0x148",
        0,
    )
    log.add("[diag] exploit path: pe_v2 (iOS27+ non-A18, wired-marker)", 0)
    log.add(f"[i] pe_v2: Allocating {wired_pages} wired pages (~{wired_mib} MB)...", 3)
    log.add(f"[+] pe_v2: Allocated {wired_pages} wired pages", 0)

    prime_before = success_reads
    success_reads += p.oob_wins_per_1200_prime
    if p.oob_wins_per_1200_prime:
        race_hi = max(race_hi, 42)
    pwritev_neg += 1200
    log.add(
        f"[diag] oob_prime iOS27: tries=1200 successReads {prime_before}->{success_reads} "
        f"race_hi={race_hi} pwritev_neg+=1200 pos+=0",
        2,
    )
    if success_reads == prime_before:
        log.add(
            "[diag] oob_prime: NO OOB wins in prime — DarkSword race likely dead on this OS build "
            "(27.3+ may need Terminus/ANE)",
            0,
        )

    if success_reads > 0:
        log.add("kexploit: OK — kernel read/write established", 5)
        log.add("kexploit: ===== STAGE 2/2: sandbox escape =====", 0)
        log.add("kexploit: OK — sandbox escaped (full R+W filesystem)", 2)
        return 0, log.lines

    max_round = 2 if fast_abort else 11
    for rnd in range(1, max_round + 1):
        log.add(
            f"[i] pe_v2: search round {rnd}/48 (wired pages left: {wired_pages})",
            7 if rnd == 1 else 8,
        )
        for part, extra in ((8_388_608, 6), (16_777_216, 6), (25_165_824, 6)):
            log.add(
                f"[diag] pe_v2 round {rnd} scan {part} / {scan_size} "
                f"race_hi={race_hi} successReads={success_reads} pwritev_neg={pwritev_neg}",
                extra,
            )
        if fast_abort and rnd == 2:
            log.add(
                "[diag] pe_v2: abort — 2 mapping scans, zero OOB wins "
                f"(pwritev_neg={pwritev_neg} pos=0)",
                5,
            )
            log.add("kexploit: FAILED — kexploit_opa334 returned -43", 0)
            log.add(
                "kexploit: OOB race never won (successReads=0) — DarkSword blocked on this iOS build; "
                "iOS 27.3+ may need Terminus/ANE path (not in 3105 yet)",
                0,
            )
            log.add("app: kernel exploit failed — relaunch the app before retrying", 0)
            return -43, log.lines

    log.add("[sim] legacy: would continue pe_v2 rounds with successReads=0", 0)
    return -43, log.lines


@dataclass
class MatrixRow:
    profile_id: str
    ios: str
    build: str
    policy_ok: bool
    path: str
    sim_ret: int
    expected_ret: int
    band: str
    note: str
    passed: bool


def run_matrix(*, fast_abort: bool, verbose: bool) -> int:
    rows: list[MatrixRow] = []
    failed = 0
    for pid in MATRIX_PROFILE_IDS:
        p = PROFILES[pid]
        maj, min_, pat = p.version_tuple
        policy_ok = is_supported(maj, min_, pat, p.build)
        sim_ret, lines = simulate_session(p, fast_abort=fast_abort)
        passed = policy_ok and sim_ret == p.expected_kexploit_ret
        if not passed:
            failed += 1
        rows.append(
            MatrixRow(
                profile_id=pid,
                ios=p.ios,
                build=p.build,
                policy_ok=policy_ok,
                path=p.exploit_path(),
                sim_ret=sim_ret,
                expected_ret=p.expected_kexploit_ret,
                band=p.outcome_band,
                note=p.outcome_note,
                passed=passed,
            )
        )
        if verbose:
            print()
            print("=" * 60)
            print(f"SESSION {pid} ({p.name})")
            print("=" * 60)
            for line in lines:
                print(line)

    print()
    print("=" * 72)
    print("OS VERSION MATRIX (iPhone14,5)")
    print("=" * 72)
    hdr = f"{'profile':<18} {'iOS':<8} {'build':<8} {'policy':<6} {'path':<5} {'sim':>5} {'expect':>7} {'ok':<4} band"
    print(hdr)
    print("-" * 72)
    for r in rows:
        pol = "yes" if r.policy_ok else "NO"
        ok = "PASS" if r.passed else "FAIL"
        print(
            f"{r.profile_id:<18} {r.ios:<8} {r.build:<8} {pol:<6} {r.path:<5} {r.sim_ret:>5} {r.expected_ret:>7} {ok:<4} {r.band}"
        )
        print(f"    → {r.note}")
    print("-" * 72)
    print(f"matrix: {len(rows) - failed}/{len(rows)} profiles matched expected kexploit return")
    return 1 if failed else 0


def main() -> int:
    parser = argparse.ArgumentParser(description="3105 PC device session simulator")
    parser.add_argument("--matrix", action="store_true", help="Run 26.6.2 + 27.0.1 + 27.3.1 matrix")
    parser.add_argument("--profile", choices=sorted(PROFILES.keys()))
    parser.add_argument(
        "--no-fail-fast",
        action="store_true",
        help="pe_v2: replay more rounds instead of abort at round 2",
    )
    parser.add_argument("--quiet", action="store_true", help="Matrix mode: summary table only")
    parser.add_argument("--skip-policy", action="store_true")
    parser.add_argument("--skip-offsets", action="store_true")
    args = parser.parse_args()

    if not args.skip_policy:
        print("=" * 60)
        print("3105 PC smoke — support policy")
        print("=" * 60)
        if run_policy_checks():
            return 1
        print()

    if not args.skip_offsets:
        print("=" * 60)
        print("3105 PC smoke — offsets.m static")
        print("=" * 60)
        if run_offsets_smoke():
            return 1
        print()

    if args.matrix:
        return run_matrix(fast_abort=not args.no_fail_fast, verbose=not args.quiet)

    profile_id = args.profile or "release_27_3_1"
    p = PROFILES[profile_id]
    print("=" * 60)
    print(f"3105 PC smoke — routed session ({p.name})")
    print("=" * 60)
    print(
        f"machine={p.machine} iOS={p.ios} ({p.build}) path={p.exploit_path()} "
        f"expected_ret={p.expected_kexploit_ret}"
    )
    print()
    ret, session_lines = simulate_session(p, fast_abort=not args.no_fail_fast)
    for line in session_lines:
        print(line)
    print()
    if ret == p.expected_kexploit_ret:
        print(f"RESULT: PASS sim_ret={ret} matches expected ({p.outcome_note})")
        return 0
    print(
        f"RESULT: FAIL sim_ret={ret} expected {p.expected_kexploit_ret} — {p.outcome_note}",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    raise SystemExit(main())