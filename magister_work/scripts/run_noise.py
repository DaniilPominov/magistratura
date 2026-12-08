#!/usr/bin/env python3
"""Прогон VAD на записи с наложенным белым и розовым шумом.

Скрипт генерирует шум по образцу ``NoiseCreationMod.sci``, смешивает его с
речевой записью при заданных отношениях сигнал/шум, сохраняет полученные
WAV и прогоняет оба детектора. Результаты сводятся в таблицу, JSON и CSV.

Пример:
    python scripts/run_noise.py data/raw/voice.wav --snr 20 10 0
"""

from __future__ import annotations

import argparse
import csv
import json
import sys
import time
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT_ROOT / "src"))

from speechdyn import EnergyVad, EntropyVad, read_wav_mono  # noqa: E402
from speechdyn.metrics import frame_metrics, rasterize  # noqa: E402
from speechdyn.noise import generate_noise, mix_at_snr, write_wav_mono  # noqa: E402

HOP_SEC = 0.01


def run_backend(backend, audio: list[float], sample_rate: int, file_id: str) -> dict:
    started = time.perf_counter()
    segments = backend.process_array(audio, sample_rate, file_id=file_id)
    elapsed = time.perf_counter() - started
    duration = len(audio) / sample_rate
    speech = sum(segment.duration_sec for segment in segments)
    return {
        "backend": backend.name,
        "segments": len(segments),
        "speech_sec": speech,
        "speech_share": 100.0 * speech / duration,
        "pause_sec": duration - speech,
        "elapsed_sec": elapsed,
        "_segments": segments,
    }


def condition_row(label: str, kind: str, snr_db: float | None, results: dict, duration: float) -> dict:
    energy = results["energy"]
    entropy = results["entropy"]
    energy_mask = rasterize(energy["_segments"], duration, HOP_SEC)
    entropy_mask = rasterize(entropy["_segments"], duration, HOP_SEC)
    agreement = frame_metrics(energy_mask, entropy_mask, HOP_SEC)
    row = {
        "condition": label,
        "noise": kind,
        "snr_db": snr_db,
        "segments_energy": energy["segments"],
        "speech_share_energy": round(energy["speech_share"], 1),
        "segments_entropy": entropy["segments"],
        "speech_share_entropy": round(entropy["speech_share"], 1),
        "backend_iou": round(agreement.iou, 3),
    }
    for name in ("energy", "entropy"):
        row[f"time_{name}_sec"] = round(results[name]["elapsed_sec"], 1)
    return row


def main() -> None:
    parser = argparse.ArgumentParser(description="Run VAD on speech mixed with white/pink noise")
    parser.add_argument("wav", type=Path)
    parser.add_argument("--snr", type=float, nargs="+", default=[20.0, 10.0, 0.0],
                        help="target SNR values in dB (default: 20 10 0)")
    parser.add_argument("--kinds", nargs="+", default=["white", "pink"],
                        choices=["white", "pink"])
    parser.add_argument("--out", type=Path, default=PROJECT_ROOT / "data" / "derived" / "noise")
    parser.add_argument("--depth", type=float, default=0.0,
                        help="amplitude modulation depth, 0 - plain noise (default)")
    parser.add_argument("--interval-ms", type=float, default=100.0,
                        help="mean modulation interval, ms (used only if depth > 0)")
    parser.add_argument("--seed", type=int, default=20261129)
    parser.add_argument("--skip-baseline", action="store_true",
                        help="do not re-run the clean record")
    args = parser.parse_args()
    if not args.wav.is_file():
        parser.error(f"WAV file not found: {args.wav}")

    audio, sample_rate = read_wav_mono(args.wav)
    duration = len(audio) / sample_rate
    print(f"File: {args.wav}")
    print(f"Sample rate: {sample_rate} Hz, duration: {duration:.2f} s, "
          f"samples: {len(audio)}", flush=True)

    energy = EnergyVad()
    entropy = EntropyVad()
    rows: list[dict] = []
    clean_share = None

    if not args.skip_baseline:
        print("\n[baseline] clean record", flush=True)
        results = {
            backend.name: run_backend(backend, audio, sample_rate, args.wav.stem)
            for backend in (energy, entropy)
        }
        row = condition_row("clean", "-", None, results, duration)
        clean_share = (row["speech_share_energy"], row["speech_share_entropy"])
        rows.append(row)
        print(f"  energy : {row['segments_energy']} seg, {row['speech_share_energy']}% speech", flush=True)
        print(f"  entropy: {row['segments_entropy']} seg, {row['speech_share_entropy']}% speech", flush=True)

    for kind in args.kinds:
        print(f"\n[{kind}] generating noise", flush=True)
        started = time.perf_counter()
        noise = generate_noise(
            kind,
            len(audio),
            sample_rate,
            seed=args.seed,
            interval_ms=args.interval_ms,
            depth=args.depth,
        )
        print(f"  generated in {time.perf_counter() - started:.1f} s", flush=True)
        for snr_db in args.snr:
            mixed = mix_at_snr(audio, noise, snr_db)
            name = f"{args.wav.stem}_{kind}_snr{snr_db:+05.1f}dB.wav"
            path = write_wav_mono(args.out / name, mixed, sample_rate)
            print(f"\n[{kind}] SNR {snr_db:+.1f} dB -> {path.name}", flush=True)
            results = {
                backend.name: run_backend(backend, mixed, sample_rate, path.stem)
                for backend in (energy, entropy)
            }
            row = condition_row(f"{kind}_snr{snr_db:+.0f}", kind, snr_db, results, duration)
            if clean_share:
                row["d_energy"] = round(row["speech_share_energy"] - clean_share[0], 1)
                row["d_entropy"] = round(row["speech_share_entropy"] - clean_share[1], 1)
            rows.append(row)
            print(f"  energy : {row['segments_energy']} seg, {row['speech_share_energy']}% speech", flush=True)
            print(f"  entropy: {row['segments_entropy']} seg, {row['speech_share_entropy']}% speech, "
                  f"agreement IoU {row['backend_iou']}", flush=True)

    header = ["condition", "noise", "snr_db", "segments_energy", "speech_share_energy",
              "segments_entropy", "speech_share_entropy", "backend_iou"]
    print("\n| " + " | ".join(header) + " |")
    print("|" + "|".join(["---"] * len(header)) + "|")
    for row in rows:
        print("| " + " | ".join(
            "" if row.get(key) is None else str(row.get(key, "")) for key in header
        ) + " |")

    args.out.mkdir(parents=True, exist_ok=True)
    fieldnames: list[str] = list(rows[0].keys())
    for row in rows[1:]:
        for key in row:
            if key not in fieldnames:
                fieldnames.append(key)
    with (args.out / f"{args.wav.stem}_noise_results.csv").open("w", encoding="utf-8", newline="") as target:
        writer = csv.DictWriter(target, fieldnames=fieldnames, restval="")
        writer.writeheader()
        writer.writerows(rows)
    with (args.out / f"{args.wav.stem}_noise_results.json").open("w", encoding="utf-8") as target:
        json.dump({"file": str(args.wav), "sample_rate": sample_rate,
                   "duration_sec": duration, "seed": args.seed,
                   "modulation_depth": args.depth, "rows": rows},
                  target, ensure_ascii=False, indent=2)
    print(f"\nResults: {args.out}", flush=True)


if __name__ == "__main__":
    main()
