"""Тесты генерации шума и смешения по SNR.

Проверяется нормировка по пику, детерминированность по seed и точность
заданного отношения сигнал/шум. Внешних зависимостей нет.
"""

from __future__ import annotations

import math
import random

import pytest

from speechdyn.noise import amplitude_envelope, generate_noise, mix_at_snr, rms


def test_white_noise_is_deterministic_and_normalized():
    first = generate_noise("white", 4000, 16000, seed=7)
    second = generate_noise("white", 4000, 16000, seed=7)
    assert first == second
    assert max(abs(sample) for sample in first) == pytest.approx(1.0)
    assert all(-1.0 <= sample <= 1.0 for sample in first)


def test_pink_noise_has_no_constant_component():
    signal = generate_noise("pink", 8192, 16000, seed=3)
    assert len(signal) == 8192
    assert abs(sum(signal) / len(signal)) < 1e-6
    assert max(abs(sample) for sample in signal) == pytest.approx(1.0)


def test_mix_at_snr_hits_requested_ratio():
    sample_rate = 16000
    speech = [0.4 * math.sin(2 * math.pi * 220 * index / sample_rate) for index in range(8000)]
    noise = generate_noise("white", len(speech), sample_rate, seed=11)
    mixed = mix_at_snr(speech, noise, 10.0)
    disturbance = [value - original for value, original in zip(mixed, speech)]
    measured = 10.0 * math.log10(rms(speech) ** 2 / rms(disturbance) ** 2)
    assert measured == pytest.approx(10.0, abs=0.05)


def test_mix_at_snr_keeps_headroom():
    sample_rate = 16000
    speech = [0.98 * math.sin(2 * math.pi * 220 * index / sample_rate) for index in range(4000)]
    noise = generate_noise("pink", len(speech), sample_rate, seed=5)
    mixed = mix_at_snr(speech, noise, 0.0)
    assert max(abs(sample) for sample in mixed) <= 0.99 + 1e-12


def test_amplitude_envelope_respects_depth():
    envelope = amplitude_envelope(8000, 16000, interval_ms=50.0, depth=0.5,
                                  rng=random.Random(1))
    assert len(envelope) == 8000
    assert min(envelope) == pytest.approx(0.5)
    assert max(envelope) == pytest.approx(1.0)
