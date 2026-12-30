# -*- coding: utf-8 -*-
"""Open-Unmix umxhq 端侧管线（StemSeparator.kt）的 Python 参考实现 + 自测音频生成。

用法：
  python selftest_umx.py gen            # 生成 tools/umx/selftest.wav（25s 合成立体声混音）
  python selftest_umx.py ref <wav>      # 用参考管线分离 <wav>，输出 tools/umx/ref/*.float.npy + .wav
  python selftest_umx.py cmp <rsp_wav_dir>   # 与设备产出的 4 条 stem wav 对照
"""
import os
import sys
import numpy as np
from scipy.io import wavfile

HERE = os.path.dirname(os.path.abspath(__file__))
ONNX = os.path.join(HERE, "onnx")
REF = os.path.join(HERE, "ref")

SR = 44100
NFFT = 4096
HOP = 1024
BINS = 2049
FRAMES = 431
CHUNK = (FRAMES - 1) * HOP
OVERLAP = 64 * HOP
STRIDE = CHUNK - OVERLAP
TARGETS = ["drums", "bass", "other", "vocals"]

WIN = (0.5 - 0.5 * np.cos(2 * np.pi * np.arange(NFFT) / NFFT)).astype(np.float64)
FRAME_IDX = np.arange(NFFT)[None, :] + HOP * np.arange(FRAMES)[:, None]


def stft_ch(x):
    p = np.pad(x, (NFFT // 2, NFFT // 2), mode="reflect")
    frames = p[FRAME_IDX] * WIN[None, :]
    return np.fft.rfft(frames, axis=1).T  # (BINS, FRAMES) complex


def istft_ch(S):
    frames = np.fft.irfft(S.T, n=NFFT, axis=1) * WIN[None, :]
    out = np.zeros(CHUNK + NFFT)
    norm = np.zeros(CHUNK + NFFT)
    w2 = WIN ** 2
    for t in range(FRAMES):
        out[t * HOP:t * HOP + NFFT] += frames[t]
        norm[t * HOP:t * HOP + NFFT] += w2
    out = out[NFFT // 2:NFFT // 2 + CHUNK]
    norm = norm[NFFT // 2:NFFT // 2 + CHUNK]
    return out / np.maximum(norm, 1e-6)


def gen():
    """确定性合成混音（与 integration_test/stem_selftest_test.dart 中 Dart 版逐式一致）。"""
    dur = 25.0
    n = int(SR * dur)
    t = np.arange(n) / SR
    kt = np.mod(t, 0.5)
    kick = np.where(kt < 0.25, 0.9 * np.exp(-kt * 18) * np.sin(2 * np.pi * (60 * kt - 30 * kt * kt)), 0.0)
    bass = 0.25 * np.sin(2 * np.pi * 82.4 * t) + 0.1 * np.sin(2 * np.pi * 164.8 * t)
    chords = np.zeros(n)
    for f in (261.6, 329.6, 392.0, 523.3):
        chords += 0.08 * np.sin(2 * np.pi * f * t + 0.3 * np.sin(2 * np.pi * 0.5 * t))
    ph = 2 * np.pi * 392.0 * (t - (0.01 / (2 * np.pi * 5.5)) * np.cos(2 * np.pi * 5.5 * t))
    amp = 0.6 + 0.4 * np.sin(2 * np.pi * 0.25 * t)
    vocal = 0.3 * (np.sin(ph) + 0.5 * np.sin(2 * ph) + 0.3 * np.sin(3 * ph)) * amp
    mix = (kick + bass + chords + vocal) * 0.45
    stereo = np.stack([mix, mix * 0.95], axis=1)
    v = np.clip(stereo, -1.0, 1.0) * 32767.0
    pcm16 = np.where(v >= 0, np.floor(v + 0.5), np.ceil(v - 0.5)).astype(np.int16)
    out = os.path.join(HERE, "selftest.wav")
    wavfile.write(out, SR, pcm16)
    print("wrote", out, pcm16.shape, float(np.abs(mix).max()))


def load_wav(path):
    sr, x = wavfile.read(path)
    assert sr == SR, sr
    x = x.astype(np.float64) / 32768.0
    if x.ndim == 1:
        x = np.stack([x, x], axis=1)
    return x


def separate(pcm, save=True):
    import onnxruntime as ort
    os.makedirs(REF, exist_ok=True)
    sess = {t: ort.InferenceSession(os.path.join(ONNX, f"umxhq_{t}.onnx"), providers=["CPUExecutionProvider"]) for t in TARGETS}
    frames = len(pcm)
    total = (frames + STRIDE - 1) // STRIDE
    outs = {t: np.zeros((frames, 2)) for t in TARGETS}
    prev_tail = {t: np.zeros((OVERLAP, 2)) for t in TARGETS}
    for b in range(total):
        start = b * STRIDE
        chunk = np.zeros((CHUNK, 2))
        seg = pcm[start:start + CHUNK]
        chunk[:len(seg)] = seg
        S0 = stft_ch(chunk[:, 0])
        S1 = stft_ch(chunk[:, 1])
        mag = np.stack([np.abs(S0), np.abs(S1)])[None].astype(np.float32)
        for t in TARGETS:
            out = sess[t].run(None, {"spec": mag})[0][0]  # (2, BINS, FRAMES)
            res = np.zeros((CHUNK, 2))
            for ch, S in enumerate((S0, S1)):
                m = np.abs(S)
                ratio = np.where(m > 1e-7, out[ch] / np.maximum(m, 1e-7), 0.0)
                res[:, ch] = istft_ch(S * ratio)
            head = min(OVERLAP, frames - start)
            if head > 0:
                if b == 0:
                    outs[t][start:start + head] = res[:head]
                else:
                    ramp = np.arange(head) / (OVERLAP - 1)
                    outs[t][start:start + head] = res[:head] * ramp[:, None] + prev_tail[t][:head] * (1 - ramp[:, None])
            mid_start = start + OVERLAP
            mid = min(CHUNK - 2 * OVERLAP, frames - mid_start) if mid_start < frames else 0
            if mid > 0:
                outs[t][mid_start:mid_start + mid] = res[OVERLAP:OVERLAP + mid]
            tail_start = start + CHUNK - OVERLAP
            if b == total - 1:
                tc = min(OVERLAP, frames - tail_start) if tail_start < frames else 0
                if tc > 0:
                    outs[t][tail_start:tail_start + tc] = res[CHUNK - OVERLAP:CHUNK - OVERLAP + tc]
            elif tail_start < frames:
                prev_tail[t] = res[CHUNK - OVERLAP:].copy()
        print(f"block {b + 1}/{total}")
    if save:
        for t in TARGETS:
            np.save(os.path.join(REF, f"{t}.npy"), outs[t].astype(np.float32))
            p16 = np.clip(outs[t] * 32767, -32768, 32767).astype(np.int16)
            wavfile.write(os.path.join(REF, f"{t}.wav"), SR, p16)
    return outs


def cmp(dirpath):
    for t in TARGETS:
        ref = np.load(os.path.join(REF, f"{t}.npy")).astype(np.float64)
        sr, x = wavfile.read(os.path.join(dirpath, f"{t}.wav"))
        got = x.astype(np.float64) / 32768.0
        n = min(len(ref), len(got))
        a = ref[:n].reshape(-1)
        b = got[:n].reshape(-1)
        diff = np.abs(a - b)
        corr = np.corrcoef(a, b)[0, 1]
        print(f"{t:6s} len ref={len(ref)} got={len(got)} corr={corr:.6f} max_abs={diff.max():.3e} rms_diff={np.sqrt((diff**2).mean()):.3e} rms_ref={np.sqrt((a**2).mean()):.3e}")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "gen"
    if cmd == "gen":
        gen()
    elif cmd == "ref":
        separate(load_wav(sys.argv[2]))
    elif cmd == "cmp":
        cmp(sys.argv[2])
