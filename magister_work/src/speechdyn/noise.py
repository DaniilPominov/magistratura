"""Генерация белого и розового шума и наложение на речевую запись.

Способ повторяет образец ``NoiseCreationMod.sci`` (Octave/MATLAB):

* белый шум - независимые равномерные отсчёты в ``[-1, 1]``;
* розовый шум - тот же белый шум, у которого в спектральной области
  амплитуда компоненты делится на ``sqrt(f)`` (спад мощности 3 дБ на
  октаву), после чего сигнал нормируется по пику;
* дополнительно доступна амплитудная модуляция с экспоненциально
  распределёнными интервалами и глубиной ``a`` (как в образце).

Смешение выполняется по заданному отношению сигнал/шум, поэтому при
фиксированном seed результат воспроизводим. Модуль использует только
стандартную библиотеку, как и остальной код проекта.
"""

from __future__ import annotations

import math
import random
import wave
from pathlib import Path

NOISE_TYPES = ("white", "pink")


def rms(values: list[float]) -> float:
    """Среднеквадратичное значение ряда."""
    if not values:
        return 0.0
    return math.sqrt(math.fsum(sample * sample for sample in values) / len(values))


def _fft(values: list[complex], *, invert: bool = False) -> None:
    """Итеративное преобразование Фурье на месте (radix-2, длина - степень 2)."""
    size = len(values)
    if size & (size - 1):
        raise ValueError("FFT length must be a power of two")
    target = 0
    for index in range(1, size):
        bit = size >> 1
        while target & bit:
            target ^= bit
            bit >>= 1
        target |= bit
        if index < target:
            values[index], values[target] = values[target], values[index]
    sign = 1.0 if invert else -1.0
    length = 2
    while length <= size:
        angle = sign * 2.0 * math.pi / length
        step = complex(math.cos(angle), math.sin(angle))
        half = length >> 1
        for start in range(0, size, length):
            weight = 1.0 + 0.0j
            for index in range(start, start + half):
                even = values[index]
                odd = values[index + half] * weight
                values[index] = even + odd
                values[index + half] = even - odd
                weight *= step
        length <<= 1
    if invert:
        scale = 1.0 / size
        for index in range(size):
            values[index] *= scale


def _normalize_peak(values: list[float]) -> list[float]:
    peak = max((abs(sample) for sample in values), default=0.0)
    if peak <= 1e-12:
        return values
    return [sample / peak for sample in values]


def white_noise(n_samples: int, rng: random.Random) -> list[float]:
    """Белый шум: равномерное распределение в ``[-1, 1]``, пик равен 1."""
    if n_samples <= 0:
        raise ValueError("n_samples must be positive")
    return [rng.uniform(-1.0, 1.0) for _ in range(n_samples)]


def pink_noise(n_samples: int, sample_rate: int, rng: random.Random) -> list[float]:
    """Розовый шум спектральным shaping: ``X(f) /= sqrt(f)``.

    Длина дополняется нулями до степени двойки (для radix-2 FFT), затем
    лишние отсчёты отбрасываются. Постоянная составляющая исключается:
    без этого наложение даёт заметный сдвиг уровня.
    """
    if n_samples <= 0:
        raise ValueError("n_samples must be positive")
    if sample_rate <= 0:
        raise ValueError("sample_rate must be positive")
    size = 1 << max(1, (n_samples - 1).bit_length())
    spectrum = [complex(rng.uniform(-1.0, 1.0), 0.0) for _ in range(size)]
    _fft(spectrum)
    spectrum[0] = 0.0j
    for index in range(1, size // 2):
        spectrum[index] /= math.sqrt(index * sample_rate / size)
    for index in range(size // 2 + 1, size):
        spectrum[index] = spectrum[size - index].conjugate()
    _fft(spectrum, invert=True)
    signal = [spectrum[index].real for index in range(n_samples)]
    mean = math.fsum(signal) / len(signal)
    return _normalize_peak([sample - mean for sample in signal])


def amplitude_envelope(
    n_samples: int,
    sample_rate: int,
    *,
    interval_ms: float = 100.0,
    depth: float = 0.0,
    rng: random.Random | None = None,
) -> list[float]:
    """Амплитудная модуляция как в образце: скачки через экспоненциальные интервалы.

    ``depth = 0`` - огибающая не меняется (немодулированный шум); ``depth = 1``
    - каждый второй интервал гасится до нуля.
    """
    if depth <= 0.0:
        return [1.0] * n_samples
    depth = min(1.0, depth)
    rng = rng or random.Random(0)
    mean_interval = max(1, round(sample_rate * interval_ms / 1000.0))
    envelope = [1.0] * n_samples
    position = 1
    attenuate = True
    while position < n_samples:
        step = max(1, round(-mean_interval * math.log(1.0 - rng.random())))
        end = min(n_samples, position + step)
        gain = 1.0 - depth * attenuate
        for index in range(position, end):
            envelope[index] = gain
        position = end
        attenuate = not attenuate
    return envelope


def generate_noise(
    kind: str,
    n_samples: int,
    sample_rate: int,
    *,
    seed: int = 0,
    interval_ms: float = 100.0,
    depth: float = 0.0,
) -> list[float]:
    """Шум одного из типов ``white``/``pink`` с необязательной модуляцией."""
    rng = random.Random(seed)
    if kind == "white":
        base = white_noise(n_samples, rng)
    elif kind == "pink":
        base = pink_noise(n_samples, sample_rate, rng)
    else:
        raise ValueError(f"unknown noise kind: {kind!r}, expected one of {NOISE_TYPES}")
    if depth > 0.0:
        envelope = amplitude_envelope(
            n_samples, sample_rate, interval_ms=interval_ms, depth=depth, rng=rng
        )
        base = [sample * gain for sample, gain in zip(base, envelope)]
    return _normalize_peak(base)


def mix_at_snr(
    speech: list[float],
    noise: list[float],
    snr_db: float,
    *,
    headroom: float = 0.99,
) -> list[float]:
    """Смешать сигнал с шумом при заданном SNR.

    SNR считается по мощности всей записи: ``10*log10(P_speech/P_noise)``.
    Если смесь выходит за ``headroom``, масштабируется вся смесь целиком,
    поэтому SNR сохраняется и жёсткого клиппинга не возникает.
    """
    if len(speech) != len(noise):
        raise ValueError("speech and noise must have the same length")
    speech_rms = rms(speech)
    noise_rms = rms(noise)
    if speech_rms <= 0.0:
        raise ValueError("speech signal is silent")
    if noise_rms <= 0.0:
        raise ValueError("noise signal is silent")
    noise_gain = speech_rms / (noise_rms * 10.0 ** (snr_db / 20.0))
    mixed = [sample + noise_gain * disturbance for sample, disturbance in zip(speech, noise)]
    peak = max((abs(sample) for sample in mixed), default=0.0)
    if peak > headroom:
        scale = headroom / peak
        mixed = [sample * scale for sample in mixed]
    return mixed


def write_wav_mono(path: str | Path, audio: list[float], sample_rate: int) -> Path:
    """Записать mono 16-bit PCM WAV (симметричное квантование)."""
    destination = Path(path)
    destination.parent.mkdir(parents=True, exist_ok=True)
    frames = bytearray(2 * len(audio))
    for index, sample in enumerate(audio):
        clipped = max(-1.0, min(1.0, sample))
        value = int(round(clipped * 32767.0))
        frames[2 * index:2 * index + 2] = value.to_bytes(2, "little", signed=True)
    with wave.open(str(destination), "wb") as target:
        target.setnchannels(1)
        target.setsampwidth(2)
        target.setframerate(sample_rate)
        target.writeframes(bytes(frames))
    return destination
