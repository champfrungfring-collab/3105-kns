#!/usr/bin/env python3
"""
PC-side session simulator: mirrors SupportPolicy + kexploit routing for a target device,
then prints a client-log timeline comparable to Settings → copy log (no Mach/kernel I/O).

Run: python scripts/pc_device_session_sim.py
     python scripts/pc_device_session_sim.py --profile iphone14_5_27_3_1
"""
from __future__ import annotations

import argparse
import sys
import textwrap
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Iterable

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


# A18 / M4 SoCs used in offsets.m (CPUFAMILY_ARM_TUPAI etc.) — iPhone14,5 is A15.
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


@dataclass(frozen=True)
class DeviceProfile:
    name: str
    machine: str
    ios: str
    build: str
    app_version: str = "1.1.3"
    verbose_log: bool = True
    pe_v1_fast: bool = False
    oob_wins_per_1200_prime: int = 0
    commit_label: str = "e412fb8"

    @property
    def version_tuple(self) -> tuple[int, int, int]:
        parts = self.ios.split(".")
        while len(parts) < 3:
            parts.append("0")
        return int(parts[0]), int(parts[1]), int(parts[2])

    @property
    def is_a18_above(self) -> bool:
        return self.machine in A18_MACHINES

    def use_pe_v2_path(self) -> bool:
        major, _, _ = self.version_tuple
        return self.is_a18_above or major >= 27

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


PROFILES: dict[str, DeviceProfile] = {
    "iphone14_5_27_3_1": DeviceProfile(
        name="User device (log 2025-12-29)",
        machine="iPhone14,5",
        ios="27.3.1",
        build="24C101",
        oob_wins_per_1200_prime=0,
    ),
    "iphone18_1_27_3_1": DeviceProfile(
        name="Hypothetical A18 on 27.3.1",
        machine="iPhone18,1",
        ios="27.3.1",
        build="24C101",
        oob_wins_per_1200_prime=0,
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


def stamp(base: datetime, offset_sec: float) -> str:
    t = base + timedelta(seconds=offset_sec)
    return t.astimezone().strftime("%H:%M:%S")


def emit(lines: Iterable[str]) -> None:
    for line in lines:
        print(line)


def simulate_session(p: DeviceProfile, *, fast_abort: bool) -> tuple[int, list[str]]:
    """Returns (kexploit_return_code, log_lines)."""
    major, minor, patch = p.version_tuple
    if not is_supported(major, minor, patch, p.build):
        return -1, ["[sim] device not in SupportPolicy — app would show unsupported"]

    if not p.use_pe_v2_path():
        return -1, ["[sim] routing chose pe_v1 — unexpected for iOS 27+ non-A18 test"]

    wired_pages = 32768 if not p.is_a18_above else 262144
    wired_mib = (wired_pages * 16) // 1024  # 16 KiB pages
    scan_size = 33_554_432  # 0x2000 * PAGE from pe_v2 non-A18 scan chunk
    success_reads = 0
    race_hi = 0
    pwritev_neg = 0
    lines: list[str] = []
    t0 = 0.0

    def add(msg: str, dt: float | None = None):
        nonlocal t0
        if dt is not None:
            t0 += dt
        lines.append(f"{stamp(datetime.now(timezone.utc), t0)} [3105] {msg}")

    add(
        f"app: 3105 launching — iOS {p.ios} ({p.build}) {p.machine}",
        0,
    )
    add("app: starting kernel exploit automatically", 5)
    add("app: running kernel exploit on background...", 0)
    add("kexploit: ===== STAGE 1/2: kernel r/w (kexploit_opa334) =====", 0)
    add(p.client_exploit_summary(), 0)
    add(
        "kexploit: starting… (may take 10–30s, device may briefly freeze; watch [diag] lines in log)",
        0,
    )
    fs = "yes" if p.pe_v1_fast else "no"
    vl = "yes" if p.verbose_log else "no"
    add(f"[diag] kexploit_opa334 enter: fast_search={fs} verbose={vl}", 0)
    add(
        f"[diag] offsets_init OK: iOS {p.ios} PAC=1 A18+={1 if p.is_a18_above else 0} "
        "inpcb_chksum=0x150 icmp6filt=0x148",
        0,
    )
    if p.is_a18_above:
        add("[diag] exploit path: pe_v2 (A18/M4 wired-marker)", 0)
    else:
        add("[diag] exploit path: pe_v2 (iOS27+ non-A18, wired-marker)", 0)

    add(f"[i] pe_v2: Allocating {wired_pages} wired pages (~{wired_mib} MB)...", 3)
    add(f"[+] pe_v2: Allocated {wired_pages} wired pages", 0)

    # oob prime (e412fb8+)
    prime_before = success_reads
    success_reads += p.oob_wins_per_1200_prime
    if p.oob_wins_per_1200_prime:
        race_hi = max(race_hi, 42)
    pwritev_neg += 1200
    add(
        f"[diag] oob_prime iOS27: tries=1200 successReads {prime_before}->{success_reads} "
        f"race_hi={race_hi} pwritev_neg+={1200} pos+=0",
        2,
    )
    if success_reads == prime_before:
        add(
            "[diag] oob_prime: NO OOB wins in prime — DarkSword race likely dead on this OS build "
            "(27.3+ may need Terminus/ANE)",
            0,
        )

    max_round = 3 if fast_abort and success_reads == 0 else 11
    for rnd in range(1, max_round + 1):
        add(f"[i] pe_v2: search round {rnd}/48 (wired pages left: {wired_pages})", 7 if rnd == 1 else 8)
        for part, extra in ((8_388_608, 6), (16_777_216, 6), (25_165_824, 6)):
            add(
                f"[diag] pe_v2 round {rnd} scan {part} / {scan_size} "
                f"race_hi={race_hi} successReads={success_reads} pwritev_neg={pwritev_neg}",
                extra,
            )
        if fast_abort and rnd == 2 and success_reads == 0:
            add(
                "[diag] pe_v2: abort — 2 mapping scans, zero OOB wins "
                f"(pwritev_neg={pwritev_neg} pos=0)",
                5,
            )
            add("kexploit: FAILED — kexploit_opa334 returned -43", 0)
            add(
                "kexploit: OOB race never won (successReads=0) — DarkSword blocked on this iOS build; "
                "iOS 27.3+ may need Terminus/ANE path (not in 3105 yet)",
                0,
            )
            add(
                "kexploit: scroll log for [diag] oob_prime / pe_v2 / kernel scan to see where it stopped",
                0,
            )
            add("app: kernel exploit failed — relaunch the app before retrying", 0)
            return -43, lines

    if success_reads == 0:
        add("[sim] (legacy build) would continue to round 48 with successReads=0 — game container pending", 0)
        return -43, lines

    add("kexploit: OK — kernel read/write established", 1)
    return 0, lines


def main() -> int:
    parser = argparse.ArgumentParser(description="3105 PC device session simulator")
    parser.add_argument(
        "--profile",
        default="iphone14_5_27_3_1",
        choices=sorted(PROFILES.keys()),
    )
    parser.add_argument(
        "--no-fail-fast",
        action="store_true",
        help="Replay long hang (pre e412fb8) instead of abort at round 3",
    )
    args = parser.parse_args()
    profile = PROFILES[args.profile]

    print("=" * 60)
    print("3105 PC smoke — support policy")
    print("=" * 60)
    if run_policy_checks():
        return 1

    print()
    print("=" * 60)
    print(f"3105 PC smoke — routed session ({profile.name})")
    print("=" * 60)
    print(
        textwrap.dedent(
            f"""
            machine={profile.machine}  A18+={profile.is_a18_above}
            iOS={profile.ios} ({profile.build})  supported={is_supported(*profile.version_tuple, profile.build)}
            exploit_path={'pe_v2' if profile.use_pe_v2_path() else 'pe_v1'}
            commit_ref={profile.commit_label}  fail_fast={not args.no_fail_fast}
            """
        ).strip()
    )
    print()

    ret, session_lines = simulate_session(profile, fast_abort=not args.no_fail_fast)
    emit(session_lines)

    print()
    print("=" * 60)
    print("===== game ===== (synthetic)")
    print("=" * 60)
    if ret == 0:
        print("game container: would resolve after sandbox escape")
    else:
        print("game container: pending (waiting for sandbox escape)")
        print("crash files: none readable")

    print()
    if ret == -43:
        print(
            "RESULT: matches your physical device — kernel stage stops at OOB race; "
            "install IPA from latest main CI after e412fb8 for fail-fast + oob_prime diag."
        )
        return 0
    if ret == 0:
        print("RESULT: simulated success (oob_wins > 0 — not your current device)")
        return 0
    print(f"RESULT: unexpected sim return {ret}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())